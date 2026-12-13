-- +goose Up
SET LOCAL lock_timeout = '5s';

-- The operator inventory found no ServiceAccount-backed Connection state. Fail before retiring
-- those readers if a row appears, so a deploy cannot silently hide consent history.
-- +goose StatementBegin
DO $preflight$
DECLARE
    legacy_bound_count bigint;
    original_caller_count bigint;
    enrollment_caller_count bigint;
BEGIN
    SELECT count(*) INTO legacy_bound_count
    FROM external_connection WHERE legacy_bound_caller IS NOT NULL;
    SELECT count(*) INTO original_caller_count
    FROM external_connection_grant WHERE original_caller IS NOT NULL;
    SELECT count(*) INTO enrollment_caller_count
    FROM connection_enrollment WHERE caller IS NOT NULL;

    IF legacy_bound_count > 0 OR original_caller_count > 0 OR enrollment_caller_count > 0 THEN
        RAISE EXCEPTION 'MCP Edge typed Identity migration found legacy ServiceAccount state: legacy_bound_caller=%, original_caller=%, enrollment caller=%; preserve or migrate those facts before deploying',
            legacy_bound_count, original_caller_count, enrollment_caller_count;
    END IF;
END
$preflight$;
-- +goose StatementEnd

ALTER TABLE external_connection
    ADD COLUMN bound_identity_name TEXT,
    ADD COLUMN bound_identity_uid UUID;

ALTER TABLE external_connection_grant
    ADD COLUMN original_identity_name TEXT,
    ADD COLUMN original_identity_uid UUID;

ALTER TABLE connection_enrollment
    ADD COLUMN caller_identity_name TEXT,
    ADD COLUMN caller_identity_uid UUID;

