import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { observeModule } from "../TestSupport/observe_module.mjs";

function check(body, { refusal, expected = {}, promise = "ecmascript" } = {}) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "object-identity-"));
  const entry = path.join(root, "entry.mjs");
  const log = path.join(root, "moves.json");
  const out = path.join(root, "out");
  writeFileSync(entry, "const convert = Object;\n" + body);
  writeFileSync(log, JSON.stringify([{ source: "entry.mjs", target: "convert.mjs", units: [0] }]));
  const native = observeModule(entry);
  assert.deepEqual(native, { output: "", exports: expected });
  const run = spawnSync(process.env.OPERATIONS, ["--host-promise", promise, entry, log, out], {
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
    assert.equal(verdict.mode, "certified-startup");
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

test("a saved defineProperty works directly and through Object", () => {
  const use = `
    const target = {};
    if (define(target, "key", { value: 7 }) !== target || target.key !== 7) throw 1;
  `;
  check(`const define = convert.defineProperty;${use}`);
  check("if (convert(Object.defineProperties) !== Object.defineProperties) throw 1;");
  check(`const define = convert(convert.defineProperty);${use}`);
});

test("Object keeps the resolved defineProperty even if a later argument replaces the alias", () => {
  check(
    `
    let method = convert.defineProperty;
    let calls = 0;
    function replace() {
      method = function defineProperty() { calls++; return 23; };
      return method;
    }
    const saved = convert(method, replace());
    const current = convert(method);
    if (typeof saved !== "function" || saved !== Object.defineProperty) throw 1;
    if (saved === Object.defineProperties || current === saved || current !== method || calls !== 0) throw 2;
    const target = {};
    if (saved(target, "key", { value: 7 }) !== target || target.key !== 7) throw 3;
    const value = current();
    if (value !== 23 || calls !== 1) throw 4;
    export const result = [typeof saved, saved === Object.defineProperty, target.key, value, calls];
  `,
    { expected: { result: ["function", true, 7, 23, 1] } }
  );
});

test("the intrinsic identity supplies no property read, host write or other method conversion", () => {
  check('if (typeof convert.defineProperty !== "function") throw 1;', {
    promise: "native-object-freeze",
    refusal: "unsupported host reference %Object%.defineProperty",
  });
  check(
    `
    const original = convert.defineProperty;
    convert.defineProperty = function defineProperty() { return 23; };
    const changed = convert(Object.defineProperty);
    convert.defineProperty = original;
    if (changed === original || changed() !== 23) throw 1;
  `,
    { refusal: "an object is written to a property of host value %Object%" }
  );
  check(
    `
    const other = convert.getOwnPropertyDescriptor;
    if (typeof other !== "function" || convert(other) !== other) throw 1;
  `,
    { refusal: "unimplemented host function %Object%" }
  );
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
    check(body, { refusal: call });
  }
  check("if (new convert(WeakMap) !== WeakMap) throw 1;", { refusal: "unimplemented host constructor %Object%" });
});
