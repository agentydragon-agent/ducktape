// A batch is checked once, after its last move.
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { parseModule } from "../native_js/parse_module.mjs";
import { checkPrivateInterval, privateInterval, locationBatch, ownerPhases, phaseGraph } from "./owner_phases.mjs";

const fixture = path.join(import.meta.dirname, "fixtures/batch_moves");
const entry = path.join(fixture, "entry.mjs");
const moves = JSON.parse(readFileSync(path.join(fixture, "operations.json"), "utf8"));
const tmp = process.env.TEST_TMPDIR;

function split(name, operations, input = entry, flags = []) {
  const file = path.join(tmp, `${name}.json`);
  writeFileSync(file, JSON.stringify(operations));
  const out = path.join(tmp, name);
  const result = spawnSync(process.env.OPERATIONS, [...flags, input, file, out], { encoding: "utf8" });
  assert.ifError(result.error);
  assert.equal(result.signal, null, result.stderr);
  const verdict = JSON.parse(result.stdout);
  if (result.status === 1) {
    assert.equal(verdict.status, "rejected");
    assert.equal(verdict.certificateStartup, undefined);
    assert.equal(existsSync(out), false);
  }
  return { out, status: result.status, verdict };
}

const tree = (dir) =>
  Object.fromEntries(readdirSync(dir).map((file) => [file, readFileSync(path.join(dir, file), "utf8")]));

// Run each entry in a fresh module cache. Include the public names since
// JSON.stringify alone drops the export whose value is undefined.
const observe = (file) =>
  execFileSync(
    process.execPath,
    [
      "--input-type=module",
      "-e",
      `
      const api = await import(process.argv[1]);
      console.log(JSON.stringify(Object.keys(api)), JSON.stringify(api));
    `,
      file,
    ],
    { encoding: "utf8" }
  );

function certified(name, operations, input = entry, flags = []) {
  const run = split(name, operations, input, flags);
  const { verdict, out } = run;
  assert.equal(run.status, flags.includes("--keep-going") ? 2 : 0, JSON.stringify(verdict));
  assert.equal(verdict.status, run.status === 2 ? "partial" : "accepted");
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  const original = observe(input);
  if (input === entry) {
    assert.equal(original, '["late","result","trace"] {"result":42,"trace":"ready 42, late"}\n');
  }
  assert.equal(observe(path.join(out, path.basename(input))), original);
  return run;
}

test("all-outcomes equivalence cannot certify a batch with an unanswered binding", () => {
  const input = path.join(tmp, "entry.mjs");
  writeFileSync(input, "const a = 7; const b = a * 6; export const result = b + offset;");
  const { status, verdict } = split("missing-offset", [{ op: "batch", moves }], input);
  assert.equal(status, 1);
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.reference.end, "stopped");
  assert.equal(verdict.reference.cause, "reference-world");
  assert.deepEqual(verdict.reference.unansweredHostRef, { kind: "binding", name: "offset" });
});

test("a batch publishes the same modules as its moves one at a time", () => {
  const batch = certified("batch", [{ op: "batch", moves }]);
  const sequential = certified("sequential", moves);
  assert.deepEqual(tree(batch.out), tree(sequential.out));
  assert.deepEqual(Object.keys(tree(batch.out)).sort(), ["a.mjs", "b.mjs", "entry.mjs"]);
});

test("moving a statement twice preserves its original ordinal and bindings", () => {
  const source = "interleaved.mjs";
  const input = path.join(tmp, source);
  writeFileSync(input, "const a = 7; const b = 7; const c = 7; export const result = a + b + c;");
  const first = { op: "batch", moves: [{ source, target: "pair.mjs", units: [0, 2], importOrder: [] }] };
  const forward = { source: "pair.mjs", target: "last.mjs", units: [2], importOrder: [] };
  const wrong = { ...forward, units: [1] };
  const refused = split("compact-ordinal", [first, wrong], input);
  assert.equal(refused.status, 1, JSON.stringify(refused.verdict));
  assert.match(refused.verdict.reason, /source unit 1 belongs to `interleaved\.mjs`/);

  const accepted = certified("forward-original", [first, forward], input);
  const files = tree(accepted.out);
  for (const [name, binding] of [
    [source, "b"],
    ["pair.mjs", "a"],
    ["last.mjs", "c"],
  ]) {
    assert.deepEqual(
      [...files[name].matchAll(/const ([abc])\b/g)].map((match) => match[1]),
      [binding]
    );
  }
});

