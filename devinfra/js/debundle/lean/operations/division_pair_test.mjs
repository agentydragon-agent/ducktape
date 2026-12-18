import assert from "node:assert/strict";
import { test } from "node:test";
import { runSpec } from "./cli_fixture.mjs";

for (const entry of [
  "entry.mjs",
  "reciprocal.mjs",
  "sum_over_pi.mjs",
  "branch_over_pi.mjs",
  "division_in_branch.mjs",
]) {
  test(`extracts the original initializer in ${entry}`, async () => {
    const { entry: source, verdict, ast, importOutput } = runSpec("division_pair", { entry, ecmascript: true });
    assert.deepEqual(verdict.modules.sort(), [entry, "main/angles.mjs"].sort());
    const locals = ast("main/angles.mjs").body.flatMap((s) => (s.declaration ?? s).declarations ?? []);
    const init = locals.find((d) => d.id.name === "half")?.init;
    assert.equal((init?.alternate ?? init)?.operator, "/");
    assert.deepEqual({ ...(await importOutput()) }, { ...(await import(source)) });
  });
}

// Both denominators depend on an earlier initializer: marker directly or the local Math object.
for (const [entry, half] of Object.entries({ "dependent.mjs": Math.PI / 2, "stale.mjs": 0.5 })) {
  test(`refuse to move the division ahead of its denominator in ${entry}`, async () => {
    const { entry: source, verdict } = runSpec("division_pair", { entry, ecmascript: true, expected: 1 });
    assert.deepEqual({ ...(await import(source)) }, { half, marker: 2 });
    assert.match(verdict.reason, /cannot exchange|import cycle|initializ/i);
  });
}
