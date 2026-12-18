package migrations

import (
	"context"
	"database/sql"
	"fmt"
	"log/slog"
)

func retireRecipeInputs(ctx context.Context, db *sql.DB) error {
	if _, err := recipeTransaction(ctx, db, initRecipeInputRetirement); err != nil {
		return fmt.Errorf("initialize provider request input retirement: %w", err)
	}
	for batch := 1; ; batch++ {
		done, err := recipeTransaction(ctx, db, retireRecipeInputBatch)
		if err != nil {
			return fmt.Errorf("retire duplicate provider request input: %w", err)
		}
		if done {
			return nil
		}
		if batch%100 == 0 {
			slog.InfoContext(ctx, "Provider request input retirement progressing", "batches", batch)
		}
	}
}

func initRecipeInputRetirement(ctx context.Context, tx *sql.Tx) (bool, error) {
	// Only pre-0060 intents can contain full recipe-backed input. Capture a finite scan
	// even if a serving writer continually inserts higher intent IDs.
	_, err := tx.ExecContext(ctx, `CREATE TABLE IF NOT EXISTS sampler_recipe_input_retirement AS
		SELECT NULL::uuid AS after_intent,
			(SELECT intent_id FROM sampler_provider_attempt ORDER BY intent_id DESC LIMIT 1) AS through_intent`)
	return false, err
}

func retireRecipeInputBatch(ctx context.Context, tx *sql.Tx) (bool, error) {
	_, err := tx.ExecContext(ctx, `
	CREATE TEMP TABLE sampler_recipe_input_batch ON COMMIT DROP AS
	SELECT a.intent_id, a.conversation_id,
		(i.request_json::text=r.request_json::text
		  AND i.request_json::text<>json_build_object('kind',i.effect_kind)::text) AS retire
	FROM (
		SELECT intent_id, conversation_id, step_id, recipe_id
		FROM sampler_provider_attempt
		WHERE intent_id >= COALESCE((SELECT after_intent FROM sampler_recipe_input_retirement), '00000000-0000-0000-0000-000000000000')
			AND intent_id IS DISTINCT FROM (SELECT after_intent FROM sampler_recipe_input_retirement)
			AND intent_id <= (SELECT through_intent FROM sampler_recipe_input_retirement)
		ORDER BY intent_id LIMIT 128
	) a
	JOIN sampler_intent i ON i.id=a.intent_id
	LEFT JOIN sampler_request_recipe r USING (step_id,recipe_id);

	-- Use the writer's conversation-then-intent lock order, and lock only conversations
	-- whose retained bytes can be removed in this batch.
	SELECT c.id FROM sampler_conversation c
	WHERE c.id = ANY(ARRAY(SELECT b.conversation_id FROM sampler_recipe_input_batch b WHERE b.retire))
	ORDER BY c.id FOR NO KEY UPDATE OF c;

	UPDATE sampler_intent i SET request_json=json_build_object('kind',i.effect_kind)
	FROM sampler_recipe_input_batch b
	JOIN sampler_provider_attempt a ON a.intent_id=b.intent_id
	JOIN sampler_request_recipe r USING (step_id,recipe_id)
	WHERE b.retire AND i.id=b.intent_id AND i.request_json::text=r.request_json::text;

	UPDATE sampler_recipe_input_retirement
	SET after_intent=(SELECT intent_id FROM sampler_recipe_input_batch ORDER BY intent_id DESC LIMIT 1)
	WHERE EXISTS (SELECT 1 FROM sampler_recipe_input_batch);`)
	if err != nil {
		return false, err
	}
	var done bool
	if err := tx.QueryRowContext(ctx, `SELECT NOT EXISTS (SELECT 1 FROM sampler_recipe_input_batch)`).Scan(&done); err != nil {
		return false, err
	}
	if done {
		// If Goose has yet to record completion after this commit, a repeated scan
		// sees the kind markers and does not rewrite any intent again.
		_, err = tx.ExecContext(ctx, `DROP TABLE sampler_recipe_input_retirement`)
	}
	return done, err
}
