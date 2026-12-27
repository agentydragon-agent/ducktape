import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

function capture(fail) {
  try {
    fail();
  } catch (error) {
    return error;
  }
  assert.fail("BigInt zero-divisor operation returned");
}

const operations = [
  ["division", () => 42n / 0n],
  ["remainder", () => 42n % 0n],
];
const native = operations.map(([name, fail]) => {
  const first = capture(fail);
  const second = capture(fail);
  assert.notEqual(first, second, `${name} should allocate a fresh error per failure`);
  assert.equal(Object.getPrototypeOf(first), RangeError.prototype);
  assert.equal(first instanceof RangeError, true);
  assert.equal(first.message, "Division by zero");
  const descriptor = Object.getOwnPropertyDescriptor(first, "message");
  assert.deepEqual(
    [descriptor.value, descriptor.writable, descriptor.enumerable, descriptor.configurable],
    ["Division by zero", true, false, true]
  );
  let escaped;
  first.marker = "changed";
  try {
    throw first;
  } catch (caught) {
    escaped = caught;
  }
  assert.equal(escaped, first);
  assert.equal(escaped.marker, "changed");
  return ["RangeError", first.message, true, true, true].join("\t");
});

const model = execFileSync(process.env.BIGINT_ERROR_TEST, { encoding: "utf8" }).trimEnd().split("\n");
assert.deepEqual(model, native);
