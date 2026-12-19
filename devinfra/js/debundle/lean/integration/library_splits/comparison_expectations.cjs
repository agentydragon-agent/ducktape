// Pinned corpus expectations, independent of how Lean enumerates proposals.
const assert = require("node:assert/strict");
const ordinary = new Set(["acorn", "semver", "colord", "marked", "d3_shape", "d3_array", "d3_polygon"]);
const refusals = {
  yaml: { named: [3, 4, 0], exchange: [3, 4], thrower: 4, crossed: 0, earlier: [0, 0, 249], current: [4, 4, 0] },
  zod: { named: [7, 8, 9, 3], exchange: [7, 8], thrower: 9, crossed: 3, earlier: [2, 2, 1068], current: [4, 4, 1066] },
};

function checkTrace(library, trace) {
  const refusal = refusals[library];
  assert.ok(refusal || ordinary.has(library), "missing library expectation");
  const plan = refusal ? ["ordinary", "source-order"] : ["ordinary"];
  assert.deepEqual(
    trace.phases.map((p) => p.proposal),
    plan
  );
  assert.equal(trace.winner, plan.at(-1));
  assert.equal(trace.retain, false);
  for (const [i, phase] of trace.phases.entries()) {
    const rejected = refusal && i === 0;
    assert.equal(phase.retention, rejected ? "same module order" : "plain all-outcomes");
    assert.deepEqual(
      phase.attempts.map((a) => a.retain),
      [false]
    );
    const [row] = phase.attempts;
    assert.equal(row.sameOrder, !rejected);
    if (!rejected) {
      assert.equal(row.legacy, "all-outcomes");
      assert.equal(row.scalar, "all-outcomes");
      assert.equal(row.legacyCause, null);
      assert.equal(row.scalarCrossing, null);
      continue;
    }
    const { legacyCause, scalarCrossing } = row;
    const exchange = "cannot exchange units " + refusal.exchange.join(" and ");
    assert.ok(legacyCause.exact.includes(exchange));
    assert.ok(row.legacy.includes(exchange));
    assert.equal(legacyCause.code, "structural_initializer_may_throw_ahead");
    assert.deepEqual(legacyCause.units, refusal.named);
    assert.match(
      legacyCause.obligation,
      new RegExp(`^unit ${refusal.thrower} may throw .*including unit ${refusal.crossed}$`)
    );
    if (library === "yaml")
      assert.ok(row.legacy.includes("Object.defineProperty capture across unit 249 without stable host reads"));
    assert.equal(row.scalar, "conflicting schedule");
    for (const key of ["current", "earlier"]) {
      const {
        barrier,
        occurrence: { id, source, target },
      } = scalarCrossing[key];
      assert.equal(barrier, true);
      assert.deepEqual([id, source, target], refusal[key]);
    }
  }
}

// Corrupt actual observations; retain the winning request and startup evidence.
function checkMutations(library, trace) {
  if (!refusals[library]) return;
  for (const mutate of [
    (t) => t.phases.shift(),
    (t) => t.phases.reverse(),
    (t) => t.phases[0].attempts.pop(),
    (t) => {
      t.phases[0].attempts[0].retain = true;
    },
    (t) => t.phases[0].attempts.push(t.phases[0].attempts[0]),
    (t) => {
      t.phases[0].retention = "reached";
    },
    (t) => {
      t.winner = "ordinary";
    },
    (t) => {
      t.phases[0].attempts[0].legacy = "unrelated refusal";
    },
    (t) => {
      t.phases[0].attempts[0].legacyCause.units[0]++;
    },
    (t) => {
      t.phases[0].attempts[0].scalar = "different initialized links";
    },
    (t) => {
      t.phases[0].attempts[0].scalarCrossing.current.occurrence.id++;
    },
  ]) {
    const changed = structuredClone(trace);
    mutate(changed);
    assert.throws(() => checkTrace(library, changed), assert.AssertionError);
  }
}
module.exports = { checkTrace, checkMutations };
