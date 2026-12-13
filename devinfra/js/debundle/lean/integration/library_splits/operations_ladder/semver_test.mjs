import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { replaySemver } from "./semver.mjs";

test("recover every bundled semver implementation file at its upstream path", async () => {
  const output = mkdtempSync(path.join(process.env.TEST_TMPDIR, "semver-"));
  const { verdict } = await replaySemver(output);
  assert.equal(verdict.status, "accepted", verdict.reason);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.reference.end, "normal");
  assert.deepEqual(verdict.certificateStartup, { end: "normal", world: "reference", candidateCertifiedNormal: true });
  assert.equal(verdict.guarantees.length, 48);
  for (const move of verdict.guarantees) {
    assert.equal(move.level, "all-outcomes");
    assert.equal(move.coverage, "covered");
  }
});
