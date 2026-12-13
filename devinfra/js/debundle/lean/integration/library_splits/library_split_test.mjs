import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { absentGlobalProperty, entryGraph, isolatedHost, toStringCall } from "./entry_graph.mjs";
import { exercise, smoke } from "./smoke.mjs";

const input = path.resolve(process.argv[2]);
const library = path.basename(input, ".mjs");
const spec = path.join(import.meta.dirname, library);
const out = path.join(process.env.TEST_TMPDIR, "split");
const baseline = await smoke(library, input);
assert.ok(baseline.ok, baseline.error);

const recipes = {
  acorn: { moduleName: "whitespace", names: ["isNewLine", "nextLineBreak"], aliases: ["isNewLine"] },
  lodash: { moduleName: "array", names: ["arrayMap", "baseSlice"], aliases: [] },
  semver: {
    moduleName: "commonjs",
    names: [
      "__commonJS",
      "__create",
      "__defProp",
      "__getOwnPropDesc",
      "__getOwnPropNames",
      "__getProtoOf",
      "__hasOwnProp",
    ],
    aliases: [],
  },
  zod: { errorRealm: "node", moduleName: "format", names: ["joinValues", "stringifyPrimitive"], aliases: [] },
};
const { moduleName, names, aliases, errorRealm } = recipes[library];
const target = `main/${moduleName}.mjs`;

const sharedKey = "__core-js_shared__";

function lodashHost(context, previous) {
  const types = vm.runInContext("({ global: typeof global, self: typeof self })", context);
  const base = ["ecmascript"];
  for (const [name, type] of Object.entries(types)) {
    assert.equal(type, "undefined", name);
    base.push(`typeof-undefined:${name}`);
  }
  return { base, property: absentGlobalProperty(context, sharedKey), method: toStringCall(context, previous?.method) };
}

const load = (file) => entryGraph(file, { errorRealm, observe: library === "lodash" ? lodashHost : undefined });
const original = await load(input);
assert.deepEqual(exercise(library, original.api), baseline.value);

function split(flags, output, status) {
  const run = spawnSync(
    process.env.OPERATIONS,
    [
      ...flags,
      "--spec-config",
      path.join(spec, "config.yaml"),
      "--modules-root",
      path.join(spec, "modules"),
      "--chunk",
      `main=${library}.mjs`,
      input,
      output,
    ],
    { encoding: "utf8" }
  );
  assert.ifError(run.error);
  assert.equal(run.status, status, run.stdout + run.stderr);
  return JSON.parse(run.stdout);
}

if (library === "zod") {
  const strict = path.join(process.env.TEST_TMPDIR, "certified");
  const refusal = split([...isolatedHost, "--reference-error-realm", errorRealm], strict, 1);
  assert.equal(refusal.mode, "certified-startup");
  assert.equal(refusal.status, "rejected");
  assert.equal(refusal.referenceErrorRealm, errorRealm);
  assert.equal(refusal.guarantee, "all-outcomes");
  assert.deepEqual(
    refusal.moves.map(({ target, units }) => [target, units]),
    [[target, [17, 54]]]
  );
  assert.equal(refusal.reference.end, "stopped");
  assert.equal(refusal.reference.position, 57);
  assert.equal(refusal.reference.reason, "unimplemented host function %BigInt%");
  assert.equal(refusal.certificateStartup, undefined);
  assert.equal(existsSync(strict), false);
}

// The Lodash and Zod API checks exercise the placement preview only.
const preview = library === "lodash" || library === "zod";
const flags = library === "semver" ? isolatedHost : ["--host-promise", "ecmascript"];
const verdict = split(preview ? ["--placement-only"] : flags, out, 0);
const entry = path.join(out, path.basename(input));
assert.equal(verdict.status, "accepted");
if (preview) {
  assert.equal(verdict.mode, "placement-only");
  assert.equal(verdict.certificateStartup, undefined);
} else {
  assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "covered" }]);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
}
assert.deepEqual(
  verdict.moves.map((m) => m.target),
  [target]
);
assert.deepEqual(Object.values(verdict.moves[0].members).flatMap(Object.keys).sort(), names);

if (library === "zod") assert.deepEqual(verdict.moves[0].units, [17, 54]);

