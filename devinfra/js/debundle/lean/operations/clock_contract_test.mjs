import assert from "node:assert/strict";
import { mock, test } from "node:test";
import vm from "node:vm";

async function evaluate(context, source) {
  const mod = new vm.SourceTextModule(source, { context });
  await mod.link(() => assert.fail("unexpected dependency"));
  await mod.evaluate();
  return mod.namespace;
}

function nativeClock(context) {
  const date = vm.runInContext("Date", context);
  const now = date.now;
  const source = Function.prototype.toString.call(now);
  assert.match(source, /^function now\(\) \{ \[native code\] \}$/);
  return { date, now, source };
}

test("a forwarding probe changes the identity, source and possible call count", async () => {
  // Exactly the same program in each realm. The count is observable directly
  // in the exports, without trusting the probe to report its own transparency.
  const source = `
    export const clock = Date.now;
    export const printed = Function.prototype.toString.call(clock);
    export const readings = [clock()];
    if (printed.includes("now")) readings.push(Date.now());
  `;
  for (const probe of [false, true]) {
    const context = vm.createContext({});
    const { date, now, source: original } = nativeClock(context);
    const log = [];
    if (probe) {
      date.now = new Proxy(now, {
        apply(target, receiver, args) {
          const value = Reflect.apply(target, receiver, args);
          log.push(value);
          return value;
        },
      });
    }
    const api = await evaluate(context, source);
    assert.equal(api.clock === now, !probe);
    assert.equal(api.printed === original, !probe);
    assert.equal(api.readings.length, probe ? 1 : 2);
    assert.ok(api.readings.every(Number.isSafeInteger));
    if (probe) assert.deepEqual(log, [...api.readings]);
  }
});

test("the parent timer mock does not supply the isolated realm's native clock", async () => {
  mock.timers.enable({ apis: ["Date"], now: 0 });
  try {
    const context = vm.createContext({});
    const { now } = nativeClock(context);
    const api = await evaluate(context, "export const value = Date.now();");
    assert.equal(Date.now(), 0);
    assert.notEqual(api.value, Date.now());
    assert.equal(nativeClock(context).now, now);
  } finally {
    mock.timers.reset();
  }
});
