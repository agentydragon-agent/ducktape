# Debundle a feature

Start with a question you can answer from the recovered code. For example,
**how does a record edit become an exported field?** A useful result identifies
the stored representation, the write path and the serializer, with a caller or
example that connects them. A tree of unrelated helpers can leave that question
open even when it covers more bytes.

## Revisit module boundaries as you learn

Starting with an easy helper can reveal the vocabulary and callers of a
feature. Extract it on its own if that helps you get oriented. Record the
caller you plan to investigate next.

Write down the public operation a caller needs, which state it owns,
and the helpers that only make sense inside that operation. For example,
a delimited text reader might expose `readRecord` and keep `readQuotedField`
and the escape table beside it. A byte decoder shared with an image
loader has a separate reason to exist. Follow callers before promoting
either helper to a public API.

Use nearby declarations as leads. Look for shared state, repeated access
to a distinctive data shape, initialization and decorators. Check distant
uses too. Bundlers can group code by dependency, hoist helpers or split
features across chunks. A minifier can inline a value across an old file
boundary. Neither adjacency nor a gap decides ownership by itself.

Give each author a likely module or a helper and its callers. Have them return the
intended grouping, the subset that moved and any blocking dependency.
Treat a file containing one easy helper as provisional when the rest is
blocked. Before marking a feature complete, revisit the files created
during discovery. Read the integrated output without the selector spec:

- Can you follow the public operation without chasing private details
  through several single-function imports?
- Do names explain inputs, results and state, including locals where
  supported? Mark uncertain roles instead of guessing.
- Which files would usually change together? Try grouping those owners
  and rerun equivalence. Keep genuinely shared utilities separate.

Track the size distribution and inspect both extremes. Neither a target
line count nor the number of files measures reconstruction quality.

## Pick the boundary

1. Pin the entry, dependencies, checker revision and starting spec. Note the
   behavior you expect to observe in the original runtime.
2. Find an observable anchor such as an exported key. Follow its value back
   through a reader to the writer. Record the responsibilities, their callers,
   and which edges still need evidence. Start in the middle of the bundle if
   that is where the answer lives.
3. Group related declarations into [source-like modules](module_shape.md).
   Keep unrelated code in the entry. Include required imports and preserve
   evaluation order. Draw a line between the smallest useful layout and
   optional extensions, such as an alternate export format.

## Write for the next build

Use [structural selectors](selectors.md) and readable local names from the
start. Every identifier in a source template, including an anonymous
statement claim, matches by alpha correspondence. Keep stable literals,
operators, property names and class member names as anchors; use holes for
incidental statements and expressions. A statement-list gap is written
`STMT_LIST;` inside a block. It matches a run of statements, including an
empty run; use `STMT;` for a single-statement body. For example, for a writer
that stores a list of record IDs:

```yaml
imports: []
source_matches:
  - match: |
      function writeRecordIds(record, output) {
        output.recordIds = record.children.map(child => child.id);
      }
    bindings: [writeRecordIds]
```

Here the property names and the mapping carry the meaning. The function and
parameter names are pattern binders. Check that the properties really belong
to the format; internal keys can be mangled too. Avoid generated spellings
even in examples copied from a capture. A hash, unit number or source offset
can help locate code during one investigation; keep it out of identity checks.

Prefer a short structural pattern with a distinctive operation or literal,
and holes for names and incidental expressions. For example, this selector
identifies the clamp operation without depending on its parameter spelling or
the exact expression passed to `Math.max`:

```yaml
source_matches:
  - match: "function clamp(value) { return Math.max(EXPR, value); }"
    bindings: [clamp]
```

The corresponding synthetic `syntax_functions` fixture runs this pattern
through the real selector and checks the emitted function's behavior. For a
new pattern, check it against an input with consistently renamed locals and
small incidental edits. Confirm that it still resolves exactly once to the
intended declaration, and that its owner contains only the intended units;
include a nearby lookalike when one could also match. If it matches zero or
several declarations, add the smallest stable distinction that makes the
choice clear. Avoid long exact bodies: incidental statements make selectors
fragile, while minified free names make them depend on one build's spelling.

Try a **rename rehearsal** on a disposable input. Consistently rename local
bindings and their uses, preserving scope, property keys and public exports.
Run the unchanged selectors and inspect what they own. Include a nearby
lookalike when possible: a reader and writer can mention the same keys.
A unique match to the wrong operation is a failure. For a real release,
inspect the new source and check that exact input again. The previous proof
covers only the previous input.

For a class, a stable method name can anchor the class while the class name,
parameters and local bindings alpha-match. Leave unrelated members and method
body statements as gaps when they are not part of the identity:

```yaml
source_matches:
  - match: |
      class Registry {
        ANYTHING;
        register(key, value) {
          STMT_LIST;
        }
        ANYTHING;
      }
    bindings: [Registry]
```

