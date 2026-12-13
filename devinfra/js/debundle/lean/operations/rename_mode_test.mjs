import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const root = path.join(import.meta.dirname, "fixtures/rename_mode");
const source = path.join(root, "entry.mjs");

function run(name, flags, input = source) {
  const out = path.join(process.env.TEST_TMPDIR, name);
  const result = spawnSync(
    process.env.OPERATIONS,
    [
      ...flags,
      "--spec-config",
      path.join(root, "config.yaml"),
      "--modules-root",
      path.join(root, "modules"),
      "--chunk",
      "main=entry.mjs",
      input,
      out,
    ],
    { encoding: "utf8" }
  );
  assert.ifError(result.error);
  assert.equal(result.signal, null, result.stderr);
  return { out, status: result.status, verdict: JSON.parse(result.stdout) };
}

const generated = (dir) => readFileSync(path.join(dir, "main/answer.mjs"), "utf8");

for (const [name, flags, renamed] of [
  ["strict", [], false],
  ["strict_on", ["--renames=on"], true],
  ["strict_off", ["--renames=off"], false],
  ["keep", ["--keep-going"], true],
  ["keep_on", ["--keep-going", "--renames=on"], true],
  ["keep_off", ["--keep-going", "--renames=off"], false],
  ["placement", ["--placement-only"], false],
  ["placement_keep", ["--placement-only", "--keep-going"], true],
]) {
  test("Bazel and CLI generate the same binding: " + name, async () => {
    const action = path.join(import.meta.dirname, "rename_" + name);
    const receipt = JSON.parse(readFileSync(action + ".json", "utf8"));
    const { out, status, verdict } = run(name, flags);
    assert.equal(status, 0, JSON.stringify(verdict));
    assert.equal(verdict.status, "accepted");
    assert.deepEqual(receipt, verdict);
    if (flags.includes("--placement-only")) {
      assert.equal(receipt.mode, "placement-only");
      assert.equal(receipt.certificateStartup, undefined);
    } else {
      assert.equal(receipt.certificateStartup.candidateCertifiedNormal, true);
    }
    assert.match(generated(out), renamed ? /\bconst\s+readableAnswer\b/ : /\bconst\s+answer\b/);
    assert.equal(generated(action), generated(out));
    const expected = await import(source);
    for (const dir of [action, out]) {
      const entry = await import(path.join(dir, "entry.mjs"));
      assert.deepEqual({ ...entry }, { ...expected });
    }
  });
}

test("a collision fails strict renaming but keep-going still publishes the move", () => {
  const dir = path.join(process.env.TEST_TMPDIR, "collision");
  mkdirSync(dir);
  const input = path.join(dir, "entry.mjs");
  writeFileSync(input, readFileSync(source, "utf8").replaceAll("occupied", "readableAnswer"));
  const strict = run("refused", ["--renames=on"], input);
  assert.equal(strict.status, 1);
  assert.match(strict.verdict.reason, /readableAnswer.*already names/);
  assert.equal(existsSync(strict.out), false);
  const partial = run("partial", ["--renames=auto", "--keep-going"], input);
  assert.equal(partial.status, 2);
  assert.equal(partial.verdict.refused[0].category, "collision");
  assert.match(generated(partial.out), /\bconst\s+answer\b/);
});

test("invalid rename modes are rejected", () => {
  const { status, verdict, out } = run("invalid", ["--renames=invalid"]);
  assert.equal(status, 1);
  assert.match(verdict.reason, /expected --renames/);
  assert.equal(existsSync(out), false);
});
