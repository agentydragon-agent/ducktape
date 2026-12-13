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

function splitLastUse({ batch = false, graph = false, imports, blockers = false } = {}) {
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
    const key = { id: 7 };
    const alias = table;
    export const pair = [key, alias];
  `
  );
  const move = (target, unit, importOrder) => ({ source: "entry.mjs", target, units: [unit], importOrder });
  const last = move("alias.mjs", blockers ? 3 : 2, ["table.mjs"]);
  writeFileSync(
    operations,
    JSON.stringify([
      graph ? { op: "batch", moves: [move("table.mjs", 0)] } : move("table.mjs", 0),
      move("key.mjs", 1),
      batch ? { op: "batch", moves: [last], imports } : { ...last, imports },
    ])
  );
  const result = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, operations, out], {
    encoding: "utf8",
  });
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
}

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

function mixedBatch({ providers, keep = false, prefix = false, tableFirst = false, padding = 0, repair = false } = {}) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "mixed-"));
  const entry = path.join(root, "entry.mjs");
  const operations = path.join(root, "operations.json");
  const out = path.join(root, "split");
  const tail = Array.from({ length: padding }, (_, i) => "extra" + i);
  writeFileSync(
    entry,
    `
    ${prefix ? "const seed = 1; const lead = 2;" : ""}
    const table = new WeakMap([]);
    const key = { id: 7 };
    const k = key;
    const t = table;
    ${tail.map((name, i) => "const " + name + " = " + i + ";").join("\n")}
    ${repair ? "const end = true;" : ""}
    export const pair = [k, t${repair ? ", end" : ""}${prefix ? ", seed, lead" : ""}${tail.map((name) => ", " + name).join("")}];
  `
  );
  const move = (target, unit, importOrder) => ({ source: "entry.mjs", target, units: [unit], importOrder });
  const start = prefix ? 2 : 0;
  const key = move("key.mjs", start + 1, prefix ? undefined : []);
  const table = move("table.mjs", start, []);
  const moves = [
    ...(tableFirst ? [table, key] : [key, table]),
    move("k.mjs", start + 2, ["key.mjs"]),
    move("t.mjs", start + 3, ["table.mjs"]),
    ...tail.map((name, i) => move(name + ".mjs", start + 4 + i)),
  ];
  const earlier = prefix ? [move("seed.mjs", 0), move("lead.mjs", 1, ["seed.mjs"])] : [];
  const imports = providers && {
    "entry.mjs": [...earlier.map((m) => m.target), ...providers, ...moves.slice(2).map((m) => m.target)],
  };
  writeFileSync(
    operations,
    JSON.stringify([
      ...(prefix ? [{ op: "batch", moves: earlier }] : []),
      ...(prefix && keep ? [{ op: "rename", module: "seed.mjs", binding: "seed", to: "initial" }] : []),
      ...(keep ? [move("missing.mjs", 99)] : []),
      { op: "batch", moves, imports },
      ...(repair
        ? [
            {
              op: "batch",
              moves: [move("end.mjs", start + 4 + padding, [])],
              imports: { "entry.mjs": ["table.mjs", "key.mjs", ...moves.slice(2).map((m) => m.target), "end.mjs"] },
            },
          ]
        : []),
    ])
  );
  const result = spawnSync(
    process.env.OPERATIONS,
    [...(keep ? ["--keep-going"] : []), "--host-promise", "ecmascript", entry, operations, out],
    { encoding: "utf8" }
  );
  assert.ifError(result.error);
  return { entry, out, status: result.status, verdict: JSON.parse(result.stdout) };
}

// Moving k drops the last named use of key. Moving t then drops the
// last named use of table. The entry needs only the latter bare import.
test("a mixed batch restores source order without overriding authored imports", async () => {
  const failures = [];
  for (const [providers, position] of [
    [[], 2],
    [["key.mjs", "table.mjs"], 1],
  ]) {
    const { status, verdict, out } = mixedBatch({ providers });
    assert.equal(status, 1, verdict.reason);
    assert.equal(verdict.guarantee, "up-to-stop", verdict.reason);
    assert.deepEqual(
      verdict.guarantees.map(({ operation, level }) => [operation, level]),
      [[1, "up-to-stop"]]
    );
    assert.match(verdict.allOutcomesFailure.reason, /cannot exchange units 0 and 1/);
    failures.push({ level: verdict.guarantee, allOutcomesFailure: verdict.allOutcomesFailure });
    assert.equal(verdict.batchUpgrades, undefined);
    assert.deepEqual(
      verdict.allOutcomesFailure.namedUnits.map(({ id, candidate }) => [id, candidate.position]),
      [
        [0, position],
        [1, 0],
      ]
    );
    assert.equal(existsSync(out), false);
  }
  const { status, entry, out, verdict } = mixedBatch({ providers: ["table.mjs"] });
  assert.equal(status, 0, verdict.reason);
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  const files = [entry, path.join(out, "entry.mjs")];
  for (const keep of [false, true]) {
    const inferred = mixedBatch({ keep });
    const operation = keep ? 2 : 1;
    assert.equal(inferred.status, keep ? 2 : 0, inferred.verdict.reason);
    assert.deepEqual(inferred.verdict.batchUpgrades, [
      { operation, retainFromMove: 4, plain: failures[0], retained: failures[1] },
    ]);
    assert.equal(inferred.verdict.guarantee, "all-outcomes");
    assert.equal(inferred.verdict.allOutcomesFailure, undefined);
    assert.equal(inferred.verdict.certificateStartup.candidateCertifiedNormal, true);
    if (keep) {
      assert.deepEqual(inferred.verdict.accepted, [2]);
      assert.deepEqual(
        inferred.verdict.refused.map((r) => r.operation),
        [1]
      );
    }
    const emitted = path.join(inferred.out, "entry.mjs");
    assert.equal(readFileSync(emitted, "utf8"), readFileSync(files[1], "utf8"));
    files.push(emitted);
  }
  for (const file of files) {
    const {
      pair: [key, table],
    } = await import(file);
    assert.equal(key.id, 7);
    table.set(key, 42);
    assert.equal(table.get(key), 42);
  }
});

test("mixed retries preserve existing declarations and cannot reorder a pinned entry", async () => {
  // lead has no named use of seed: only the earlier declaration keeps this edge.
  const pinned = mixedBatch({ prefix: true, providers: ["key.mjs", "table.mjs"] });
  assert.equal(pinned.status, 1, pinned.verdict.reason);
  assert.deepEqual(
    pinned.verdict.guarantees.map((g) => g.level),
    ["all-outcomes", "up-to-stop"]
  );
  assert.match(pinned.verdict.allOutcomesFailure.reason, /cannot exchange units 2 and 3/);
  assert.equal(pinned.verdict.batchUpgrades, undefined);
  assert.equal(pinned.verdict.incompleteBatchSearches, undefined);
  assert.equal(pinned.verdict.certificateStartup, undefined);
  assert.equal(existsSync(pinned.out), false);

  // Only swap the two providers. The original plain layout now proves exact.
  for (const [options, upgraded] of [
    [{ providers: ["table.mjs", "key.mjs"] }, false],
    [{ tableFirst: true }, false], // Uniform retention already proves exact.
    [{}, true],
  ]) {
    const { status, verdict, out } = mixedBatch({ prefix: true, ...options });
    assert.equal(status, 0, verdict.reason);
    assert.deepEqual(
      verdict.guarantees.map((g) => g.level),
      ["all-outcomes", "all-outcomes"]
    );
    assert.equal(verdict.batchUpgrades?.[0].operation, upgraded ? 2 : undefined);
    assert.match(readFileSync(path.join(out, "lead.mjs"), "utf8"), /["']\.\/seed\.mjs["']/);
    const { pair } = await import(path.join(out, "entry.mjs"));
    assert.deepEqual(pair.slice(2), [1, 2]);
    assert.equal(pair[1].has(pair[0]), false);
  }
});

// Only starting retention at move four keeps table but not key. Every
// extra move extends that suffix by one without changing the dependency.
test("the eighth suffix upgrades; the ninth is reported and fails closed", async () => {
  const last = mixedBatch({ padding: 7 });
  assert.equal(last.status, 0, last.verdict.reason);
  assert.equal(last.verdict.batchUpgrades[0].retainFromMove, 4);
  assert.equal(last.verdict.incompleteBatchSearches, undefined);
  assert.equal(last.verdict.certificateStartup.candidateCertifiedNormal, true);
  for (const [padding, keep, skipped] of [
    [8, false, 3],
    [9, true, 4],
  ]) {
    const { status, out, verdict } = mixedBatch({ padding, keep });
    assert.equal(status, 1, verdict.reason);
    assert.deepEqual(verdict.incompleteBatchSearches, [
      { operation: keep ? 2 : 1, suffixesTried: 8, suffixesSkipped: skipped },
    ]);
    assert.equal(verdict.batchUpgrades, undefined);
    assert.equal(verdict.guarantee, "up-to-stop");
    assert.match(verdict.allOutcomesFailure.reason, /cannot exchange units 0 and 1/);
    assert.equal(verdict.certificateStartup, undefined);
    assert.equal(existsSync(out), false);
    const replay = mixedBatch({ padding, keep, providers: ["table.mjs"] });
    assert.equal(replay.status, keep ? 2 : 0, replay.verdict.reason);
    assert.equal(replay.verdict.incompleteBatchSearches, undefined);
    assert.equal(replay.verdict.certificateStartup.candidateCertifiedNormal, true);
    const { pair } = await import(path.join(replay.out, "entry.mjs"));
    assert.deepEqual(
      pair.slice(2),
      Array.from({ length: padding }, (_, i) => i)
    );
  }
});

test("upgrade and cutoff name the original batch after two moves, a rename and a refusal", () => {
  for (const padding of [0, 8]) {
    const { status, verdict } = mixedBatch({ prefix: true, keep: true, padding });
    assert.equal(status, padding ? 1 : 2, JSON.stringify(verdict));
    assert.deepEqual(
      verdict.guarantees.map(({ operation, level }) => [operation, level]),
      [
        [1, "all-outcomes"],
        [4, padding ? "up-to-stop" : "all-outcomes"],
      ]
    );
    assert.deepEqual(verdict.accepted, [1, 2, 4]);
    assert.equal(verdict.refused[0].operation, 3);
    if (padding) {
      assert.deepEqual(verdict.incompleteBatchSearches, [{ operation: 4, suffixesTried: 8, suffixesSkipped: 3 }]);
    } else {
      assert.equal(verdict.batchUpgrades[0].operation, 4);
    }
  }
});

// Nine moves have exactly eight mixed suffixes. The tenth adds one
// untried cut. A later explicit repair must not erase that distinction.
test("a later exact batch preserves the earlier search at the budget boundary", async () => {
  for (const padding of [5, 6]) {
    const options = { padding, providers: ["key.mjs", "table.mjs"] };
    const weak = mixedBatch(options);
    const repaired = mixedBatch({ ...options, repair: true });
    assert.equal(weak.status, 1, weak.verdict.reason);
    assert.equal(weak.verdict.guarantee, "up-to-stop");
    assert.equal(existsSync(weak.out), false);
    assert.equal(repaired.status, 0, repaired.verdict.reason);
    assert.deepEqual(
      repaired.verdict.guarantees.map(({ operation, level }) => [operation, level]),
      [
        [1, "up-to-stop"],
        [2, "all-outcomes"],
      ]
    );
    for (const { verdict } of [weak, repaired]) {
      assert.equal(verdict.batchUpgrades, undefined);
      assert.deepEqual(
        verdict.incompleteBatchSearches,
        padding === 5 ? undefined : [{ operation: 1, suffixesTried: 8, suffixesSkipped: 1 }]
      );
    }
    assert.equal(repaired.verdict.certificateStartup.candidateCertifiedNormal, true);
    const { pair } = await import(path.join(repaired.out, "entry.mjs"));
    assert.equal(pair[1].has(pair[0]), false);
    assert.equal(pair[2], true);
  }
});
