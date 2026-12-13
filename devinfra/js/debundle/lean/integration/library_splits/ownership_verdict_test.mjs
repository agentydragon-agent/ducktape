import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import path from "node:path";
import { verdict } from "./ownership_verdict.mjs";

const dir = process.env.TEST_TMPDIR;
const file = path.join(dir, "crash.mjs");
const report = path.join(dir, "cycles.json");
const diagnostic = "materialize_logical_modules: chunk main — spec is unrealizable: 1 module-quotient SCC(s)";
const written = [
  { id: 0, modules: ["left", "right"], cut: [{ from: "left", to: "right" }], rejection: "mutual_constraining_cycle" },
];

// Even a matching report and stderr must not mask an abnormal exit.
function child(action) {
  writeFileSync(
    file,
    `
    import { writeFileSync } from "node:fs";
    writeFileSync(process.argv[2], ${JSON.stringify(JSON.stringify(written))});
    console.error(${JSON.stringify(diagnostic)});
    ${action}
  `
  );
  return spawnSync(process.execPath, [file, report], { encoding: "utf8" });
}
const crash = child('process.kill(process.pid, "SIGTERM");');
for (const phase of ["resolution", "run"]) {
  assert.throws(() => verdict(phase, crash, dir), /signal SIGTERM/);
  assert.throws(() => verdict(phase, { ...crash, error: { code: "ETIMEDOUT" } }, dir), /timeout/);
}
assert.throws(() => verdict("run", child("process.exitCode = 101;"), dir), /unexpected exit 101/);
const refused = child("process.exitCode = 1;");
assert.throws(() => verdict("resolution", refused, dir), /unexpected exit 1/);
assert.throws(() => verdict("run", { ...refused, stderr: "panic" }, dir), /unexpected exit 1/);
assert.equal(verdict("run", refused, dir), "cycles");
for (const invalid of ["not json", "[]", "[{}]", JSON.stringify([{ ...written[0], cut: [] }])]) {
  writeFileSync(report, invalid);
  assert.throws(() => verdict("run", refused, dir));
}
