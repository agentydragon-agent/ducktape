import assert from "node:assert/strict";
import path from "node:path";
import { test } from "node:test";
import { createContext, runInContext } from "node:vm";
import { certifyMove, stageMove, strictRefusal } from "./check_move.mjs";

// Keep all constructors, arguments and catch clauses in the measured realm.
function observe(strings, body) {
  const vm = createContext({}, { codeGeneration: { strings } });
  return runInContext(`"use strict"; (() => { const C = Function; ${body} })()`, vm);
}

test("denial throws a fresh realm EvalError; rethrow preserves the same object", () => {
  const { first, second, caught, ctor, base } = observe(
    false,
    `
    let first, second, caught;
    try {
      try { new C(""); }
      catch (e) { first = e; throw e; }
    } catch (e) { caught = e; }
    try { new C(""); } catch (e) { second = e; }
    return { first, second, caught, ctor: EvalError, base: Error };
  `
  );
  assert.equal(first, caught);
  assert.notEqual(first, second);
  for (const error of [first, second]) {
    assert.ok(error instanceof ctor && error instanceof base);
    assert.ok(!(error instanceof EvalError));
    assert.equal(Object.getPrototypeOf(error), ctor.prototype);
    assert.equal(error.constructor, ctor);
    assert.equal(error.name, "EvalError");
    assert.equal(Object.hasOwn(error, "name"), false);
    assert.deepEqual(Object.getOwnPropertyDescriptor(error, "message"), {
      value: "Code generation from strings disallowed for this context",
      writable: true,
      enumerable: false,
      configurable: true,
    });
    assert.ok(Object.hasOwn(error, "stack"));
    assert.equal(error.stack.split("\n")[0], "EvalError: " + error.message);
  }
  assert.equal(observe(true, 'return typeof new C("");'), "function");
});

test("coercion precedes denial, which precedes syntax checking", () => {
  for (const strings of [false, true]) {
    const { log, kind, same } = observe(
      strings,
      `
      const log = [];
      const token = {};
      const argument = text => ({ [Symbol.toPrimitive](hint) { log.push(hint + ":" + text); return text; } });
      let kind, same;
      try { new C(argument("x"), argument(")")); } catch (e) { kind = e.name; }
      try { new C({ toString() { throw token; } }, argument("unused")); } catch (e) { same = e === token; }
      return { log, kind, same };
    `
    );
    assert.deepEqual([...log], ["string:x", "string:)"]);
    assert.equal(kind, strings ? "SyntaxError" : "EvalError");
    assert.equal(same, true);
  }
});

test("replacing the global changes the constructor, not the saved intrinsic", () => {
  const result = observe(
    false,
    `
    globalThis.Function = function Replacement(text) { this.text = text; };
    const value = new Function("");
    try { new C(""); } catch (e) {
      return value instanceof Function && value.text === "" && e instanceof EvalError;
    }
  `
  );
  assert.equal(result, true);
});

test("catch cannot supply missing policy, but can handle an actual constructor throw", async () => {
  const probe = `
    let caught = false;
    try { new C(""); } catch { caught = true; }
    export { caught };
  `;
  const intrinsic = stageMove("const C = Function;" + probe, [0]);
  const stopped = strictRefusal([
    "--host-promise",
    "ecmascript",
    "--host-promise",
    "ecmascript-global",
    intrinsic.entry,
    intrinsic.operation,
    intrinsic.out,
  ]);
  assert.equal(stopped.reference.end, "stopped");
  assert.match(stopped.reference.reason, /%Function%/);

  const { entry, operation, out } = stageMove("function C() { throw 1; }" + probe, [0]);
  certifyMove(entry, operation, out);
  assert.equal((await import(entry)).caught, true);
  assert.equal((await import(path.join(out, "entry.mjs"))).caught, true);
});
