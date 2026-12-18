import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import { test } from "node:test";
import { runSpec } from "./cli_fixture.mjs";

test("align scalar rows on both entrances to the mediated cycle", () => {
  const entry = "mediated.mjs";
  const split = runSpec("realizability_init", {
    entry,
    config: "mediated.yaml",
    ecmascript: true,
    flags: ["--renames=off"],
  });
  const { body, sourceText } = split.ast(entry);
  const [a, b] = body;
  assert.deepEqual(
    [a, b].map((item) => [item.type, item.source.value, item.specifiers.length]),
    [
      ["ImportDeclaration", "./main/state.mjs", 0],
      ["ImportDeclaration", "./main/helpers.mjs", 0],
    ]
  );
  const early = split.out + "-early.mjs";
  writeFileSync(
    early,
    sourceText.slice(0, a.start) +
      sourceText.slice(b.start, b.end) +
      sourceText.slice(a.end, b.start) +
      sourceText.slice(a.start, a.end) +
      sourceText.slice(b.end)
  );
  execFileSync(process.env.CYCLIC_SCALAR, [split.entry, split.out, early], { stdio: "inherit" });
});
