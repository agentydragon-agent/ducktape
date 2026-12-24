import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { inventory } from "./index.mjs";

function analyze(code, owners, mode = "equivalence-only") {
  const source = "entry.mjs";
  const moves = Object.entries(owners).map(([owner, units]) => ({ source, owner, units }));
  const index = inventory(code, source, {
    status: "accepted",
    scope: "files",
    mode,
    moves,
    layoutDecisions: { chunks: [{ file: source }] },
  });
  const file = path.join(process.env.TEST_TMPDIR, "inventory.json");
  writeFileSync(file, JSON.stringify(index));
  return JSON.parse(execFileSync(process.env.COHESION, [file], { stdio: "pipe" }));
}

test("deferred writes connect units, shadowing and common dependencies do not", () => {
  const code = `import { get } from "./dep.mjs";
    let state = 0, flag = true;
    function set(input) { state = input; }
    function bump() { state++; return get(state); }
    function other(state) { return get(state) && flag; }
    function run() { set(3); return bump() + bump(); }
    run();
    export { set, other };`;
  const { owners, ambiguous } = analyze(code, { api: [1, 3, 4, 5], caller: [6] });
  assert.deepEqual(ambiguous, []);
  const [api, caller] = owners;
  assert.deepEqual(api.components, [[1, 3, 4], [5]]);
  assert.equal(api.internalEdges, 2);
  assert.equal(api.externalEdges, 3);
  assert.deepEqual(api.imports, [0]);
  assert.deepEqual(api.retained, [2]);
  assert.deepEqual(api.consumers, [6]);
  assert.deepEqual(caller.components, [[6]]);
  assert.deepEqual(caller.providers, [3, 4]);
  assert.equal(caller.externalEdges, 2);
  assert.deepEqual(caller.consumers, [7]);
});

test("deduplicate destructured bindings, count UTF-8 spans and ignore self-recursion", () => {
  const pair = 'const { a, b } = { a: "☀", b: 1 };';
  const reader = "function read(n) { return n ? read(n - 1) : a + b; }";
  const report = analyze(pair + "\n" + reader, { pair: [0, 1] }, "certified-startup");
  assert.equal(report.verdictMode, "certified-startup");
  const [owner] = report.owners;
  assert.equal(owner.bytes, Buffer.byteLength(pair + reader));
  assert.deepEqual(owner.components, [[0, 1]]);
  assert.equal(owner.internalEdges, 1);
  assert.equal(owner.externalEdges, 0);
});

test("repeated var providers leave units disconnected and mark an update ambiguous once", () => {
  const report = analyze("var x = 1; var x; x++;", { state: [0, 1, 2] });
  assert.deepEqual(report.ambiguous, [{ unit: 2, name: "x", providers: [0, 1] }]);
  assert.deepEqual(report.owners[0].components, [[0], [1], [2]]);
  assert.equal(report.owners[0].internalEdges, 0);
});

test("preserve empty accepted layouts and reject previews", () => {
  assert.deepEqual(analyze("const x = 1;", {}).owners, []);
  assert.throws(() => analyze("const x = 1;", { one: [0] }, "placement-only"), /non-preview publication/);
});
