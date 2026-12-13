import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";

export function stageMove(source, units) {
  const tmp = mkdtempSync(path.join(process.env.TEST_TMPDIR, "move-"));
  const entry = path.join(tmp, "entry.mjs");
  const operation = path.join(tmp, "move.json");
  const out = path.join(tmp, "out");
  writeFileSync(entry, source);
  writeFileSync(operation, JSON.stringify([{ source: "entry.mjs", target: "worker.mjs", units }]));
  return { entry, operation, out };
}

export function refuseMove(source, units, flags = []) {
  const { entry, operation, out } = stageMove(source, units);
  const result = spawnSync(process.env.OPERATIONS, [...flags, entry, operation, out], { encoding: "utf8" });
  assert.ifError(result.error);
  assert.equal(result.status, 1, result.stdout + result.stderr);
  const verdict = JSON.parse(result.stdout);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.status, "rejected");
  assert.equal(verdict.refusal?.operation, 1, result.stdout);
  assert.equal(verdict.certificateStartup, undefined);
  assert.equal(existsSync(out), false);
  return verdict;
}

export function refuseSchedule(source, units, flags = []) {
  const verdict = refuseMove(source, units, flags);
  assert.ok(verdict.refusal.scheduleFailure, verdict.reason);
  return verdict;
}

export function previewMove(source, units, flags = []) {
  const { entry, operation, out } = stageMove(source, units);
  const result = spawnSync(process.env.OPERATIONS, ["--placement-only", ...flags, entry, operation, out], {
    encoding: "utf8",
  });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  const verdict = JSON.parse(result.stdout);
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.mode, "placement-only");
  assert.equal(verdict.certificateStartup, undefined);
  assert.equal(existsSync(out), true);
  return verdict;
}
