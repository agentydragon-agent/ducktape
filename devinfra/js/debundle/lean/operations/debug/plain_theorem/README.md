# Moving a stateful startup call across an independent initializer

The source takes a snapshot of `calls` before `twice(21)` increments it.
The call cannot observe `marker`: its only free binding is `calls`, and
both additions operate on numbers. Moving the call across the literal
initializer preserves all four exports. Moving it across the snapshot
changes one export even though the final counter is identical.

| Config       | Evaluation after cell initialization | Required strict result      |
| ------------ | ------------------------------------ | --------------------------- |
| ordered.yaml | snapshot, marker, result             | Accept                      |
| safe.yaml    | snapshot, result, marker             | Accept                      |
| unsafe.yaml  | result, snapshot, marker             | Refuse: snapshot would be 1 |

Run from the repository root with a fresh destination for each config:

```sh
p=devinfra/js/debundle/lean
spec="$PWD/$p/operations/debug/plain_theorem"
config=safe.yaml
out=$(mktemp -d)/out
bb run "//$p:operations" -- --lower-all --host-promise ecmascript --renames=off \
  --spec-config "$spec/$config" --modules-root "$spec/modules" \
  --chunk main=entry.mjs "$spec/entry.mjs" "$out"
```

Require certified startup and all-outcomes for each acceptance. Importing
either the source or a published entry in Node should give
`{ calls: 1, snapshot: 0, marker: 1, answer: 42 }`. The explicit
`chunk_imports` fix the entry edges: priority alone could leave a derived
dependency that restores the source order.

At revision `4aeb3aa2ea`, the ordered and unsafe cases meet their requirements.
The safe exchange reaches only up-to-stop despite normal source completion.
This is a reproduction for extending the proof, not an expected rejection.

[Schedule.checkExactExchange](../../Operations/Schedule.lean) tries
[ConstantCallPlacement](../../Operations/ConstantCallPlacement.lean), whose
call pattern takes no arguments. Its [callee check](../../Operations/MachineInitializer.lean)
requires a numeric literal return. An exact rule for this example would
need to check dispatch, the numeric argument and captured counter, and
independence from the crossed initializer at the linked prefix. Crossing
a read of that counter fails independence.

[MoveProof.holds](../../Operations/LegacyHolds.lean) gives the layout's
[evaluator guarantee](../../../EsmSplit/CoreJS/LinkedBehavior.lean) at
every bound and display in every admitted world for all-outcomes.
[Strict startup](../../Operations/StartupTransfer.lean) separately checks
the source and transfers the machine checkpoint before draining jobs.
[File readback](../../Operations/GraphTrace.lean) carries a common normal
machine result for the selected world and bound through reinstallation.
The observable here comes from a call during initialization; the startup
witness does not quantify over subsequent consumer calls.
