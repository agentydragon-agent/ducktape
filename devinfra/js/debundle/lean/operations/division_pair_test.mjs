import assert from "node:assert/strict";
import { test } from "node:test";
import { runSpec } from "./cli_fixture.mjs";

const exportsBeforeMove = { half: Math.PI / 2, marker: 2 };

test("division by a literal can move ahead of an independent declaration", async () => {
  const { entry, verdict, ast, importOutput } = runSpec("division_pair", { ecmascript: true });
  assert.deepEqual(verdict.modules.sort(), ["entry.mjs", "main/angles.mjs"]);
  assert.deepEqual({ ...(await import(entry)) }, exportsBeforeMove);
  assert.deepEqual({ ...(await importOutput()) }, exportsBeforeMove);
  const locals = ast("main/angles.mjs").body.flatMap((s) => (s.declaration ?? s).declarations ?? []);
  assert.ok(locals.some((d) => d.id.name === "half" && d.init?.operator === "/"));
});

test("moving the same division before its denominator would read an uninitialized binding", async () => {
  const { entry, verdict } = runSpec("division_pair", { entry: "dependent.mjs", ecmascript: true, expected: 1 });
  assert.deepEqual({ ...(await import(entry)) }, exportsBeforeMove);
  assert.equal(verdict.refusal.scheduleFailure.obligationCode, "structural_non_local_allocation");
});