function checkLodashStop(promises, position, diagnostic, coverage = "after-stop", deployment) {
  const dir = mkdtempSync(path.join(process.env.TEST_TMPDIR, `strict-${position}-`));
  const destination = path.join(dir, "out");
  const args = promises.flatMap((id) => ["--host-promise", id]);
  if (deployment) {
    const file = path.join(dir, "deployment.json");
    writeFileSync(file, JSON.stringify(deployment));
    args.push("--deployment", file);
  }
  const result = split(args, destination, 1);
  assert.deepEqual(result.deployment, deployment);
  assert.equal(result.status, "rejected");
  assert.equal(result.mode, "certified-startup");
  assert.equal(result.certificateStartup, undefined);
  assert.equal(existsSync(destination), false);
  assert.deepEqual(result.moves, verdict.moves);
  assert.deepEqual(
    result.hostPromises
      .filter((p) => p.impliedBy === null)
      .map((p) => p.id)
      .sort(),
    promises.toSorted()
  );
  assert.deepEqual(result.guarantees, [{ operation: 1, level: "all-outcomes", coverage }]);
  assert.deepEqual(result.reference, {
    world: deployment ? "deployment" : "reference",
    end: "stopped",
    module: "lodash.mjs",
    units: 669,
    ordinal: position,
    position,
    ...diagnostic,
  });
}

if (library === "lodash") {
  // Every strict run checks the same complete recipe as the executable preview.
  const { base, property, method } = original.observations;
  checkLodashStop(["ecmascript"], 0, { cause: "reference-world", reason: "typeof global" });
  checkLodashStop(base, 3, { cause: "reference-world", reason: "unimplemented host function %Function%" });
  const isolated = [...base, "ecmascript-global"];
  checkLodashStop(
    isolated,
    65,
    {
      cause: "reference-world",
      reason: `unsupported host reference globalThis.${sharedKey}`,
      unansweredHostRef: { kind: "property", receiver: "globalThis", key: sharedKey },
    },
    "straddles-stop"
  );
  checkLodashStop(
    [...isolated, property],
    80,
    { cause: "reference-world", reason: "unimplemented host function %Function.prototype.toString%" },
    "straddles-stop"
  );
  checkLodashStop(
    [...isolated, property],
    87,
    { cause: "model", reason: "a symbol property of host value %WeakMap%" },
    "straddles-stop",
    method.tag.native.deployment
  );
  checkLodashStop(
    [...isolated, property],
    87,
    {
      cause: "reference-world",
      reason: "unsupported host reference Object.prototype.toString.call",
      unansweredHostRef: { kind: "property", receiver: "Object.prototype.toString", key: "call" },
    },
    "straddles-stop",
    method.tag.deployment
  );
  checkLodashStop(
    [...isolated, property],
    87,
    { cause: "reference-world", reason: "unimplemented host function Object.prototype.toString" },
    "straddles-stop",
    method.deployment
  );
}

function checkLinks({ api, modules }) {
  const moved = modules.get(target);
  assert.ok(moved, `entry did not load ${target}`);
  assert.deepEqual([...modules.keys()], [path.basename(input), target]);
  assert.deepEqual(Object.keys(moved.namespace), names);
  assert.deepEqual(
    names.filter((name) => Object.hasOwn(api, name)),
    aliases
  );
  for (const name of aliases) assert.equal(api[name], moved.namespace[name], name);
}
const graph = await load(entry);
checkLinks(graph);
if (library === "lodash")
  assert.deepEqual(graph.observations.method.deployment, original.observations.method.deployment);
assert.deepEqual(Object.keys(graph.api), Object.keys(original.api));
assert.deepEqual(exercise(library, graph.api), baseline.value);
assert.deepEqual(await smoke(library, entry), baseline);

// A copy of the original entry passes API comparison even if it never loads the new module.
const control = path.join(process.env.TEST_TMPDIR, "control");
mkdirSync(path.join(control, "main"), { recursive: true });
const copy = path.join(control, path.basename(input));
copyFileSync(input, copy);
copyFileSync(path.join(out, target), path.join(control, target));
const detached = await load(copy);
assert.deepEqual(exercise(library, detached.api), baseline.value);
assert.throws(() => checkLinks(detached), /entry did not load/);

// Perturb only the control. Prove that even the private bindings are actually
// called by entry initialization or by the public API exercises.
copyFileSync(entry, copy);
for (const name of names) {
  writeFileSync(
    path.join(control, target),
    graph.sources.get(target) +
      `
${name} = () => { throw new Error("called ${name}"); };
`
  );
  await assert.rejects(async () => exercise(library, (await load(copy)).api), { message: `called ${name}` });
}
