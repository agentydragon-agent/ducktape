import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

async function run(mode, together) {
  const dir = mkdtempSync(path.join(process.env.TEST_TMPDIR, "registration-"));
  const entry = path.join(dir, "entry.mjs");
  const ops = path.join(dir, "ops.json");
  const out = path.join(dir, "split");
  const eager = mode === "eager";
  const independent = mode === "independent";
  const setup = `
 function register(item) { return ${eager ? "item.read()" : "item"}; }
 function inspect() { return ${independent ? '"ready"' : "typeof draw"}; }
 `;
  const call = "var action = register({read: inspect});";
  const arrow = "var draw = () => 7;";
  const result = `export const observed = [${eager ? "action" : "action.read()"},draw()];`;
  writeFileSync(entry, [setup, call, arrow, result].join("\n"));
  const reordered = path.join(dir, "earlier.mjs");
  writeFileSync(reordered, [setup, arrow, call, result].join("\n"));
  const expected = [independent ? "ready" : eager ? "undefined" : "function", 7];
  assert.deepEqual((await import(pathToFileURL(entry))).observed, expected);
  assert.deepEqual((await import(pathToFileURL(reordered))).observed, [independent ? "ready" : "function", 7]);
  writeFileSync(
    ops,
    JSON.stringify([{ source: "entry.mjs", target: "records.mjs", units: together ? [0, 1, 2, 3] : [3] }])
  );
  const p = spawnSync(process.env.OPERATIONS, ["--report-exchanges", entry, ops, out], { encoding: "utf8" });
  assert.ifError(p.error);
  assert.equal(p.status, together ? 0 : 1, p.stdout + p.stderr);
  const verdict = JSON.parse(p.stdout);
  assert.equal(verdict.mode, "certified-startup");
  if (together) {
    assert.equal(verdict.reference?.end, "normal", p.stdout);
    assert.equal(verdict.guarantee, "all-outcomes");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.deepEqual((await import(pathToFileURL(path.join(out, "entry.mjs")))).observed, expected);
  } else {
    assert.equal(existsSync(out), false);
    assert.equal(verdict.status, "rejected");
    if (independent) {
      assert.equal(verdict.reference.end, "normal");
      assert.equal(verdict.guarantee, "up-to-stop");
      assert.deepEqual(verdict.allOutcomesFailure?.exchangeInventory?.refusals, [[2, 3]], p.stdout);
    } else {
      assert.match(verdict.refusal?.scheduleFailure?.exactExchange, /cannot exchange units 2 and 3/, p.stdout);
    }
  }
}
// The two adjacent initializers need not mention each other for a callback
// to see the write. Keep both a deferred capture and an immediate invocation.
for (const mode of ["independent", "stored", "eager"]) {
  test("registration and a later closure: " + mode, async () => {
    await run(mode, false);
    await run(mode, true);
  });
}
