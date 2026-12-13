// The same pinned halves request as source_ownership_test, checked by Operations.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import path from "node:path";
import { topLevelStatements } from "../../frontend/scope_metadata.mjs";
import { parseModule } from "../../native_js/parse_module.mjs";
import { entryGraph, isolatedHost } from "./entry_graph.mjs";
import { exercise, smoke } from "./smoke.mjs";
import { sha256 } from "./source_ownership.mjs";

const source = path.resolve(process.argv[2]);
const library = path.basename(source, ".mjs");
const pin = JSON.parse(readFileSync(new URL("./source_pins.json", import.meta.url)))[library];
const census = JSON.parse(gunzipSync(readFileSync(new URL("./results/full-blocker-census.json.gz", import.meta.url))));
const { placement, specSha256 } = census.placements.find(({ variant, id }) => variant === library && id === "halves");
assert.equal(sha256(JSON.stringify(placement, null, 2)), specSha256);
const { entry, order, modules } = placement;
assert.deepEqual(order, ["m0.mjs"]);
assert.equal(entry, "m1.mjs");
assert.equal(placement.sequential, true);
const [target] = order;

function original(file) {
  const bytes = readFileSync(file);
  assert.equal(sha256(bytes), pin.sha256, "source bytes differ");
  const units = topLevelStatements(parseModule(file));
  assert.equal(units.length, pin.units);
  const recorded = census.sources.find(({ variant, sha256 }) => variant === library && sha256 === pin.sha256);
  assert.deepEqual(
    units.map(({ node, start, end }, ordinal) => ({ ordinal, start, end, type: node.type })),
    recorded.unitOrigins
  );
  return units;
}
const units = original(source);
assert.deepEqual(
  [...modules[target], ...modules[entry]],
  units.map((_, i) => "#" + i)
);
const requested = modules[target].map((selector) => Number(selector.slice(1)));

function split(dir, selection) {
  const file = path.join(process.env.TEST_TMPDIR, dir + ".json");
  const out = path.join(process.env.TEST_TMPDIR, dir);
  writeFileSync(file, JSON.stringify([{ source: entry, target, units: selection }]));
  const flags = library === "semver" ? isolatedHost : ["--host-promise", "ecmascript"];
  const verdict = JSON.parse(execFileSync(process.env.OPERATIONS, [...flags, source, file, out], { encoding: "utf8" }));
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "covered" }]);
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.equal(verdict.source, entry);
  assert.equal(verdict.target, target);
  return out;
}

// Ignore source positions and scope annotations that change on relocation.
// Keep names, operators, literals, declaration kinds and the entry's export list.
function syntax(node) {
  return sha256(
    JSON.stringify(node, (k, v) => (["start", "end", "k", "b", "d", "opaqueCaptures"].includes(k) ? undefined : v))
  );
}
function checkOwners(out) {
  for (const owner of [target, entry]) {
    const nodes = topLevelStatements(parseModule(path.join(out, owner))).map(({ node }) => node);
    if (owner === target) assert.equal(nodes.pop().type, "ExportNamedDeclaration");
    else assert.equal(nodes.shift().type, "ImportDeclaration");
    const expected = modules[owner].map((selector) => syntax(units[Number(selector.slice(1))].node));
    assert.deepEqual(nodes.map(syntax), expected, `wrong assignment: ${owner}`);
  }
}

const out = split("requested", requested);
checkOwners(out);
const baseline = await smoke(library, source);
assert(baseline.ok);
const originalGraph = await entryGraph(source);
const output = path.join(out, entry);
const candidate = await entryGraph(output);
assert.deepEqual([...candidate.modules.keys()], [entry, target]);
assert.deepEqual(Object.keys(candidate.api), Object.keys(originalGraph.api));
for (const graph of [originalGraph, candidate]) assert.deepEqual(exercise(library, graph.api), baseline.value);
assert.deepEqual(await smoke(library, output), baseline);

// A different certified boundary is still the wrong ownership request.
const wrong = split("wrong", requested.slice(0, -1));
assert.throws(() => checkOwners(wrong), /wrong assignment/);
const changed = path.join(process.env.TEST_TMPDIR, "changed.mjs");
writeFileSync(changed, readFileSync(source, "utf8") + "\n");
assert.throws(() => original(changed), /source bytes differ/);
console.log(`${library}: certified ${requested.length} moved and ${modules[entry].length} retained units`);
