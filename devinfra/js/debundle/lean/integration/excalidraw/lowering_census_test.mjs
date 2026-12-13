import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { reconcile, runShard } from "./lowering_census.mjs";

const dir = process.env.TEST_TMPDIR;
const inputs = [
  "export const ok = 42;",
  "const x = 1;",
  "const broken;",
  ";",
  "missingHost;",
  "const a = 1; missingHost;",
].map((code, i) => {
  const name = `input${i}.mjs`;
  const file = path.join(dir, name);
  writeFileSync(file, code);
  return { corpus: "cases", name, profile: "empty", file };
});
const rows = () =>
  readFileSync(path.join(dir, "lowering-census.jsonl"), "utf8")
    .trimEnd()
    .split("\n")
    .filter(Boolean)
    .map((line) => JSON.parse(line));
const first = runShard(inputs, 0, 2, dir);
assert.deepEqual(first, {
  attempted: 3,
  parsed: 2,
  syntaxRefused: 1,
  refused: 1,
  empty: 0,
  lowered: 1,
  refusedUnits: 1,
  loweredUnits: 1,
});
const a = rows();
assert.equal(a[0].units, 1);
assert.deepEqual(a[0].lowering_refusals, []);
assert.equal(a[2].lowering_refusals[0].cause.kind, "unsupported_global");
const second = runShard(inputs, 1, 2, dir);
assert.deepEqual(second, { ...first, parsed: 3, syntaxRefused: 0, empty: 1, loweredUnits: 2 });
const b = rows();
assert.deepEqual(
  [...a, ...b].map((r) => r.name).sort(),
  inputs.map((r) => r.name)
);
for (const bad of [a.slice(1), [...a, a[0]], [a[0], a[0], a[2]], b])
  assert.throws(() => reconcile(inputs, bad, 0, 2), /incomplete or misplaced/);
assert.throws(() => runShard(inputs.slice(2, 5), 0, 1, dir), /lowered no executable units/);
const broken = new TypeError("internal dump failure");
assert.throws(
  () =>
    runShard(inputs, 0, 2, dir, () => {
      throw broken;
    }),
  (error) => error === broken
);
assert.deepEqual(rows(), []);
