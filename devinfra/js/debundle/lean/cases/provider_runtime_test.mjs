import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";

// Exercise the original cross-file import directly. The former assertion was
// about an emitted split that this CLI no longer constructs.
const run = spawnSync(process.execPath, [process.env.PROVIDER_ENTRY], {
  encoding: "utf8",
});
assert.equal(run.status, 0, run.stderr);
assert.equal(run.stdout, "a:b\n");
