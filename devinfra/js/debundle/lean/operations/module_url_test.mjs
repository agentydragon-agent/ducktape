import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { certifyMove, refuseMove, stageMove } from "./check_move.mjs";

const fixture = path.join(import.meta.dirname, "fixtures/module_url");
const tmp = process.env.TEST_TMPDIR;

test("certify a changed scope around a pinned URL and a nested reader", async () => {
  const source = `
    const seed = 40;
    let version = 0;
    try { throw seed; } catch (value) { version = value; } finally { version += 2; }
    export default { version, url: import.meta.url };
    export function reader() { return () => import.meta.url; }
  `;
  const { entry, operation, out } = stageMove(source, [0, 1, 2]);
  const verdict = certifyMove(entry, operation, out);
  assert.deepEqual(verdict.modules.toSorted(), ["entry.mjs", "moved.mjs"]);
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const url = pathToFileURL(file).href;
    const api = await import(url);
    assert.deepEqual(api.default, { version: 42, url });
    assert.equal(api.reader()(), url);
  }

  assert.equal(
    refuseMove(source, [3]).refusal.reason,
    "default export expression at unit 3 must stay in its original module"
  );
  for (const flags of [[], ["--host-promise", "import-meta-absent-env"]]) {
    assert.equal(
      refuseMove(source, [4], flags).refusal.reason,
      "unit 4 uses import() or import.meta and must stay in its original module"
    );
  }
});

function split(operations, out) {
  return spawnSync(process.env.OPERATIONS, ["--placement-only", path.join(fixture, "entry.mjs"), operations, out], {
    encoding: "utf8",
  });
}

function observe(tree) {
  const probe = `
    globalThis.URL = class {
      constructor(specifier, base) {
        this.href = base.slice(base.lastIndexOf("/") + 1);
      }
    };
    const entry = await import(process.argv[1]);
    const before = await entry.locate();
    entry.setBase("https://example.invalid/custom.mjs");
    console.log(JSON.stringify([entry.asset, entry.mirror, entry.cdn, entry.sibling, before, await entry.locate(), entry.limit]));
  `;
  const url = pathToFileURL(path.join(tree, "entry.mjs")).href;
  return JSON.parse(execFileSync(process.execPath, ["--input-type=module", "-e", probe, url], { encoding: "utf8" }));
}

test("moving a constant preserves the base passed to the current URL constructor", () => {
  const out = path.join(tmp, "split");
  const result = split(path.join(fixture, "operations.json"), out);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(JSON.parse(result.stdout).modules.toSorted(), ["constants.mjs", "entry.mjs"]);
  const original = observe(fixture);
  assert.deepEqual(original, ["entry.mjs", "entry.mjs", "entry.mjs", "entry.mjs", "entry.mjs", "custom.mjs", 3]);
  assert.deepEqual(observe(out), original);
});

for (const [unit, reader] of ["path-absolute", "absolute", "scheme-relative", "deferred", "relative"].entries()) {
  test(`refuse to relocate the ${reader} URL reader before publication`, () => {
    const operations = path.join(tmp, `${reader}.json`);
    const out = path.join(tmp, `refused-${reader}`);
    writeFileSync(operations, JSON.stringify([{ source: "entry.mjs", target: "assets/urls.mjs", units: [unit] }]));
    const result = split(operations, out);
    assert.equal(result.status, 1, result.stdout + result.stderr);
    assert.equal(
      JSON.parse(result.stdout).refusal.reason,
      `unit ${unit} uses import() or import.meta and must stay in its original module`
    );
    assert.equal(existsSync(out), false);
  });
}
