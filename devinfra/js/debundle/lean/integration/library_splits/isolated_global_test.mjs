import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import vm from "node:vm";
import { absentGlobalProperty, entryGraph } from "./entry_graph.mjs";

const observe = (context) => absentGlobalProperty(context, "optionalService");

test("only a missing property justifies the isolated global observation", () => {
  const context = vm.createContext({});
  assert.equal(observe(context), "global-property-undefined:optionalService");
  assert.throws(() => observe(vm.createContext({ optionalService: undefined })), /already has optionalService/);
  const proto = vm.runInContext("Object.prototype", context);
  let reads = 0;
  Object.defineProperty(proto, "optionalService", {
    get() {
      reads++;
      return undefined;
    },
  });
  assert.throws(() => observe(context), /already has optionalService/);
  Object.defineProperty(vm.runInContext("this", context), "globalThis", {
    get() {
      reads++;
      return {};
    },
  });
  assert.throws(() => observe(context), /changed globalThis binding/);
  assert.equal(reads, 0);
});

test("entry initialization can invalidate a formerly absent inherited key", async () => {
  const dir = mkdtempSync(path.join(process.env.TEST_TMPDIR, "global-probe-"));
  const file = path.join(dir, "entry.mjs");
  writeFileSync(file, "Object.prototype.optionalService = 7; export const value = globalThis.optionalService;");
  assert.equal((await entryGraph(file)).api.value, 7);
  await assert.rejects(entryGraph(file, { observe }), /already has optionalService/);
});
