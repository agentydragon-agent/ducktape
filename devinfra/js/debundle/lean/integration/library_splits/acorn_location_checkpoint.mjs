import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";

const [bundle] = process.argv.slice(2);
const bytes = readFileSync(bundle);
assert.equal(bytes.length, 204565);
assert.equal(
  createHash("sha256").update(bytes).digest("hex"),
  "e2478dfecff35578381298798b067b66c0424057a99c4c6ddddc6f6b2fb45eee"
);
execFileSync(process.env.RUNNER, [bundle], { stdio: "inherit" });
