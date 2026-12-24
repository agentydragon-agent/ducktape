import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { inventory } from "../inventory/index.mjs";
import { diagnose, reversedPairs } from "./order.mjs";

const source = "entry.mjs";
const chunk = "main";
const spec = (rows) => ({ chunk, requests: new Map(rows), residual: null, gaps: [] });
const selected = (selection) => ({
  status: "provisional",
  scope: "selectors",
  selection: selection.map(([unit, owner]) => ({ file: source, chunk, unit, owner })),
});

test("DFS enters a cycle through the authored entry request and reverses only one eager edge", () => {
  const code = `
    const x = 1;
    function make() { return x; }
    class C { field = x; static read = x; }
    const lazy = () => x;
    const y = make();
  `;
  const data = inventory(code, source, {
    status: "accepted",
    scope: "files",
    moves: [
      { source, owner: "a", units: [0, 1] },
      { source, owner: "b", units: [2, 3, 4] },
    ],
  });
  const run = (first) =>
    diagnose(
      data,
      spec([
        [null, [first]],
        ["a", ["b"]],
        ["b", ["a"]],
      ])
    );
  const result = run("a");
  assert.deepEqual(result.cycles, [["a", "b", "a"]]);
  assert.deepEqual(result.bodies, [
    { owner: "b", units: [2, 3, 4] },
    { owner: "a", units: [0] },
    { owner: null, units: [] },
  ]);
  assert.deepEqual(result.eagerInversions, [{ reader: 2, owner: "b", name: "x", provider: 0, target: "a" }]);
  assert.deepEqual(result.gaps, []);
  assert.equal(result.reversalCount, 3);
  assert.equal(run("b").reversalCount, 0);
  assert.deepEqual(run("b").eagerInversions, []);
});

test("all crossed initializer pairs count even without reads, including var initializers", () => {
  const data = inventory("var a=Symbol(), b; const c=Symbol(); Symbol(); const d=Symbol();", source);
  const result = diagnose(
    data,
    spec([
      [null, ["early"]],
      ["early", []],
    ]),
    selected([
      [2, "early"],
      [4, "early"],
    ])
  );
  assert.deepEqual(result.bodies, [
    { owner: "early", units: [2, 4] },
    { owner: null, units: [0, 3] },
  ]);
  assert.deepEqual(result.reversals, [{ advanced: 0, delayed: 1, count: 3 }]);
  assert.deepEqual(
    Array.from(reversedPairs(result), ({ advanced, delayed }) => [advanced, delayed]),
    [
      [2, 0],
      [4, 0],
      [4, 3],
    ]
  );
  assert.deepEqual(result.eagerInversions, []);
});

test("missing requests, unreachable owners and missing dependency imports stay visible", () => {
  const data = inventory("let a = 0; const b = a; const c = 2;", source);
  const result = diagnose(
    data,
    spec([[null, ["b"]]]),
    selected([
      [1, "b"],
      [2, "c"],
    ])
  );
  assert.deepEqual(result.gaps, [
    { kind: "missingRequests", owner: "b" },
    { kind: "missingImport", reader: 1, owner: "b", name: "a", provider: 0, target: null },
    { kind: "unreachableOwner", owner: "c" },
  ]);
  assert.equal(result.eagerInversions.length, 1);
  assert.throws(
    () =>
      diagnose(
        data,
        spec([]),
        selected([
          [0, "a"],
          [0, "b"],
        ])
      ),
    /conflicting/
  );
  assert.throws(() => diagnose(data, spec([]), selected([[3, "a"]])), /invalid selector/);
  assert.throws(() => diagnose(data, spec([]), { status: "rejected" }), /provisional/);
});

test("read authored YAML request order and one selector row, including a catchall and cross-chunk gaps", () => {
  const dir = process.env.TEST_TMPDIR;
  const write = (file, value) => {
    const name = path.join(dir, file);
    writeFileSync(name, typeof value === "string" ? value : JSON.stringify(value));
    return name;
  };
  const root = path.join(dir, "modules");
  mkdirSync(path.join(root, "scope"), { recursive: true });
  const config = write(
    "config.yaml",
    `
    main_chunk_id: main
    module_roots: {scope: main}
    unassigned_mode: {main: {kind: catchall_file, target: rest}}
    import_order: {main: [rest, first]}
    chunk_imports: {main: [{module: First}, {module: rest}, {chunk: other}]}
  `
  );
  write("modules/scope/First.yaml", "imports: [{chunk: main}]");
  write("modules/scope/rest.yaml", "imports: []");
  const data = write("inventory.json", inventory("Symbol(); Symbol();", source));
  const row = selected([
    [1, "first"],
    [1, "first"],
  ]);
  row.selection.push({ file: "other.mjs", chunk: "other", unit: 99, owner: "elsewhere" });
  const selectors = write("selectors.json", row);
  const args = [data, "--spec-config", config, "--modules-root", root, "--selectors", selectors];
  const result = JSON.parse(execFileSync(process.env.EARLY_ORDER, args));
  assert.equal(result.candidateOnly, true);
  assert.deepEqual(
    result.bodies.map((b) => b.owner),
    ["first", "rest", null]
  );
  assert.deepEqual(result.cycles, [[null, "first", null]]);
  assert.equal(result.reversalCount, 1);
  assert.deepEqual(JSON.parse(execFileSync(process.env.EARLY_ORDER, [...args, "--pairs"])), {
    advanced: 1,
    delayed: 0,
    advancedOwner: "first",
    delayedOwner: "rest",
  });
  assert.deepEqual(result.gaps, [{ kind: "externalChunk", owner: null, request: { chunk: "other" } }]);
});
