import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { gunzipSync } from "node:zlib";
import path from "node:path";
import { topLevelStatements } from "../../frontend/scope_metadata.mjs";
import { parseModule } from "../../native_js/parse_module.mjs";
import { bindingReferences, diagnoseOwners } from "./owner_witness.mjs";
import { entryGraph, isolatedHost } from "./entry_graph.mjs";
import { exercise, smoke } from "./smoke.mjs";
import { attribute, composeAcorn, requestedOwners, sourceFilePlacement, sha256 } from "./source_ownership.mjs";

const source = path.resolve(process.argv[2]);
const library = path.basename(source, ".mjs");
const json = (file) => JSON.parse(readFileSync(file));
const pin = json(new URL("./source_pins.json", import.meta.url))[library];
const parsed = parseModule(source);
const units = topLevelStatements(parsed);
assert.equal(sha256(parsed.sourceText), pin.sha256);
assert.equal(units.length, pin.units);
const prefix = source.slice(0, -4);
const map = json(prefix + ".map");
const compose =
  library === "acorn"
    ? composeAcorn(
        map.sourcesContent[0],
        JSON.parse(gunzipSync(readFileSync(new URL("./results/acorn-8.19.0-rollup-map.json.gz", import.meta.url))))
      )
    : null;
const { rows } = attribute(
  library,
  parsed.sourceText,
  units,
  map,
  json(prefix + ".meta.json"),
  compose ? (_, point) => compose(point) : undefined
);
const original = sourceFilePlacement(rows);
const { entry } = original;
assert.equal(
  sha256(JSON.stringify(original, null, 2)),
  {
    acorn: "ebb7a578fe1c85d25cdd74039ae5bb88942782e85339670d77a11933eede8052",
    semver: "a27fd1adcdf0e536a4f25368b06ac30b1c469d0a232ef2ef72c3956be8260e3e",
  }[library]
);
const references = bindingReferences(units);
const temp = process.env.TEST_TMPDIR;
const input = path.join(temp, entry);
writeFileSync(input, parsed.sourceText);
const flags = library === "semver" ? isolatedHost : ["--host-promise", "ecmascript"];

// Keep the entry's full declared order, including side-effect-only dependencies.
// Cross-owner references specify which providers each moved module must import.
function run(label, placement) {
  const { order, modules } = placement;
  const owners = requestedOwners(placement, rows);
  const edges = references
    .map(({ use, name, definition }) => ({ from: owners.get(use), to: owners.get(definition), use, name, definition }))
    .filter((e) => e.from !== e.to);
  const moves = order.map((target) => ({
    source: entry,
    target,
    units: modules[target].map((s) => Number(s.slice(1))),
    importOrder: [...order, entry].filter((dep) => edges.some((e) => e.from === target && e.to === dep)),
  }));
  const request = [{ op: "batch", imports: { [entry]: order }, moves }];
  const file = path.join(temp, label + ".json");
  writeFileSync(file, JSON.stringify(request));
  const out = path.join(temp, label);
  const result = spawnSync(process.env.OPERATIONS, [...flags, input, file, out], { encoding: "utf8" });
  assert.ifError(result.error);
  assert.equal(result.signal, null);
  const verdict = JSON.parse(result.stdout);
  assert.equal(verdict.mode, "certified-startup");
  const imports = new Map([[entry, order], ...moves.map((m) => [m.target, m.importOrder])]);
  const diagnostic = diagnoseOwners(imports, edges, owners, verdict);
  const evidence = { placement, request, edges, verdict, diagnostic };
  writeFileSync(path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, label + ".json"), JSON.stringify(evidence, null, 2));
  return { status: result.status, verdict, imports, edges, out, diagnostic };
}

function refused({ status, verdict, out, diagnostic }) {
  assert.equal(status, 1);
  assert.equal(verdict.status, "rejected");
  assert(!existsSync(out));
  const { exchange, witness } = diagnostic;
  assert(witness, verdict.reason);
  assert.match(verdict.reason, new RegExp("unit " + exchange[1] + " may throw"));
  const label = path.basename(out);
  console.log(
    label,
    exchange,
    witness.map((e) => e.label)
  );
  writeFileSync(
    path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, label + "-cycle.json"),
    JSON.stringify(witness, null, 2)
  );
  return witness;
}

function together(placement, group) {
  const next = structuredClone(placement);
  const [first, ...rest] = group;
  for (const name of rest) {
    next.modules[first].push(...next.modules[name]);
    delete next.modules[name];
  }
  next.modules[first].sort((a, b) => Number(a.slice(1)) - Number(b.slice(1)));
  next.order = next.order.filter((owner) => !rest.includes(owner));
  return next;
}

