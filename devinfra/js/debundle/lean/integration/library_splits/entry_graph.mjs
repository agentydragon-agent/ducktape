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

// Evaluate only the entry. All other modules must be reached through its imports.
export async function entryGraph(file, { errorRealm, freshGlobals = [], navigatorAbsent = false } = {}) {
  const root = path.dirname(file);
  const context = vm.createContext({});
  assert.equal(vm.runInContext("typeof process", context), "undefined");
  if (navigatorAbsent) {
    // Node's outer global can expose navigator even when these VM realms do not.
    assert.equal(vm.runInContext("typeof navigator", context), "undefined");
    assert.equal(vm.runInContext('"navigator" in globalThis', context), false);
  }
  if (freshGlobals.length) {
    const global = vm.runInContext("globalThis", context);
    assert.equal(Object.isExtensible(global), true);
    for (const key of freshGlobals) assert.equal(key in global, false, key);
  }
  if (errorRealm !== undefined) {
    // Check the constructor in this very context before evaluating the graph.
    assert.equal(errorRealm, "node");
    const ErrorCtor = vm.runInContext("Error", context);
    assert.deepEqual(Reflect.ownKeys(ErrorCtor), [
      "length",
      "name",
      "prototype",
      "captureStackTrace",
      "stackTraceLimit",
    ]);
    assert.equal(typeof ErrorCtor.captureStackTrace, "function");
    assert.deepEqual(Object.getOwnPropertyDescriptor(ErrorCtor, "captureStackTrace"), {
      value: ErrorCtor.captureStackTrace,
      writable: true,
      enumerable: false,
      configurable: true,
    });
    assert.deepEqual(Object.getOwnPropertyDescriptor(ErrorCtor, "stackTraceLimit"), {
      value: 10,
      writable: true,
      enumerable: true,
      configurable: true,
    });
  }
  const modules = new Map();
  const sources = new Map();
  function load(route) {
    assert(route !== ".." && !route.startsWith("../") && !path.isAbsolute(route), route);
    if (!modules.has(route)) {
      const bytes = readFileSync(path.join(root, route));
      const source = bytes.toString("utf8");
      assert.ok(Buffer.from(source).equals(bytes), route);
      sources.set(route, source);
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
  return { api: entry.namespace, modules, sources };
}
