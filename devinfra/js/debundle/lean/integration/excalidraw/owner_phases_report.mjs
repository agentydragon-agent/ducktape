import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { locationBatch, phaseGraph } from "../../operations/owner_phases.mjs";

// Use the preview only as an ownership inventory. Run the strict CLI
// on the original entry, original deployment and all requested names.
const bundle = process.env.EXCALIDRAW_OUTPUTS.split(" ").find((file) => file.endsWith("/bundle"));
assert(bundle);
const inventory = JSON.parse(readFileSync(process.env.INVENTORY, "utf8"));
assert.equal(inventory.status, "accepted");
assert.equal(inventory.mode, "placement-only");
const promises = inventory.hostPromises.filter((p) => p.impliedBy === null).map((p) => p.id);
const entry = path.join(bundle, "main.js");
const { batch, plans } = locationBatch(phaseGraph(entry, promises), inventory.moves);

// Reconcile logical ownership with the actual body of each requested
// declaration, including names that landed in a non-primary fragment.
const bySource = new Map(plans.map((p) => [p.source, p]));
const bindings = new Map();
for (const { source, target, units, members } of inventory.moves) {
  const plan = bySource.get(source);
  const pieces = plan.runs.filter((r) => r.owner === target);
  assert.deepEqual(
    pieces.flatMap((r) => r.units.filter((id) => !r.carried.includes(id))),
    units.toSorted((a, b) => a - b)
  );
  const names = new Map();
  for (const [ordinal, group] of Object.entries(members)) {
    for (const name of Object.keys(group)) names.set(name, plan.physical.get(Number(ordinal)));
  }
  bindings.set(target, names);
}
let redirected = 0;
const renames = inventory.renames.map(({ op, module, binding, to }) => {
  const physical = bindings.get(module).get(binding);
  assert(physical);
  if (module !== physical) redirected++;
  return { op, module: physical, binding, to };
});

// Compare the whole request graphs before asking the CLI. This is only
// a schedule diagnostic; it cannot establish linkage or startup safety.
function schedule(imports, bodies) {
  const via = new Map();
  const order = [];
  function visit(name, parent) {
    if (via.has(name)) return;
    via.set(name, parent);
    for (const dep of imports.get(name)) visit(dep, name);
    order.push(...(bodies.get(name) ?? []));
  }
  visit(plans[0].source, null);
  return { via, order };
}
const before = schedule(
  new Map(plans.map((p) => [p.source, p.imports])),
  new Map(plans.map((p) => [p.source, p.units.map((u) => p.source + ":" + u.id)]))
);
const requests = new Map(Object.entries(batch.imports));
for (const move of batch.moves) requests.set(move.target, move.importOrder);
const bodies = new Map();
for (const { source, runs } of plans) {
  for (const run of runs) {
    bodies.set(
      run.target,
      run.units.map((id) => source + ":" + id)
    );
  }
}
const after = schedule(requests, bodies);
const mismatch = before.order.findIndex((u, i) => u !== after.order[i]);

const count = (runs) => runs.reduce((sum, r) => sum + r.units.length, 0);
const carried = (runs) => runs.reduce((sum, r) => sum + r.carried.length, 0);
const ledger = plans.map((plan) => {
  const { source, imports, parents, units, runs, continuation, blockedEntry, splitWrites, conflicts } = plan;
  const requested = runs.filter((r) => r.owner !== source);
  const direct = requested.filter((r) => r.target === r.owner);
  const extra = requested.filter((r) => r.target !== r.owner);
  const residual = runs.filter((r) => r.owner === source && r.target !== source);
  const fixed = runs.filter((r) => r.fixed.length);
  const visited = after.order.filter((key) => key.startsWith(source + ":"));
  const summary = {
    source,
    owners: direct.length,
    splitOwners: new Set(extra.map((r) => r.owner)).size,
    direct: count(direct) - carried(direct),
    namedFragments: extra.length,
    fragmented: count(extra) - carried(extra),
    carried: carried(requested),
    residualFragments: residual.length,
    residualMoved: count(residual),
    retained: units.length - count(requested) - count(residual),
    visited: visited.length,
    inOrder: visited.length === units.length && units.every((u, i) => visited[i] === source + ":" + u.id),
    dependent: units.filter((u) => u.dependent).map((u) => u.id),
    fixed: fixed.map((r) => r.fixed),
    displaced: fixed.filter((r) => r.target !== source).length,
    runsAfterLastFixed: fixed.length ? runs.length - 1 - runs.indexOf(fixed.at(-1)) : 0,
    writes: units.reduce((sum, u) => sum + u.writes.length, 0),
    splitWrites,
    conflicts,
    continuation,
    parents,
    enteredBy: after.via.get(continuation),
    blockedEntry,
  };
  console.log("Location inventory", JSON.stringify(summary));
  return { ...summary, imports, runs };
});
const comparison = {
  inputUnits: before.order.length,
  proposedUnits: after.order.length,
  mismatch,
  expected: before.order[mismatch],
  found: after.order[mismatch],
  moves: batch.moves.length,
  unreachable: [...requests.keys()].filter((name) => !after.via.has(name)),
  renames: renames.length,
  redirected,
};
console.log("Location schedule", JSON.stringify(comparison));
const save = (name, value) => {
  const file = path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, name);
  writeFileSync(file, JSON.stringify(value));
  return file;
};
save("owner-runs.json", { comparison, ledger, via: Object.fromEntries(after.via) });
const log = save("operations.json", [batch, ...renames]);
const out = path.join(process.env.TEST_TMPDIR, "phased");
const flags = promises.flatMap((id) => ["--host-promise", id]);
const deployment = process.env.SPEC_FILES.split(" ").find((p) => p.endsWith("/spec/deployment.json"));
assert(deployment);
const check = spawnSync(process.env.OPERATIONS, [...flags, "--deployment", deployment, entry, log, out], {
  encoding: "utf8",
  maxBuffer: 1 << 30,
});
assert.ifError(check.error);
assert.equal(check.signal, null, check.stderr);
const report = JSON.parse(check.stdout);
save("phase-verdict.json", report);
console.log("Location gate", report.status, report.guarantee, report.reason, report.reference);
assert.equal(report.mode, "certified-startup");
assert.deepEqual(report.deployment, JSON.parse(readFileSync(deployment, "utf8")));
if (check.status === 0) {
  assert.equal(report.guarantee, "all-outcomes");
  assert.equal(report.certificateStartup.candidateCertifiedNormal, true);
} else {
  assert.equal(check.status, 1);
  assert.equal(report.status, "rejected");
  assert(!existsSync(out));
  assert(!report.certificateStartup);
}
