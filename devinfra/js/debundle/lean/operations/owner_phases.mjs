import assert from "node:assert/strict";
import path from "node:path";

// Match ESTreeUnits.split and LinkedInput.executableSlots. Imports and
// export lists consume ordinals, but aren't startup body instructions.
function slots(program) {
  const units = [];
  let i = 0;
  for (const node of program.body) {
    if (node.type === "ImportDeclaration" || (node.type === "ExportNamedDeclaration" && !node.declaration)) {
      i++;
      continue;
    }
    const item = node.type === "ExportNamedDeclaration" ? node.declaration : node;
    const width = item.type === "VariableDeclaration" ? item.declarations.length : 1;
    for (let j = 0; j < width; j++) units.push(i++);
  }
  return units;
}

// A proposal, never evidence. The CLI rechecks unit ownership, public
// bindings, the linked schedule and startup. The phase chain replaces
// the placement's import order; it does not implement selector readback.
export function ownerPhases(source, program, moves) {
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
  const runs = [];
  for (const unit of slots(program)) {
    const owner = selected.get(unit) ?? source;
    selected.delete(unit);
    if (runs.at(-1)?.owner !== owner) runs.push({ owner, units: [] });
    runs.at(-1).units.push(unit);
  }
  assert.equal(selected.size, 0, "unmatched executable units");

  // Keep the largest run at each requested path. The original entry
  // executes last, so it can only retain a trailing residual run.
  const main = new Map();
  for (const run of runs) {
    if (run.owner !== source && run.units.length > (main.get(run.owner)?.units.length ?? 0)) main.set(run.owner, run);
  }
  if (runs.at(-1)?.owner === source) main.set(source, runs.at(-1));
  const phases = [];
  for (const run of runs) {
    let target = run.owner;
    if (main.get(target) !== run) {
      const ext = path.posix.extname(target);
      const stem = target.slice(0, target.length - ext.length);
      let n = 1;
      do target = stem + ".part-" + n++ + ext;
      while (paths.has(target));
      paths.add(target);
    }
    run.target = target;
    if (target !== source) phases.push({ target, units: run.units });
  }
  return { runs, operation: { op: "phases", source, phases } };
}
