import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, cpSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const original = readFileSync(process.argv[2]);
assert.equal(original.length, 204565);
assert.equal(
  createHash("sha256").update(original).digest("hex"),
  "e2478dfecff35578381298798b067b66c0424057a99c4c6ddddc6f6b2fb45eee"
);
const entry = path.join(process.env.TEST_TMPDIR, "entry.mjs");
const out = path.join(process.env.TEST_TMPDIR, "out");
copyFileSync(process.argv[2], entry);
const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, process.argv[3], out], {
  encoding: "utf8",
  maxBuffer: 32 * 1024 * 1024,
});
assert.ifError(run.error);
const verdict = JSON.parse(run.stdout);
const artifacts = process.env.TEST_UNDECLARED_OUTPUTS_DIR;
if (artifacts) writeFileSync(path.join(artifacts, "strict.json"), run.stdout);
if (verdict.status === "rejected") {
  assert.equal(run.status, 1);
  assert.equal(existsSync(out), false);
  console.error(verdict.reason, verdict.refusal?.reason, JSON.stringify(verdict.reference));
}
assert.equal(run.status, 0, verdict.reason ?? run.stderr);
assert.equal(verdict.status, "accepted");
assert.equal(verdict.mode, "certified-startup");
assert.equal(verdict.guarantee, "all-outcomes");
assert.equal(verdict.reference.end, "normal");
assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
if (artifacts) cpSync(out, path.join(artifacts, "strict-tree"), { recursive: true });

const source = await import(pathToFileURL(entry));
const candidate = await import(pathToFileURL(path.join(out, "entry.mjs")));
assert.deepEqual(Object.keys(candidate), Object.keys(source));
for (const mod of [source, candidate]) {
  assert.equal(mod.Parser.acorn.Position, mod.Position);
  assert.equal(mod.Parser.acorn.SourceLocation, mod.SourceLocation);
  assert.equal(mod.Parser.acorn.getLineInfo, mod.getLineInfo);
  const point = mod.getLineInfo("a\r\nb", 3);
  assert.equal(Object.getPrototypeOf(point), mod.Position.prototype);
  assert.deepEqual([point.line, point.column, point.offset(2).column], [2, 0, 2]);
}
assert.deepEqual(
  JSON.stringify(candidate.parse("a + b", { ecmaVersion: 2024, locations: true })),
  JSON.stringify(source.parse("a + b", { ecmaVersion: 2024, locations: true }))
);
