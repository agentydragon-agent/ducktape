import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import path from "node:path";
import { entryGraph } from "../entry_graph.mjs";

export function runSplit(options, spec, entry, out, { renames = true } = {}) {
  const request = [
    ...options,
    renames ? "--renames=on" : "--renames=off",
    "--spec-config",
    path.join(spec, "config.yaml"),
    "--modules-root",
    path.join(spec, "modules"),
    "--chunk",
    `main=${path.basename(entry)}`,
    entry,
    out,
  ];
  const run = spawnSync(process.env.OPERATIONS, request, { encoding: "utf8" });
  assert.ifError(run.error);
  const verdict = JSON.parse(run.stdout);
  if (verdict.selectorFailure) console.error(JSON.stringify(verdict.selectorFailure, null, 2));
  const rejected = verdict.status === "rejected";
  assert.equal(run.status, rejected ? 1 : 0, verdict.reason ?? run.stderr);
  if (rejected) assert.equal(existsSync(out), false);
  if (process.env.LIBRARY_COMPARISON) {
    const audit = spawnSync(
      process.env.LIBRARY_COMPARISON,
      [entry, spec, renames ? "--renames=on" : "--renames=off", ...options],
      { encoding: "utf8" }
    );
    assert.ifError(audit.error);
    assert.equal(audit.status, 0, audit.stderr);
    const { checks, ...trace } = JSON.parse(audit.stdout);
    console.log(
      "comparison",
      JSON.stringify({
        library: path.basename(spec),
        flags: options,
        renames,
        edits: verdict.renames?.length ?? 0,
        digest: createHash("sha256").update(readFileSync(entry)).digest("hex"),
        ...trace,
      })
    );
    assert.ok(
      trace.phases.every((p) => p.attempts.every((a) => a.agree)),
      "different motion verdicts"
    );
    if (trace.winner === null) {
      assert.equal(verdict.status, "rejected");
      assert.deepEqual(checks, []);
      assert.equal(verdict.certificateStartup, undefined);
      assert.fail("full library unexpectedly refused: " + trace.refusal);
    }
    const { checkTrace, checkMutations } = createRequire(import.meta.url)("../comparison_expectations.cjs");
    checkTrace(path.basename(spec), trace);
    checkMutations(path.basename(spec), trace);
    assert.equal(verdict.status, "accepted", verdict.reason);
    assert.deepEqual(checks, verdict.checks.slice(0, 1));
    assert.ok(verdict.checks.slice(1).every((c) => c.request.op === "rename"));
    assert.equal(trace.startupExact, true);
    assert.deepEqual(trace.source, verdict.reference);
    assert.deepEqual(trace.candidate, trace.source);
    assert.equal(trace.candidate.end, verdict.certificateStartup.end);
    assert.equal(trace.candidate.world, verdict.certificateStartup.world);
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  }
  return verdict;
}

export async function replay(output, name, source, expectedHash, observe, spec, options) {
  // Revisit the spec and the ownership measurement when the input changes.
  assert.equal(createHash("sha256").update(source).digest("hex"), expectedHash, name);
  const dir = path.join(output, name);
  mkdirSync(dir);
  const entry = path.join(dir, "entry.mjs");
  writeFileSync(entry, source);
  const input = await entryGraph(entry);
  const original = observe(input.api);
  const out = path.join(dir, "split");
  const verdict = runSplit(["--host-promise", "ecmascript"], spec, entry, out, options);
  if (verdict.status === "rejected") return { verdict, out };
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  console.log(name, verdict.modules.length, "modules");
  const graph = await entryGraph(path.join(out, "entry.mjs"));
  assert.ok(graph.modules.size > 1, "entry did not load a split");
  assert.deepEqual(observe(graph.api), original);
  return { verdict, out, graph };
}
