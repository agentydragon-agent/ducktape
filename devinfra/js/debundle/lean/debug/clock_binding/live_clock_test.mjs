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

// A local producer distinguishes order without a clock sample or a global patch.
function observe(schedule) {
  let index = 0;
  const next = () => 11 + 3 * index++;
  const finish = schedule(next);
  return { calls: index, result: finish() };
}

test("an ordered split retains the seed across a second read; a swap changes the continuation", () => {
  const together = observe((next) => {
    const seed = next();
    const stamp = next();
    return () => stamp - seed;
  });
  const retain = (next) => {
    const seed = next();
    return (stamp) => stamp - seed;
  };
  const split = observe((next) => {
    const useSeed = retain(next);
    const stamp = next();
    return () => useSeed(stamp);
  });
  const swapped = observe((next) => {
    const stamp = next();
    const useSeed = retain(next);
    return () => useSeed(stamp);
  });

  assert.deepEqual(together, { calls: 2, result: 3 });
  assert.deepEqual(split, together);
  assert.deepEqual(swapped, { calls: 2, result: -3 });
});