test("only the successful occurrence of a repeated batch has a level in the final log", () => {
  const seed = { op: "batch", moves: [moves[0]] };
  const dependent = { op: "batch", moves: [moves[1]] };
  const effect = {
    op: "batch",
    moves: [{ source: "entry.mjs", target: "ready.mjs", units: [2], importOrder: ["b.mjs"] }],
  };
  const log = [dependent, seed, dependent, dependent, effect];
  const stopped = split("retry-atomic", log);
  assert.equal(stopped.status, 1);
  assert.equal(stopped.verdict.refusal.operation, 1);
  const kept = certified("retry-batch", log, entry, ["--keep-going"]);
  assert.deepEqual(kept.verdict.accepted, [2, 3, 5]);
  assert.deepEqual(
    kept.verdict.guarantees.map(({ operation }) => operation),
    [2, 3, 5]
  );
  const [early, stale] = kept.verdict.refused;
  assert.deepEqual([early.operation, stale.operation], [1, 4]);
  assert.deepEqual(early.request, dependent);
  assert.deepEqual(stale.request, dependent);
  assert.equal(early.reason, stopped.verdict.refusal.reason);
  assert.match(early.reason, /missing entry\.mjs/);
  assert.match(stale.reason, /target `b\.mjs` must be a new module/);
  const strict = certified("retry-replay", [seed, dependent, effect]);
  assert.deepEqual(tree(kept.out), tree(strict.out));
});

