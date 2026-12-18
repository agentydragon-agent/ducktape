import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

test("publish only the authored tree whose normal machine state contains result 14", async () => {
  const root = path.join(import.meta.dirname, "fixtures/cli/scalar_authored");
  const out = process.env.TEST_TMPDIR;
  execFileSync(process.env.SCALAR_RECEIPT, [root, out], { stdio: "inherit" });
  const entry = await import(pathToFileURL(path.join(out, "emitted/main.mjs")));
  assert.equal(entry.result, 14);
});
