import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readdirSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "offer-"));
execFileSync(process.env.OFFER_DISK, [root], { stdio: "inherit" });
assert.deepEqual(readdirSync(root).sort(), ["plain", "retained"]);
for (const [name, expected] of [
  ["plain", 7],
  ["retained", Object.defineProperty],
]) {
  const dir = path.join(root, name);
  assert.deepEqual(readdirSync(dir).sort(), ["alias.mjs", "entry.mjs", "key.mjs", "table.mjs"]);
  const api = await import(pathToFileURL(path.join(dir, "entry.mjs")));
  assert.deepEqual({ ...api }, { pair: [true, expected] });
}
