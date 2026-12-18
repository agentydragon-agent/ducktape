import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";

const bytes = readFileSync(process.argv[2]);
assert.equal(
  createHash("sha256").update(bytes).digest("hex"),
  "e83f97abe065db9490ba5abfffded254f0cac0b83a3a04f68bc1c0e9997c1168"
);
const name = readFileSync(path.join(import.meta.dirname, "js-files.txt"), "utf8").trim();
const entry = path.join(mkdtempSync(path.join(process.env.TEST_TMPDIR, "colord-")), name);
writeFileSync(entry, bytes);
const row = JSON.parse(
  execFileSync(
    process.env.LIBRARY_ATTEMPT,
    [entry, import.meta.dirname, "--renames=off", "--host-promise=ecmascript"],
    { encoding: "utf8" }
  )
);
console.log(row);
assert.equal(row.legacy, "all-outcomes");
assert.equal(row.scalar, "all-outcomes");
assert.equal(row.retain, false);
assert.notEqual(row.firstMoved, null);
assert.ok(row.moves > 0 && row.sourceRows === row.targetRows);
