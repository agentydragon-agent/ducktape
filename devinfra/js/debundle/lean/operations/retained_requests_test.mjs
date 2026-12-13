import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const fixture = path.join(import.meta.dirname, "fixtures/retained_requests");

const run = (tree) => execFileSync(process.execPath, [path.join(tree, "entry.mjs")], { encoding: "utf8" });

// The third move takes the entry's last read of `first` into a worker. The entry
// still requests `first.mjs` before `second.mjs`, so the two effects keep their order.
test("an importer keeps an earlier request whose last named use moved into a later worker", () => {
  const out = path.join(process.env.TEST_TMPDIR, "split");
  const split = spawnSync(
    process.env.OPERATIONS,
    ["--placement-only", path.join(fixture, "entry.mjs"), path.join(fixture, "operations.json"), out],
    { encoding: "utf8" }
  );
  assert.equal(split.status, 0, split.stdout + split.stderr);
  assert.deepEqual(JSON.parse(split.stdout).modules.toSorted(), [
    "entry.mjs",
    "first.mjs",
    "second.mjs",
    "shared.mjs",
    "third.mjs",
  ]);
  assert.match(readFileSync(path.join(out, "entry.mjs"), "utf8"), /"\.\/first\.mjs"[\s\S]*"\.\/second\.mjs"/);
  const original = run(fixture);
  assert.equal(original, "first\nsecond\nentry 2 3\n");
  assert.equal(run(out), original);
});

function splitLastUse({
  batch = false,
  graph = false,
  imports,
  blockers = false,
  hard = false,
  keep = false,
  stop = false,
} = {}) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "last-use-"));
  const entry = path.join(root, "entry.mjs");
  const operations = path.join(root, "operations.json");
  const out = path.join(root, "split");
  writeFileSync(
    entry,
    blockers
      ? `
    const table = new WeakMap([]);
    const key = new WeakMap([]);
    const barrier = new WeakMap([]);
    const alias = (new WeakMap([]), table);
    export const pair = [key, alias, barrier];
  `
      : `
    const table = new WeakMap([]);
    const key = ${hard ? "new WeakMap([])" : "{ id: 7 }"};
    const alias = table;
    export const pair = [key, alias];
    ${stop ? "typeof unavailableHost;" : ""}
  `
  );
  const move = (target, unit, importOrder) => ({ source: "entry.mjs", target, units: [unit], importOrder });
  const last = move("alias.mjs", blockers ? 3 : 2, ["table.mjs"]);
  writeFileSync(
    operations,
    JSON.stringify([
      graph ? { op: "batch", moves: [move("table.mjs", 0)] } : move("table.mjs", 0),
      move("key.mjs", 1),
      ...(keep ? [move("key.mjs", 1)] : []),
      batch ? { op: "batch", moves: [last], imports } : { ...last, imports },
    ])
  );
  const result = spawnSync(
    process.env.OPERATIONS,
    [...(keep ? ["--keep-going"] : []), "--host-promise", "ecmascript", entry, operations, out],
    {
      encoding: "utf8",
    }
  );
  assert.ifError(result.error);
  return { entry, out, status: result.status, verdict: JSON.parse(result.stdout) };
}

for (const [name, options] of [
  ["standalone", {}],
  ["graph", { graph: true }],
  ["batch", { batch: true }],
]) {
  test(name + " reports a different blocker after retention", () => {
    const { out, status, verdict } = splitLastUse({ ...options, blockers: true });
    assert.equal(status, 1, JSON.stringify(verdict));
    assert.equal(existsSync(out), false);
    assert.equal(verdict.refusal.operation, 3, JSON.stringify(verdict));
    const { scheduleFailure, retainedRequestsFailure: retry } = verdict.refusal;
    assert.equal(verdict.refusal.requestOrder, "plain");
    assert.equal(retry.requestOrder, "retained");
    assert.equal(
      verdict.reason,
      `operation 3: plain requests: ${verdict.refusal.reason}; retained requests: ${retry.reason}`
    );
    assert.deepEqual(
      scheduleFailure.namedUnits.map(({ id }) => id),
      [0, 1],
      JSON.stringify(verdict.refusal)
    );
    assert.equal(retry.stage, "schedule");
    assert.deepEqual(
      retry.scheduleFailure.namedUnits.map(({ id }) => id),
      [2, 3],
      JSON.stringify(retry)
    );
    if (options.batch) assert.deepEqual(retry.implicated, [1]);
  });

  test(name + " keeps both orders attached to the original request after a skipped move", () => {
    const both = splitLastUse({ ...options, keep: true, blockers: true });
    assert.equal(both.status, 2, JSON.stringify(both.verdict));
    assert.deepEqual(both.verdict.accepted, [1, 2]);
    assert.deepEqual(
      both.verdict.refused.map((r) => r.operation),
      [3, 4]
    );
    const failed = both.verdict.refused[1];
    assert.equal(failed.requestOrder, "plain");
    assert.deepEqual(
      failed.scheduleFailure.namedUnits.map((u) => u.id),
      [0, 1]
    );
    assert.equal(failed.retainedRequestsFailure.requestOrder, "retained");
    assert.deepEqual(
      failed.retainedRequestsFailure.scheduleFailure.namedUnits.map((u) => u.id),
      [2, 3]
    );
    assert.equal(existsSync(path.join(both.out, "alias.mjs")), false);
    const rescued = splitLastUse({ ...options, keep: true, hard: true });
    assert.equal(rescued.status, 2, JSON.stringify(rescued.verdict));
    assert.deepEqual(rescued.verdict.accepted, [1, 2, 4]);
    assert.deepEqual(
      rescued.verdict.refused.map((r) => r.operation),
      [3]
    );
    assert.equal(rescued.verdict.requestRetries.length, 1);
    const [retry] = rescued.verdict.requestRetries;
    assert.equal(retry.operation, 4);
    assert.equal(retry.requestOrder, "retained");
    assert.equal(retry.plainFailure.requestOrder, "plain");
    assert.deepEqual(
      retry.plainFailure.scheduleFailure.namedUnits.map((u) => u.id),
      [0, 1]
    );
    assert.equal(existsSync(path.join(rescued.out, "alias.mjs")), true);

    // A later startup stop must not erase either kind of operation history.
    const stopped = splitLastUse({ ...options, keep: true, hard: true, stop: true });
    assert.equal(stopped.status, 1, JSON.stringify(stopped.verdict));
    assert.equal(stopped.verdict.reference.end, "stopped");
    assert.deepEqual(stopped.verdict.accepted, [1, 2, 4]);
    assert.deepEqual(
      stopped.verdict.refused.map((r) => r.operation),
      [3]
    );
    assert.deepEqual(stopped.verdict.requestRetries, rescued.verdict.requestRetries);
    assert.equal(stopped.verdict.certificateStartup, undefined);
    assert.equal(existsSync(stopped.out), false);
  });
}

