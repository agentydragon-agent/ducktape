-- +goose Up
SET LOCAL lock_timeout = '250ms';
ALTER TABLE thread_history_summary ADD COLUMN attached_wire bytea;

-- A pre-migration replica updates only the JSON snapshot. Invalidate its
-- predecessor's protobuf in the same transaction. Compare text, not jsonb:
-- the attachment can contain escaped NULs.
-- +goose StatementBegin
CREATE FUNCTION invalidate_old_attachment_wire() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    NEW.attached_wire := NULL;
    RETURN NEW;
END;
$$;
-- +goose StatementEnd
CREATE TRIGGER invalidate_old_attachment_wire BEFORE UPDATE OF attached ON thread_history_summary
    FOR EACH ROW WHEN (NEW.attached_wire IS NOT DISTINCT FROM OLD.attached_wire
        AND NEW.attached::text IS DISTINCT FROM OLD.attached::text)
    EXECUTE FUNCTION invalidate_old_attachment_wire();