-- Identity UIDs come only from the exact stored consent snapshot. This migration never resolves
-- a name through the live Identity catalog, so a same-name replacement cannot inherit history.
-- +goose StatementBegin
DO $preflight$
BEGIN
    IF EXISTS (
        SELECT 1 FROM external_connection
        WHERE bound_identity IS NOT NULL AND (
            jsonb_typeof(bound_identity) IS DISTINCT FROM 'object'
            OR jsonb_typeof(bound_identity->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(bound_identity->'uid') IS DISTINCT FROM 'string'
            OR COALESCE(bound_identity->>'name', '') = ''
            OR COALESCE(bound_identity->>'uid', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        )
    ) OR EXISTS (
        SELECT 1 FROM external_connection_grant
        WHERE original_identity IS NOT NULL AND (
            jsonb_typeof(original_identity) IS DISTINCT FROM 'object'
            OR jsonb_typeof(original_identity->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(original_identity->'uid') IS DISTINCT FROM 'string'
            OR COALESCE(original_identity->>'name', '') = ''
            OR COALESCE(original_identity->>'uid', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        )
    ) OR EXISTS (
        SELECT 1 FROM connection_enrollment
        WHERE caller_identity IS NOT NULL AND (
            jsonb_typeof(caller_identity) IS DISTINCT FROM 'object'
            OR jsonb_typeof(caller_identity->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(caller_identity->'uid') IS DISTINCT FROM 'string'
            OR COALESCE(caller_identity->>'name', '') = ''
            OR COALESCE(caller_identity->>'uid', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
        )
    ) THEN
        RAISE EXCEPTION 'MCP Edge typed Identity migration found an invalid stored name/UID snapshot; repair the exact snapshot before upgrading';
    END IF;
END
$preflight$;
-- +goose StatementEnd

UPDATE external_connection
SET bound_identity_name = bound_identity->>'name',
    bound_identity_uid = (bound_identity->>'uid')::uuid
WHERE bound_identity IS NOT NULL;

UPDATE external_connection_grant
SET original_identity_name = original_identity->>'name',
    original_identity_uid = (original_identity->>'uid')::uuid
WHERE original_identity IS NOT NULL;

UPDATE connection_enrollment
SET caller_identity_name = caller_identity->>'name',
    caller_identity_uid = (caller_identity->>'uid')::uuid
WHERE caller_identity IS NOT NULL;

ALTER TABLE external_connection
    ADD CONSTRAINT external_connection_bound_identity_complete CHECK (
        (bound_identity_name IS NULL) = (bound_identity_uid IS NULL)
        AND (bound_identity_name IS NULL OR bound_identity_name <> '')
    );

ALTER TABLE external_connection_grant
    ADD CONSTRAINT external_connection_grant_original_identity_complete CHECK (
        (original_identity_name IS NULL) = (original_identity_uid IS NULL)
        AND (original_identity_name IS NULL OR original_identity_name <> '')
    );

ALTER TABLE connection_enrollment
    ADD CONSTRAINT connection_enrollment_caller_identity_complete CHECK (
        (caller_identity_name IS NULL) = (caller_identity_uid IS NULL)
        AND (caller_identity_name IS NULL OR caller_identity_name <> '')
    );

-- Old binaries write the JSONB columns; new binaries write the typed pairs. Keep the legacy
-- columns synchronized in both directions for the rollback window. The old JSON columns are
-- retained until a separate migration after all rollback readers have drained.
-- +goose StatementBegin
CREATE FUNCTION mcp_edge_sync_identity_reference() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
    old_record jsonb;
    new_record jsonb := to_jsonb(NEW);
    legacy_column text := TG_ARGV[0];
    name_column text := TG_ARGV[1];
    uid_column text := TG_ARGV[2];
    legacy_value jsonb;
    reference_name text;
    reference_uid text;
    legacy_changed boolean := false;
    typed_changed boolean := false;
    use_legacy boolean;
BEGIN
    legacy_value := new_record->legacy_column;
    reference_name := new_record->>name_column;
    reference_uid := new_record->>uid_column;

    IF TG_OP = 'UPDATE' THEN
        old_record := to_jsonb(OLD);
        legacy_changed := (new_record->legacy_column) IS DISTINCT FROM (old_record->legacy_column);
        typed_changed := (new_record->name_column) IS DISTINCT FROM (old_record->name_column)
            OR (new_record->uid_column) IS DISTINCT FROM (old_record->uid_column);
        use_legacy := legacy_changed AND NOT typed_changed;
    ELSE
        use_legacy := reference_name IS NULL AND reference_uid IS NULL
            AND jsonb_typeof(legacy_value) IS DISTINCT FROM 'null';
    END IF;

    IF use_legacy THEN
        IF jsonb_typeof(legacy_value) = 'null' THEN
            reference_name := NULL;
            reference_uid := NULL;
        ELSIF jsonb_typeof(legacy_value) IS DISTINCT FROM 'object'
            OR jsonb_typeof(legacy_value->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(legacy_value->'uid') IS DISTINCT FROM 'string'
            OR COALESCE(legacy_value->>'name', '') = ''
            OR COALESCE(legacy_value->>'uid', '') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN
            RAISE EXCEPTION 'invalid legacy Identity reference in column %', legacy_column;
        ELSE
            reference_name := legacy_value->>'name';
            reference_uid := legacy_value->>'uid';
        END IF;
    ELSIF (reference_name IS NULL) <> (reference_uid IS NULL)
        OR (reference_name IS NOT NULL AND reference_name = '') THEN
        RAISE EXCEPTION 'incomplete typed Identity reference in columns % and %', name_column, uid_column;
    END IF;

    new_record := jsonb_set(new_record, ARRAY[name_column], COALESCE(to_jsonb(reference_name), 'null'::jsonb), true);
    new_record := jsonb_set(new_record, ARRAY[uid_column], COALESCE(to_jsonb(reference_uid), 'null'::jsonb), true);
    IF reference_name IS NULL THEN
        new_record := jsonb_set(new_record, ARRAY[legacy_column], 'null'::jsonb, true);
    ELSE
        new_record := jsonb_set(new_record, ARRAY[legacy_column], jsonb_build_object('name', reference_name, 'uid', reference_uid), true);
    END IF;
    RETURN jsonb_populate_record(NEW, new_record);
END
$$;
-- +goose StatementEnd

CREATE TRIGGER external_connection_sync_identity_reference
    BEFORE INSERT OR UPDATE ON external_connection
    FOR EACH ROW EXECUTE FUNCTION mcp_edge_sync_identity_reference('bound_identity', 'bound_identity_name', 'bound_identity_uid');

CREATE TRIGGER external_connection_grant_sync_identity_reference
    BEFORE INSERT OR UPDATE ON external_connection_grant
    FOR EACH ROW EXECUTE FUNCTION mcp_edge_sync_identity_reference('original_identity', 'original_identity_name', 'original_identity_uid');

CREATE TRIGGER connection_enrollment_sync_identity_reference
    BEFORE INSERT OR UPDATE ON connection_enrollment
    FOR EACH ROW EXECUTE FUNCTION mcp_edge_sync_identity_reference('caller_identity', 'caller_identity_name', 'caller_identity_uid');

-- +goose Down
DROP TRIGGER connection_enrollment_sync_identity_reference ON connection_enrollment;
DROP TRIGGER external_connection_grant_sync_identity_reference ON external_connection_grant;
DROP TRIGGER external_connection_sync_identity_reference ON external_connection;
DROP FUNCTION mcp_edge_sync_identity_reference();

ALTER TABLE connection_enrollment
    DROP CONSTRAINT connection_enrollment_caller_identity_complete,
    DROP COLUMN caller_identity_uid,
    DROP COLUMN caller_identity_name;

ALTER TABLE external_connection_grant
    DROP CONSTRAINT external_connection_grant_original_identity_complete,
    DROP COLUMN original_identity_uid,
    DROP COLUMN original_identity_name;

ALTER TABLE external_connection
    DROP CONSTRAINT external_connection_bound_identity_complete,
    DROP COLUMN bound_identity_uid,
    DROP COLUMN bound_identity_name;
