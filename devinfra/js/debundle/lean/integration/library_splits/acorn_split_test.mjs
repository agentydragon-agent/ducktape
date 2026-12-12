import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import path from "node:path";
import { smoke } from "./smoke.mjs";

const input = path.resolve(process.argv[2]);
const spec = path.join(import.meta.dirname, "acorn");
const out = path.join(process.env.TEST_TMPDIR, "split");
const baseline = await smoke("acorn", input);
assert.ok(baseline.ok, baseline.error);

const run = spawnSync(
  process.env.OPERATIONS,
  [
    "--placement-only",
    "--spec-config",
    path.join(spec, "config.yaml"),
    "--modules-root",
    path.join(spec, "modules"),
    "--chunk",
    "main=acorn.mjs",
    input,
    out,
  ],
  { encoding: "utf8" }
);
assert.ifError(run.error);
assert.equal(run.status, 0, run.stdout + run.stderr);

const entry = path.join(out, "acorn.mjs");
const acorn = await import(entry);
const whitespace = await import(path.join(out, "main/whitespace.mjs"));
assert.deepEqual(Object.keys(acorn), Object.keys(await import(input)));
assert.equal(typeof acorn.isNewLine, "function");
assert.equal(acorn.isNewLine, whitespace.isNewLine);
assert.deepEqual(await smoke("acorn", entry), baseline);
