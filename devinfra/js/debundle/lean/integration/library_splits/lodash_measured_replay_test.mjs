import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { isProxy } from "node:util/types";
import vm from "node:vm";
import { entryGraph, toStringCall } from "./entry_graph.mjs";
import { smoke } from "./smoke.mjs";

const input = path.resolve(process.argv[2]);
const spec = path.join(import.meta.dirname, "lodash");
const root = process.env.TEST_TMPDIR;
const promises = [
  "typeof-undefined:global",
  "typeof-undefined:self",
  "ecmascript",
  "ecmascript-global",
  "global-property-undefined:__core-js_shared__",
  "typeof-undefined:exports",
];

// Measure before and verify again after module evaluation in each isolated realm.
function observe(context, previous) {
  const call = toStringCall(context, previous?.call);
  const { native } = call.tag;
  const global = vm.runInContext("globalThis", context);
  for (const key of ["global", "self", "exports"]) assert.equal(vm.runInContext("typeof " + key, context), "undefined");
  assert(!Reflect.has(global, "__core-js_shared__"));
  assert.equal(global["__core-js_shared__"], undefined);
  assert.equal(native.fn("return this")(), global);
  const deployment = { ...call.deployment, profile: "node-isolated-vm", codeGeneration: { strings: true } };
  const refs = {};
  for (const name of [
    "Object",
    "DataView",
    "ArrayBuffer",
    "WeakMap",
    "Set",
    "Map",
    "Promise",
    "Object.create",
    "Object.defineProperty",
  ]) {
    const key = name.split(".").at(-1);
    const owner = name.includes(".") ? native.object : global;
    const { value: fn, writable, enumerable, configurable } = Object.getOwnPropertyDescriptor(owner, key);
    if (previous) assert.equal(fn, previous.refs[name]);
    assert(typeof fn === "function" && !isProxy(fn));
    assert.equal(Object.getPrototypeOf(fn), native.functionProto);
    assert.equal(vm.runInContext(name, context), fn);
    refs[name] = fn;
    const receiver = "%" + name + "%";
    const prototype = "%Function.prototype%";
    if (name === "DataView") {
      deployment.globalConstructors = {
        DataView: { receiver: "globalThis", value: receiver, prototype, writable, enumerable, configurable },
      };
    }
    if (name === "ArrayBuffer") {
      deployment.constructorBindings = { ArrayBuffer: { value: receiver, prototype } };
      continue;
    }
    const field = key[0].toLowerCase() + key.slice(1);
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
        prototype,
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
  const proto = Object.getOwnPropertyDescriptor(refs.DataView, "prototype").value;
  const sample = vm.runInContext("new DataView(new ArrayBuffer(1))", context);
  assert(!isProxy(proto) && !Object.hasOwn(sample, Symbol.toStringTag));
  assert.equal(Object.getPrototypeOf(sample), proto);
  deployment.dataViewPrototypeTag = {
    receiver: "%DataView.prototype%",
    key: "Symbol.toStringTag",
    ...Object.getOwnPropertyDescriptor(proto, Symbol.toStringTag),
  };
  return { call, refs, deployment };
}

const original = await entryGraph(input, { observe });
const { deployment } = original.observations;
const profile = path.join(root, "profile.json");
writeFileSync(profile, JSON.stringify(deployment));

// Independent stock refusal. Only the measured profile and resolved requests
// are reused; the CLI never supplies a candidate or a placement preview.
const strictDir = path.join(root, "strict");
const stock = spawnSync(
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
    strictDir,
  ],
  { encoding: "utf8" }
);
assert.ifError(stock.error);
assert.equal(stock.status, 1, stock.stderr);
const report = JSON.parse(stock.stdout);
assert.equal(report.mode, "certified-startup");
assert.equal(report.status, "rejected");
assert.equal(report.reference.end, "stopped");
assert.equal(report.reference.reason, "unimplemented host function %Function.prototype.toString%");
assert.deepEqual(report.deployment, deployment);
assert.deepEqual(
  report.hostPromises.filter((p) => p.impliedBy === null).map((p) => p.id),
  promises
);
assert(!existsSync(strictDir));
const strict = path.join(root, "strict.json");
writeFileSync(strict, stock.stdout);

// Fixed external inputs in ms, on opposite sides of a 16 ms interval.
// The first pair was observed with a Proxy; the second was sampled outside
// the bundle. Neither claims to be a trace of the unmodified native clock.
const clocks = [
  [1797243233478, 1797243233478], // 03ac6edb-aaf3-4c11-8cc8-145d87f0c445
  [1797244493323, 1797244493355], // 76da52a9-3ed7-4253-bd7e-da861108a026
];
const out = path.join(root, "checked");
const receipt = JSON.parse(
  execFileSync(process.env.MEASURED_REPLAY, [input, spec, strict, JSON.stringify(clocks), out], { encoding: "utf8" })
);
// Compare the actual dispatcher's numeric replies without rounding UInt64s through JSON.
function numberBits(value) {
  const view = new DataView(new ArrayBuffer(8));
  view.setFloat64(0, value);
  return view.getBigUint64(0).toString();
}
assert.equal(receipt.runs.length, clocks.length);
for (const [i, run] of receipt.runs.entries()) {
  assert.deepEqual(run.clock, clocks[i]);
  assert.deepEqual(run.replyBits, clocks[i].map(numberBits));
  assert.equal(run.consumed, run.clock.length);
  assert(run.sources > 0);
  assert.deepEqual([run.frames, run.reactions, run.resolvers, run.callbacks, run.pendingCopy], [0, 0, 0, 0, false]);
}
console.log("Conditional measured startup", JSON.stringify(receipt.runs));
function digest(file) {
  return createHash("sha256").update(readFileSync(file)).digest("hex");
}
assert.equal(digest(input), receipt.input);
for (const [name, hash] of Object.entries(receipt.files)) assert.equal(digest(path.join(out, name)), hash);
const entry = path.join(out, path.basename(input));

// This VM explicitly has a finite external clock. The replacement changes
// function identity and source. Neither is assumed to be unobservable.
async function replay(file, times) {
  let used = 0;
  let next;
  const graph = await entryGraph(file, {
    observe(context, prior) {
      if (!prior) {
        const install = vm.runInContext("(read) => (Date.now = ({now(){return read()}}).now)", context);
        next = install(() => {
          const index = used++;
          assert(index < times.length, "clock exhausted");
          return times[index];
        });
      }
      assert.equal(vm.runInContext("Date.now", context), next);
      return observe(context, prior);
    },
  });
  assert.equal(used, times.length);
  assert.deepEqual(graph.observations.deployment, deployment);
  if (file === entry) assert(graph.modules.size > 1);
  return graph.api;
}

function exercise({ chunk, groupBy }) {
  return JSON.parse(JSON.stringify([chunk([1, 2, 3], 2), groupBy([1, 2, 3], (n) => n % 2)]));
}
const expected = exercise(original.api);
for (const times of clocks) {
  assert.deepEqual(exercise(await replay(input, times)), expected);
  assert.deepEqual(exercise(await replay(entry, times)), expected);
}

// Separate smoke control with native clocks.
const installed = await entryGraph(entry, { observe });
assert(installed.modules.size > 1);
assert.deepEqual(installed.observations.deployment, deployment);
assert.deepEqual(exercise(installed.api), expected);
const baseline = await smoke("lodash", input);
assert(baseline.ok, baseline.error);
assert.deepEqual(await smoke("lodash", entry), baseline);
