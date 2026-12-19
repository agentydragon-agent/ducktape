import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import path from "node:path";
import { runSplit } from "../operations_ladder/replay.mjs";
import { zodHost } from "./host.mjs";

const entry = path.resolve(process.argv[2]);
const spec = import.meta.dirname;
assert.equal(path.basename(entry), readFileSync(path.join(spec, "js-files.txt"), "utf8").trim());
const verdict = runSplit(zodHost, spec, entry, path.join(process.env.TEST_TMPDIR, "split"), { renames: false });
console.log(
  JSON.stringify({
    status: verdict.status,
    reason: verdict.reason,
    strength: verdict.guarantee,
    reference: verdict.reference?.end,
    normal: verdict.certificateStartup?.candidateCertifiedNormal,
    replay: verdict.certificateStartup?.candidateReplayMatched,
  })
);
assert.equal(verdict.status, "accepted", verdict.reason);
const promises = zodHost.flatMap((flag, i) => (flag === "--host-promise" ? [zodHost[i + 1]] : []));
const { checks, ...trace } = JSON.parse(
  execFileSync(process.env.PROPOSAL, [entry, spec, ...promises], { encoding: "utf8" })
);
console.log(JSON.stringify(trace));
assert.deepEqual(checks, verdict.checks);
assert.equal(verdict.reference.end, "normal");
assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
assert.equal(verdict.guarantee, "all-outcomes");
assert.equal(trace.sameStartupOrder, true);
