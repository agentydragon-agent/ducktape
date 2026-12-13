import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const root = path.join(import.meta.dirname, "fixtures/rename_mode");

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
      cli.refused.map(({ category }) => category),
      mode === "auto" ? ["collision"] : []
    );
    assert.deepEqual(receipt, cli);
    assert.equal(receipt.certificateStartup.candidateCertifiedNormal, true);
    const expected = await import(path.join(root, "entry.mjs"));
    for (const tree of [action, out]) {
      const entry = await import(path.join(tree, "entry.mjs"));
      assert.deepEqual({ ...entry }, { ...expected });
    }
  });
}
