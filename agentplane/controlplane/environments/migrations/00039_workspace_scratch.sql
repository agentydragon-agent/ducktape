-- +goose Up
-- Scratch workspaces are template intent and must survive typed recordstore round trips.
ALTER TABLE environment_template ADD COLUMN workspace_scratch json;

CREATE OR REPLACE VIEW template_fields AS
SELECT name, uid, backend, pod, vm, boot_image, runner_image, vcpu_count, memory_mib,
       state_name, state_claim, state_layout, state_filesystem,
       workspace_name, workspace_claim, workspace_layout, workspace_filesystem,
       runtime_name, runtime_claim, runtime_layout, runtime_filesystem,
       workspace_scratch
FROM environment_template;
