import assert from "node:assert/strict";
import path from "node:path";
import { execFileSync } from "node:child_process";

// Match ESTreeUnits.split and LinkedInput.executableSlots. Imports and
// export lists consume ordinals, but aren't startup body instructions.
function executableNodes(program) {
  const units = new Map();
  let i = 0;
  for (const node of program.body) {
    if (node.type === "ImportDeclaration" || (node.type === "ExportNamedDeclaration" && !node.declaration)) {
      i++;
      continue;
    }
    const item = node.type === "ExportNamedDeclaration" ? node.declaration : node;
    const rows = item.type === "VariableDeclaration" ? item.declarations : [item];
    for (const row of rows) units.set(i++, row);
  }
  return units;
}

// A proposal, never evidence. The CLI rechecks unit ownership, public
// bindings, the linked schedule and startup. The phase chain replaces
// the placement's import order; it does not implement selector readback.
export function ownerPhases(source, program, moves) {
  const nodes = executableNodes(program);
  const { runs } = partition(source, [...nodes.keys()], moves);
  const phases = runs.filter((r) => r.target !== source).map(({ target, units }) => ({ target, units }));
  return { nodes, runs, operation: { op: "phases", source, phases } };
}

// One module evaluates one contiguous body. Joining a writer and its
// declaration therefore joins every executable unit between them. Close
// overlapping intervals before assigning any residual work: even a write
// that was local in the original runs can extend the required interval.
function writerSpans(ordinals, writes, selected, fixed) {
  const ends = new Map();
  for (const { cell, writer } of writes) {
    const start = Math.min(cell, writer);
    ends.set(start, Math.max(cell, writer, ends.get(start) ?? start));
  }
  const carried = new Map();
  const conflicts = [];
  for (let i = 0; i < ordinals.length; i++) {
    const start = ordinals[i];
    if (!ends.has(start)) continue;
    let end = ends.get(start);
    const first = i;
    while (ordinals[i] < end) {
      i++;
      end = Math.max(end, ends.get(ordinals[i]) ?? end);
    }
    assert.equal(ordinals[i], end);
    const span = ordinals.slice(first, i + 1);
    const owners = new Set(span.filter((id) => selected.has(id)).map((id) => selected.get(id)));
    if (!owners.size) continue;
    const pinned = span.filter((id) => fixed.has(id));
    if (owners.size > 1 || pinned.length) {
      // Keep the full request for the strict checker, including both sides
      // of any unsatisfied write. Never reassign a requested or fixed unit.
      conflicts.push({ start, end, owners: [...owners], fixed: pinned });
      continue;
    }
    const [owner] = owners;
    for (const id of span) if (!selected.has(id)) carried.set(id, owner);
  }
  return { carried, conflicts };
}

// An outside reader needs its private provider outside too. Conversely,
// a private provider pinned to the entry pins its readers there. Follow
// writes in both directions: imports cannot be assignment targets.
function privateBoundary(ordinals, fixed, writes, selected, carried, { units, exports }) {
  const publicUnits = new Set(exports);
  const needs = new Map(units.map(({ id, needs }) => [id, needs.filter((n) => !publicUnits.has(n))]));
  for (const { cell, writer } of writes) {
    needs.get(cell).push(writer);
    needs.get(writer).push(cell);
  }
  const readers = new Map(ordinals.map((i) => [i, []]));
  for (const [id, deps] of needs) for (const dep of deps) readers.get(dep).push(id);
  function closure(edges, roots) {
    const reached = new Set(roots);
    for (const id of reached) for (const next of edges.get(id)) reached.add(next);
    return reached;
  }

  const pinned = closure(readers, fixed);
  const requested = (id) => selected.has(id) || carried.has(id);
  // In the absence of a fixed unit the ordinary residual suffix starts
  // just after the last requested body. Preserve the earlier phase chain.
  const start = pinned.size ? Math.min(...pinned) : ordinals.findLast(requested) + 1;
  const outside = closure(
    needs,
    ordinals.filter((id) => id < start || requested(id))
  );
  for (const id of outside) assert(!pinned.has(id), "requested reader requires a private fixed entry binding");
  return { start, outside };
}

// The entry executes last. In an exact schedule, its first fixed unit
// forces the entire suffix home, including earlier endpoints of writes
// crossing that boundary. Scan by descending right endpoint so each
// extension is visible to every remaining edge.
function entryWindow(ordinals, fixed, writes, selected, carried, boundary) {
  let start = boundary?.start ?? Math.min(...fixed);
  const intervals = writes.map(({ cell, writer }) => [Math.min(cell, writer), Math.max(cell, writer)]);
  for (const [left, right] of intervals.sort((a, b) => b[1] - a[1])) {
    if (right < start) break;
    start = Math.min(start, left);
  }
  // This stable partition proposes exchanges; only the CLI can justify
  // them. Never move a fixed unit, or split an assignment to make it fit.
  const earlier = [];
  const retained = [];
  let crossings = 0;
  for (const id of ordinals) {
    if (id < start || selected.has(id) || carried.has(id) || boundary?.outside.has(id)) {
      assert(!fixed.has(id), "a requested entry unit requires its original URL");
      earlier.push(id);
      crossings += retained.length;
    } else retained.push(id);
  }
  const advanced = earlier.filter((id) => id >= start);
  return { start, end: ordinals.at(-1), advanced, retained, crossings };
}