function collapse(placement, cycles) {
  for (const group of cycles) {
    const start = placement.order.indexOf(group[0]);
    assert(start >= 0);
    assert.deepEqual(placement.order.slice(start, start + group.length), group, "non-contiguous component");
    placement = together(placement, group);
  }
  return placement;
}

const requested = run("source-files", original);
if (library === "semver") {
  const cycle = refused(requested);
  assert.equal(cycle[0].kind, "declared-order");
  assert.equal(cycle[1].kind, "binding");
  // All retained initializers before the first source-owned unit would run
  // after that unit if left in the entry. Hoist the whole prefix in source
  // order, including providers used only by the other helpers.
  const divided = structuredClone(original);
  const retained = divided.modules[entry];
  const firstMoved = units.findIndex((_, i) => !retained.includes("#" + i));
  assert.deepEqual(requested.diagnostic.exchange, [firstMoved - 1, firstMoved]);
  const helpers = retained.splice(0, firstMoved);
  assert(helpers.includes("#" + cycle[1].definition));
  divided.modules["runtime.mjs"] = helpers;
  divided.order.unshift("runtime.mjs");
  const separated = run("runtime-first", divided);
  assert(refused(separated).every((e) => e.kind === "binding"));
  const acyclic = collapse(divided, separated.diagnostic.cycles);
  const checked = run("acyclic", acyclic);
  const readback = await accepted(acyclic, checked);

  // Contract the endpoints of a consecutive dependency chain C -> B -> A.
  // This creates a new A/C -> B -> A/C cycle using only real references.
  const order = acyclic.order;
  const depends = (i, j) => readback.get(order[i]).includes(order[j]);
  const i = order.findIndex(
    (_, index) => index > 0 && index + 2 < order.length && depends(index + 1, index) && depends(index + 2, index + 1)
  );
  assert(i >= 0);
  const forced = together(acyclic, [order[i], order[i + 2]]);
  const changed = run("contract-ends", forced);
  assert(refused(changed).every((e) => e.kind === "binding"));
  assert.deepEqual(changed.diagnostic.cycles, [[order[i], order[i + 1]]]);
  const repaired = collapse(forced, changed.diagnostic.cycles);
  await accepted(repaired, run("contract-chain", repaired));
} else await accepted(original, requested);

// Ignore source positions and scope annotations that change on relocation.
// Keep names, operators, literals, declaration kinds and the entry's export list.
function syntax(node) {
  return sha256(
    JSON.stringify(node, (k, v) => (["start", "end", "k", "b", "d", "opaqueCaptures"].includes(k) ? undefined : v))
  );
}

async function accepted(placement, checked) {
  assert.deepEqual(checked.diagnostic.cycles, []);
  const { status, verdict, out, imports } = checked;
  assert.equal(status, 0, verdict.reason);
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "covered" }]);
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);

  const readback = new Map();
  const evaluated = new Set();
  for (const owner of [...placement.order, entry]) {
    const nodes = topLevelStatements(parseModule(path.join(out, owner))).map(({ node }) => node);
    const dependencies = [];
    while (nodes[0]?.type === "ImportDeclaration") {
      const {
        source: { value: specifier },
        specifiers,
      } = nodes.shift();
      const provider = path.posix.join(path.posix.dirname(owner), specifier);
      assert(evaluated.has(provider), `${owner} imports later module ${provider}`);
      const names = new Set(checked.edges.filter((e) => e.from === owner && e.to === provider).map((e) => e.name));
      assert.deepEqual(new Set(specifiers.map((s) => s.local.name)), names, `${owner} from ${provider}`);
      dependencies.push(provider);
    }
    assert.deepEqual(dependencies, imports.get(owner), owner);
    readback.set(owner, dependencies);
    evaluated.add(owner);
    // Exclude only the generated linkage at the end of a new module.
    if (owner !== entry && nodes.at(-1)?.type === "ExportNamedDeclaration") nodes.pop();
    const expected = placement.modules[owner].map((selector) => syntax(units[Number(selector.slice(1))].node));
    assert.deepEqual(nodes.map(syntax), expected, `wrong assignment: ${owner}`);
  }
  const output = path.join(out, entry);
  const baseline = await smoke(library, input);
  assert.ok(baseline.ok);
  const originalGraph = await entryGraph(input);
  const candidate = await entryGraph(output);
  assert.deepEqual([...candidate.modules.keys()], [entry, ...placement.order]);
  assert.deepEqual(Object.keys(candidate.api), Object.keys(originalGraph.api));
  for (const graph of [originalGraph, candidate]) assert.deepEqual(exercise(library, graph.api), baseline.value);
  assert.deepEqual(await smoke(library, output), baseline);
  console.log(`${library}: certified ${evaluated.size} modules, ${units.length} original units`);
  return readback;
}
