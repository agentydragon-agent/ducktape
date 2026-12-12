import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

const buffer = new DataView(new ArrayBuffer(8));
function bits(value) {
  if (Number.isNaN(value)) return "NaN";
  buffer.setFloat64(0, value);
  return buffer.getBigUint64(0).toString();
}
const native = [
  ...[Math.min, Math.max].flatMap((fn) => [
    fn(),
    fn(0, -0),
    fn(-0, 0),
    fn(12, -3, 7),
    fn(NaN, 1),
    fn(1, undefined),
    fn("bad", 0),
    fn("-0", null),
    fn(true, "2.5", false),
  ]),
  Math.imul(),
  Math.imul(3),
  Math.imul(4294967295, 4294967295),
  Math.imul(2147483648, 3),
  Math.imul(4294967297, -3),
  Math.imul(-2.9, "3.8"),
  Math.imul(Infinity, 9),
  Math.imul(NaN, true),
  Math.imul(null, 4),
  Math.imul("0xff", true, 99),
  Math.trunc(),
  Math.trunc(-0),
  Math.trunc(-0.75),
  Math.trunc(-1.75),
  Math.trunc("1.75", 3),
  Math.trunc(Infinity),
  Math.trunc(-Infinity),
  Math.trunc(NaN),
  Math.trunc("bad"),
  Math.trunc(null),
  Math.trunc(true),
  Math.trunc(-Number.MIN_VALUE),
  Math.trunc(Number.MAX_VALUE),
  Number(),
  Number(null),
  Number(true),
  Number("-0", 4),
  Math.clz32(),
  ...[0, 1, -1, 2147483648, 4294967297, "4", 0.75, NaN].map(Math.clz32),
  ...[Math.abs, Math.floor].flatMap((fn) => [fn(), fn(-0), fn(-1.75), fn("1.75"), fn(Infinity)]),
  parseFloat(),
  ...[
    "3.125.9",
    "\uFEFF+.5e2px",
    "1e+",
    "-0tail",
    "-Infinitytail",
    "x",
    "0x10",
    "4e500",
    "-4e-500",
    12,
    "1\uD8002",
  ].map(parseFloat),
];
const output = execFileSync(process.env.EDITOR_NUMBERS, { encoding: "utf8" });
assert.deepEqual(output.trimEnd().split("\n"), native.map(bits));
