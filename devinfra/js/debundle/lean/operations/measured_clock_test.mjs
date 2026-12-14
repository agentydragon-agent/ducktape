import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import vm from "node:vm";

const root = process.env.TEST_TMPDIR;
writeFileSync(path.join(root, "start.mjs"), "export const first = Date.now();");
for (const name of ["normal", "early"]) {
  writeFileSync(
    path.join(root, name + ".mjs"),
    "import {first} from './start.mjs'; function read(){return Date.now();}" +
      (name === "early" ? "throw 'early';" : "") +
      "export const second = read();"
  );
}

// Observe exported values in the executing realm, without replacing Date
// or its method. Evaluate the dependency first and let real time pass
// between module evaluations; neither the wait nor a clock value is JS input.
async function capture(name, split) {
  const context = vm.createContext({});
  const now = vm.runInContext("Date.now", context);
  const modules = new Map();
  function load(file) {
    if (!modules.has(file)) {
      modules.set(file, new vm.SourceTextModule(readFileSync(file, "utf8"), { context, identifier: file }));
    }
    return modules.get(file);
  }
  const entry = load(path.join(root, split ? name + "/entry.mjs" : name + ".mjs"));
  await entry.link((specifier, parent) => load(path.resolve(path.dirname(parent.identifier), specifier)));
  assert.equal(modules.size, split ? 3 : 2);
  const start = modules.get(path.join(root, split ? name : "", "start.mjs"));
  await start.evaluate();
  const first = start.namespace.first;
  assert(Number.isSafeInteger(first));
  await delay(10);
  const times = [first];
  if (name === "early") {
    await assert.rejects(entry.evaluate(), (err) => err === "early");
  } else {
    await entry.evaluate();
    const second = entry.namespace.second;
    assert(Number.isSafeInteger(second));
    assert.notEqual(first, second);
    times.push(second);
  }
  assert.equal(vm.runInContext("Date.now", context), now);
  return times;
}

const times = [...(await capture("normal", false)), ...(await capture("early", false))];
execFileSync(process.env.CLOCK_RUNNER, [root, JSON.stringify(times)], { stdio: "inherit" });
await capture("normal", true);
await capture("early", true);
