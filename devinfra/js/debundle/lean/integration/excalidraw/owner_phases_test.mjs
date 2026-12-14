import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { parseModule } from "../../native_js/parse_module.mjs";
import { ownerPhases } from "../../operations/owner_phases.mjs";

// Use the preview only as an ownership inventory. Run the strict CLI
// on the original entry, original deployment and all requested names.
const bundle = process.env.EXCALIDRAW_OUTPUTS.split(" ").find((file) => file.endsWith("/bundle"));
assert(bundle);
const inventory = JSON.parse(readFileSync(process.env.INVENTORY, "utf8"));
assert.equal(inventory.status, "accepted");
assert.equal(inventory.mode, "placement-only");
// Syntactic risk inventory only. Some literal imports can be rebased;
// only the checker decides which units must stay in their original module.
function locationUses(node, uses = new Set()) {
  if (!node || typeof node !== "object") return uses;
  if (node.type === "ImportExpression") uses.add("dynamic");
  if (node.type === "MetaProperty" && node.meta.name === "import") uses.add("meta");
  for (const child of Object.values(node)) locationUses(child, uses);
  return uses;
}

const operations = [];
const bindings = new Map();
const ledger = [];
for (const [source, moves] of Map.groupBy(inventory.moves, (m) => m.source)) {
  const { nodes, runs, operation } = ownerPhases(source, parseModule(path.join(bundle, source)), moves);
  operations.push(operation);
  const unitPath = new Map();
  for (const run of runs) {
    const locations = run.units.flatMap((unit) => {
      const uses = [...locationUses(nodes.get(unit))];
      return uses.length ? [{ unit, uses }] : [];
    });
    ledger.push({ source, ...run, locations });
    for (const u of run.units) unitPath.set(u, run.target);
  }
  const requested = runs.filter((r) => r.owner !== source);
  const direct = requested.filter((r) => r.target === r.owner);
  const count = (rows) => rows.reduce((sum, row) => sum + row.units.length, 0);
  console.log(
    "Phase inventory",
    moves[0].chunk,
    JSON.stringify({
      owners: moves.length,
      splitOwners: moves.filter((m) => requested.filter((r) => r.owner === m.target).length > 1).length,
      locationRuns: ledger.filter((r) => r.source === source && r.locations.length > 0).length,
      units: count(moves),
      direct: count(direct),
      fragments: requested.length - direct.length,
      residual: count(runs) - count(requested),
      residualFragments: runs.filter((r) => r.owner === source && r.target !== source).length,
      phases: operation.phases.length,
    })
  );
  for (const move of moves) {
    const pieces = requested.filter((r) => r.owner === move.target);
    assert.deepEqual(
      pieces.flatMap((r) => r.units),
      move.units.toSorted((a, b) => a - b)
    );
    assert(pieces.some((r) => r.target === move.target && r.units.length > 0));
    const names = new Map();
    bindings.set(move.target, names);
    for (const [ordinal, members] of Object.entries(move.members)) {
      for (const name of Object.keys(members)) names.set(name, unitPath.get(Number(ordinal)));
    }
  }
}
for (const { op, module, binding, to } of inventory.renames) {
  const physical = bindings.get(module).get(binding);
  assert(physical);
  operations.push({ op, module: physical, binding, to });
}
const save = (name, value) => {
  const file = path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, name);
  writeFileSync(file, JSON.stringify(value));
  return file;
};
save("owner-runs.json", ledger);
const log = save("operations.json", operations);
const out = path.join(process.env.TEST_TMPDIR, "phased");
const flags = inventory.hostPromises.filter((p) => p.impliedBy === null).flatMap((p) => ["--host-promise", p.id]);
const deployment = process.env.SPEC_FILES.split(" ").find((p) => p.endsWith("/spec/deployment.json"));
assert(deployment);
const check = spawnSync(
  process.env.OPERATIONS,
  [...flags, "--deployment", deployment, path.join(bundle, "main.js"), log, out],
  { encoding: "utf8", maxBuffer: 1 << 30 }
);
assert.ifError(check.error);
assert.equal(check.signal, null, check.stderr);
const report = JSON.parse(check.stdout);
save("phase-verdict.json", report);
console.log("Phase gate", report.status, report.guarantee, report.reason, report.reference);
assert.equal(report.mode, "certified-startup");
assert.deepEqual(report.deployment, JSON.parse(readFileSync(deployment, "utf8")));
if (check.status === 0) {
  assert.equal(report.guarantee, "all-outcomes");
  assert.equal(report.certificateStartup.candidateCertifiedNormal, true);
} else {
  assert.equal(check.status, 1);
  assert.equal(report.status, "rejected");
  const failure =
    /^operation (\d+): phase (\d+): unit (\d+) uses import\(\) or import\.meta and must stay in its original module$/.exec(
      report.reason
    );
  assert(failure, report.reason);
  const [, operation, phase, unit] = failure.map(Number);
  const { source, phases } = operations[operation - 1];
  const run = ledger.find((r) => r.target === phases[phase - 1].target);
  assert.equal(run.owner, source);
  assert(run.locations.some((x) => x.unit === unit));
  assert(!existsSync(out));
  assert(!report.certificateStartup);
}