Method names are structural property names, so use them only when the build
keeps them stable. `ANYTHING;` leaves room for other class members, and
`STMT_LIST;` leaves room for any statements inside the anchored method.

When one module owns the leading startup prefix of a chunk, a module-level
`through_match` identifies the final statement in that prefix:

```yaml
imports: []
through_match: "EXPR().install();"
```

The match claims source units from the start of the chunk through the matched
statement, including all split units from its final declaration. Static
imports and standalone export lists remain metadata; they are not moved as
part of that prefix. Missing, ambiguous or overlapping prefix claims fail
closed.

## Pay for a group at a time

Draft the whole feature before running the checker. When there is only one
credible layout and you need its files, go straight to publication. When a
risky extension may block the group, prepare two complete spec trees: the
core and the core plus the extension. Use the same captured input for both.

Choose the cheapest check that answers the current question:

| Question                                                 | Command                                                               | What it establishes                                                                                        |
| -------------------------------------------------------- | --------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| Is this one complete spec selectable and schedulable?    | `debundle --equivalence-only --trial-only ... main.js`                | One provisional layout result; no files are written or read back.                                          |
| Which selector edit works, before layout planning?       | `debundle --equivalence-only --selector-batch selectors.json main.js` | One provisional selector result per row; it does not check linking or the schedule.                        |
| Which complete candidate layout passes the layout proof? | `debundle --equivalence-only --trial-batch layouts.json main.js`      | One provisional full-layout result per row; no candidate is published or read back.                        |
| Does each next edit depend on the preceding result?      | `debundle --equivalence-only --repl main.js`                          | Repeated provisional trials against one loaded source snapshot.                                            |
| Is the selected layout ready to accept?                  | Run once without trial flags and give an output directory.            | A file verdict, including emitted-file readback; require `status: "accepted"` and the requested guarantee. |

`finding` events on stderr are advisory observations. They can describe a
placement worth review even when a proposal passes. A successful trial is
`provisional`, never `accepted`; only the full command with output files can
produce the accepted verdict. `--placement-only` is also a preview and does
not replace that final run.

For example, save this as `layouts.json`:

```json
[
  ["--spec-config", "core.yaml", "--modules-root", "core", "--chunk", "main=main.js"],
  ["--spec-config", "extended.yaml", "--modules-root", "extended", "--chunk", "main=main.js"]
]
```

```sh
DEBUNDLE_PROFILE=1 debundle --equivalence-only --renames=on --trial-batch layouts.json main.js > trials.ndjson 2> stages.log
```

`--selector-batch` uses the same nonempty array-of-argument-lists format as
`--trial-batch`. Reuse `layouts.json` when each row describes a selector
variant; use separate config and module roots when the layouts themselves
differ.

