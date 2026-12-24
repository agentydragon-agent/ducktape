import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdtempSync, readFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const flag = "--static-import-meta-resolve";
const fixture = path.resolve(import.meta.dirname, "../../fixtures/cli/static_import_meta_resolve");

function run(entry, flags, expectedStatus) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "static-import-meta-resolve-"));
  let source = path.join(fixture, entry);
  if (entry.endsWith(".mjs") && !existsSync(source)) {
    source = path.join(root, entry);
    copyFileSync(path.join(fixture, entry + ".txt"), source);
  }
  const out = path.join(root, "out");
  const result = spawnSync(
    process.env.DEBUNDLE,
    [
      "--equivalence-only",
      "--lower-all",
      ...flags,
      "--spec-config",
      path.join(fixture, "config.yaml"),
      "--modules-root",
      path.join(fixture, "modules"),
      "--chunk",
      `main=${entry}`,
      source,
      out,
    ],
    { encoding: "utf8" }
  );
  assert.ifError(result.error);
  const verdict = JSON.parse(result.stdout);
  assert.equal(
    result.status,
    expectedStatus,
    JSON.stringify({ status: verdict.status, reason: verdict.reason, refusal: verdict.refusal }, null, 2) +
      result.stderr
  );
  return { out, verdict };
}

async function observe(api) {
  const NativeURL = URL;
  const calls = [];
  globalThis.URL = class RecordingURL extends NativeURL {
    constructor(input, base) {
      calls.push([input, base]);
      super(input, base);
    }
  };
  try {
    const result = await api.load();
    return { result, calls };
  } finally {
    globalThis.URL = NativeURL;
  }
}

test("opt-in relocation preserves nested literal import and original URL constructor argument", async () => {
  const original = await observe(await import(pathToFileURL(path.join(fixture, "entry.mjs")).href));
  const { out, verdict } = run("entry.mjs", [flag, "--renames=off"], 0);
  assert.equal(verdict.staticImportMetaResolve, true);
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.agreement, "all-budget-runs");
  assert.ok(verdict.modules.includes("main/location.mjs"), JSON.stringify(verdict.modules));
  const moved = readFileSync(path.join(out, "main/location.mjs"), "utf8");
  assert.match(moved, /import\.meta\.resolve\(/);
  assert.doesNotMatch(moved, /import\.meta\.url/);
  copyFileSync(
    path.resolve(import.meta.dirname, "../../fixtures/cli/static_import_meta_resolve/child.mjs"),
    path.join(out, "child.mjs")
  );
  const emitted = await observe(await import(pathToFileURL(path.join(out, "entry.mjs")).href));
  assert.deepEqual(emitted.result, original.result);
  assert.equal(original.calls.length, 1);
  assert.equal(emitted.calls.length, 1);
  assert.equal(original.calls[0][0], "./child.mjs");
  assert.equal(emitted.calls[0][0], "./child.mjs");
});

test("without the opt-in, moving a direct import.meta.url read is refused", () => {
  const { verdict } = run("entry.mjs", [], 1);
  assert.equal(verdict.status, "rejected");
});

for (const entry of ["entry-mutation.mjs", "entry-escape.mjs", "entry-computed.mjs", "entry-invalid.mjs"]) {
  test(`opt-in refuses unsealed or unsupported import.meta syntax in ${entry}`, () => {
    const { verdict } = run(entry, [flag, "--renames=off"], 1);
    assert.equal(verdict.status, "rejected");
    assert.doesNotMatch(verdict.reason, /equivalence-only requires atomic file output/);
  });
}
