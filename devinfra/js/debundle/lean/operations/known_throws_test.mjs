import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

// Move the initializer that performs the operations. The importing module
// checks their effects during startup, before the external Node observation.
async function split(initializer, check, observe, failure) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "known-throws-"));
  const entry = path.join(root, "entry.mjs");
  const log = path.join(root, "move.json");
  const out = path.join(root, "out");
  writeFileSync(path.join(root, "provider.mjs"), `export const result = (${initializer})();`);
  writeFileSync(
    entry,
    `import { result } from "./provider.mjs";
    ${check}
    export const observed = result;`
  );
  writeFileSync(log, JSON.stringify([{ source: "provider.mjs", target: "worker.mjs", units: [0] }]));
  const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, log, out], {
    encoding: "utf8",
  });
  assert.ifError(run.error);
  assert.equal(run.status, failure ? 1 : 0, run.stdout + run.stderr);
  const verdict = JSON.parse(run.stdout);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  await observe(pathToFileURL(entry));
  if (failure) {
    assert.equal(verdict.status, "rejected");
    assert.equal(verdict.certificateStartup, undefined);
    assert.equal(verdict.reference.end, failure.end);
    if (failure.reason) assert.match(verdict.reference.reason, failure.reason);
    assert.equal(existsSync(out), false);
    return;
  }
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(verdict.modules.toSorted(), ["entry.mjs", "provider.mjs", "worker.mjs"]);
  await observe(pathToFileURL(path.join(out, "entry.mjs")));
}

test("invalid callbacks throw after length but before indexed reads or species", async () => {
  const initializer = `() => {
    let trace = "";
    let first, second, borrowed, mapped;
    try { [].some(null); } catch (e) { first = e; trace += "s"; }
    try { [].every(); } catch (e) { second = e; trace += "e"; }
    const receiver = {
      check: [].some,
      get length() { trace += "l"; return "1"; },
      get 0() { trace += "i"; throw 42; }
    };
    try { receiver.check({}); } catch (e) { borrowed = e; trace += "b"; }
    const items = [1];
    Object.defineProperty(items, "constructor", { get() { trace += "c"; throw 43; } });
    Object.defineProperty(items, "0", { get() { trace += "i"; throw 44; } });
    try { items.map(null); } catch (e) { mapped = e; trace += "m"; }
    const broken = { check: [].every, get length() { trace += "g"; throw 17; } };
    try { broken.check(); } catch (e) { if (e !== 17) throw e; trace += "t"; }
    trace += "!";
    return { trace, first, second, borrowed, mapped };
  }`;
  await split(initializer, 'if (result.trace !== "selbmgt!") throw "wrong order";', async (url) => {
    const { observed } = await import(url);
    assert.equal(observed.trace, "selbmgt!");
    for (const key of ["first", "second", "borrowed", "mapped"]) assert.ok(observed[key] instanceof TypeError, key);
  });
});

test("an uncaught invalid callback prevents graph publication", async () => {
  await split("() => [].every()", "", (url) => assert.rejects(import(url), TypeError), { end: "threw" });
});

test("an object-valued length needs conversion before checking the callback", async () => {
  const initializer = `() => {
    const receiver = { check: [].some, length: { valueOf() { throw 17; } } };
    try { receiver.check(null); } catch (e) { return e; }
  }`;
  await split(
    initializer,
    'if (result !== 17) throw "wrong throw";',
    async (url) => {
      assert.equal((await import(url)).observed, 17);
    },
    { end: "stopped", reason: /primitive length conversion/ }
  );
});