Read [each row](../cli/README.md#try-authored-layouts-before-publishing),
including successes when the process exits 1. Check that the row count
matches the request. Parsing, discovery and the original link are shared.
Each layout still pays for selection and checking its candidate graph.
Putting every prefix of a growing spec in the batch still costs one check
per prefix.

If a provisional equivalence result is enough to guide the next edit, use
[interactive trials](../cli/README.md#try-layouts-interactively).
Keep `debundle --repl main.js` open and send a new request after each
spec edit. Restart the process when the input source changes.
Each request is an independent provisional trial from the original graph; it
does not continue a prior proposal's layout. The REPL does not accept host or
deployment replay flags and never publishes files or returns an accepted
verdict. Use the ordinary command for those checks.

Each file in that loaded graph has its own selector analysis. If a proposal
rebinds a chunk to another file, selectors use that file's analysis; restoring
the original binding uses the original file again. Proposal-specific matches,
dependency checks and refusal paths are recalculated for each request. This
keeps a prior proposal's paths from being reused after its selectors or chunk
bindings change.

- **Missing or ambiguous:** inspect the closest alternatives. Keep a
  discriminating operation or relationship, then retry the affected group.
- **Order refusal:** inspect the named dependency. If the blocker is unclear,
  split the new group along dependency boundaries, keeping required imports
  in each layout. A refusal can arise only in combination. Recheck the union.
- **Timeout:** keep the last complete result and the last stage reached.
  A missing row says nothing about whether its layout is valid.

When several people are exploring the same entry, divide the questions
and prepare selectors in parallel. Have one person check the combined
layout. Queue a smaller alternative only for a concrete risk. Put the
useful core first so a timeout on the risky extension leaves evidence
for the core. Record queue wait separately; a shared runner can serialize
independent jobs.

Publish the chosen layout once. For example, if the extension passed:

```sh
DEBUNDLE_PROFILE=1 debundle --equivalence-only --renames=on --spec-config extended.yaml --modules-root extended --chunk main=main.js main.js OUT
```

Check the file verdict, inspect the emitted imports and names, and exercise
the feature in both original and split builds. Record which parts were
only inspected statically. A provisional row never counts as a verified split.

## Decide what to do next

Keep a short log with the spec. For each attempt record:

- Question, input and checker revisions, layout sizes and changed owners.
- Elapsed inspection and authoring time, build and queue time separately,
  checker wall time and stage timings (profile output is in nanoseconds).
- Outcome per layout, retry reason and time, publication and runtime results.
- Which question the emitted code answered, remaining gaps and the next experiment.

Compare elapsed time per **useful verified feature**, including failed
attempts. If publication dominates, defer it until the group is ready. If
per-layout work dominates, reduce the number of alternatives. When failures
force repeated full retries, isolate the uncertain boundary earlier. Time a
repeat before attributing a speedup to batching.

Stop when the question is answered. For broad recovery, repeat from the
most important unexplained boundary and track source bytes and units alongside
behavior. Count each original declaration once; generated lines include
formatting and imports.

## Run a recovery round with several authors

Start each round from one accepted revision and one immutable input snapshot:
the entry and dependencies, chunk list, checker revision, spec tree and the
last accepted ownership index. Give each author a disjoint behavior question
and module scope, not ranges of minified symbols. Each author works in an
isolated worktree and owns only their module YAML additions. The coordinator
owns the shared config, import order, chunk imports, integration and
publication. Never let workers edit a shared output directory or treat unit
coordinates from another source snapshot as identity.

For the starting ownership index:

```sh
jq -r '.moves[] | . as $m | .units[] | [$m.source, ., $m.owner] | @tsv' verdict.json > owners.tsv
```

Unit numbers are coordinates within that capture. Never use them as
selectors. Check the index even when a name looks new: two plausible names
can describe the same declaration.

Give each worker the baseline revision, exact input paths, assigned question,
allowed module paths, known dependencies, a time limit, and the expected
handoff shape. Ask for only the branch or patch plus a compact report: module
paths and responsibilities, structural selectors, proposed imports and order,
one caller showing why each module matters, expected source units as a review
aid, deferred dependencies, checks run, and remaining blocker. The report
should fit in a few lines per module. A dispatched request is not a completed
handoff; reassign missing work after the time limit.

1. Reconcile module paths and claims before merging. Check caller
   relationships, argument roles and stable anchors against the common
   snapshot. Detect duplicate paths and overlapping units. The coordinator
   resolves the combined `import_order` and `chunk_imports`; do not concatenate
   worker lists blindly. Reconcile dependency edges and each worker's order
   proposal, then let the full layout proof establish whether the combined
   order is valid.
2. For selector conflicts, build temporary whole-spec variants that add
   disjoint worker scopes to the same baseline, then use
   `--selector-batch`. Compare the baseline, each worker addition, and
   balanced subsets to bisect a conflict. Read all `selectorFailure.outcomes`,
   not only the first refusal, and repair the smallest conflicting scopes
   together. Do not treat a clean selector row as proof of a valid layout.
3. Once selectors agree, use `--trial-batch` for complete candidate layouts
   when a risk remains. Otherwise run the combined layout directly. A batch
   result is still provisional. A timeout or refusal should retain the last
   complete result; if necessary, split the candidate by dependency groups,
   test the omitted modules separately, then recheck the union. Do not infer
   that an omitted group is safe from a passing subset.
4. Review the final file verdict and compare actual ownership to the worker
   handoffs, including units that should remain in the entry. Inspect emitted
   module names and imports, then load the emitted entry and exercise the
   feature in the original and split builds. Only after that full proof and
   emitted-module check is the layout accepted. Feed the final ownership
   index and unresolved dependencies into the next round.

For a timing comparison, keep the binary, inputs, row order and machine
fixed. Time both selector and layout batches with `DEBUNDLE_PROFILE=1`.
Separate one-time parse and discovery from each row's selection. Reverse
the run order on the repeat. If parsing dominates both, adding a selector
pass before every ordinary run will probably make things slower.

For cold-versus-warm use, collect `DEBUNDLE_PROFILE=1` output from a fresh
single trial, a batch, and repeated requests in one REPL against the same
source and spec rows. A batch shares parse and discovery across its rows;
each row still pays for its own selection and layout checks. A REPL keeps its
loaded source graph, but rereads YAML and checks each request. Compare the
reported parse, discovery and per-row phases; do not assume that a warm REPL
beats a batch or that either is faster overall. The synthetic
[`authored_spec_test`](../cli/tests/selectors/authored_spec_test.mjs) and
[`repl_test`](../cli/tests/selectors/repl_test.mjs) assert the one-time parse
and discovery behavior without claiming a speedup.
