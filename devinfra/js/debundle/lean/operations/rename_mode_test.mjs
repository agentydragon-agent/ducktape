import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const root = path.join(import.meta.dirname, "fixtures/rename_mode");

const deployment = path.join(root, "deployment.json");
const profile = JSON.parse(readFileSync(deployment, "utf8"));
Object.defineProperty(globalThis, "navigator", { value: profile.navigator, configurable: true });

test("deployment replay still requires atomic placement", () => {
  const configured = path.join(process.env.TEST_TMPDIR, "startup.json");
  writeFileSync(configured, JSON.stringify({ ...profile, startup: {} }));
  const out = path.join(process.env.TEST_TMPDIR, "blocked");
  const result = spawnSync(
    process.env.OPERATIONS,
    [
      "--lower-all",
      "--keep-going",
      "--deployment",
      configured,
      "--spec-config",
      path.join(root, "config.yaml"),
      "--modules-root",
      path.join(root, "modules"),
      "--chunk",
      "main=entry.mjs",
      path.join(root, "entry.mjs"),
      out,
    ],
    { encoding: "utf8" }
  );
  assert.equal(result.status, 1, result.stdout + result.stderr);
  const verdict = JSON.parse(result.stdout);
  assert.match(verdict.reason, /deployment startup requires .*atomic authored placement/);
  assert.equal(verdict.certificateStartup, undefined);
  assert.equal(verdict.unsafeNameChanges, undefined);
  assert.equal(existsSync(out), false);
});

for (const mode of ["auto", "off"]) {
  test("keep-going renames agree through Bazel and the CLI: " + mode, async () => {
    const action = path.join(import.meta.dirname, "rename_" + mode);
    const receipt = JSON.parse(readFileSync(action + ".json", "utf8"));
    const out = path.join(process.env.TEST_TMPDIR, mode);
    const flags = mode === "auto" ? [] : ["--renames=off"];
    const run = spawnSync(
      process.env.OPERATIONS,
      [
        ...flags,
        "--keep-going",
        "--deployment",
        deployment,
        "--spec-config",
        path.join(root, "config.yaml"),
        "--modules-root",
        path.join(root, "modules"),
        "--chunk",
        "main=entry.mjs",
        path.join(root, "entry.mjs"),
        out,
      ],
      { encoding: "utf8" }
    );
    assert.equal(run.status, mode === "auto" ? 2 : 0, run.stdout + run.stderr);
    const cli = JSON.parse(run.stdout);
    assert.equal(cli.renameMembers, mode === "auto");
    assert.deepEqual(
      cli.refused.map(({ operation, category, request }) => [operation, category, request.binding]),
      mode === "auto"
        ? [
            [2, "collision", "answer"],
            [3, "observable-name", "handler"],
          ]
        : []
    );
    assert.deepEqual(receipt, cli);
    assert.deepEqual(receipt.accepted, [1]);
    assert.deepEqual(receipt.checks[0].ids, [1]);
    assert.deepEqual(receipt.deployment, profile);
    assert.equal(receipt.unsafeNameChanges, undefined);
    assert.equal(receipt.certificateStartup.world, "deployment");
    assert.equal(receipt.certificateStartup.candidateCertifiedNormal, true);
    const expected = await import(path.join(root, "entry.mjs"));
    for (const tree of [action, out]) {
      const entry = await import(path.join(tree, "entry.mjs"));
      assert.deepEqual(Object.keys(entry), Object.keys(expected));
      assert.equal(entry.answer, expected.answer);
      assert.equal(entry.occupied, expected.occupied);
      assert.equal(entry.handler.name, "handler");
      assert.equal(entry.handler(), 42);
    }
  });
}
