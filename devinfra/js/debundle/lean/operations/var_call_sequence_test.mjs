import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { observeModule } from "../TestSupport/observe_module.mjs";

function source(secondReadsMoved) {
  return [
    "export let live = false;",
    "function first() { live = true; return live; }",
    secondReadsMoved
      ? "function second() { live = moved; return live; }"
      : "function second() { live = false; return live; }",
    "function oracle(callback) { return callback(); }",
    "export const firstResult = oracle(first);",
    "export const secondResult = oracle(second);",
    "var moved = undefined;",
    "export const seen = live;",
    'export const snapshot = [firstResult, live, secondResult, seen].map((value) => value === undefined ? "undefined" : value);',
  ].join("\n");
}

function move(secondReadsMoved) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "var-call-sequence-"));
  const entry = path.join(root, "entry.mjs");
  const operations = path.join(root, "operations.json");
  const out = path.join(root, "out");
  writeFileSync(entry, source(secondReadsMoved));
  writeFileSync(operations, JSON.stringify([{ source: "entry.mjs", target: "moved.mjs", units: [6] }]));
  const run = spawnSync(process.env.OPERATIONS, [entry, operations, out], { encoding: "utf8" });
  assert.ifError(run.error);
  return { entry, out, run, verdict: JSON.parse(run.stdout) };
}

test("strictly accept a var exchange across two consecutive callback calls", () => {
  const { entry, out, run, verdict } = move(false);
  assert.equal(run.status, 0, run.stdout + run.stderr);
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.guarantee, "all-outcomes");

  const original = observeModule(entry);
  assert.deepEqual(original, {
    output: "",
    exports: {
      firstResult: true,
      live: false,
      secondResult: false,
      seen: false,
      snapshot: [true, false, false, false],
    },
  });
  assert.deepEqual(observeModule(path.join(out, "entry.mjs")), original);
});

test("refuse when only the second callback reads the moved var", () => {
  const { entry, out, run, verdict } = move(true);
  assert.equal(run.status, 1, run.stdout + run.stderr);
  assert.equal(verdict.status, "rejected");
  assert.ok(verdict.reason.includes("cannot exchange units 5 and 6;"), verdict.reason);
  assert.ok(verdict.reason.includes("moved.mjs"), verdict.reason);
  assert.equal(existsSync(out), false);
  assert.deepEqual(observeModule(entry).exports, {
    firstResult: true,
    snapshot: [true, "undefined", "undefined", "undefined"],
  });
});
