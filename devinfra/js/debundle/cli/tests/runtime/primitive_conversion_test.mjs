import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { debundle } from "../../check_move.mjs";
import { binding, specArgs, stageSpec } from "./selector_spec.mjs";

function check(body, expected, reason) {
  return (async () => {
    const entry = `export const result = (() => { ${body} })();
      if (result !== ${JSON.stringify(expected)}) throw "wrong conversion";`;
    const staged = stageSpec(entry, [binding("result")], {
      owner: "result",
      host: { builtins: ["ecmascript"] },
    });
    const verdict = debundle(specArgs(staged), reason ? 1 : 0);
    assert.equal(verdict.mode, "certified_startup");
    assert.equal(verdict.guarantee, "all_outcomes", verdict.reason);
    assert.equal((await import(pathToFileURL(staged.entry))).result, expected);
    if (reason) {
      assert.equal(verdict.status, "rejected");
      assert.equal(verdict.certificateStartup, undefined);
      assert.equal(verdict.reference.end, "stopped");
      assert.equal(verdict.reference.reason, reason);
      assert.equal(existsSync(staged.out), false);
      return;
    }
    assert.equal(verdict.status, "accepted");
    assert.equal(verdict.reference.end, "normal");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.equal((await import(pathToFileURL(path.join(staged.out, "entry.mjs")))).result, expected);
  })();
}

test("function addition observes the default hint and the original receiver", () =>
  check(
    `
      function f() {}
      f[Symbol.toPrimitive] = function (hint) { return this === f ? hint : "wrong"; };
      return f + "!";
    `,
    "default!"
  ));

test("ordinary conversion observes a replaced Object.prototype.valueOf", () =>
  check(
    `
      const originalValueOf = Object.prototype.valueOf;
      const value = {};
      Object.prototype.valueOf = function() {
        return this === value ? "updated" : "wrong";
      };
      try {
        return value + "";
      } finally {
        Object.prototype.valueOf = originalValueOf;
      }
    `,
    "updated"
  ));

test("inherited function stringification needs actual source text, even inside catch", () =>
  check(
    `
      function f() { /* retained */ }
      try { return f + "!"; } catch { return "caught"; }
    `,
    "function f() { /* retained */ }!",
    "unimplemented host function %Function.prototype.toString%"
  ));

test("both operands run before left-to-right conversion and live getter lookup", () =>
  check(
    `
      let order = "";
      function f() {}
      const right = { valueOf() { throw 1; } };
      function prepare() {
        order += "R";
        Object.defineProperty(f, Symbol.toPrimitive, {
          get() {
            if (this !== f) throw 2;
            order += "G";
            return function(hint) {
              if (this !== f || hint !== "default") throw 3;
              order += "L";
              right.valueOf = function() { order += "V"; return 5; };
              return 4;
            };
          }
        });
        return right;
      }
      const sum = f + prepare();
      return order + sum;
    `,
    "RGLV9"
  ));

test("ordinary fallback reads toString after valueOf runs, with the original receiver", () =>
  check(
    `
      function f() {}
      f[Symbol.toPrimitive] = null;
      f.valueOf = function() {
        this.toString = function() { return this === f ? "new" : "wrong"; };
        return {};
      };
      let text = "prefix:";
      text += f;
      return text;
    `,
    "prefix:new"
  ));

test("a symbol returned by the first hook does not preempt the second hook", () =>
  check(
    `
      const marker = {};
      const a = { [Symbol.toPrimitive]() { return Symbol.iterator; } };
      const b = { valueOf() { throw marker; } };
      try { return a + b; } catch (err) { return err === marker; }
    `,
    true
  ));

test("a getter exception escapes unchanged and suppresses remaining calls", () =>
  check(
    `
      const marker = {};
      let n = 0;
      const a = { get valueOf() { n++; throw marker; } };
      const b = { valueOf() { n++; return 3; } };
      try { return a + b; } catch (err) { return err === marker && n === 1; }
    `,
    true
  ));

test("invalid exotic hooks and exhausted ordinary methods throw without coercing the result", () =>
  check(
    `
      let n = 0;
      const a = { [Symbol.toPrimitive]: {}, valueOf() { n++; return 2; } };
      const b = { [Symbol.toPrimitive]() { return {}; }, valueOf() { n++; return 2; } };
      const c = { valueOf: 1, toString() { return {}; } };
      try { a + ""; } catch { n += 10; }
      try { b + ""; } catch { n += 20; }
      try { c + ""; } catch { n += 30; }
      return n;
    `,
    60
  ));

test("a proxy in the lookup chain remains unknown through catch", () =>
  check(
    `
      const obj = new Proxy({ valueOf() { return 4; } }, {});
      try { return obj + 1; } catch { return -1; }
    `,
    5,
    "unsupported Proxy property operation"
  ));
