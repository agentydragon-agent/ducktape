import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

function move(initializer, expectedEnd, value = "Promise.resolve(42)") {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "promise-resolve-"));
  const entry = path.join(root, "entry.mjs");
  const operation = path.join(root, "move.json");
  const out = path.join(root, "out");
  writeFileSync(path.join(root, "provider.mjs"), `export const p = ${value};`);
  writeFileSync(
    entry,
    `import { p } from "./provider.mjs";
    export const result = (() => { ${initializer} })();
    export { p };`
  );
  writeFileSync(
    operation,
    JSON.stringify([{ source: "entry.mjs", target: "worker.mjs", units: [1], importOrder: ["provider.mjs"] }])
  );
  const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, operation, out], {
    encoding: "utf8",
  });
  assert.ifError(run.error);
  const accepted = expectedEnd === "normal";
  assert.equal(run.status, accepted ? 0 : 1, run.stdout + run.stderr);
  const verdict = JSON.parse(run.stdout);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes", verdict.reason);
  assert.equal(verdict.reference.end, expectedEnd, JSON.stringify(verdict.reference));
  assert.equal(existsSync(out), accepted);
  if (accepted) {
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.deepEqual(verdict.modules.toSorted(), ["entry.mjs", "provider.mjs", "worker.mjs"]);
  } else {
    assert.equal(verdict.status, "rejected");
    assert.equal(verdict.certificateStartup, undefined);
  }
  return { entry, out, verdict };
}

test("Promise.resolve checks the constructor synchronously and returns the imported Promise", async () => {
  const { entry, out } = move(
    `
    let trace = "";
    const other = new Promise(() => {});
    Object.defineProperty(p, "then", { get() { trace += "t"; throw 31; } });
    Object.defineProperty(p, "constructor", { get() {
      trace += "c";
      if (Promise.resolve(other) !== other) throw 32;
      if (trace !== "c") throw 17;
      return Promise;
    } });
    const same = Promise.resolve(p);
    if (same !== p) throw 33;
    trace += "r";
    try { Promise.resolve(p); } catch (error) {
      if (error !== 17) throw error;
      trace += "!";
    }
    Promise.reject(p).catch(() => {});
    if (trace !== "crc!") throw 34;
    return { trace, same };
  `,
    "normal"
  );
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const { p, result } = await import(pathToFileURL(file));
    assert.equal(result.trace, "crc!");
    assert.equal(result.same, p);
  }
});

test("an uncaught constructor getter throw prevents publication", async () => {
  const { entry } = move(
    `
    Object.defineProperty(p, "constructor", { get() { throw 17; } });
    return Promise.resolve(p);
  `,
    "threw"
  );
  await assert.rejects(import(pathToFileURL(entry)), (error) => error === 17);
});

for (const [label, value, constructor] of [
  ["different constructor", "Promise.resolve(42)", "{ value: undefined }"],
  ["prototype lookalike", "Object.create(Object.getPrototypeOf(Promise.resolve(0)))", "{ get() { throw 17; } }"],
]) {
  test(`Promise.resolve requires ordinary resolution for a ${label}`, async () => {
    const { entry, verdict } = move(
      `
      let trace = "";
      Object.defineProperty(p, "constructor", ${constructor});
      Object.defineProperty(p, "then", { get() { trace += "t"; } });
      const resolved = Promise.resolve(p);
      return [resolved === p, trace];
    `,
      "stopped",
      value
    );
    assert.match(verdict.reference.reason, /thenable semantics/);
    assert.deepEqual((await import(pathToFileURL(entry))).result, [false, "t"]);
  });
}
