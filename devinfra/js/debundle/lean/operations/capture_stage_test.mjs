import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { pathToFileURL } from "node:url";

const root = mkdtempSync(path.join(os.tmpdir(), "capture-stage-"));
try {
  const fixture = path.join(import.meta.dirname, "fixtures/cli/captures_startup");
  execFileSync(process.env.CAPTURE_STAGE, [fixture, root], { stdio: "inherit" });
  for (const [entry, expected] of [
    ["constant.mjs", [0, 0, 1, 42]],
    ["capture.mjs", [3, 3, 1, 3]],
    ["write.mjs", [1, 0, 1, 42]],
  ]) {
    const { calls, snapshot, marker, answer } = await import(pathToFileURL(path.join(root, entry, entry)));
    assert.deepEqual([calls, snapshot, marker, answer], expected, entry);
  }
} finally {
  rmSync(root, { recursive: true, force: true });
}
