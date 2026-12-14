import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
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

// The fixture publishes every reading. These are two independent native
// traces; wall time can differ even in length. Neither supplies timestamps
// for a program that doesn't expose its reads.
async function capture(file) {
  const context = vm.createContext({});
  const before = nativeClock(context);
  const load = (p) => new vm.SourceTextModule(readFileSync(p, "utf8"), { context, identifier: p });
  const entry = load(file);
  let imported = false;
  await entry.link((specifier, parent) => {
    imported = true;
    return load(path.resolve(path.dirname(parent.identifier), specifier));
  });
  await entry.evaluate();
  assert.deepEqual(nativeClock(context), before);
  const { first, second, extra, last } = entry.namespace;
  assert.equal(extra, second - first >= 10);
  if (!extra) assert.equal(last, second);
  const rows = extra ? [first, second, last] : [first, second];
  assert.ok(rows.every(Number.isSafeInteger));
  return { rows, imported };
}

test("supply observable native readings and challenge both clock branches after splitting", async () => {
  const root = process.env.TEST_TMPDIR;
  const file = path.join(root, "entry.mjs");
  const split = path.join(root, "out", "entry.mjs");
  writeFileSync(
    file,
    `function sample() { return Date.now(); }
     export const first = sample();
     export const second = sample();
     export const extra = second - first >= 10;
     export const last = extra ? sample() : second;`
  );
  const native = await capture(file);
  const check = (phase, rows) =>
    execFileSync(process.env.CLOCK_CONTRACT, [root, phase, JSON.stringify(rows)], { stdio: "inherit" });
  check("source", native.rows);
  const emitted = await capture(split);
  assert.ok(emitted.imported);
  check("split", emitted.rows);
});
