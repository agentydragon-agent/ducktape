-- +goose Up
-- Since 00046, the Action Service uses run_as_identity_uid and no longer selects this column.
ALTER TABLE action_request DROP COLUMN acting_identity_uid;
