import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, readFileSync, readdirSync } from "node:fs";
import path from "node:path";

const [bundle, recipe] = process.argv.slice(2);
const bytes = readFileSync(bundle);
assert.equal(bytes.length, 204565);
assert.equal(
  createHash("sha256").update(bytes).digest("hex"),
  "e2478dfecff35578381298798b067b66c0424057a99c4c6ddddc6f6b2fb45eee"
);
const entry = path.join(process.env.TEST_TMPDIR, "entry.mjs");
const out = path.join(process.env.TEST_TMPDIR, "out");
copyFileSync(bundle, entry);
const verdict = JSON.parse(
  execFileSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, recipe, out], {
    maxBuffer: 32 * 1024 * 1024,
  })
);
assert.equal(verdict.status, "accepted");
assert.equal(verdict.mode, "certified-startup");
assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
assert.deepEqual(readdirSync(out).sort(), ["entry.mjs", "location.mjs", "setup.mjs", "whitespace.mjs"]);
execFileSync(process.env.RUNNER, [entry, out, recipe], { stdio: "inherit" });
