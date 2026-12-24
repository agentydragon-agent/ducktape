# Inspect initialization order before checking a split

`early_order` compares the source ordinals of one original ESM chunk with
the body order implied by the authored static imports. It reports candidates
for investigation. Only [Debundle](../../README.md#getting-started) checks
the proposed split.

## Run

Generate a fresh [inventory](../inventory/README.md) for the original entry.
For an accepted file verdict, pass `--verdict` to inventory and omit
`--selectors` below. To inspect a proposal before scheduling, save **one**
successful [selector-batch row](../../cli/README.md#try-authored-layouts-before-publishing)
in `row.json`. Its claims replace all inventory owners for this run.

```sh
bb run //devinfra/js/debundle/tools/inventory -- \
  "$PWD/bundle/main.mjs" --source main.mjs > inventory.json

bb run //devinfra/js/debundle/tools/early_order -- "$PWD/inventory.json" \
  --spec-config "$PWD/spec/config.yaml" --modules-root "$PWD/spec/modules" \
  --selectors "$PWD/row.json" > order.json

jq '{reversalCount, eagerInversions, cycles, gaps}' order.json
```

`--chunk` defaults to `main_chunk_id`. The selector row must match both that
chunk and the exact inventory source path. Multiple claims for one ordinal
must agree. Unclaimed executable units stay in the entry or go to the
configured `catchall_file`. Selector rows omit private helpers, so compare
against a file verdict when placement depends on them.

## Read the report

- `bodies` lists reachable owners in DFS postorder. The entry is `null`.
  Traversal follows [chunk_imports and imports](../../SPEC.md#declared-module-imports)
  in order, including bare requests. The `import_order` roster supplies no
  edges. Inside each body, `units` lists original source ordinals, excluding
  metadata, function declarations and uninitialized `var` declarations.
- `reversalCount` counts every pair of those units whose relative order
  changed. For example, moving the second of two independent `Symbol()`
  calls ahead of the first counts even with no shared binding. Either call
  might throw. Each `reversals` row indexes an advanced and a delayed body
  in `bodies`. Its count includes every advanced ordinal greater than a
  delayed ordinal. Add **`--pairs`** to the command to stream those pairs
  alone as JSON Lines, with original ordinals and owners. This output can
  grow quadratically.
- `eagerInversions` identifies the reader, name and candidate provider when
  an earlier declaration now runs after a direct lexical read. For example,
  if unit 0 initializes `x` and unit 1 evaluates `f(x)`, running 1 first
  produces a finding. A reference inside `() => f(x)` is deferred.
- `cycles` records DFS back edges with their active paths. A cycle alone
  need not change any initializer order. `gaps` flags incomplete inputs
  such as unreachable owners, missing requests or missing direct imports
  for eager reads. A missing row is treated as empty. Unreachable owners
  contribute no pairs. Requests to other chunks are reported and skipped.

This is a single-chunk, synchronous approximation. It does not follow calls
into deferred bodies, model conditional execution, top-level await or
external dependencies, or decide whether reordered effects commute. An
empty report cannot establish safety. Check the original source, selector
ownership and authored requests together, then run the checker.