const plain = ["key.mjs", "alias.mjs"];
const retained = ["table.mjs", ...plain];
test("explicit request orders reproduce the two failed exchanges independently", () => {
  for (const [order, pair] of [
    [plain, [0, 1]],
    [retained, [2, 3]],
  ]) {
    const { status, verdict, out } = splitLastUse({ blockers: true, imports: { "entry.mjs": order } });
    assert.equal(status, 1, JSON.stringify(verdict));
    assert.equal(existsSync(out), false);
    assert.equal(verdict.refusal.retainedRequestsFailure, undefined);
    assert.deepEqual(
      verdict.refusal.scheduleFailure.namedUnits.map(({ id }) => id),
      pair
    );
    assert.ok(verdict.refusal.scheduleFailure.exactExchange.includes("cannot exchange units " + pair.join(" and ")));
  }
});

test("only the retained order succeeds when the first two allocations cannot exchange", () => {
  const failed = splitLastUse({ hard: true, imports: { "entry.mjs": plain } });
  assert.equal(failed.status, 1, JSON.stringify(failed.verdict));
  assert.match(failed.verdict.refusal.scheduleFailure.exactExchange, /cannot exchange units 0 and 1/);
  assert.equal(existsSync(failed.out), false);
  const explicit = splitLastUse({ hard: true, imports: { "entry.mjs": retained } });
  assert.equal(explicit.status, 0, JSON.stringify(explicit.verdict));
  for (const options of [{}, { graph: true }, { batch: true }]) {
    const inferred = splitLastUse({ hard: true, ...options });
    assert.equal(inferred.status, 0, JSON.stringify(inferred.verdict));
    assert.equal(inferred.verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.equal(inferred.verdict.requestRetries[0].operation, 3);
    assert.match(
      inferred.verdict.requestRetries[0].plainFailure.scheduleFailure.exactExchange,
      /cannot exchange units 0 and 1/
    );
    assert.equal(
      readFileSync(path.join(inferred.out, "entry.mjs"), "utf8"),
      readFileSync(path.join(explicit.out, "entry.mjs"), "utf8")
    );
  }
});

test("declared imports can require a weaker order", () => {
  const { out, status, verdict } = splitLastUse({ imports: { "entry.mjs": ["key.mjs", "alias.mjs"] } });
  assert.equal(status, 1, JSON.stringify(verdict));
  assert.equal(verdict.guarantee, "up-to-stop", JSON.stringify(verdict));
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup, undefined);
  assert.match(verdict.allOutcomesFailure.reason, /cannot exchange units 0 and 1/);
  assert.equal(existsSync(out), false);
});

for (const [name, options] of [
  ["explicit retention", { imports: { "entry.mjs": ["table.mjs", "key.mjs", "alias.mjs"] } }],
  ["batch", { batch: true }],
  ["graph move", { graph: true }],
  ["standalone move", {}],
]) {
  test(name + " keeps the exact schedule after moving the last use", async () => {
    const { entry, out, status, verdict } = splitLastUse(options);
    assert.equal(status, 0, JSON.stringify(verdict));
    assert.equal(verdict.guarantee, "all-outcomes");
    assert.deepEqual(
      verdict.guarantees.map(({ operation, level }) => [operation, level]),
      [
        [1, "all-outcomes"],
        [2, "all-outcomes"],
        [3, "all-outcomes"],
      ]
    );
    assert.equal(verdict.allOutcomesFailure, undefined);
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.match(readFileSync(path.join(out, "entry.mjs"), "utf8"), /"\.\/table\.mjs"[\s\S]*"\.\/key\.mjs"/);
    for (const file of [entry, path.join(out, "entry.mjs")]) {
      const { pair } = await import(file);
      assert.equal(pair[0].id, 7);
      assert.equal(pair[1].has(pair[0]), false);
    }
  });
}