test("a declared import list adds a bare import, in a log of moves or in a batch", () => {
  const source = "ordered-entry.mjs";
  const input = path.join(tmp, source);
  writeFileSync(input, "const a = 1; const b = 2; export { a, b };");
  const moves = [
    { source, target: "first.mjs", units: [0], importOrder: [] },
    { source, target: "second.mjs", units: [1], importOrder: ["first.mjs"] },
  ];
  for (const [name, log] of [
    ["declared-log", moves],
    ["declared-batch", [{ op: "batch", moves }]],
  ]) {
    const result = certified(name, log, input);
    assert.match(readFileSync(path.join(result.out, "second.mjs"), "utf8"), /import ["']\.\/first\.mjs["']/);
  }
});

test("a batch accepts moves whose intermediate layout is refused", () => {
  // Alone, `b` must import `a` from the entry, which would gain an export.
  const reversed = [{ ...moves[1], importOrder: ["entry.mjs"] }, moves[0]];
  const sequential = split("reversed-sequential", reversed);
  assert.equal(sequential.status, 1);
  assert.equal(sequential.verdict.refusal.operation, 1);
  // In a batch, `b` declares its imports in the final layout: `a.mjs`, which the next move creates.
  certified("reversed-batch", [{ op: "batch", moves: [moves[1], moves[0]] }]);
});

test("a refused batch implicates the move that runs an effect early, and publishes nothing", () => {
  const early = { source: "entry.mjs", target: "late.mjs", units: [3] };
  const { status, verdict } = split("refused", [{ op: "batch", moves: [...moves, early] }]);
  assert.equal(status, 1);
  assert.equal(verdict.status, "rejected");
  assert.equal(verdict.refusal.operation, 1);
  assert.deepEqual(verdict.refusal.implicated, [3]);
});

test("a refused effect order leaves the earlier batch available to a corrected batch", () => {
  const prefix = { op: "batch", moves };
  const effects = (order) => ({
    op: "batch",
    moves: [
      { source: "entry.mjs", target: "ready.mjs", units: [2], importOrder: ["b.mjs"] },
      { source: "entry.mjs", target: "late.mjs", units: [3], importOrder: ["b.mjs"] },
    ],
    imports: { "entry.mjs": ["b.mjs", ...order] },
  });
  const early = effects(["late.mjs", "ready.mjs"]);
  const ordered = effects(["ready.mjs", "late.mjs"]);
  const log = [prefix, early, ordered];
  const stopped = split("effects-atomic", log);
  assert.equal(stopped.status, 1);
  assert.equal(stopped.verdict.refusal.operation, 2);
  const kept = certified("keep-batches", log, entry, ["--keep-going"]);
  assert.deepEqual(kept.verdict.accepted, [1, 3]);
  assert.deepEqual(
    kept.verdict.guarantees.map(({ operation, level }) => [operation, level]),
    [
      [1, "all-outcomes"],
      [3, "all-outcomes"],
    ]
  );
  const [failure] = kept.verdict.refused;
  assert.equal(failure.operation, 2);
  assert.equal(failure.reason, stopped.verdict.refusal.reason);
  assert.deepEqual(failure.request, early);
  assert.deepEqual(
    failure.scheduleFailure.movedUnits.map(({ id }) => id),
    [3]
  );
  assert.deepEqual(
    failure.scheduleFailure.crossedUnits.map(({ id }) => id),
    [2]
  );
  const strict = certified("ordered-batches", [prefix, ordered]);
  assert.deepEqual(tree(kept.out), tree(strict.out));
});

test("a batch move that cannot be planned is implicated by position", () => {
  const stale = { source: "entry.mjs", target: "again.mjs", units: [0] };
  const { status, verdict } = split("stale", [{ op: "batch", moves: [...moves, stale] }]);
  assert.equal(status, 1);
  assert.equal(verdict.refusal.operation, 1);
  assert.deepEqual(verdict.refusal.implicated, [3]);
});

test("startup phases infer both binding imports and effect-only predecessors", () => {
  const phases = [
    { target: "data.mjs", units: [0, 1] },
    { target: "ready.mjs", units: [2] },
    { target: "late.mjs", units: [3] },
  ];
  const { out } = certified("phases", [{ op: "phases", source: "entry.mjs", phases }]);
  assert.match(readFileSync(path.join(out, "late.mjs"), "utf8"), /import ["']\.\/ready\.mjs["']/);

  const reversed = split("reversed-phases", [
    {
      op: "phases",
      source: "entry.mjs",
      phases: [phases[0], phases[2], phases[1]],
    },
  ]);
  assert.equal(reversed.status, 1);
  assert.match(reversed.verdict.reason, /startup order.*entry\.mjs unit 2.*entry\.mjs unit 3/);
});

test("split a returning owner without running its middle dependency first", async () => {
  const source = "catalog.js";
  const input = path.join(tmp, source);
  const start = 'export const state = { trace: "A" };';
  const middle = 'export const item = { state, value: state.trace += "B" };';
  const finish = 'export const result = item.state.trace += "A";';
  writeFileSync(input, [start, middle, finish].join("\n"));
  const { operation } = ownerPhases(source, parseModule(input), [{ target: "item.mjs", units: [1] }]);
  const [opening, body] = operation.phases;
  const { out } = certified("returning", [operation], input);
  const api = await import(path.join(out, source));
  assert.equal(api.result, "ABA");
  assert.equal(api.item.value, "AB");
  assert.equal(api.item, (await import(path.join(out, body.target))).item);
  assert.equal(api.state, (await import(path.join(out, opening.target))).state);
  assert.equal(api.item.state, api.state);
  for (const [label, steps] of [
    ["early", [body]],
    ["backwards", [body, opening]],
  ]) {
    const { status, verdict } = split(label, [{ ...operation, phases: steps }], input);
    assert.equal(status, 1, JSON.stringify(verdict));
    assert.match(verdict.reason, /phases change startup order/);
  }
  const early = path.join(tmp, "early-read.mjs");
  writeFileSync(early, [middle, start, finish].join("\n"));
  await assert.rejects(import(early), { name: "ReferenceError" });
});

test("a parent can enter through the continuation while the opener keeps its own URL", async () => {
  const source = "registry.mjs";
  const input = path.join(tmp, "client.mjs");
  writeFileSync(input, 'import { result } from "./registry.mjs"; export const label = result;');
  const original = path.join(tmp, source);
  writeFileSync(
    original,
    `
    export const state = { trace: "A", url: () => import.meta.url };
    export const item = { state, value: state.trace += "B" };
    export const result = item.state.trace += "A";
  `
  );
  const body = "record.mjs";
  const { operation } = ownerPhases(source, parseModule(original), [{ target: body, units: [1] }]);
  const moved = split("moved-url", [operation], input);
  assert.equal(moved.status, 1);
  assert.match(moved.verdict.reason, /must stay in its original module/);

  // Entering tail -> body -> source visits both dependencies of source
  // before it executes. Their evaluation then resumes in source order.
  const { batch } = locationBatch(phaseGraph(input), [{ source, target: body, units: [1] }]);
  const { out } = certified("keep-url", [batch], input);
  const client = await import(path.join(out, "client.mjs"));
  assert.equal(client.label, "ABA");
  const api = await import(path.join(out, source));
  assert.equal(api.item.state, api.state);
  assert.equal(api.state.url(), pathToFileURL(path.join(out, source)).href);
  batch.imports["client.mjs"].reverse();
  const early = split("early-url", [batch], input);
  assert.equal(early.status, 1);
  assert.match(early.verdict.reason, /source order|before its initialization|may throw ahead/);
});

test("a continuation cannot expose a URL-bound dependency's private writer chain", async () => {
  const source = "store.mjs";
  const input = path.join(tmp, "consumer.mjs");
  writeFileSync(input, 'import { result } from "./store.mjs"; export const value = result;');
  writeFileSync(
    path.join(tmp, source),
    `
    const token = { url: () => import.meta.url };
    let current;
    export function refresh() { current = token; return token; }
    export const label = 1;
    export const read = () => current;
    export const result = 42;
  `
  );
  const graph = phaseGraph(input);
  const tail = { source, target: "result.mjs", units: [5] };
  const interval = privateInterval(graph, [tail], source);
  checkPrivateInterval(graph, [tail], interval);
  assert.equal(interval.conflict, null);
  const safe = locationBatch(graph, [tail]);
  assert.equal(safe.plans.find((p) => p.source === source).continuation, tail.target);
  const { out } = certified("store-tail", [safe.batch], input);
  for (const dir of [tmp, out]) {
    const client = await import(path.join(dir, "consumer.mjs"));
    assert.equal(client.value, 42);
    const file = path.join(dir, source);
    const api = await import(file);
    assert.deepEqual(Object.keys(api), ["label", "read", "refresh", "result"]);
    assert.equal(api.read(), undefined);
    assert.equal(api.refresh(), api.read());
    assert.equal(api.read().url(), pathToFileURL(file).href);
  }

  const middle = { source, target: "label.mjs", units: [3] };
  const moves = [middle, tail];
  const witness = privateInterval(graph, moves, source);
  checkPrivateInterval(graph, moves, witness);
  assert.deepEqual(witness.conflict, { id: 3, owner: middle.target });
  const forged = structuredClone(witness);
  forged.steps.find((s) => s.id === 4).from = 0;
  assert.throws(() => checkPrivateInterval(graph, moves, forged), assert.AssertionError);
  const unsafe = locationBatch(graph, moves);
  const rejected = split("store-gap", [unsafe.batch], input);
  assert.equal(rejected.status, 1, JSON.stringify(rejected.verdict));
  const [edge] = rejected.verdict.refusal.missingDependencies;
  assert.equal(edge.module, source);
  assert.equal(edge.binding, "current");
  assert.deepEqual(edge.readers[0].units, [4]);
});

test("a reader cannot publish its private provider through the entry", async () => {
  const source = "private-entry.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    export const first = () => token;
    const token = {};
    export const second = () => token;
  `
  );
  const graph = phaseGraph(input);
  const reader = { source, target: "access.mjs", units: [0] };
  const unsafe = locationBatch(graph, [reader]);
  const rejected = split("private-edge", [unsafe.batch], input);
  assert.equal(rejected.status, 1, JSON.stringify(rejected.verdict));
  const [edge] = rejected.verdict.refusal.missingDependencies;
  assert.equal(edge.module, source);
  assert.equal(edge.binding, "token");
  assert.deepEqual(edge.readers, [{ module: reader.target, units: [0] }]);

  const safe = locationBatch(graph, [reader], { privateEntry: true });
  const { out } = certified("private-provider", [safe.batch], input);
  for (const file of [input, path.join(out, source)]) {
    const api = await import(file);
    assert.deepEqual(Object.keys(api), ["first", "second"]);
    assert.equal(api.first(), api.second());
    api.first().value = 42;
    assert.equal(api.second().value, 42);
  }
});

test("an aliased export does not publish a sibling destructured binding", async () => {
  const source = "private-sibling.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    export const read = () => hidden;
    const { shown, hidden } = { shown: {}, hidden: {} };
    export { shown as visible };
    export const again = () => hidden;
    export const publicRead = () => shown;
  `
  );
  const graph = phaseGraph(input);
  assert.deepEqual(graph[0].units.at(-1).privateNeeds, []);
  const reader = { source, target: "read.mjs", units: [0] };
  const unsafe = locationBatch(graph, [reader]);
  const rejected = split("pair-edge", [unsafe.batch], input);
  assert.equal(rejected.status, 1, JSON.stringify(rejected.verdict));
  const [edge] = rejected.verdict.refusal.missingDependencies;
  assert.equal(edge.binding, "hidden");
  assert.deepEqual(edge.readers, [{ module: reader.target, units: [0] }]);

  const safe = locationBatch(graph, [reader], { privateEntry: true });
  const { out } = certified("pair-safe", [safe.batch], input);
  for (const file of [input, path.join(out, source)]) {
    const api = await import(file);
    assert.deepEqual(Object.keys(api), ["again", "publicRead", "read", "visible"]);
    assert.equal(api.publicRead(), api.visible);
    assert.equal(api.read(), api.again());
    assert.notEqual(api.read(), api.visible);
  }
});

test("a private URL-bound provider keeps its reader in the entry", async () => {
  const source = "private-url.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    export const first = () => token;
    export const other = () => 42;
    const token = { url: () => import.meta.url };
  `
  );
  const graph = phaseGraph(input);
  const request = { source, target: "other.mjs", units: [1] };
  const { batch } = locationBatch(graph, [request], { privateEntry: true });
  const { out } = certified("private-url", [batch], input);
  for (const file of [input, path.join(out, source)]) {
    const api = await import(file);
    assert.deepEqual(Object.keys(api), ["first", "other"]);
    assert.equal(api.first().url(), pathToFileURL(file).href);
    assert.equal(api.other(), 42);
  }
  assert.throws(
    () => locationBatch(graph, [{ ...request, units: [0] }], { privateEntry: true }),
    /private fixed entry binding/
  );
});

test("an independent initializer can precede a URL-bound writer, but not a read of its cell", async () => {
  const source = "entry-cell.mjs";
  const input = path.join(tmp, source);
  const cell = "export let count = 3;";
  const writer = "export function step() { count *= factor; return [count, import.meta.url]; }";
  const target = "factor.mjs";
  const plan = () => locationBatch(phaseGraph(input), [{ source, target, units: [1] }], { exchangeEntry: true });
  writeFileSync(input, [cell, "export const factor = 2;", writer].join("\n"));
  const { batch, plans } = plan();
  assert.equal(plans[0].window.start, 0);
  const { out } = certified("entry-exchange", [batch], input);
  const published = path.join(out, source);
  const api = await import(published);
  assert.deepEqual(api.step(), [6, pathToFileURL(published).href]);
  assert.equal(api.count, 6);

  const read = "export const factor = count;";
  writeFileSync(input, [cell, read, writer].join("\n"));
  const original = await import(input);
  assert.deepEqual(original.step(), [9, pathToFileURL(input).href]);
  const unsafe = split("entry-early-read", [plan().batch], input);
  assert.equal(unsafe.status, 1);
  assert(unsafe.verdict.refusal.scheduleFailure, unsafe.verdict.reason);
  assert.equal(unsafe.verdict.refusal.scheduleFailure.exchangeInventory, undefined);
  const replay = split("entry-early-replay", [plan().batch], input, ["--report-exchanges"]);
  assert.equal(replay.status, 1);
  const { exchangeInventory, ...failure } = replay.verdict.refusal.scheduleFailure;
  assert.deepEqual(failure, unsafe.verdict.refusal.scheduleFailure);
  assert.equal(exchangeInventory.checked, 1);
  assert.deepEqual(exchangeInventory.refusals, [[0, 1]]);
  const early = path.join(tmp, "entry-reversed.mjs");
  writeFileSync(early, [read, cell, writer].join("\n"));
  await assert.rejects(import(early), ReferenceError);
});

test("an unresolved class exchange may capture a cell or read its old value", async () => {
  for (const eager of [false, true]) {
    const name = eager ? "snapshot" : "deferred";
    const source = name + "-array.mjs";
    const input = path.join(tmp, source);
    const array = "export var items = [item];";
    const member = eager
      ? "static saved = items; static read() { return this.saved; }"
      : "static read() { return items; }";
    const reader = `export var View = class { ${member} };`;
    const prefix = "const item = {};";
    writeFileSync(input, [prefix, array, reader].join("\n"));
    const graph = phaseGraph(input);
    const move = { source, target: name + "-view.mjs", units: [2] };
    const safe = locationBatch(graph, [move]);
    const { out } = certified(name + "-ordered", [safe.batch], input);
    for (const file of [input, path.join(out, source)]) {
      const api = await import(file);
      assert.equal(api.View.read(), api.items);
    }

    const early = { op: "batch", moves: [{ ...move, importOrder: [source] }] };
    const rejected = split(name + "-advance", [early], input, ["--report-exchanges"]);
    assert.equal(rejected.status, 1, JSON.stringify(rejected.verdict));
    const evidence = rejected.verdict.refusal?.scheduleFailure ?? rejected.verdict.allOutcomesFailure;
    assert(evidence?.exchangeInventory, JSON.stringify(rejected.verdict));
    const { exchangeInventory } = evidence;
    assert.deepEqual(exchangeInventory.refusals[0], [1, 2]);

    const reversed = path.join(tmp, name + "-reversed.mjs");
    writeFileSync(reversed, [reader, prefix, array].join("\n"));
    const api = await import(reversed);
    assert.equal(api.View.read(), eager ? undefined : api.items);
  }
});

test("a URL-sensitive entry cannot delegate the first visit to a parent", async () => {
  const source = "root.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    export const first = {url: () => import.meta.url};
    export const snapshot = first.url;
    export const read = () => snapshot();
  `
  );
  const original = await import(input);
  assert.equal(original.read(), pathToFileURL(input).href);
  const { batch, plans } = locationBatch(phaseGraph(input), [{ source, target: "snapshot.mjs", units: [1] }]);
  assert(plans[0].blockedEntry);
  const rejected = split("no-parent", [batch], input);
  assert.equal(rejected.status, 1);
  assert.match(rejected.verdict.reason, /source order|before its initialization|may throw ahead/);
});

test("a parent cannot give two separated URL reads the same original body", async () => {
  const input = path.join(tmp, "reader.mjs");
  const source = "settings.mjs";
  writeFileSync(input, 'import { read } from "./settings.mjs"; export const inspect = read;');
  writeFileSync(
    path.join(tmp, source),
    `
    export const url = () => import.meta.url;
    export const pair = { url };
    export const read = () => [pair.url(), import.meta.url];
  `
  );
  const original = await import(input);
  const href = pathToFileURL(path.join(tmp, source)).href;
  assert.deepEqual(original.inspect(), [href, href]);
  const { batch, plans } = locationBatch(phaseGraph(input), [{ source, target: "pair.mjs", units: [1] }]);
  assert.equal(plans.find((p) => p.source === source).runs.filter((r) => r.fixed.length).length, 2);
  const blocked = split("separated", [batch], input);
  assert.equal(blocked.status, 1);
  assert.match(blocked.verdict.reason, /must stay in its original module/);
});

test("keep a repeated owner at its own path and account for its earlier fragment", async () => {
  const source = "pipeline.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    const seed = { n: 2 }, offset = seed.n + 1;
    export { seed };
    const doubled = offset * 2, next = doubled + 1;
    export const total = seed.n + next;
  `
  );
  const program = parseModule(input);
  const owner = { target: "scale.mjs", units: [0, 3, 4] };
  const gap = { target: "offset.mjs", units: [1] };
  const { operation, runs } = ownerPhases(source, program, [gap, owner]);
  const { out } = certified("repeated", [operation], input);
  const scale = await import(path.join(out, owner.target));
  const api = await import(path.join(out, source));
  assert.equal(scale.next, 7);
  assert.equal(api.total, 9);
  assert.equal(api.seed, (await import(path.join(out, runs[0].target))).seed);
  assert.throws(() => ownerPhases(source, program, [owner, { ...gap, units: [0] }]), /overlapping/);
  assert.throws(() => ownerPhases(source, program, [{ ...owner, units: [2] }]), /unmatched/);
});

test("extracting a reader before its provider leaves the reader's phase missing an import", () => {
  const source = "pipeline.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    "const seed = 7; const offset = 1; const value = seed * 6; export const result = value + offset;"
  );
  const setup = { source, target: "data.mjs", units: [0, 1] };
  const reader = { op: "phases", source, phases: [{ target: "reader.mjs", units: [2] }] };
  const provider = { op: "phases", source: "data.mjs", phases: [{ target: "seed.mjs", units: [0] }] };

  // Both extractions work from the same layout. Moving seed first lets the
  // reader infer its final provider while offset keeps data.mjs live.
  function accepted(name, ...steps) {
    const { out } = certified(name, [setup, ...steps], input);
    return out;
  }
  accepted("provider-only", provider);
  const alone = accepted("reader-only", reader);
  assert.match(readFileSync(path.join(alone, "reader.mjs"), "utf8"), /from "\.\/data\.mjs"/);
  const both = accepted("provider-first", provider, reader);
  assert.match(readFileSync(path.join(both, "reader.mjs"), "utf8"), /from "\.\/seed\.mjs"/);

  // The later phase cannot silently extend the earlier reader's import list.
  const { status, verdict } = split("reader-first", [setup, reader, provider], input);
  assert.equal(status, 1, JSON.stringify(verdict));
  assert.equal(verdict.refusal.operation, 3);
  assert.equal(verdict.refusal.reason, "reader.mjs: imports: missing seed.mjs (read by units [2])");
});

test("a phase preserves the current order even for otherwise exchangeable literals", () => {
  const input = path.join(tmp, "literals.mjs");
  writeFileSync(input, "const a = 1; const b = 2; export const sum = a + b;");
  const move = { source: "literals.mjs", target: "second.mjs", units: [1] };
  certified("ordinary-literals", [move], input);
  const fixed = split(
    "phase-literals",
    [{ op: "phases", source: move.source, phases: [{ target: move.target, units: move.units }] }],
    input
  );
  assert.equal(fixed.status, 1);
  assert.match(fixed.verdict.reason, /expected literals\.mjs unit 0, found literals\.mjs unit 1/);

  // A preceding operation already moved b. The phase keeps that accepted
  // order while extracting a and leaving the public sum in the entry.
  certified(
    "phase-after-move",
    [
      move,
      {
        op: "phases",
        source: move.source,
        phases: [{ target: "first.mjs", units: [0] }],
      },
    ],
    input
  );
});

test("writers and intervening snapshots stay ordered on a single live binding", async () => {
  const source = "balance.mjs";
  const input = path.join(tmp, source);
  const cell = "export let balance = 3;";
  const before = "export const before = balance;";
  const update = "balance += 2;";
  const after = "export const after = balance;";
  const writer = "export function grow() { return balance *= 2; }";
  const reader = "export function read() { return balance; }";
  writeFileSync(input, [cell, before, update, after, writer, reader].join("\n"));
  const target = "account.mjs";
  const move = (units) => ({ op: "batch", moves: [{ source, target, units }] });
  // Only the first snapshot was requested. The deferred update forces
  // the span to extend beyond the eager one, including the second snapshot.
  const graph = phaseGraph(input);
  const snapshot = { source, target, units: [1] };
  const planned = locationBatch(graph, [snapshot]);
  assert.deepEqual(planned.plans[0].splitWrites, []);
  const { out } = certified("whole-cell", [planned.batch], input);
  const account = await import(path.join(out, source));
  const observeUpdates = (api) => [api.before, api.after, api.read(), api.grow(), api.balance, api.read()];
  assert.deepEqual(observeUpdates(account), [3, 5, 5, 10, 10, 10]);
  assert.deepEqual(observeUpdates(await import(input)), [3, 5, 5, 10, 10, 10]);

  const other = { source, target: "summary.mjs", units: [3] };
  const blocked = locationBatch(graph, [snapshot, other]);
  assert.deepEqual(blocked.plans[0].conflicts[0].owners, [target, other.target]);
  const conflict = split("conflicting-owners", [blocked.batch], input);
  assert.equal(conflict.status, 1);
  assert.match(conflict.verdict.reason, /assignment to imported binding balance/);

  // A contiguous cut before either writer makes its assignment illegal.
  for (const units of [
    [0, 1],
    [0, 1, 2, 3],
  ]) {
    const refused = split("split-cell-" + units.length, [move(units)], input);
    assert.equal(refused.status, 1);
    assert.match(refused.verdict.reason, /assignment to imported binding balance/);
  }
  // Keeping just the writers together moves the snapshot past the update.
  const reordered = split("late-snapshot", [move([0, 2, 4])], input);
  assert.equal(reordered.status, 1);

  const file = path.join(tmp, "cell.mjs");
  writeFileSync(file, cell);
  const late = path.join(tmp, "late-writer.mjs");
  writeFileSync(late, ['import { balance } from "./cell.mjs";', writer].join("\n"));
  const broken = await import(late);
  assert.throws(broken.grow, TypeError);
  const early = path.join(tmp, "early-writer.mjs");
  writeFileSync(early, ['import { balance } from "./cell.mjs";', update].join("\n"));
  await assert.rejects(import(early), TypeError);
  const wrong = path.join(tmp, "late-snapshot.mjs");
  writeFileSync(wrong, [cell, update, writer, before, after, reader].join("\n"));
  assert.equal((await import(wrong)).before, 5);
});

test("overlapping write spans close across declarations in either direction", async () => {
  const source = "pair.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    export function step() { return ++right; }
    export let left = 1;
    export const initial = left;
    export let right = 2;
    export function advance() { return ++left; }
  `
  );
  const { batch } = locationBatch(phaseGraph(input), [{ source, target: "counts.mjs", units: [0] }]);
  const { out } = certified("overlap", [batch], input);
  const pair = await import(path.join(out, source));
  assert.deepEqual([pair.step(), pair.advance(), pair.initial, pair.left, pair.right], [3, 2, 1, 2, 3]);
});

test("a fixed URL in a writer span cannot join a requested move", async () => {
  const source = "local.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    `
    export let calls = 0;
    export const url = () => import.meta.url;
    export function count() { return ++calls; }
  `
  );
  const original = await import(input);
  assert.deepEqual([original.url(), original.count(), original.calls], [pathToFileURL(input).href, 1, 1]);
  const { batch, plans } = locationBatch(phaseGraph(input), [{ source, target: "calls.mjs", units: [0] }]);
  assert.deepEqual(plans[0].conflicts[0].fixed, [1]);
  const rejected = split("fixed-writer-span", [batch], input);
  assert.equal(rejected.status, 1);
  assert.match(rejected.verdict.reason, /assignment to imported binding calls/);
});

test("batch and phase splits keep retained readers and writers on the exported cell", async () => {
  const source = "counter-entry.mjs";
  const input = path.join(tmp, source);
  writeFileSync(
    input,
    "export let count = 7; export function bump() { return ++count; } export function read() { return count; }"
  );
  const counter = { target: "counter.mjs", units: [0, 1] };
  const reader = { target: "reader.mjs", units: [2] };
  const batch = (importOrder) => ({
    op: "batch",
    moves: [
      { source, ...counter },
      { source, ...reader, importOrder },
    ],
  });
  const missing = split("missing-counter", [batch([])], input);
  assert.equal(missing.status, 1, JSON.stringify(missing.verdict));
  assert.match(missing.verdict.reason, /missing counter\.mjs/);

  async function exercise(file) {
    const api = await import(file);
    const { bump, read } = api;
    return [read(), bump(), api.count, read(), api.bump(), api.count, read()];
  }
  const original = await exercise(input);
  assert.deepEqual(original, [7, 8, 8, 8, 9, 9, 9]);
  for (const [name, operation] of [
    ["live-batch", batch([counter.target])],
    ["live-phases", { op: "phases", source, phases: [counter, reader] }],
  ]) {
    const { out } = certified(name, [operation], input);
    assert.deepEqual(await exercise(path.join(out, source)), original);
  }
});

test("check existing module imports on the batch and reject them on child moves", () => {
  const input = path.join(tmp, "imports.mjs");
  writeFileSync(input, "const a = 6; export const result = a + 1;");
  const move = { source: "imports.mjs", target: "part.mjs", units: [0] };
  const imports = { "imports.mjs": ["part.mjs", "missing.mjs"] };
  const valid = { op: "batch", moves: [move], imports: { "imports.mjs": ["part.mjs"] } };
  const { out } = certified("valid-imports", [valid], input);
  assert.equal(observe(path.join(out, "part.mjs")), '["a"] {"a":6}\n');
  for (const [name, fields] of [
    ["missing", imports],
    ["empty", {}],
  ]) {
    const child = { ...move, imports: fields };
    const { status, verdict } = split("child-imports-" + name, [{ op: "batch", moves: [child] }], input);
    assert.equal(status, 1, JSON.stringify(verdict));
    assert.match(verdict.reason, /move 1: .*imports.*batch level/);
  }
  for (const [name, operation] of [
    ["standalone", { ...move, imports }],
    ["batch", { op: "batch", moves: [move], imports }],
  ]) {
    const { status, verdict } = split("bad-imports-" + name, [operation], input);
    assert.equal(status, 1, JSON.stringify(verdict));
    assert.match(verdict.reason, /missing\.mjs/);
  }
});
