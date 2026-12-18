-- +goose Up
-- Keep both representations available to the previous release through the writer roll.
-- The next migration switches this entry point to canonical recipe writes.
-- +goose StatementBegin
CREATE FUNCTION sampler_begin_provider_attempt(
    intent uuid, conversation uuid, generation integer, kind text, input json,
    step uuid, attempt smallint, budget smallint, lease_seconds double precision,
    predecessor uuid, command varchar, context text, profile text, source_context text,
    projection text, prefix text[], suffix text[]
) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO sampler_intent (
        id, conversation_id, generation, effect_kind, request_json, provider_step_id, provider_attempt_no,
        provider_attempt_budget, provider_attempt_lease_until, previous_provider_intent_id, provider_command_id
    ) VALUES (
        intent, conversation, generation, kind, input, step, attempt, budget,
        clock_timestamp()+make_interval(secs=>lease_seconds), predecessor, command
    );
    IF profile IS NOT NULL THEN
        INSERT INTO sampler_model_request (
            id, conversation_id, context_id, profile_id, source_context_id, projection_key, prefix_ids, suffix_ids
        ) VALUES (intent, conversation, context, profile, source_context, projection, prefix, suffix);
    END IF;
END $$;
-- +goose StatementEnd
