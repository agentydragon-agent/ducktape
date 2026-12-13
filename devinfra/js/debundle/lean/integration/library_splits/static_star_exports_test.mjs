import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const tmp = mkdtempSync(path.join(process.env.TEST_TMPDIR, "star-exports-"));
const original = path.join(tmp, "original");
const emitted = path.join(tmp, "emitted");
const load = (dir, file) => import(pathToFileURL(path.join(dir, file)).href);
function writeSources(dir, sources) {
  for (const [file, source] of Object.entries(sources)) writeFileSync(path.join(dir, file), source, { flag: "wx" });
}

// Operations checks the named-import path. Node links the surrounding star
// consumers against the original and the emitted modules without rewriting either.
const consumers = {
  "other.mjs": "export let value = false;",
  "left.mjs": 'export * from "./provider.mjs";',
  "diamond.mjs": 'export * from "./left.mjs"; export * from "./right.mjs";',
  "conflict.mjs": 'export * from "./diamond.mjs"; export * from "./other.mjs";',
  "barrel.mjs": 'export * from "./conflict.mjs"; export { value as value } from "./diamond.mjs";',
  "app.mjs":
    'import {value, only} from "./barrel.mjs"; import {value as direct} from "./provider.mjs"; ' +
    'import {value as distinct} from "./other.mjs"; export {value, only, direct, distinct};',
};
mkdirSync(original);
writeSources(original, {
  ...consumers,
  "provider.mjs": `
    export let value = false;
    function setValue(next) { value = next; }
    export const only = true;
    export default setValue;
    setValue(true);
  `,
  "right.mjs": 'import { value, only } from "./provider.mjs"; export { value, only };',
});
const log = path.join(tmp, "operations.json");
writeFileSync(log, JSON.stringify([{ source: "provider.mjs", target: "cell.mjs", units: [0, 1] }]));
const run = spawnSync(process.env.OPERATIONS, [path.join(original, "right.mjs"), log, emitted], { encoding: "utf8" });
assert.ifError(run.error);
assert.equal(run.status, 0, run.stdout + run.stderr);
const verdict = JSON.parse(run.stdout);
assert.equal(verdict.status, "accepted");
assert.equal(verdict.mode, "certified-startup");
assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "covered" }]);
assert.equal(verdict.reference.end, "normal");
assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
assert.deepEqual(verdict.modules.sort(), ["cell.mjs", "provider.mjs", "right.mjs"]);
writeSources(emitted, consumers);

for (const dir of [original, emitted]) {
  const app = await load(dir, "app.mjs");
  const diamond = await load(dir, "diamond.mjs");
  assert.deepEqual(Object.keys(diamond), ["only", "value"]);
  assert.deepEqual(Object.keys(await load(dir, "conflict.mjs")), ["only"]);
  const provider = await load(dir, "provider.mjs");
  const right = await load(dir, "right.mjs");
  const owner = dir === emitted ? await load(dir, "cell.mjs") : provider;
  if (dir === emitted) assert.equal(provider.default, owner.setValue);
  function check(value) {
    assert.deepEqual([app.value, app.direct, app.only, app.distinct], [value, value, true, false]);
    assert.deepEqual([right.value, diamond.value, owner.value], [value, value, value]);
  }
  check(true);
  provider.default(false);
  check(false);
  provider.default(true);
  check(true);
}

function corrupt(name, file, before, after) {
  const dir = path.join(tmp, name);
  cpSync(emitted, dir, { recursive: true });
  const target = path.join(dir, file);
  const source = readFileSync(target, "utf8");
  const changed = source.replace(before, after);
  assert.notEqual(changed, source, source);
  writeFileSync(target, changed);
  return dir;
}

const wrong = corrupt("wrong-provider", "barrel.mjs", 'from "./diamond.mjs"', 'from "./other.mjs"');
assert.equal((await load(wrong, "app.mjs")).value, false);
for (const [name, statement] of [
  ["ambiguous", 'import { value } from "./conflict.mjs";'],
  ["missing-default", 'import value from "./diamond.mjs";'],
]) {
  const dir = corrupt(name, "app.mjs", consumers["app.mjs"], statement);
  await assert.rejects(load(dir, "app.mjs"), { name: "SyntaxError" });
}

// Both paths initially return true, but a snapshot gives the right arm a
// distinct binding. The diamond can no longer resolve the shared name.
const snapshot = corrupt(
  "snapshot",
  "right.mjs",
  /export\s*\{\s*value\b/,
  "const copy = value; export { copy as value"
);
assert.equal((await load(snapshot, "left.mjs")).value, true);
assert.equal((await load(snapshot, "right.mjs")).value, true);
await assert.rejects(load(snapshot, "app.mjs"), { name: "SyntaxError" });

const stale = corrupt("wrong-default", "provider.mjs", /export default setValue\b/, "export default () => {}");
const app = await load(stale, "app.mjs");
assert.equal(app.value, true);
(await load(stale, "provider.mjs")).default(false);
assert.equal(app.value, true);
(await load(stale, "cell.mjs")).setValue(false);
assert.equal(app.value, false);
