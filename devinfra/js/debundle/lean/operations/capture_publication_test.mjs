import assert from "node:assert/strict";
import { test } from "node:test";
import { runSpec } from "./cli_fixture.mjs";

for (const [entry, snapshot] of [
  ["constant.mjs", 0],
  ["capture.mjs", 3],
  ["write.mjs", 0],
]) {
  const opts = { entry, ecmascript: true, flags: ["--renames=off"] };
  test(entry + ": safe marker crossing publishes the source snapshot", async () => {
    const { importOutput } = runSpec("captures_startup", { ...opts, config: "safe.yaml" });
    assert.equal((await importOutput()).snapshot, snapshot);
  });
  test(entry + ": crossed snapshot never publishes in certified-startup mode", () => {
    // runSpec checks exit status, missing certificate and absence of the output directory.
    const { verdict } = runSpec("captures_startup", { ...opts, config: "unsafe.yaml", expected: 1 });
    if (entry === "constant.mjs") {
      assert.equal(verdict.guarantee, "up-to-stop");
      assert.equal(verdict.reference.end, "normal");
    } else {
      const failure = verdict.refusal.scheduleFailure;
      assert.deepEqual(
        failure.movedUnits.map((u) => u.id),
        [4]
      );
      assert.deepEqual(
        failure.crossedUnits.map((u) => u.id),
        [2, 3]
      );
    }
  });
}
