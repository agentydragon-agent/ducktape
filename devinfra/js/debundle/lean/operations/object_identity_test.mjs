import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { observeModule } from "../TestSupport/observe_module.mjs";

function check(body, refusal) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "object-identity-"));
  const entry = path.join(root, "entry.mjs");
  const log = path.join(root, "moves.json");
  const out = path.join(root, "out");
  writeFileSync(entry, "const convert = Object;\n" + body);
  writeFileSync(log, JSON.stringify([{ source: "entry.mjs", target: "convert.mjs", units: [0] }]));
  const native = observeModule(entry);
  assert.deepEqual(native, { output: "", exports: {} });
  const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, log, out], {
    encoding: "utf8",
  });
  assert.ifError(run.error);
  assert.equal(run.status, refusal ? 1 : 0, run.stdout + run.stderr);
  const verdict = JSON.parse(run.stdout);
  assert.equal(existsSync(out), !refusal);
  if (refusal) {
    assert.equal(verdict.reference.end, "stopped", body);
    assert.equal(verdict.reference.reason, refusal, body);
    assert.equal(verdict.certificateStartup, undefined);
  } else {
    assert.equal(verdict.reference.end, "normal");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.deepEqual(observeModule(path.join(out, "entry.mjs")), native);
  }
}

test("Object returns its first callable argument without invoking or coercing it", () => {
  check(`
    const receiver = { convert };
    let effects = 0;
    function first() { throw 1; }
    function second() { throw 1; }
    first.valueOf = first;
    first.toString = second;
    if (receiver.convert(first, ++effects) !== first || effects !== 1) throw 2;
    if (convert(second) === first || convert(first).toString !== second) throw 3;
    if (convert(WeakMap) !== WeakMap || convert(Map) === WeakMap) throw 4;
    if (receiver.convert(Object) !== Object || convert(Array) !== Array) throw 5;
  `);
});

test("a saved defineProperty works directly but passing it through Object stops startup", () => {
  const use = `
    const target = {};
    if (define(target, "key", { value: 7 }) !== target || target.key !== 7) throw 1;
  `;
  check(`const define = convert.defineProperty;${use}`);
  check("if (convert(Object.defineProperties) !== Object.defineProperties) throw 1;");
  check(`const define = convert(convert.defineProperty);${use}`, "unimplemented host function %Object%");
});

test("boxing, allocation, unknown objects, proxies and construction stay outside the identity path", () => {
  const call = "unimplemented host function %Object%";
  for (const body of [
    "if (typeof convert() !== 'object') throw 1;",
    "if (typeof convert(null) !== 'object') throw 1;",
    "if (typeof convert(undefined) !== 'object') throw 1;",
    "if (convert(42) === 42) throw 1;",
    "if (convert('WeakMap') === 'WeakMap') throw 1;",
    "const value = {}; if (convert(value) !== value) throw 1;",
    "const f = new Proxy(() => 0, { get() { throw 1; } }); if (convert(f) !== f) throw 2;",
  ]) {
    check(body, call);
  }
  check("if (new convert(WeakMap) !== WeakMap) throw 1;", "unimplemented host constructor %Object%");
});