function partition(source, ordinals, moves, fixed = new Set(), writes = [], exchangeEntry = false, entry) {
  const selected = new Map();
  const paths = new Set([source]);
  for (const { target, units } of moves) {
    assert(!paths.has(target) && units.length > 0, target);
    paths.add(target);
    for (const unit of units) {
      assert(!selected.has(unit), "overlapping owners");
      selected.set(unit, target);
    }
  }
  const { carried, conflicts } = writerSpans(ordinals, writes, selected, fixed);
  const boundary = entry && moves.length ? privateBoundary(ordinals, fixed, writes, selected, carried, entry) : null;
  const window =
    boundary || (exchangeEntry && fixed.size)
      ? entryWindow(ordinals, fixed, writes, selected, carried, boundary)
      : null;
  const order = window
    ? [...ordinals.filter((id) => id < window.start), ...window.advanced, ...window.retained]
    : ordinals;
  const runs = [];
  for (const unit of order) {
    const owner = selected.get(unit) ?? carried.get(unit) ?? source;
    selected.delete(unit);
    // A moved private provider and the retained suffix can both be residual.
    if (runs.at(-1)?.owner !== owner || (boundary && unit === window.retained[0]))
      runs.push({ owner, units: [], carried: [] });
    if (carried.has(unit)) runs.at(-1).carried.push(unit);
    runs.at(-1).units.push(unit);
  }
  assert.equal(selected.size, 0, "unmatched executable units");

  // A physical module has one contiguous body. Preserve a location-bound
  // residual there in preference to the tail. Report any conflicts below.
  const main = new Map();
  for (const run of runs) {
    if (run.owner !== source && run.units.length > (main.get(run.owner)?.units.length ?? 0)) main.set(run.owner, run);
  }
  if (runs.at(-1)?.owner === source && (!boundary || window.retained.length)) main.set(source, runs.at(-1));
  const anchor = runs.find((r) => r.owner === source && r.units.some((i) => fixed.has(i)));
  if (anchor) main.set(source, anchor);
  for (const run of runs) {
    let target = run.owner;
    if (main.get(target) !== run) {
      const ext = path.posix.extname(target);
      const stem = target.slice(0, target.length - ext.length);
      let n = 1;
      do target = stem + ".part-" + n++ + ".mjs";
      while (paths.has(target));
      paths.add(target);
    }
    run.target = target;
  }
  return { runs, conflicts, window };
}

export function phaseGraph(entry, promises = []) {
  return JSON.parse(
    execFileSync(process.env.PHASE_GRAPH, [entry, ...promises], { encoding: "utf8", maxBuffer: 64 * 1024 * 1024 })
  );
}

// Plan one batch across the whole input. Each source keeps its original
// requests, including side effects. A parent first requests the last
// continuation of a provider that needs to keep an earlier body at home.
export function locationBatch(files, moves, { exchangeEntry = false, privateEntry = false } = {}) {
  const selected = Map.groupBy(moves, (m) => m.source);
  const plans = files.map(({ source, imports, exports, units }) => {
    const fixed = new Set(units.filter((u) => u.fixed).map((u) => u.id));
    const writes = units.flatMap(({ id, writes }) => writes.map((cell) => ({ cell, writer: id })));
    const { runs, conflicts, window } = partition(
      source,
      units.map((u) => u.id),
      selected.get(source) ?? [],
      fixed,
      writes,
      exchangeEntry && source === files[0].source,
      privateEntry && source === files[0].source ? { units, exports } : null
    );
    selected.delete(source);
    const physical = new Map();
    for (const run of runs) {
      run.fixed = run.units.filter((u) => fixed.has(u));
      for (const i of run.units) physical.set(i, run.target);
    }
    const home = runs.find((r) => r.target === source);
    const continuation = home && home !== runs.at(-1) ? runs.at(-1).target : null;
    const parents = files.filter((f) => f.imports.includes(source)).map((f) => f.source);
    const blockedEntry = !!continuation && source === files[0].source;
    const splitWrites = writes.filter(({ cell, writer }) => physical.get(cell) !== physical.get(writer));
    if (window) assert(!splitWrites.length, "entry placement separates a writer from its cell");
    return {
      window,
      source,
      imports,
      exports,
      units,
      runs,
      physical,
      continuation,
      parents,
      blockedEntry,
      splitWrites,
      conflicts,
    };
  });
  assert.equal(selected.size, 0, "missing input module");
  const first = new Map(plans.filter((p) => p.continuation && !p.blockedEntry).map((p) => [p.source, p.continuation]));
  const batch = { op: "batch", imports: {}, moves: [] };
  for (const { source, imports, exports, units, runs, physical, blockedEntry, continuation } of plans) {
    const slots = new Map(units.map((u) => [u.id, u]));
    const parentsOrder = imports.flatMap((m) => (first.has(m) ? [first.get(m), m] : [m]));
    const requests = (target, ids, previous) => {
      const deps = new Set(target === source ? parentsOrder : []);
      if (previous) deps.add(previous);
      // Even an impossible entry must submit its whole suffix for checking.
      // A direct request keeps it reachable but cannot make it run after us.
      if (target === source && blockedEntry) deps.add(continuation);
      for (const i of ids) {
        const row = slots.get(i);
        for (const n of row.needs) deps.add(physical.get(n));
        for (const ext of row.external) deps.add(ext);
      }
      if (target === source) for (const n of exports) deps.add(physical.get(n));
      deps.delete(target);
      assert(!deps.has(undefined));
      return [...deps];
    };
    let previous;
    for (const run of runs) {
      const { target, units: ids } = run;
      const order = requests(target, ids, previous);
      if (target === source) batch.imports[source] = order;
      else batch.moves.push({ source, target, units: ids, importOrder: order });
      previous = target;
    }
    // A source with no remaining body still carries its original exports.
    if (!runs.some((r) => r.target === source)) batch.imports[source] = requests(source, [], previous);
  }
  return { batch, plans };
}
