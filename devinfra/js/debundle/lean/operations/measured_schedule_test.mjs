import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = process.env.TEST_TMPDIR;
// Deployment inputs only; neither Node run is expected to reproduce them.
execFileSync(process.env.SCHEDULE_RUNNER, [root, JSON.stringify([Date.now(), Date.now()])], { stdio: "inherit" });
for (const file of ["api.mjs", "api/entry.mjs"]) {
  const { read, text } = await import(pathToFileURL(path.join(root, file)));
  assert.equal(text, "function kept(){ return 3; }");
  assert.equal(read(), 7);
  assert.equal(String(read), "function(){ /* left */ return 7; }");
}
assert(existsSync(path.join(root, "api/part.mjs")));
const changed = await import(pathToFileURL(path.join(root, "edited/entry.mjs")));
assert.equal(changed.text, "function kept(){ return 3; }");
assert.equal(changed.read(), 7);
assert.equal(String(changed.read), "function(){ /* edit */ return 7; }");
assert.equal(existsSync(path.join(root, "altered")), false);
for (const [file, label] of [
  ["original.mjs", "marker"],
  ["normal/entry.mjs", "shown"],
]) {
  const mod = await import(pathToFileURL(path.join(root, file)).href);
  assert.equal(mod.label, label);
  assert.equal(mod.text, "function sample(){ /* text */ return 7; }");
  assert(Number.isSafeInteger(mod.stamp));
}
assert(existsSync(path.join(root, "normal/part.mjs")));
for (const name of ["text", "omitted", "display", "order", "missing", "extra", "fuel", "throw"]) {
  assert.equal(existsSync(path.join(root, name)), false, name);
}
