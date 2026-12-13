import assert from "node:assert/strict";
import path from "node:path";
import { test } from "node:test";
import { observeModule } from "../TestSupport/observe_module.mjs";
import { stageMove, strictRefusal } from "./check_move.mjs";
import { certify } from "./exchange_checks.mjs";

const flags = ["--host-promise", "ecmascript"];

function check(body, refusal, error) {
  const { entry, operation, out } = stageMove("const key = {}; " + body, [0]);
  const native = observeModule(entry);
  assert.deepEqual(native, error ? { output: "", error } : { output: "", exports: {} });
  if (refusal) {
    const verdict = strictRefusal([...flags, entry, operation, out]);
    assert.equal(verdict.reference.end, "stopped");
    assert.match(verdict.reference.reason, refusal);
  } else {
    certify(entry, operation, out, flags);
    assert.deepEqual(observeModule(path.join(out, "entry.mjs")), native);
  }
}

test("a captured adder still writes the original slot after replacement", () => {
  check(`
    const existing = {};
    const set = new WeakSet([existing]);
    const alias = set;
    set.insert = set.add;
    set.add = () => 7;
    if (set.add(key) !== 7 || alias.has(key)) throw 1;
    if (alias.insert(key) !== set || set.insert(key) !== alias) throw 2;
    if (!set.has(key) || !alias.has(existing) || set.has({}) || new WeakSet().has(key)) throw 3;
  `);
});

test("the receiver brand is checked before an unrepresented key", () => {
  check(`
    const fake = { add: new WeakSet().add };
    let caught = false;
    try { fake.add(Symbol()); } catch (error) { caught = true; }
    if (!caught) throw 1;
  `);
  check("const fake = { add: new WeakSet().add }; fake.add(Object);", /incompatible WeakSet receiver/, "TypeError");
});

test("valid but unrepresented keys cannot produce a guessed membership result", () => {
  for (const expr of ["Symbol()", "Symbol.iterator", "Object"]) {
    check(
      `
      const set = new WeakSet();
      const member = ${expr};
      if (set.add(member) !== set || !set.has(member)) throw 1;
    `,
      /WeakSet.add requires a represented key/
    );
  }
});

test("registered symbols and a missing key are invalid", () => {
  for (const expr of ['Symbol.for("member")', ""]) {
    check(`new WeakSet().add(${expr});`, /invalid value used in weak set/, "TypeError");
  }
});

test("an instance adder does not justify an ambient prototype observation", () => {
  check("if (WeakSet.prototype.add !== new WeakSet().add) throw 1;", /unsupported host reference %WeakSet%.prototype/);
});
