import assert from "node:assert/strict";
import test from "node:test";

// A fresh test process supplies the trusted identities. Neither names nor
// descriptor flags can authenticate a function already replaced at capture.
const original = Date;
const clock = Date.now;

function matches(owner, key, expected) {
  const desc = Object.getOwnPropertyDescriptor(owner, key);
  return (
    typeof expected === "function" &&
    desc !== undefined &&
    Object.hasOwn(desc, "value") &&
    desc.value === expected &&
    desc.writable &&
    desc.configurable &&
    !desc.enumerable
  );
}

function checkedSeed(scope, constructor, method) {
  if (!matches(scope, "Date", constructor) || !matches(constructor, "now", method)) {
    throw new Error("missing live clock evidence");
  }
  const seed = scope.Date.now();
  return () => seed;
}

test("an unchanged clock initializes a retained seed", () => {
  const read = checkedSeed(globalThis, original, clock);
  const seed = read();
  assert.ok(Number.isSafeInteger(seed));
  assert.equal(read(), seed);
});

test("refuse before invoking a replacement or an accessor", () => {
  const refuse = () => assert.fail("unexpected invocation");
  function LocalDate() {}
  const scope = {};
  const data = (value) => ({ value, configurable: true, writable: true });
  Object.defineProperty(scope, "Date", data(LocalDate));
  Object.defineProperty(LocalDate, "now", data(clock));
  assert.ok(Number.isSafeInteger(checkedSeed(scope, LocalDate, clock)()));

  for (const [owner, key, expected] of [
    [scope, "Date", LocalDate],
    [LocalDate, "now", clock],
  ]) {
    const check = () => checkedSeed(scope, LocalDate, clock);
    for (const descriptor of [
      data(refuse),
      { get: refuse, configurable: true },
      { ...data(expected), writable: false },
    ]) {
      Object.defineProperty(owner, key, descriptor);
      assert.throws(check, /missing live clock evidence/);
    }
    Reflect.deleteProperty(owner, key);
    assert.throws(check, /missing live clock evidence/);
    Object.defineProperty(owner, key, data(expected));
  }
  assert.throws(() => checkedSeed(scope, LocalDate), /missing live clock evidence/);
});
