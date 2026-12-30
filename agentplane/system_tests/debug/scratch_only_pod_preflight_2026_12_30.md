# Scratch-only Pod preflight (2026-12-30)

## Result

This base cannot run the requested end-to-end experiment through Agentplane. The launch API has no
scratch workspace variant, the Environment record rejects a missing HarnessStore, and Environment
Runtime always initializes the native Session manager and retained store. A raw Kubernetes Pod with
`emptyDir` could demonstrate kubelet storage behavior, but it would bypass Agentplane launch and
command execution and therefore would not prove milestone #1. No live cluster was used.

## Source evidence

- [`environment_service.proto`](../../controlplane/environments/api/environment_service.proto) makes
  `EnvironmentSpec.workspace` required. `WorkspaceSource` has a required oneof containing only
  `volume_uid`; there is no scratch field.
- [`writes.go`](../../controlplane/environments/internal/recordstore/writes.go) returns
  `ErrHarnessStoreRequired` for an empty HarnessStore UID. The integration test
  `TestCreateRequiresABackendAndBothVolumes` in
  [`volumes_integration_test.go`](../../controlplane/environments/internal/recordstore/volumes_integration_test.go)
  verifies that a missing HarnessStore or workspace leaves no Environment record.
- [`session_components.go`](../../env/runtime/internal/coordinator/session_components.go) opens the
  retained Session store and constructs a Session manager as part of Runtime initialization,
  including when `HarnessStoreUID` is empty. That UID controls continuation pinning; it does not
  disable native Session storage.
- The [unified Environment plan](../../plans/unified_environment_api.md#first-milestone-run-a-command-from-mcp-in-agentplane-staging)
  separately calls for scratch launch and for starting without a HarnessStore. Both prerequisites
  are absent on this base.

## Recommendation

Do not treat a hand-authored Pod that runs `/bin/sh` as proof of the Agentplane milestone. First land
the no-HarnessStore Runtime mode from #28579 (including an explicit refusal or absence of native
Session placement), then add a fixture-only scratch source to the Environment launch path. The
isolated system test should use the normal controller, Pod setup, Environment Runtime and Executor
images, but give the workload only disk-backed `emptyDir` volumes and ephemeral-storage requests and
limits. Its acceptance evidence should cover: launch/readiness; a command returning distinct stdout,
stderr and exit status; a bounded write probe that records the configured scratch limit and observed
eviction/accounting behavior; and UID-correlated Pod deletion with no PVC or Session record created.
Keep it on the disposable k3s system-test stack and do not add a live-staging policy or cluster step.

The existing focused regression for the current launch gate is:

```sh
bbr test --config=rbe //agentplane/controlplane/environments/internal/recordstore:store_integration_test \
  --test_arg=-test.run=TestCreateRequiresABackendAndBothVolumes
```

This is a negative preflight check only; it is not scratch-Pod evidence and cannot establish
`emptyDir` enforcement or cleanup behavior.
