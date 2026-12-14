import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = process.env.TEST_TMPDIR;
execFileSync(process.env.VERIFIED_SOURCE_RUNNER, [root], { stdio: "inherit" });

for (const [file, label] of [
  ["guarded.mjs", "marker"],
  ["direct.mjs", "marker"],
  ["direct/entry.mjs", "shown"],
]) {
  const mod = await import(pathToFileURL(path.join(root, file)).href);
  assert.equal(mod.label, label);
  assert.equal(mod.text, "function value() { /* 🌱 */ return 7; }");
}
await assert.rejects(import(pathToFileURL(path.join(root, "wrong.mjs")).href), TypeError);
for (const name of ["guarded", "wrong", "edited", "absent", "no-view", "stale"]) {
  assert.equal(existsSync(path.join(root, name)), false, name);
}
