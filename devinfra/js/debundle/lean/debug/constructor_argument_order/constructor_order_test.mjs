import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const entry = path.join(import.meta.dirname, "fixtures/entry.mjs");

function split(name, last) {
  const file = path.join(process.env.TEST_TMPDIR, name + ".json");
  const out = path.join(process.env.TEST_TMPDIR, name);
  const move = { source: "entry.mjs", target: "capture.mjs", units: [0, 1, 2, 3, last] };
  writeFileSync(file, JSON.stringify([move]));
  const run = spawnSync(process.env.OPERATIONS, [entry, file, out], { encoding: "utf8" });
  assert.ifError(run.error);
  assert.equal(run.signal, null, run.stderr);
  return { status: run.status, verdict: JSON.parse(run.stdout), out };
}

test("the argument sees the callee effect and construction precedes the result write", async () => {
  const { status, verdict, out } = split("ordered", 4);
  assert.equal(status, 0, JSON.stringify(verdict));
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.ok(existsSync(path.join(out, "capture.mjs")));
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const { item, observed, log } = await import(file);
    assert.deepEqual({ ...item }, { previous: undefined, value: "SA" });
    assert.equal(observed, "SACR");
    assert.equal(log.order, observed);
  }
});

test("moving the suffix instead would record R before selection", () => {
  const { status, verdict, out } = split("early", 5);
  assert.equal(status, 1, JSON.stringify(verdict));
  assert.equal(verdict.status, "rejected");
  assert.match(verdict.allOutcomesFailure?.reason ?? verdict.reason, /cannot exchange units 4 and 5\b/);
  assert.equal(existsSync(out), false);
});
