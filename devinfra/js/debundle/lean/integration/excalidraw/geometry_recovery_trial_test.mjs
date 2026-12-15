import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";
import { parse } from "yaml";
import { readChunkPaths } from "./chunk_paths.mjs";
import { units, verify } from "./preview_inventory.mjs";

const selectedOwners = [
  ["packages/math/point", "editor/packages/math/point.mjs"],
  ["packages/math/vector", "editor/packages/math/vector.mjs"],
  ["packages/math/line", "editor/packages/math/line.mjs"],
  ["packages/math/segment", "editor/packages/math/segment.mjs"],
  ["packages/math/polygon", "editor/packages/math/polygon.mjs"],
  ["packages/math/ellipse", "editor/packages/math/ellipse.mjs"],
];

const inputFiles = process.env.EXCALIDRAW_INPUTS.split(" ").map((file) => path.resolve(file));
const bundle = process.env.EXCALIDRAW_OUTPUTS.split(" ")
  .map((file) => path.resolve(file))
  .find((file) => file.endsWith("/bundle"));
const specFiles = process.env.EXCALIDRAW_SPEC_FILES.split(" ").map((file) => path.resolve(file));
const specConfig = inputFiles.find((file) => file.endsWith("/config.yaml"));
const specTemplate = specFiles.find((file) => file.endsWith("/spec/config_template.yaml"));
const deployment = specFiles.find((file) => file.endsWith("/spec/deployment.json"));
assert.ok(bundle, "missing production bundle");
assert.ok(specConfig, "missing generated authoring config");
assert.ok(specTemplate, "missing authored config template");
assert.ok(deployment, "missing Window deployment");
const modulesRoot = path.join(path.dirname(specTemplate), "modules");
const chunkIds = Array.from(new Set(Object.values(parse(readFileSync(specTemplate, "utf8")).module_roots)));

const original = readChunkPaths(process.env.EXCALIDRAW_INPUTS);
const chunks = chunkIds.flatMap((chunk) => {
  const source = original.get(chunk);
  assert.ok(source, `missing production input for ${chunk}`);
  return ["--chunk", `${chunk}=${source}`];
});
const hostPromises = [
  "ecmascript",
  "import-meta-absent-env",
  "window-startup",
  "typeof-require-undefined",
  "typeof-undefined:DO_NOT_EXPORT_CRC",
  "typeof-undefined:Buffer",
  "window-property-undefined:EXCALIDRAW_EXPORT_SOURCE",
  "typeof-undefined:global",
  "typeof-undefined:define",
  "typeof-undefined:__REACT_DEVTOOLS_GLOBAL_HOOK__",
];
const leading = hostPromises.flatMap((promise) => ["--host-promise", promise]);
const common = [
  "--renames=on",
  ...leading,
  "--spec-config",
  specConfig,
  "--modules-root",
  modulesRoot,
  ...chunks,
  path.join(bundle, "main.js"),
];

function runOperations(flags, output) {
  const result = spawnSync(process.env.OPERATIONS, [...flags, ...common, output], {
    encoding: "utf8",
    maxBuffer: 1 << 30,
  });
  assert.ifError(result.error);
  assert.equal(result.signal, null, result.stderr);
  return { ...result, verdict: JSON.parse(result.stdout) };
}

const strictOutput = path.join(process.env.TEST_TMPDIR, "strict");
const strict = runOperations(["--deployment", deployment], strictOutput);
assert.equal(strict.status, 1, strict.stdout + strict.stderr);
assert.equal(strict.verdict.status, "rejected");
assert.equal(strict.verdict.guarantee, "up-to-stop");
assert.equal(strict.verdict.reference?.end, "stopped");
assert.equal(existsSync(strictOutput), false, "strict refusal published an output tree");
console.log(
  JSON.stringify({
    trial: "strict",
    status: strict.verdict.status,
    guarantee: strict.verdict.guarantee,
    referenceEnd: strict.verdict.reference?.end,
  })
);

const preview = path.join(process.env.TEST_TMPDIR, "preview");
const placement = runOperations(["--placement-only", "--keep-going"], preview);
assert.equal(
  placement.status,
  0,
  JSON.stringify(
    placement.verdict.refused.map(({ operation, reason, request }) => ({
      operation,
      owner: request.moves?.[0]?.owner ?? request.owner,
      reason,
    }))
  )
);
assert.equal(placement.verdict.status, "accepted");
assert.equal(placement.verdict.mode, "placement-only");
assert.ok(existsSync(preview), "accepted placement did not emit its tree");

const editorSourceName = original.get("editor");
assert.ok(editorSourceName, "missing original editor chunk");
const editorSource = path.join(bundle, editorSourceName);
const sourceUnits = units(readFileSync(editorSource, "utf8"));
const renames = new Map(
  placement.verdict.renames.filter((rename) => rename.chunk === "editor").map((rename) => [rename.binding, rename.to])
);

const verifiedOwners = [];
for (const [owner, target] of selectedOwners) {
  const move = placement.verdict.moves.find(
    ({ chunk, owner: movedOwner }) => chunk === "editor" && movedOwner === owner
  );
  assert.ok(move, `Operations did not accept ${owner}`);
  assert.equal(move.target, target);
  const expected = move.units.map((ordinal) => {
    assert.ok(sourceUnits[ordinal], `missing editor unit ${ordinal}`);
    return { node: sourceUnits[ordinal], ordinal };
  });
  const bodyRows = verify(expected, readFileSync(path.join(preview, target), "utf8"), target, move.source, renames);
  verifiedOwners.push({ owner, target, physicalBodiesVerified: bodyRows.length });
}

const importOwner = (owner) => import(pathToFileURL(path.join(preview, `editor/packages/math/${owner}.mjs`)));
// Ellipse's authored imports initialize browser-bound editor modules; its emitted bodies are still
// checked above, while the existing browser smoke exercises the complete entry in a browser.
const [point, vector, line, segment, polygon] = await Promise.all([
  importOwner("point"),
  importOwner("vector"),
  importOwner("line"),
  importOwner("segment"),
  importOwner("polygon"),
]);
assert.deepEqual(vector.vector(3, 4), [3, 4]);
assert.deepEqual(line.line([0, 0], [1, 1]), [
  [0, 0],
  [1, 1],
]);

const openRing = [
  [0, 0],
  [2, 0],
  [2, 2],
  [0, 2],
];
const closedRing = polygon.polygonFromPoints(openRing);
assert.deepEqual(closedRing, [...openRing, openRing[0]]);
assert.equal(polygon.polygonIncludesPoint([1, 1], closedRing), true);
assert.equal(polygon.polygonIncludesPoint([3, 1], closedRing), false);
assert.equal(polygon.pointOnPolygon([1, 0], closedRing), true);

assert.deepEqual(point.pointScaleFromOrigin([2, 0], [0, 0], 0.5), [1, 0]);
assert.deepEqual(
  segment.lineSegmentIntersectionPoints(
    [
      [0, 0],
      [2, 2],
    ],
    [
      [0, 2],
      [2, 0],
    ]
  ),
  [1, 1]
);

console.log(JSON.stringify({ trial: "placement-only", status: placement.verdict.status, verifiedOwners }));
