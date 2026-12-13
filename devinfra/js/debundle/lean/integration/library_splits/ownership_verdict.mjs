import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";

const cycleKinds = new Set(["mutual_constraining_cycle", "esm_evaluation_tdz", "tdz_after_collapsing_pass_one"]);
const strings = (values) =>
  Array.isArray(values) && values.every((value) => typeof value === "string" && value.length > 0);

function cycle(row, index) {
  assert.equal(row.id, index);
  assert(cycleKinds.has(row.rejection));
  assert(strings(row.modules) && new Set(row.modules).size >= 2);
  assert(Array.isArray(row.cut) && row.cut.length > 0);
  for (const { from, to } of row.cut) assert(row.modules.includes(from) && row.modules.includes(to) && from !== to);
}

function conflict({ members, claims, causes }) {
  assert(strings(members) && members.every((id) => /^unit:\d+$/.test(id)));
  assert(Array.isArray(claims) && new Set(claims.map((c) => c.module)).size >= 2);
  for (const claim of claims) {
    assert(members.includes(claim.source_unit));
    assert(typeof claim.module === "string" && claim.module.length > 0);
    assert(strings(claim.binding_names));
  }
  assert(Array.isArray(causes) && causes.length > 0);
}

// Only the gate's own exit, diagnostic and matching nonempty wire report are a refusal.
// A timeout can also carry a signal. Check the spawn error first.
export function verdict(phase, result, reports) {
  const { error, signal, status, stderr } = result;
  if (error?.code === "ETIMEDOUT") throw new Error(`${phase} timeout`, { cause: error });
  if (error) throw error;
  if (signal) throw new Error(`${phase} signal ${signal}`);
  if (status === 0) return null;
  if (phase === "run" && status === 1) {
    const gates = [
      [
        "cycles",
        /materialize_logical_modules: chunk main — spec is unrealizable: (\d+) module-quotient SCC\(s\)/,
        cycle,
      ],
      [
        "atomic_group_conflicts",
        /materialize_logical_modules: chunk main has (\d+) atomic-group conflict\(s\)/,
        conflict,
      ],
    ];
    for (const [name, diagnostic, validate] of gates) {
      const match = diagnostic.exec(stderr);
      if (!match) continue;
      const rows = JSON.parse(readFileSync(path.join(reports, name + ".json"), "utf8"));
      assert(Array.isArray(rows) && rows.length > 0 && rows.length === Number(match[1]), `invalid ${name} report`);
      rows.forEach(validate);
      return name;
    }
  }
  throw new Error(`${phase} unexpected exit ${status}: ${stderr}`);
}
