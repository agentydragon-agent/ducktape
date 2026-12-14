import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, writeFileSync } from "node:fs";
import path from "node:path";
import { isProxy } from "node:util/types";
import vm from "node:vm";
import { entryGraph, toStringCall } from "./entry_graph.mjs";
import { smoke } from "./smoke.mjs";

const input = path.resolve(process.argv[2]);
const spec = path.join(import.meta.dirname, "lodash");
const root = process.env.TEST_TMPDIR;
const out = path.join(root, "source-only");
const receipt = JSON.parse(execFileSync(process.env.WHOLE_VIEW, [input, spec, out], { encoding: "utf8" }));
console.log("Whole view", JSON.stringify(receipt));
// Aggregate regression checks only. The Lean gate derives and checks each row.
assert.equal(receipt.sites, 217);
assert.equal(receipt.bytes, 61481);

// Measure the current CLI's supported observations before and after evaluation.
function observe(context, previous) {
  const call = toStringCall(context, previous?.call);
  const { native } = call.tag;
  const global = vm.runInContext("globalThis", context);
  for (const key of ["global", "self", "exports"]) assert.equal(vm.runInContext("typeof " + key, context), "undefined");
  assert(!Reflect.has(global, "__core-js_shared__"));
  assert.equal(native.fn("return this")(), global);
  const deployment = { ...call.deployment, profile: "node-isolated-vm", codeGeneration: { strings: true } };
  const refs = {};
  for (const name of ["Object", "WeakMap", "Set", "Map", "Object.create", "Object.defineProperty"]) {
    const key = name.split(".").at(-1);
    const owner = name.includes(".") ? native.object : global;
    const fn = Object.getOwnPropertyDescriptor(owner, key).value;
    if (previous) assert.equal(fn, previous.refs[name]);
    assert(typeof fn === "function" && !isProxy(fn));
    assert.equal(Object.getPrototypeOf(fn), native.functionProto);
    assert.equal(vm.runInContext(name, context), fn);
    refs[name] = fn;
    const field = key[0].toLowerCase() + key.slice(1);
    const receiver = "%" + name + "%";
    deployment[field + "Source"] = {
      callee: deployment.callee,
      receiver,
      arguments: [],
      source: Reflect.apply(native.method, fn, []),
    };
    if (name !== "WeakMap" && name !== "Object") {
      assert(!Reflect.has(fn, Symbol.toStringTag));
      deployment[field + "Tag"] = {
        receiver,
        key: "Symbol.toStringTag",
        own: false,
        prototype: "%Function.prototype%",
        ordinaryCallable: true,
      };
    }
  }
  deployment.weakMapToString = {
    callee: "Object.prototype.toString",
    receiver: "%WeakMap%",
    arguments: [],
    result: Reflect.apply(call.call, call.method, [refs.WeakMap]),
  };
  return { call, refs, deployment };
}

const { deployment } = (await entryGraph(input, { observe })).observations;
const entry = path.join(out, path.basename(input));
const installed = await entryGraph(entry, { observe });
assert(installed.modules.size > 1);
assert.deepEqual(installed.observations.deployment, deployment);
const baseline = await smoke("lodash", input);
assert(baseline.ok, baseline.error);
assert.deepEqual(await smoke("lodash", entry), baseline);

const profile = path.join(root, "profile.json");
writeFileSync(profile, JSON.stringify(deployment));
const strict = path.join(root, "strict");
const promises = [
  "typeof-undefined:global",
  "typeof-undefined:self",
  "ecmascript",
  "ecmascript-global",
  "global-property-undefined:__core-js_shared__",
  "typeof-undefined:exports",
];
const run = spawnSync(
  process.env.OPERATIONS,
  [
    ...promises.flatMap((p) => ["--host-promise", p]),
    "--deployment",
    profile,
    "--spec-config",
    path.join(spec, "config.yaml"),
    "--modules-root",
    path.join(spec, "modules"),
    "--chunk",
    "main=" + path.basename(input),
    input,
    strict,
  ],
  { encoding: "utf8" }
);
assert.ifError(run.error);
assert.equal(run.status, 1, run.stderr);
const report = JSON.parse(run.stdout);
console.log("Strict refusal", report.reason, report.reference?.end, report.reference?.reason);
assert.equal(report.mode, "certified-startup");
assert.equal(report.status, "rejected");
assert.equal(report.reference.end, "stopped");
assert.equal(report.reference.position, 404);
assert.equal(report.reference.reason, "unsupported host reference globalThis.DataView");
assert(!Object.hasOwn(report, "certificateStartup"));
assert.deepEqual(report.deployment, deployment);
assert.deepEqual(report.moves, receipt.moves);
assert.deepEqual(
  report.hostPromises.filter((p) => p.impliedBy === null).map((p) => p.id),
  promises
);
assert(!existsSync(strict));
