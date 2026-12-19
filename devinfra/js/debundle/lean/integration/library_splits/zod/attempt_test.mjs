import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";
import { zodHost } from "./host.mjs";

const entry = path.resolve(process.argv[2]);
assert.equal(path.basename(entry), readFileSync(path.join(import.meta.dirname, "js-files.txt"), "utf8").trim());
const bytes = readFileSync(entry);
assert.equal(bytes.length, 462048);
assert.equal(
  createHash("sha256").update(bytes).digest("hex"),
  "f0fb4c3ef54c834dae1caf457473e8c4fbd3626f6ebec5b93f6fe4d6f44ad165"
);
// Only --host-promise values enter GraphState.init. Reference-world flags
// select the later startup evaluator in the full split test.
const promises = zodHost.flatMap((flag, i) => (flag === "--host-promise" ? [zodHost[i + 1]] : []));
const row = JSON.parse(
  execFileSync(process.env.ZOD_ATTEMPT, [entry, import.meta.dirname, ...promises], { encoding: "utf8" })
);
console.log(JSON.stringify(row));
assert.equal(row.retain, false);
assert.equal(row.moves, 97);
assert.equal(row.sameOrder, false);
assert.deepEqual([row.sourceRows, row.targetRows], [1070, 1070]);
assert.match(
  row.legacy,
  /cannot exchange units 7 and 8; unit 9 may throw ahead of units it follows in the source, including unit 3/
);
assert.equal(row.scalar, "conflicting schedule");
assert.deepEqual(row.retry, { sameEvalOrder: true });
assert.deepEqual(
  row.legacyNamed.map((u) => u.id),
  [7, 8, 9, 3]
);
const source = bytes.toString("utf8");
function checkBarrier(which, id, span, owner, position, statement) {
  const { barrier, occurrence } = row.firstConflict[which];
  assert.equal(barrier, true);
  assert.deepEqual(occurrence, {
    from: path.basename(entry),
    id,
    ordinal: id,
    sourcePosition: id,
    span,
    targetPosition: position,
    to: owner,
  });
  assert.equal(source.slice(...span), statement);
}
checkBarrier("earlier", 2, [93, 103], "main/index.mjs", 1068, "var Sp={};");
checkBarrier("current", 4, [4329, 4339], "main/v4/classic/external.mjs", 1066, "var Md={};");
