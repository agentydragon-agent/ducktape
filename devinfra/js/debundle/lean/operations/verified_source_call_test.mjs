import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = process.env.TEST_TMPDIR;
execFileSync(process.env.VERIFIED_SOURCE_RUNNER, [root], { stdio: "inherit" });

for (const name of [
  "direct",
  "guarded",
  "fallback",
  "var-call",
  "nested",
  "nested-throw",
  "binary",
  "binary-throw",
  "sequence",
  "sequence-throw",
]) {
  for (const [file, label] of [
    [name + ".mjs", "marker"],
    [name + "/entry.mjs", "shown"],
  ]) {
    const mod = await import(pathToFileURL(path.join(root, file)).href);
    assert.equal(mod.label, label);
    if (name === "var-call") assert.equal(mod.prior, "before");
    if (name === "binary-throw" || name === "nested-throw" || name === "sequence-throw") {
      assert.equal(mod.phase, "first");
      assert.equal(mod.text, "first");
    } else if (name === "binary") {
      assert.equal(mod.phase, "called");
      assert.equal(mod.text, "function value() { /* 🌱 */ return 7; }!");
    } else {
      if (name === "sequence") assert.equal(mod.phase, "selected");
      if (name === "nested") assert.equal(mod.phase, "called");
      assert.equal(mod.text, name === "fallback" ? "fallback" : "function value() { /* 🌱 */ return 7; }");
    }
  }
}
await assert.rejects(import(pathToFileURL(path.join(root, "var-throw.mjs")).href), (reason) => reason === "before");
// Node catches the TypeError. An unsupported receiver in the model must
// stop both programs instead of manufacturing a catchable value.
const wrong = await import(pathToFileURL(path.join(root, "wrong.mjs")).href);
assert.equal(wrong.text, "[object Object]");
for (const name of [
  "binary-missing",
  "sequence-missing",
  "nested-missing",
  "var-throw",
  "var-missing",
  "wrong",
  "edited",
  "absent",
  "no-view",
  "stale",
]) {
  assert.equal(existsSync(path.join(root, name)), false, name);
}
