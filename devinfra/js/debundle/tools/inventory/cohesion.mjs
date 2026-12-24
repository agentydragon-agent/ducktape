import { readFileSync } from "node:fs";
import { parseArgs } from "node:util";

const ascending = (a, b) => a - b;

// A dependency joins two units regardless of which one reads or writes the other.
// Walking iteratively also handles long chains in large generated owners.
function components(neighbors) {
  const seen = new Set();
  const groups = [];
  for (const start of neighbors.keys()) {
    if (seen.has(start)) continue;
    const group = [start];
    seen.add(start);
    for (const unit of group) {
      for (const next of neighbors.get(unit)) {
        if (seen.has(next)) continue;
        seen.add(next);
        group.push(next);
      }
    }
    groups.push(group.sort(ascending));
  }
  return groups;
}

function cohesion({ source, verdictMode, units }) {
  if (!["equivalence-only", "certified-startup"].includes(verdictMode))
    throw new Error("expected an inventory from an accepted non-preview publication");
  const owners = new Map();
  for (const { ordinal, owner, bytes } of units) {
    if (owner === null) continue;
    if (!owners.has(owner))
      owners.set(owner, {
        owner,
        bytes: 0,
        neighbors: new Map(),
        internalEdges: 0,
        externalEdges: 0,
        providers: new Set(),
        retained: new Set(),
        imports: new Set(),
        consumers: new Set(),
      });
    const group = owners.get(owner);
    group.bytes += bytes;
    group.neighbors.set(ordinal, []);
  }

  const ambiguous = [];
  for (const unit of units) {
    if (unit.metadata) continue;
    const group = owners.get(unit.owner);
    // One read-modify-write or several names from the same declaration give one edge.
    const providers = new Set();
    const ambiguousNames = new Set();
    for (const ref of [...unit.refs, ...unit.writes]) {
      if (ref.providers.length === 1) providers.add(ref.providers[0]);
      else if (!ambiguousNames.has(ref.name) && (group || ref.providers.some((i) => units[i].owner !== null))) {
        ambiguousNames.add(ref.name);
        ambiguous.push({ unit: unit.ordinal, name: ref.name, providers: ref.providers });
      }
    }
    providers.delete(unit.ordinal);
    for (const ordinal of providers) {
      const provider = units[ordinal];
      const other = owners.get(provider.owner);
      if (other !== group) other?.consumers.add(unit.ordinal);
      if (!group) continue;
      if (other === group) {
        group.internalEdges++;
        group.neighbors.get(unit.ordinal).push(ordinal);
        group.neighbors.get(ordinal).push(unit.ordinal);
      } else {
        group.externalEdges++;
        if (provider.metadata) group.imports.add(ordinal);
        else if (other) group.providers.add(ordinal);
        else group.retained.add(ordinal);
      }
    }
  }

  return {
    source,
    verdictMode,
    ambiguous,
    owners: Array.from(owners.values(), ({ neighbors, providers, retained, imports, consumers, ...owner }) => ({
      ...owner,
      components: components(neighbors),
      providers: [...providers].sort(ascending),
      retained: [...retained].sort(ascending),
      imports: [...imports].sort(ascending),
      consumers: [...consumers].sort(ascending),
    })),
  };
}

const { values, positionals } = parseArgs({ allowPositionals: true, options: { help: { type: "boolean" } } });
const usage = "usage: cohesion INVENTORY.json";
if (values.help) console.log(usage);
else {
  if (positionals.length !== 1) throw new Error(usage);
  if (process.env.BUILD_WORKING_DIRECTORY) process.chdir(process.env.BUILD_WORKING_DIRECTORY);
  console.log(JSON.stringify(cohesion(JSON.parse(readFileSync(positionals[0], "utf8")))));
}
