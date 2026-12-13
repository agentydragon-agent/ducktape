import assert from "node:assert/strict";

// Native module bindings only. A closure reference requires an import too;
// it need not be an eager read or a barrier to a legal schedule.
export function bindingReferences(units) {
  const defs = new Map();
  const reads = [];
  function visit(node, i) {
    if (!node || typeof node !== "object") return;
    if (node.type === "Identifier" && node.k === "T") {
      if (node.d === 1) {
        assert(!defs.has(node.name), "ambiguous definition: " + node.name);
        defs.set(node.name, i);
      } else reads.push([i, node.name]);
    }
    for (const child of Object.values(node)) visit(child, i);
  }
  units.forEach(({ node }, i) => visit(node, i));

  return reads.map(([use, name]) => {
    assert(defs.has(name), "missing definition: " + name);
    return { use, name, definition: defs.get(name) };
  });
}

// One shortest labelled path to each reachable owner, in declared order.
function paths(graph, start) {
  const found = new Map([[start, []]]);
  for (const [from, path] of found) {
    for (const edge of graph.get(from)) if (!found.has(edge.to)) found.set(edge.to, [...path, edge]);
  }
  return found;
}

export function diagnoseOwners(imports, edges, owners, verdict) {
  const graph = new Map();
  for (const [from, deps] of imports) {
    graph.set(
      from,
      deps.map((to, index) => {
        const ref = edges.find((e) => e.from === from && e.to === to);
        return ref
          ? { kind: "binding", ...ref, label: `#${ref.use} references ${ref.name} from #${ref.definition}` }
          : { kind: "declared-order", from, to, index, label: `import[${index}]` };
      })
    );
  }
  // Mutual reachability partitions these small graphs into SCCs. Only
  // nontrivial components matter: internal references produce no imports.
  const reach = new Map([...graph.keys()].map((name) => [name, paths(graph, name)]));
  const remaining = new Set(graph.keys());
  const cycles = [];
  for (const from of remaining) {
    const group = [...remaining].filter((to) => reach.get(from).has(to) && reach.get(to).has(from));
    for (const name of group) remaining.delete(name);
    if (group.length > 1) cycles.push(group);
  }
  const match = verdict.status === "rejected" && /cannot exchange units (\d+) and (\d+);/.exec(verdict.reason);
  if (!match) return { cycles };
  // The pinned bundles have no skipped units before the exchange. Confirm
  // the candidate owners in the CLI's locations before interpreting its ids.
  const exchange = match.slice(1).map(Number);
  const [a, b] = exchange.map((i) => owners.get(i));
  if (!a || !b || a === b || !cycles.some((group) => group.includes(a) && group.includes(b)))
    return { cycles, exchange };
  const locations = [...verdict.reason.matchAll(/unit (\d+) in `[^`]+` at (\d+), then in `([^`]+)` at (\d+)/g)];
  const moved = exchange.map((id) => locations.find((m) => Number(m[1]) === id));
  if (!moved.every((m, i) => m && Number(m[2]) === exchange[i] && m[3] === owners.get(exchange[i])))
    return { cycles, exchange };
  const positions = moved.map((m) => Number(m[4]));
  if (positions[0] <= positions[1]) return { cycles, exchange };
  const witness = [...reach.get(a).get(b), ...reach.get(b).get(a)];
  return { cycles, exchange, positions, witness };
}
