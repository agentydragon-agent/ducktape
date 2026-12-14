import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = process.env.TEST_TMPDIR;
execFileSync(process.env.SOURCE_REPLAY_RUNNER, [root], { stdio: "inherit" });

assert.ok(existsSync(path.join(root, "split", "parts", "factory.mjs")));
for (const [dir, label] of [
  ["", "marker"],
  ["split", "shown"],
]) {
  const mod = await import(pathToFileURL(path.join(root, dir, "entry.mjs")).href);
  assert.equal(mod.label, label);
  assert.equal(mod.answer, 14);
  assert.equal(mod.a, "function () { /* 🌱 L */ return 7; }");
  assert.equal(mod.b, "function () { /* 🌱 R */ return 7; }!");
}
assert.ok(existsSync(path.join(root, "capture", "parts", "factory.mjs")));
const captured = await import(pathToFileURL(path.join(root, "capture", "entry.mjs")).href);
assert.equal(captured.read(), 7);
assert.equal(Function.prototype.toString.call(captured.read), "function () { return initial; }");
assert.equal(captured.sibling, "function () { /* 🌱 R */ return 7; }");
for (const refused of ["omitted", "fuel", "stale", "tamper", "edited", "wrong", "capture-edited", "stale-graph"]) {
  assert.equal(existsSync(path.join(root, refused)), false, refused);
}

for (const [file, answer] of [
  ["scalars.mjs", 11],
  ["exchange/entry.mjs", 11],
  ["read-first.mjs", 23],
  ["read-first/entry.mjs", 23],
]) {
  const mod = await import(pathToFileURL(path.join(root, file)).href);
  assert.equal(mod.text, "function () { /* 🌱 L */ return 7; }");
  assert.equal(mod.answer, answer);
}
assert.equal(existsSync(path.join(root, "stale-exchange")), false);
assert.equal(existsSync(path.join(root, "edited-prefix")), false);
