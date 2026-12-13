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
    for (const [dir, report] of [
      [action, receipt],
      [out, verdict],
    ]) {
      const declaration = generated(dir).match(/\bconst\s+(answer|readableAnswer)\b/);
      assert.ok(declaration);
      assert.equal(report.renameMembers, declaration[1] === "readableAnswer", "mode disagrees with generated binding");
      assert.equal(report.renameMembers, renamed);
    }
    assert.deepEqual(receipt, verdict);
    if (name === "strict" || name === "keep") {
      const auto = run(name + "-auto", [...flags, "--renames=auto"]);
      assert.equal(auto.status, 0, JSON.stringify(auto.verdict));
      assert.deepEqual(auto.verdict, receipt);
      assert.equal(generated(auto.out), generated(action));
    }
    if (flags.includes("--placement-only")) {
      assert.equal(receipt.mode, "placement-only");
      assert.equal(receipt.certificateStartup, undefined);
    } else {
      assert.equal(receipt.certificateStartup.candidateCertifiedNormal, true);
    }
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
  const strict = run("refused", ["--frame-map", "--renames=on"], input);
  assert.equal(strict.status, 1);
  assert.equal(strict.verdict.status, "rejected");
  assert.equal(strict.verdict.renameMembers, true);
  assert.equal(strict.verdict.certificateStartup, undefined);
  assert.equal(strict.verdict.frameMap, undefined);
  assert.match(strict.verdict.reason, /readableAnswer.*already names/);
  assert.equal(existsSync(strict.out), false);
  const partial = run("partial", ["--renames=auto", "--keep-going"], input);
  assert.equal(partial.status, 2);
  assert.equal(partial.verdict.renameMembers, true);
  assert.equal(partial.verdict.refused[0].category, "collision");
  assert.match(generated(partial.out), /\bconst\s+answer\b/);
});

test("invalid rename modes are rejected", () => {
  const { status, verdict, out } = run("invalid", ["--renames=invalid"]);
  assert.equal(status, 1);
  assert.equal(Object.hasOwn(verdict, "renameMembers"), false);
  assert.match(verdict.reason, /expected --renames/);
  assert.equal(existsSync(out), false);
});

test("an invalid deployment reports the resolved mode without publishing", () => {
  const file = path.join(process.env.TEST_TMPDIR, "invalid.json");
  writeFileSync(file, JSON.stringify({ version: 1, profile: "invalid" }));
  const { status, verdict, out } = run("deployment", ["--deployment", file]);
  assert.equal(status, 1);
  assert.match(verdict.reason, /unsupported deployment.profile/);
  assert.equal(verdict.renameMembers, false);
  assert.equal(verdict.certificateStartup, undefined);
  assert.equal(existsSync(out), false);
});
