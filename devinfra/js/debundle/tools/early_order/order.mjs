// null denotes the original entry. Only authored requests determine traversal.
function traverse(requests, gaps) {
  const order = [];
  const cycles = [];
  const seen = new Set();
  const path = [];
  const active = new Map();
  function visit(owner) {
    if (active.has(owner)) cycles.push([...path.slice(active.get(owner)), owner]);
    if (seen.has(owner)) return;
    seen.add(owner);
    active.set(owner, path.length);
    path.push(owner);
    if (!requests.has(owner)) gaps.push({ kind: "missingRequests", owner });
    for (const target of requests.get(owner) ?? []) visit(target);
    path.pop();
    active.delete(owner);
    order.push(owner);
  }
  visit(null);
  return { order, cycles };
}

function selectionOwners({ source, units }, chunk, selectors) {
  if (selectors.status !== "provisional" || selectors.scope !== "selectors" || !Array.isArray(selectors.selection))
    throw new Error("expected one provisional selector-batch row");
  const owners = new Map();
  for (const { file, chunk: id, unit, owner } of selectors.selection) {
    if (file !== source || id !== chunk) continue;
    if (!Number.isSafeInteger(unit) || !units[unit] || units[unit].metadata || typeof owner !== "string" || !owner)
      throw new Error(`invalid selector claim at unit ${unit}`);
    if (owners.has(unit) && owners.get(unit) !== owner) throw new Error(`conflicting owners at unit ${unit}`);
    owners.set(unit, owner);
  }
  return owners;
}

// Each body retains source order. Between two bodies every pair (a, b)
// with a > b has reversed. Count the sorted prefixes without expanding pairs.
function reversals(bodies) {
  const result = [];
  for (const [i, advanced] of bodies.entries()) {
    if (!advanced.units.length) continue;
    for (let j = i + 1; j < bodies.length; j++) {
      const delayed = bodies[j];
      if (!delayed.units.length || advanced.units.at(-1) <= delayed.units[0]) continue;
      let count = 0;
      let prefix = 0;
      for (const ordinal of advanced.units) {
        while (prefix < delayed.units.length && delayed.units[prefix] < ordinal) prefix++;
        count += prefix;
      }
      result.push({ advanced: i, delayed: j, count });
    }
  }
  return result;
}

export function* reversedPairs({ bodies, reversals }) {
  for (const { advanced, delayed } of reversals) {
    for (const a of bodies[advanced].units) {
      for (const b of bodies[delayed].units) {
        if (b >= a) break;
        yield { advanced: a, delayed: b, advancedOwner: bodies[advanced].owner, delayedOwner: bodies[delayed].owner };
      }
    }
  }
}

export function diagnose(inventory, spec, selectors) {
  const { source, units } = inventory;
  const { chunk, requests, residual, gaps: inputGaps } = spec;
  const gaps = [...inputGaps];
  const claims = selectors === undefined ? null : selectionOwners(inventory, chunk, selectors);
  if (claims && !claims.size) gaps.push({ kind: "noMatchingClaims", source, chunk });
  if (claims && spec.privateHelpers?.length)
    gaps.push({ kind: "unresolvedPrivateHelpers", owners: spec.privateHelpers });
  const { order, cycles } = traverse(requests, gaps);
  const position = new Map(order.map((owner, i) => [owner, i]));
  const bodies = order.map((owner) => ({ owner, units: [] }));
  const unassigned = [];
  const owners = units.map((unit, i) => {
    if (unit.ordinal !== i || !Array.isArray(unit.eagerReads) || typeof unit.hoisted !== "boolean")
      throw new Error(`regenerate inventory with eager reads and hoisting at unit ${i}`);
    if (unit.metadata) return null;
    if (claims && !claims.has(i)) unassigned.push(i);
    return claims ? (claims.get(i) ?? residual) : unit.owner;
  });
  if (!claims && !owners.some((owner) => owner !== null) && order.length > 1)
    gaps.push({ kind: "noInventoryOwners", source, chunk });
  if (unassigned.length && spec.mode && !["inline_in_entry", "catchall_file"].includes(spec.mode))
    gaps.push({ kind: "unresolvedResidual", mode: spec.mode, units: unassigned });
  const unreachable = new Set();
  const eagerInversions = [];
  for (const unit of units) {
    if (unit.metadata) continue;
    const reader = unit.ordinal;
    const owner = owners[reader];
    const index = position.get(owner);
    if (index === undefined) {
      unreachable.add(owner);
      continue;
    }
    if (!unit.hoisted) bodies[index].units.push(reader);
    const eager = new Set(unit.eagerReads);
    for (const { name, providers } of unit.refs) {
      if (!eager.has(name)) continue;
      for (const provider of providers) {
        const target = owners[provider];
        if (target === owner || units[provider].metadata) continue;
        const edge = { reader, owner, name, provider, target };
        if (!requests.get(owner)?.includes(target)) gaps.push({ kind: "missingImport", ...edge });
        if (units[provider].hoisted || !position.has(target)) continue;
        if (provider < reader && position.get(target) > index) eagerInversions.push(edge);
      }
    }
  }
  for (const owner of unreachable) gaps.push({ kind: "unreachableOwner", owner });
  const groups = reversals(bodies);
  return {
    source,
    chunk,
    candidateOnly: true,
    ownership: claims ? "selectors" : "inventory",
    bodies,
    cycles,
    gaps,
    eagerInversions,
    reversalCount: groups.reduce((sum, group) => sum + group.count, 0),
    reversals: groups,
  };
}
