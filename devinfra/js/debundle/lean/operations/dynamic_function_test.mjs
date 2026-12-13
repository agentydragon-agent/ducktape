import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { observeModule } from "../TestSupport/observe_module.mjs";

function check(source, { refusal, error, global = true } = {}) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "dynamic-function-"));
  const input = path.join(root, "entry.mjs");
  const moves = path.join(root, "moves.json");
  const out = path.join(root, "out");
  writeFileSync(input, "const compile = Function;\n" + source);
  writeFileSync(moves, JSON.stringify([{ source: "entry.mjs", target: "compile.mjs", units: [0] }]));
  const native = observeModule(input);
  assert.deepEqual(native, error ? { error, output: "" } : { exports: {}, output: "" });
  const flags = ["--host-promise", "ecmascript"];
  if (global) flags.push("--host-promise", "ecmascript-global");
  const run = spawnSync(process.env.OPERATIONS, [...flags, input, moves, out], { encoding: "utf8" });
  assert.ifError(run.error);
  assert.equal(run.status, refusal ? 1 : 0, run.stdout + run.stderr);
  const verdict = JSON.parse(run.stdout);
  assert.equal(existsSync(out), !refusal);
  if (refusal) {
    assert.equal(verdict.reference.end, "stopped");
    assert.equal(verdict.reference.reason, refusal);
    assert.equal(verdict.certificateStartup, undefined);
  } else {
    assert.equal(verdict.reference.end, "normal");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.deepEqual(observeModule(path.join(out, "entry.mjs")), native);
  }
}

test("a closed return body binds this at the call and creates a fresh function each time", () => {
  check(`
    const read = compile("return this");
    const other = new Function(" /*start*/ return /*gap*/ this; // end");
    const owner = { read };
    if (typeof read !== "function" || read === other || owner.read() !== owner) throw 1;
    if (read() !== globalThis || other().Object !== Object || read().Symbol !== Symbol) throw 2;
    if (compile("return false;")() || !compile("return true")() || compile("return null")() !== null) throw 3;
  `);
});

const unsupported = "unimplemented host function %Function%";

test("compilation needs the isolated global profile, and lookup still uses the actual callee", () => {
  check('compile("return this")();', { global: false, refusal: unsupported });
  check(`
    function use(Function) { return Function("return this")(); }
    const replacement = () => () => false;
    if (use(replacement) !== false || use(compile) !== globalThis) throw 1;
  `);
});

test("a function body must be one closed non-strict return statement", () => {
  for (const body of [
    'if (compile("return\\nthis")() !== undefined) throw 1;',
    'if (compile("return /*\\n*/ true")() !== undefined) throw 1;',
    "if (compile('\"use strict\"; return this;')() !== undefined) throw 1;",
    'if (compile("return this; throw 1")() !== globalThis) throw 1;',
    'if (compile("x", "return x")(2) !== 2) throw 1;',
    'if (compile("return this.Object")() !== Object) throw 1;',
  ]) {
    check(body, { refusal: unsupported });
  }
  check('compile("return this +");', { refusal: unsupported, error: "SyntaxError" });
  check('compile("#!ignored\\nreturn true");', { refusal: unsupported, error: "SyntaxError" });
  check('compile("retu\\\\u0072n this");', { refusal: unsupported, error: "SyntaxError" });
  check("compile({ toString() { throw new RangeError(); } });", { refusal: unsupported, error: "RangeError" });
});

test("the observed Symbol constructor is truthy in a global feature probe", () => {
  check(`
    const root = compile("return this")();
    function tag(ctor) { return ctor && ctor.toStringTag; }
    if (tag(root.Symbol) !== Symbol.toStringTag || tag(null) !== null) throw 1;
  `);
});

test("the Symbol prototype is stable through the global object", () => {
  check(`
    const root = compile("return this")();
    const proto = root.Symbol && root.Symbol.prototype;
    if (!proto || proto !== Symbol.prototype || typeof proto.toString !== "function") throw 1;
    if (proto.valueOf !== Symbol.prototype.valueOf || proto.valueOf === proto.toString) throw 2;
  `);
});

test("observing a Symbol prototype method does not justify invoking or replacing it", () => {
  check("Symbol.prototype.valueOf();", {
    error: "TypeError",
    refusal: "unimplemented host function %Symbol.prototype.valueOf%",
  });
  check("Symbol.prototype.valueOf = () => 17;", {
    refusal: "an object is written to a property of host value %Symbol.prototype%",
  });
});

test("the bare realm supplies neither arbitrary globals nor native function source", () => {
  check('const root = compile("return this")(); if (root.optionalService !== undefined) throw 1;', {
    refusal: "unsupported host reference globalThis.optionalService",
  });
  check('if (typeof Function.prototype.toString.call(Object.prototype.hasOwnProperty) !== "string") throw 1;', {
    refusal: "unimplemented host function %Function.prototype.toString%",
  });
});
