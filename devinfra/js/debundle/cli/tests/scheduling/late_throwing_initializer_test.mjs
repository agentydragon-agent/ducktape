import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const entry = path.join(import.meta.dirname, "../../fixtures/late_throwing_initializer/entry.mjs");
const runtime = path.join(path.dirname(entry), "runtime.mjs");
const phases = [
  { target: "prepare.mjs", units: [1, 2], importOrder: ["runtime.mjs"] },
  { target: "reader.mjs", units: [3, 4], importOrder: ["prepare.mjs", "runtime.mjs"] },
  { target: "tail.mjs", units: [5], importOrder: ["reader.mjs", "prepare.mjs", "runtime.mjs"] },
];

function split() {
  const root = process.env.TEST_TMPDIR;
  const log = path.join(root, "late-throwing-initializer.json");
  const out = path.join(root, "late-throwing-initializer");
  const request = {
    op: "phases",
    source: "entry.mjs",
    phases,
    imports: {
      "entry.mjs": ["tail.mjs", "reader.mjs", "prepare.mjs", "runtime.mjs"],
      "runtime.mjs": [],
    },
  };
  writeFileSync(log, JSON.stringify([request]));
  const result = spawnSync(process.env.DEBUNDLE, [entry, log, out], { encoding: "utf8" });
  assert.ifError(result.error);
  return { out, status: result.status, stderr: result.stderr, verdict: JSON.parse(result.stdout), request };
}

function observe(file, runtimeFile, shouldThrow) {
  const program = `
const runtime = await import(${JSON.stringify(runtimeFile)});
runtime.setThrowing(${shouldThrow});
try {
  await import(${JSON.stringify(file)});
  runtime.events.push("complete");
} catch (error) {
  runtime.events.push(error?.marker === "decoder failure" ? "same throw" : "other throw");
}
console.log(JSON.stringify(runtime.events));
`;
  const result = spawnSync(process.execPath, ["--input-type=module", "-e", program], { encoding: "utf8" });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout);
}

test("a late opaque initializer stays at its source position across named phases", () => {
  const { out, status, stderr, verdict } = split();
  assert.equal(status, 0, JSON.stringify(verdict) + stderr);
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(observe(entry, runtime, false), ["notify", "decoder:utf-8", "finish:7", "complete"]);
  assert.deepEqual(observe(path.join(out, "entry.mjs"), path.join(out, "runtime.mjs"), false), [
    "notify",
    "decoder:utf-8",
    "finish:7",
    "complete",
  ]);
  assert.deepEqual(observe(entry, runtime, true), ["notify", "decoder:utf-8", "same throw"]);
  assert.deepEqual(observe(path.join(out, "entry.mjs"), path.join(out, "runtime.mjs"), true), [
    "notify",
    "decoder:utf-8",
    "same throw",
  ]);
  assert.match(readFileSync(path.join(out, "reader.mjs"), "utf8"), /new TextDecoder\("utf-8"\)/);
  assert.match(readFileSync(path.join(out, "tail.mjs"), "utf8"), /import ["']\.\/reader\.mjs["']/);
});
