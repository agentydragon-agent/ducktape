import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";
import { zodHost } from "./host.mjs";

const entry = path.resolve(process.argv[2]);
assert.equal(path.basename(entry), readFileSync(path.join(import.meta.dirname, "js-files.txt"), "utf8").trim());
const bytes = readFileSync(entry);
console.log({ bytes: bytes.length, sha256: createHash("sha256").update(bytes).digest("hex"), flags: zodHost });
// Only --host-promise values enter GraphState.init. Reference-world flags
// select the later startup evaluator in the full split test.
const promises = zodHost.flatMap((flag, i) => (flag === "--host-promise" ? [zodHost[i + 1]] : []));
const row = JSON.parse(
  execFileSync(process.env.ZOD_ATTEMPT, [entry, import.meta.dirname, ...promises], { encoding: "utf8" })
);
console.log(JSON.stringify(row));
assert.equal(row.retain, false);
assert.ok(row.moves > 0);
