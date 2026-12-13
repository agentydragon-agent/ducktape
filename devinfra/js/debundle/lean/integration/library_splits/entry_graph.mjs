import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import vm from "node:vm";

// Both the unsplit and split graphs start with the realm's unmodified intrinsics.
// These promises do not describe the outer Node process.
export const isolatedHost = [
  "--host-promise",
  "ecmascript",
  "--host-promise",
  "typeof-undefined:process",
  "--host-promise",
  "native-object-freeze",
];

// An own-property check misses inherited data and accessors. Checking presence
// also avoids reading a getter whose return value happens to be undefined.
export function absentGlobalProperty(context, key) {
  const root = vm.runInContext("this", context);
  assert.equal(Object.getOwnPropertyDescriptor(root, "globalThis")?.value, root, "changed globalThis binding");
  assert.equal(Reflect.has(root, key), false, `globalThis already has ${key}`);
  return `global-property-undefined:${key}`;
}

// Evaluate only the entry. All other modules must be reached through its imports.
export async function entryGraph(file, { observe } = {}) {
  const root = path.dirname(file);
  const context = vm.createContext({});
  assert.equal(vm.runInContext("typeof process", context), "undefined");
  const observations = observe?.(context);
  const modules = new Map();
  function load(route) {
    assert(route !== ".." && !route.startsWith("../") && !path.isAbsolute(route), route);
    if (!modules.has(route)) {
      const bytes = readFileSync(path.join(root, route));
      const source = bytes.toString("utf8");
      assert.ok(Buffer.from(source).equals(bytes), route);
      modules.set(route, new vm.SourceTextModule(source, { context, identifier: route }));
    }
    return modules.get(route);
  }
  const entry = load(path.basename(file));
  await entry.link((specifier, parent) => {
    assert(specifier.startsWith("./") || specifier.startsWith("../"), specifier);
    return load(path.posix.join(path.posix.dirname(parent.identifier), specifier));
  });
  await entry.evaluate();
  for (const module of modules.values()) assert.equal(module.status, "evaluated", module.identifier);
  if (observe) assert.deepEqual(observe(context, observations), observations);
  return { api: entry.namespace, modules, observations };
}
