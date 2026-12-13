// Excalidraw Operations run: resolve the authored spec in-process, then
// rename the moved members. The owners are checked as one batch; if it is
// refused, one at a time. A refused owner or rename is a finding; the owner's
// units stay in their chunk. Test arguments (`--test_arg`) are passed to the
// CLI: `--sequential` and `--exclude CHUNK::OWNER` are resolution options;
// anything else is a leading flag, for example `--host-promise ID`. The targets pass
// `--host-promise ecmascript --host-promise import-meta-absent-env`.
// Writes `report.json` to the undeclared outputs.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { parse } from "yaml";
import { readChunkPaths } from "./chunk_paths.mjs";

// The resolver reads chunks staged under stable IDs (`gen_inputs.py`); the
// esbuild output keeps the hashed names its imports use, so it is the graph.
const bundle = process.env.EXCALIDRAW_OUTPUTS.split(" ").find((file) => file.endsWith("/bundle"));
assert(bundle, "missing esbuild output directory");
const original = readChunkPaths(process.env.EXCALIDRAW_INPUTS);
const specFiles = process.env.EXCALIDRAW_SPEC_FILES.split(" ").map((file) => path.resolve(file));
const specConfig = process.env.EXCALIDRAW_INPUTS.split(" ").find((file) => file.endsWith("/config.yaml"));
assert(specConfig, "missing generated authoring config");
const specTemplate = specFiles.find((file) => file.endsWith("/spec/config_template.yaml"));
assert(specTemplate, "missing authored config template");
const modulesRoot = path.join(path.dirname(specTemplate), "modules");
const publication = process.argv[2] === "--check-publication";
const template = specFiles.find((file) => file.endsWith("/spec/deployment.json"));
if (publication) assert(template, "missing Window deployment");
let deployment = template;
let picker;
let navigatorData;
let origin;
let ratio;
let clock = [];
const resolvedOptions = [];
const leading = [];
for (let i = publication ? 3 : 2; i < process.argv.length; i++) {
  const arg = process.argv[i];
  if (publication && arg === "--frame-deployment") {
    deployment = process.argv[++i];
    const base = JSON.parse(readFileSync(template, "utf8"));
    const measured = JSON.parse(readFileSync(deployment, "utf8"));
    picker = measured.features.openFilePicker;
    if (picker !== undefined) assert.equal(picker, true);
    navigatorData = measured.navigator;
    origin = measured.origin;
    ratio = measured.devicePixelRatio;
    if (measured.startup !== undefined) {
      assert(ratio);
      clock = measured.startup.now;
      assert(Array.isArray(clock) && clock.every(Number.isSafeInteger));
    }
    if (origin !== undefined) {
      assert(navigatorData);
      assert.equal(typeof origin, "string");
    }
    if (ratio !== undefined) {
      assert(origin);
      assert(Number.isFinite(ratio) && ratio > 0);
    }
    const features = { ...base.features, topLevel: true };
    if (picker !== undefined) features.openFilePicker = picker;
    if (navigatorData !== undefined) {
      assert.equal(picker, true);
      const { clipboardPresent, ...strings } = navigatorData;
      if (clipboardPresent !== undefined) {
        assert.equal(clipboardPresent, true);
        assert.equal(clock.length, 1);
      }
      assert.deepEqual(Object.keys(strings).sort(), ["platform", "userAgent"]);
      assert(Object.values(strings).every((value) => typeof value === "string" && value.length > 0));
      features.windowPresence = { netscape: false, ResizeObserver: true };
    }
    assert.deepEqual(measured, {
      ...base,
      features,
      ...(navigatorData === undefined ? {} : { navigator: navigatorData }),
      ...(origin === undefined ? {} : { origin }),
      ...(ratio === undefined ? {} : { devicePixelRatio: ratio }),
      ...(measured.startup === undefined ? {} : { startup: { now: clock } }),
    });
  } else if (arg === "--sequential") resolvedOptions.push(arg);
  else if (arg === "--exclude") resolvedOptions.push(arg, process.argv[++i]);
  else leading.push(arg);
}
const output = path.join(process.env.TEST_TMPDIR, "split");
const args = [
  ...(publication ? ["--renames=on", "--deployment", deployment] : ["--placement-only", "--keep-going"]),
  ...leading,
  "--spec-config",
  specConfig,
  "--modules-root",
  modulesRoot,
  ...resolvedOptions,
  ...Array.from(new Set(Object.values(parse(readFileSync(specTemplate, "utf8")).module_roots))).flatMap((chunk) => [
    "--chunk",
    `${chunk}=${original.get(chunk)}`,
  ]),
  path.join(bundle, "main.js"),
  output,
];
const start = performance.now();
const result = spawnSync(process.env.OPERATIONS, args, { encoding: "utf8", maxBuffer: 1 << 30 });
const elapsedMs = Math.round(performance.now() - start);
assert.ifError(result.error);
assert.equal(result.signal, null, result.stderr);
const verdict = JSON.parse(result.stdout);
if (publication) {
  assert.equal(verdict.reference.world, "deployment");
  assert.deepEqual(verdict.deployment, JSON.parse(readFileSync(deployment, "utf8")));
  writeFileSync(path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, "publication-verdict.json"), result.stdout);
  const order = (a, b) => a.chunk.localeCompare(b.chunk) || a.owner.localeCompare(b.owner);
  const pin = JSON.parse(readFileSync(new URL("./operations_accepted_placements.json", import.meta.url), "utf8"));
  const placements = verdict.moves.map(({ chunk, owner, units }) => ({ chunk, owner, units }));
  assert.deepEqual(placements.sort(order), pin.sort(order));
  if (result.status === 0) {
    assert.equal(verdict.status, "accepted");
    assert.equal(verdict.guarantee, "all-outcomes");
    assert.equal(verdict.certificateStartup.end, "normal");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert(existsSync(path.join(output, "main.js")));
  } else {
    assert.equal(result.status, 1, result.stderr);
    assert.equal(verdict.status, "rejected");
    assert.equal(verdict.guarantee, "up-to-stop");
    assert.equal(verdict.reason, "startup requires all-outcomes equivalence; the final layout proves up-to-stop");
    let blocker;
    if (picker === undefined) {
      blocker = {
        cause: "model",
        ordinal: 353,
        position: 478,
        reason:
          deployment === template
            ? "unsupported host in top in window"
            : "unsupported host in showOpenFilePicker in window",
      };
    } else if (navigatorData === undefined) {
      blocker = {
        cause: "reference-world",
        ordinal: 376,
        position: 501,
        reason: "unsupported host reference navigator.platform",
        unansweredHostRef: { kind: "property", receiver: "navigator", key: "platform" },
      };
    } else if (origin === undefined) {
      blocker = {
        cause: "reference-world",
        ordinal: 426,
        position: 551,
        reason: "unsupported host reference location.origin",
        unansweredHostRef: { kind: "property", receiver: "location", key: "origin" },
      };
    } else if (ratio === undefined) {
      blocker = {
        cause: "reference-world",
        ordinal: 474,
        position: 599,
        reason: "unsupported host reference devicePixelRatio",
        unansweredHostRef: { kind: "binding", name: "devicePixelRatio" },
      };
    } else if (!clock.length) {
      blocker = {
        cause: "reference-world",
        ordinal: 1428,
        position: 1553,
        reason: "Date.now exhausted the deployment input",
      };
    } else if (navigatorData.clipboardPresent === undefined) {
      blocker = {
        cause: "model",
        ordinal: 1620,
        position: 1745,
        reason: "unclassified host in clipboard in navigator",
      };
    } else {
      blocker = {
        cause: "reference-world",
        ordinal: 1620,
        position: 1745,
        reason: "unsupported host reference navigator.clipboard",
        unansweredHostRef: { kind: "property", receiver: "navigator", key: "clipboard" },
      };
    }
    assert.deepEqual(verdict.reference, {
      world: "deployment",
      end: "stopped",
      nowConsumed: clock.length,
      module: original.get("editor"),
      units: 3531,
      ...blocker,
    });
    assert.equal(existsSync(output), false);
    assert.equal(verdict.certificateStartup, undefined);
  }
  console.log(JSON.stringify({ status: verdict.status, guarantee: verdict.guarantee, reason: verdict.reason }));
  process.exit(0);
}
// A rejected invocation (for example an unknown flag) has no per-operation outcomes.
assert(verdict.refused, verdict.reason);
const owner = ({ chunk, owner, units }) => ({ chunk, owner, units: units.length });
const isRename = ({ request }) => request.op === "rename";
const renameRefusals = verdict.refused.filter(isRename);
const refusedRenames = {};
for (const { category } of renameRefusals) refusedRenames[category] = (refusedRenames[category] ?? 0) + 1;
const report = {
  status: verdict.status,
  hostPromises: verdict.hostPromises?.map(({ id, impliedBy }) => (impliedBy ? `${id} (implied by ${impliedBy})` : id)),
  exitCode: result.status,
  elapsedMs,
  reason: verdict.reason,
  batchRefusal: verdict.batchRefusal,
  // Accepted moves and the guarantee levels of their checks are in the same order.
  accepted: (verdict.moves ?? []).map((move, i) => ({
    ...owner(move),
    level: verdict.guarantees?.[i]?.level,
    coverage: verdict.guarantees?.[i]?.coverage,
  })),
  guarantee: verdict.guarantee,
  reference: verdict.reference,
  // A refused run of owners is one refusal whose request lists its `moves`.
  refused: verdict.refused
    .filter((refusal) => !isRename(refusal))
    .flatMap(({ operation, request, reason, missingDependencies }) =>
      (request.moves ?? [request]).map((move) => ({ operation, ...owner(move), reason, missingDependencies }))
    ),
  renames: verdict.renames ?? [],
  refusedRenames: renameRefusals.map(({ operation, request, reason, category }) => ({
    operation,
    ...request,
    category,
    reason,
  })),
};
if (report.batchRefusal) {
  const { implicated, reason } = report.batchRefusal;
  console.log(`batch refused, implicating moves ${JSON.stringify(implicated)}: ${reason}`);
}
for (const refusal of report.refused) {
  console.log(`refused ${refusal.chunk}::${refusal.owner} (${refusal.units} units): ${refusal.reason}`);
}
// Back-edge refusals by why the binding stayed in its chunk (README § No back edges).
const backEdges = {};
for (const { missingDependencies = [] } of report.refused) {
  for (const { status } of missingDependencies) backEdges[status] = (backEdges[status] ?? 0) + 1;
}
const backEdgeOwners = report.refused.filter(({ missingDependencies }) => missingDependencies).length;
console.log(
  JSON.stringify({
    status: report.status,
    hostPromises: report.hostPromises,
    elapsedMs,
    accepted: report.accepted.length,
    acceptedUnits: report.accepted.reduce((sum, move) => sum + move.units, 0),
    guarantee: report.guarantee,
    levels: Object.fromEntries(
      Object.entries(Object.groupBy(report.accepted, ({ level }) => level)).map(([level, moves]) => [
        level,
        moves.length,
      ])
    ),
    coverage: Object.fromEntries(
      Object.entries(Object.groupBy(report.accepted, ({ coverage }) => coverage)).map(([coverage, moves]) => [
        coverage,
        moves.length,
      ])
    ),
    reference: report.reference,
    refused: report.refused.length,
    renamed: report.renames.length,
    refusedRenames,
    backEdgeOwners,
    backEdges,
  })
);
writeFileSync(
  path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, "report.json"),
  JSON.stringify(report, null, 2) + "\n"
);
assert.equal(result.status, 0, verdict.reason);
assert.equal(report.status, "accepted");
