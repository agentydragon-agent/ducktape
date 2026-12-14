import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import path from "node:path";
import vm from "node:vm";

// Native control only. A fresh VM supplies the initial environment; the
// observation is scoped to that context and never enters an Operations verdict.
export function isolatedRealm() {
  return vm.createContext(vm.constants.DONT_CONTEXTIFY, { codeGeneration: { strings: false, wasm: false } });
}

const observations = new WeakSet();

export function observeInitialSlot(context, key) {
  assert.ok(Object.isExtensible(context), "nonextensible global");
  assert.match(key, /^[a-zA-Z][a-zA-Z0-9_]*$/);
  // A property spelling need not be legal as a module binding.
  new vm.SourceTextModule("let " + key + ";", { context });
  assert.ok(!["document", "navigator", "process", "window"].includes(key), "reserved host key");
  assert.ok(!(key in context), "existing own or inherited property");
  assert.equal(vm.runInContext("typeof " + key, context), "undefined");
  // Even an initialized lexical binding with value undefined masks a slot.
  assert.throws(() => vm.runInContext(key, context), { name: "ReferenceError" }, "existing lexical binding");
  const evidence = Object.freeze({ version: 1, context, key });
  observations.add(evidence);
  return evidence;
}

export async function runWithSlot(entry, context, key, evidence) {
  assert.equal(evidence?.version, 1, "missing or unsupported slot observation");
  assert.ok(observations.delete(evidence), "unverified or reused observation");
  assert.equal(evidence.context, context, "different realm");
  assert.equal(evidence.key, key, "different slot");
  const modules = new Map();
  function load(file) {
    if (!modules.has(file)) {
      modules.set(file, new vm.SourceTextModule(readFileSync(file, "utf8"), { context, identifier: file }));
    }
    return modules.get(file);
  }
  const main = load(entry);
  await main.link((spec, parent) => load(path.resolve(path.dirname(parent.identifier), spec)));
  // Recheck after linking. A saved observation cannot establish current absence.
  observeInitialSlot(context, key);
  await main.evaluate();
}
