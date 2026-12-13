import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

// The importer must reject a detached copy with only the moved result
// replaced. This catches a provider that kept computing its own answer.
export async function checkMovedResult({
  provider,
  entry,
  move = { source: "provider.mjs", units: [0] },
  observe,
  failure,
}) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "moved-result-"));
  const input = path.join(root, "entry.mjs");
  const log = path.join(root, "move.json");
  const out = path.join(root, "out");
  writeFileSync(path.join(root, "provider.mjs"), provider);
  writeFileSync(input, entry);
  writeFileSync(log, JSON.stringify([{ ...move, target: "result.mjs" }]));
  const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", input, log, out], {
    encoding: "utf8",
  });
  assert.ifError(run.error);
  assert.equal(run.status, failure ? 1 : 0, run.stdout + run.stderr);
  const verdict = JSON.parse(run.stdout);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes", verdict.reason);
  await observe(pathToFileURL(input));
  if (failure) {
    assert.equal(verdict.status, "rejected");
    assert.equal(verdict.certificateStartup, undefined);
    assert.equal(verdict.reference.end, failure.end, JSON.stringify(verdict.reference));
    assert.equal(verdict.reference.module, move.source);
    assert.equal(verdict.reference.ordinal, move.units[0]);
    assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "after-stop" }]);
    if (failure.cause) assert.equal(verdict.reference.cause, failure.cause);
    if (failure.reason) assert.match(verdict.reference.reason, failure.reason);
    assert.equal(existsSync(out), false);
    return;
  }
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.reference.end, "normal");
  assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "covered" }]);
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(verdict.modules.toSorted(), ["entry.mjs", "provider.mjs", "result.mjs"]);
  await observe(pathToFileURL(path.join(out, "entry.mjs")));

  const changed = path.join(root, "changed");
  cpSync(out, changed, { recursive: true });
  writeFileSync(path.join(changed, "result.mjs"), "export const result = null;");
  await assert.rejects(import(pathToFileURL(path.join(changed, "entry.mjs"))), (error) => error === "wrong result");
}
