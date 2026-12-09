import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import vm from "node:vm";

const dir = mkdtempSync(path.join(process.env.TEST_TMPDIR, "error-registration-"));
const entry = path.join(dir, "main.mjs");
const base = "https://fixture.invalid/assets/";
const slot = "buildIds";

function run(source, deployment) {
  writeFileSync(entry, source);
  const args = ["--probe-registration", base, slot, entry];
  if (deployment) {
    const input = path.join(dir, "deployment.json");
    writeFileSync(input, JSON.stringify(deployment));
    args.push(input);
  }
  return spawnSync(process.env.EDITOR_INIT_RUNNER, args, { encoding: "utf8" });
}
function native(source) {
  const ctx = vm.createContext({});
  vm.runInContext("globalThis.window = globalThis; Error.stackTraceLimit = 1", ctx);
  new vm.Script(source, { filename: base + "main.mjs" }).runInContext(ctx);
  return ctx[slot];
}
const body = (before, after) => `!(function () {
  const host = typeof window !== "undefined" ? window : {};
  ${before}
  const error = new host.Error();
  ${after}
  const key = error.stack;
  host.buildIds = host.buildIds || {};
  host.buildIds[key] = "example";
})();`;

const liveMapValues =
  body("", "") +
  `
const retained = {};
const map = new Map([["first", "original"], ["second", "old"]]);
const values = map.values();
const next = Object.getOwnPropertyDescriptor(Object.getPrototypeOf(values), "next").value;
if (typeof next !== "function" || next !== values.next || values[Symbol.iterator]() !== values) throw 1;
if (values.next().value !== "original") throw 2;
map.set("second", retained);
map.set("third", "appended");
const second = values.next();
const third = values.next();
if (second.done || second.value !== retained || third.done || third.value !== "appended") throw 3;
const last = values.next();
if (!last.done || last.value !== undefined) throw 4;
map.set("late", 9);
if (!values.next().done) throw 5;
(function () {
  let sequence = "";
  for (const value of new Map([[1, "a"], [2, "b"]]).values()) sequence += value;
  if (sequence !== "ab") throw 6;
  const lookalike = { next };
  let badReceiver = false;
  try { lookalike.next(); } catch { badReceiver = true; }
  if (!badReceiver) throw 7;
})();
`;
native(liveMapValues);
const iterated = run(liveMapValues);
assert.equal(iterated.status, 0, iterated.stderr);
assert.equal(JSON.parse(iterated.stdout).ending, "normal", iterated.stdout);

const sliced =
  body("", "") +
  `
const retained = {};
const source = [0, 1, retained, 3];
delete source[1];
const full = source.slice();
const middle = Array.prototype.slice.call(source, -3.8, -1);
const none = source.slice(Infinity);
const clamped = source.slice(-Infinity, 1.9);
if (full === source || full.length !== 4 || 1 in full || full[2] !== retained) throw 1;
if (middle.length !== 2 || 0 in middle || middle[1] !== retained) throw 2;
if (none.length !== 0 || clamped.length !== 1 || clamped[0] !== 0 || source.slice(NaN, 2).length !== 2) throw 3;
const reads = [];
const inherited = { constructor: undefined, get 1() { reads.push(1); return retained; } };
const withInherited = [0, , 2];
Object.setPrototypeOf(withInherited, inherited);
const result = Array.prototype.slice.call(withInherited, 1);
if (reads.length !== 1 || reads[0] !== 1 || result[0] !== retained || result[1] !== 2) throw 4;
`;
native(sliced);
const slice = run(sliced);
assert.equal(slice.status, 0, slice.stderr);
assert.equal(JSON.parse(slice.stdout).ending, "normal", slice.stdout);

const customSpecies = run(body("", "") + "const source = [1]; source.constructor = {}; source.slice();");
assert.equal(customSpecies.status, 0, customSpecies.stderr);
assert.equal(JSON.parse(customSpecies.stdout).ending, "unsupported Array.slice receiver or species");

const substringSource =
  body("", "") +
  `
const text = "a\u{1f600}z";
if (text.substring(3, 1) !== "\u{1f600}") throw 1;
if (text.substring(1, 2).charCodeAt(0) !== 0xd83d) throw 2;
if (text.substring(2, Infinity).charCodeAt(0) !== 0xde00) throw 3;
`;
native(substringSource);
const surrogateSubstring = run(substringSource);
assert.equal(surrogateSubstring.status, 0, surrogateSubstring.stderr);
assert.equal(JSON.parse(surrogateSubstring.stdout).ending, "normal", surrogateSubstring.stdout);

for (const padding of ["", "\n\n// 🚲\n"]) {
  const source = padding + body("", "");
  const [[stack, debugId]] = Object.entries(native(source));
  const result = run(source);
  assert.equal(result.status, 0, result.stderr);
  const report = JSON.parse(result.stdout);
  assert.deepEqual(report.registration, { stack, debugId });
  assert.equal(report.completedSourceUnits, 1);
  assert.equal(report.ending, "normal");
}

const arraySequence =
  body("", "") +
  `
const retained = {};
const values = [1, retained, 3, 4];
if (values.reverse() !== values || values[0] !== 4 || values[1] !== 3 || values[2] !== retained || values[3] !== 1) throw 1;
const words = ["a", , null, true, 9];
if (words.join("|") !== "a|||true|9" || words.join() !== "a,,,true,9" || [].join("+") !== "") throw 2;
const reads = [];
const indexed = [1, 2];
Object.defineProperty(indexed, "0", { get() { reads.push("first"); return "a"; } });
Object.defineProperty(indexed, "1", { get() { reads.push("second"); return "b"; } });
if (indexed.join("") !== "ab" || reads[0] !== "first" || reads[1] !== "second") throw 3;
`;
native(arraySequence);
const sequenced = run(arraySequence);
assert.equal(sequenced.status, 0, sequenced.stderr);
assert.equal(JSON.parse(sequenced.stdout).ending, "normal", sequenced.stdout);

const sparseReverse = run(body("", "") + "const values = [1, , , 4]; values.reverse();");
assert.equal(sparseReverse.status, 0, sparseReverse.stderr);
assert.equal(JSON.parse(sparseReverse.stdout).ending, "Array.reverse requires present paired indices");
// The page's feature guard selects the registry; a symbol key and its spelling
// address separate properties. Exercise both the global and the read binding.
const symbols =
  body("", "") +
  `
(function () {
  const factory = Symbol;
  const key = typeof Symbol === "function" && typeof Symbol.for === "function" ? Symbol.for("label") : null;
  if (typeof factory !== "function" || typeof key !== "symbol") throw 1;
  const again = factory.for("la" + "bel");
  if (key !== again || key === factory.for("other")) throw 2;
  const table = { label: 1 };
  table[key] = 2;
  if (table[again] !== 2 || table.label !== 1) throw 3;
})();
`;
native(symbols);
const registry = run(symbols);
assert.equal(registry.status, 0, registry.stderr);
assert.equal(JSON.parse(registry.stdout).ending, "normal", registry.stdout);
// A feature check inspects the ambient function; a literal has its own type
// even when the ambient binding is shadowed.
const bigint =
  body("", "") +
  `
if (typeof BigInt !== "function" || typeof 1n !== "bigint") throw 1;
(function (BigInt) {
  if (typeof BigInt !== "number" || typeof 0xffn !== "bigint") throw 2;
})(0);
`;
native(bigint);
const bigints = run(bigint);
assert.equal(bigints.status, 0, bigints.stderr);
assert.equal(JSON.parse(bigints.stdout).ending, "normal", bigints.stdout);

// Initialization can retain native error constructors for a later call.
const errors =
  body("", "") +
  `
const constructors = [RangeError, TypeError];
if (typeof RangeError !== "function" || typeof TypeError !== "function") throw 1;
if (typeof constructors[0] !== "function" || typeof constructors[1] !== "function") throw 2;
class BoundaryError extends constructors[0] {}
class ArgumentError extends constructors[1] {}
if (Object.getPrototypeOf(BoundaryError) !== RangeError || Object.getPrototypeOf(ArgumentError) !== TypeError)
  throw 3;
if (Object.getPrototypeOf(BoundaryError.prototype) !== RangeError.prototype ||
    Object.getPrototypeOf(ArgumentError.prototype) !== TypeError.prototype ||
    Object.getPrototypeOf(RangeError.prototype) !== Error.prototype ||
    Object.getPrototypeOf(TypeError) !== Error)
  throw 4;
`;
native(errors);
const errorReferences = run(errors);
assert.equal(errorReferences.status, 0, errorReferences.stderr);
assert.equal(JSON.parse(errorReferences.stdout).ending, "normal", errorReferences.stdout);

const frozen =
  body("", "") +
  `
if (Object.toString() !== "function Object() { [native code] }") throw 4;
const value = Object.freeze(Object.defineProperty(
  { field: 1 },
  Symbol.toStringTag,
  { value: "Fixture", enumerable: true },
));
if (value[Symbol.toStringTag] !== "Fixture" || value["Symbol.toStringTag"] !== undefined) throw 2;
try { value.field = 2; } catch (error) {}
if (value.field !== 1) throw 1;
const names = Object.getOwnPropertyNames(value);
const getOwnSymbols = Object.getOwnPropertySymbols || null;
const getOwnKeys = Reflect && Reflect.ownKeys;
if (typeof getOwnSymbols !== "function" || typeof getOwnKeys !== "function") throw 6;
const decorate = typeof Reflect.decorate === "function" ? Reflect.decorate : "fallback";
if (decorate !== "fallback") throw 10;
const symbols = getOwnSymbols(value);
const all = getOwnKeys(value);
if (typeof Reflect !== "object" || symbols.length !== 1 || symbols[0] !== Symbol.toStringTag ||
    all.length !== 2 || all[0] !== "field" || all[1] !== Symbol.toStringTag) throw 5;
const keys = Object.keys(value);
const values = Object.values(value);
const entries = Object.entries(value);
if (entries.length !== 1 || entries[0][0] !== "field" || entries[0][1] !== 1) throw 9;
const getDescriptors = Object.getOwnPropertyDescriptors || null;
if (typeof getDescriptors !== "function") throw 8;
const descriptors = getDescriptors(value);
if (descriptors.field.value !== 1 || descriptors.field.writable ||
    descriptors[Symbol.toStringTag].value !== "Fixture" ||
    Object.getOwnPropertySymbols(descriptors)[0] !== Symbol.toStringTag) throw 7;
if (names.length !== 1 || names[0] !== "field" || keys.length !== 1 || keys[0] !== "field" ||
    values.length !== 1 || values[0] !== 1) throw 3;
`;
native(frozen);
const freeze = run(frozen);
assert.equal(freeze.status, 0, freeze.stderr);
assert.equal(JSON.parse(freeze.stdout).ending, "normal", freeze.stdout);

const windowSlots =
  body("", "") +
  `
if (window.__fixtureCount !== undefined || "__fixtureCount" in window || typeof __fixtureCount !== "undefined") throw 1;
window.__fixtureCount = 1;
window.__fixtureCount += 1;
const data = { count: 2 };
window.__fixtureState = data;
if (window.__fixtureCount !== 2 || !("__fixtureCount" in window) || window.__fixtureState !== data) throw 2;
if (typeof __fixtureCount !== "number" || typeof __fixtureState !== "object") throw 3;
window.__fixtureState = () => {};
if (typeof __fixtureState !== "function") throw 4;
if (window.global !== undefined || "global" in window) throw 5;
window.global = data;
if (window.global !== data || !("global" in window) || typeof global !== "object") throw 6;
`;
native(windowSlots);
const initial = run(windowSlots);
assert.equal(initial.status, 0, initial.stderr);
assert.match(JSON.parse(initial.stdout).ending, /unsupported host reference window\.__fixtureCount/);
const configured = run(windowSlots, {
  random: [],
  platform: "fixture",
  userAgent: "fixture",
  initiallyAbsentWindowSlots: ["__fixtureCount", "__fixtureState", "global"],
});
assert.equal(configured.status, 0, configured.stderr);
assert.equal(JSON.parse(configured.stdout).ending, "normal", configured.stdout);

const arrayMethods =
  body("", "") +
  `
const array = [1, [2]];
if (typeof window.Iterator !== "function" ||
    Object.getPrototypeOf(Iterator.prototype) !== Object.prototype || window.Iterator !== Iterator || window.Symbol !== Symbol || window.Map !== Map || window.Set !== Set || window.Math !== Math || !(window.Math == Math)) throw 3;
if (!(array.concat && array.flat && array.includes && array.indexOf)) throw 1;
if (typeof array.includes !== "function" || !array.flat().includes(2)) throw 2;
if ([1, null, undefined, "x"].join(".") !== "1...x" || [1, 2].join() !== "1,2") throw 5;
const reversed = [1, array, 3];
if (reversed.reverse() !== reversed || reversed[0] !== 3 || reversed[1] !== array || reversed[2] !== 1) throw 6;
const sparse = [0, 1, array, 3];
delete sparse[1];
const slice = Array.prototype.slice.call(sparse, -3, -1);
if (slice.length !== 2 || 0 in slice || slice[1] !== array || sparse.slice().length !== 4) throw 4;
`;
native(arrayMethods);
const arrays = run(arrayMethods);
assert.equal(arrays.status, 0, arrays.stderr);
assert.equal(JSON.parse(arrays.stdout).ending, "normal", arrays.stdout);

// A deployment records each browser clock sample separately from Date.now().
const browserClock =
  body("", "") +
  `
if (window.performance !== performance || typeof performance.now !== "function" ||
    performance.timeOrigin !== 1000.5 || performance.timing.navigationStart !== 1000 ||
    performance.now() !== 0.25 || Date.now() !== 1001 || performance.now() !== 0.75) throw 1;
if (Math.abs(-0.75) !== 0.75 || 1 / Math.abs(-0) !== Infinity) throw 2;
if (Math.log(2) !== Math.LN2 || Math.log(1) !== 0 || Math.log(-0) !== -Infinity || Math.floor(-1.2) !== -2 || 1 / Math.floor(-0) !== -Infinity) throw 3;
`;
native(
  "const samples = [0.25, 0.75]; globalThis.performance = { timeOrigin: 1000.5, timing: { navigationStart: 1000 }, now: () => samples.shift() }; Date.now = () => 1001;\n" +
    browserClock
);
const timing = {
  random: [],
  platform: "fixture",
  userAgent: "fixture",
  now: [1001],
  performance: { now: [0.25, 0.75], timeOrigin: 1000.5, navigationStart: 1000 },
};
const clock = run(browserClock, timing);
assert.equal(clock.status, 0, clock.stderr);
assert.equal(JSON.parse(clock.stdout).ending, "normal", clock.stdout);
const exhausted = run(browserClock + "performance.now();", timing);
assert.equal(exhausted.status, 0, exhausted.stderr);
assert.equal(JSON.parse(exhausted.stdout).ending, "performance.now exhausted the deployment input");

const sortTuples =
  body("", "") +
  `
const first = [2, "first"];
const second = [2, "second"];
const third = [-1, "third"];
const tuples = [first, second, third];
if (tuples.sort((a, b) => a[0] - b[0]) !== tuples ||
    tuples[0] !== third || tuples[1] !== first || tuples[2] !== second) throw 1;
`;
native(sortTuples);
const sort = run(sortTuples);
assert.equal(sort.status, 0, sort.stderr);
assert.equal(JSON.parse(sort.stdout).ending, "normal", sort.stdout);

const unsupportedSort = run(body("", "") + "const tuples = [[2], [1]]; tuples.sort((a, b) => a[0] + b[0]);");
assert.equal(unsupportedSort.status, 0, unsupportedSort.stderr);
assert.equal(
  JSON.parse(unsupportedSort.stdout).ending,
  "Array.sort needs a pure numeric tuple comparator or a deployment observation"
);

const substring =
  body("", "") +
  `
if ("a🚲z".substring(3, 1) !== "🚲" || "abc".substring(-1, 1) !== "a" ||
    "abc".substring(1, undefined) !== "bc" || "abc".substring(Infinity, 1) !== "bc") throw 1;
`;
native(substring);
const substr = run(substring);
assert.equal(substr.status, 0, substr.stderr);
assert.equal(JSON.parse(substr.stdout).ending, "normal", substr.stdout);

const defineMany =
  body("", "") +
  `
const target = {};
const props = { first: { value: 1 }, get second() {
  if ("first" in target) throw 1;
  return { value: 2 };
}, [Symbol.toStringTag]: { value: "Defined" } };
Object.defineProperty(props, "hidden", { value: null });
if (Object.defineProperties(target, props) !== target || target.first !== 1 ||
    target.second !== 2 || target[Symbol.toStringTag] !== "Defined" || "hidden" in target) throw 2;
`;
native(defineMany);
const many = run(defineMany);
assert.equal(many.status, 0, many.stderr);
assert.equal(JSON.parse(many.stdout).ending, "normal", many.stdout);

const regexpMatch =
  body("", "") +
  String.raw`
if (Number.MIN_SAFE_INTEGER !== -9007199254740991 || Number.MAX_SAFE_INTEGER !== 9007199254740991) throw 7;
if (Number.MAX_VALUE !== 1.7976931348623157e308 || Number.MIN_VALUE !== 5e-324 ||
    Number.EPSILON !== 2.220446049250313e-16 || Number.POSITIVE_INFINITY !== Infinity ||
    Number.NEGATIVE_INFINITY !== -Infinity || Number.NaN === Number.NaN) throw 8;
const point = String.fromCodePoint;
if (typeof point !== "function" || point !== String.fromCodePoint || point === null || point === undefined) throw 5;
if (typeof String.prototype !== "object" || String.prototype.codePointAt == null ||
    String.prototype.codePointAt !== "🚲".codePointAt) throw 6;
const match = "🚲/a".match(/\s|\//);
if (match.length !== 1 || match[0] !== "/" || match.index !== 2 ||
    match.input !== "🚲/a" || match.groups !== undefined ||
    "x\u00a0y".match(/\s|\//)[0] !== "\u00a0" || "plain".match(/\s|\//) !== null) throw 1;
const capture = "a=; key=sample;".match(/key=([^;]+)/);
if (capture.length !== 2 || capture[0] !== "key=sample" || capture[1] !== "sample" || capture.index !== 4) throw 3;
if ("[🚲|x]".replace(/[\[|\]]/g, "") !== "🚲x") throw 4;
const hook = { [Symbol.match](input) { return input === "text" && this === hook; } };
if ("text".match(hook) !== true) throw 2;
`;
native(regexpMatch);
const matched = run(regexpMatch);
assert.equal(matched.status, 0, matched.stderr);
assert.equal(JSON.parse(matched.stdout).ending, "normal", matched.stdout);

const composedPattern =
  body("", "") +
  String.raw`
const part = /([+-]\d\d)(?::?(\d\d))?/;
const pattern = new RegExp("^(?:" + part.source + "|Z)$", "i");
if (pattern.source !== "^(?:" + part.source + "|Z)$" || !pattern.ignoreCase) throw 1;
`;
native(composedPattern);
const composed = run(composedPattern);
assert.equal(composed.status, 0, composed.stderr);
assert.equal(JSON.parse(composed.stdout).ending, "normal", composed.stdout);

const decimalPattern =
  body("", "") +
  String.raw`
const digits = new RegExp("^-?(0*)\\d{2,4}$");
if (!digits.test("-00001234") || !digits.test("00") || digits.test("0") ||
    digits.test("12345") || digits.test("+12") || digits.test("12\n")) throw 1;
`;
native(decimalPattern);
const decimal = run(decimalPattern);
assert.equal(decimal.status, 0, decimal.stderr);
assert.equal(JSON.parse(decimal.stdout).ending, "normal", decimal.stdout);

const mapMembership =
  body("", "") +
  `
const map = new Map();
map.set(-0, undefined);
map.set(NaN, "value");
if (!map.has(0) || !map.has(NaN) || map.has("missing") || map.get(0) !== undefined) throw 1;
const item = { rank: 1 };
if (map.set("item", item) !== map || map.get("item") !== item) throw 2;
map.get("item").rank = 2;
if (item.rank !== 2) throw 3;
map.set("item", undefined);
if (!map.has("item") || map.get("item") !== undefined) throw 4;
const initialized = new Map([["key", "value"], ["object", item], ["object", data => data]]);
const literal = new Map([[1, item], [2, item]]);
if (initialized.get("key") !== "value" || literal.get(1) !== item || literal.get(2) !== item ||
    initialized.get("object")(item) !== item) throw 5;
const live = initialized.values();
const mapIteratorPrototype = Object.getPrototypeOf(live);
const nextMethod = Object.getOwnPropertyDescriptor(mapIteratorPrototype, "next").value;
if (typeof nextMethod !== "function" || nextMethod !== live.next ||
    Object.getPrototypeOf(mapIteratorPrototype) !== Iterator.prototype) throw 10;
if (live[Symbol.iterator]() !== live || live.next().value !== "value") throw 6;
if (live.next().value !== initialized.get("object")) throw 9;
initialized.set("later", item);
const next = live.next();
if (next.done || next.value !== item || !live.next().done) throw 7;
initialized.set("after exhaustion", 3);
if (!live.next().done) throw 8;
(function () {
let sequence = "";
for (const v of new Map([[1, "a"], [2, "b"]]).values()) sequence += v;
if (sequence !== "ab") throw 9;
})();
`;
native(mapMembership);
const membership = run(mapMembership);
assert.equal(membership.status, 0, membership.stderr);
assert.equal(JSON.parse(membership.stdout).ending, "normal", membership.stdout);

const floatPrefix =
  body("", "") +
  `
if (parseFloat("3.125.9") !== 3.125 || parseFloat("  +.5e2px") !== 50 ||
    parseFloat("1e+") !== 1 || 1 / parseFloat("-0tail") !== -Infinity ||
    parseFloat("-Infinitytail") !== -Infinity || parseFloat("x") === parseFloat("x")) throw 1;
`;
native(floatPrefix);
const parsedFloat = run(floatPrefix);
assert.equal(parsedFloat.status, 0, parsedFloat.stderr);
assert.equal(JSON.parse(parsedFloat.stdout).ending, "normal", parsedFloat.stdout);

const browserFeatures =
  body("", "") +
  `
if (typeof atob !== "function" || typeof btoa !== "function" ||
    !window.btoa || !window.atob || window.btoa !== btoa || window.atob !== atob ||
    typeof openDatabase !== "undefined" || typeof MozWebSocket !== "undefined" ||
    typeof WebSocket !== "function" || window.WebSocket !== WebSocket || typeof fetch !== "function" ||
    fetch.toString().indexOf("[native code]") < 0 || typeof indexedDB !== "object" ||
    window.indexedDB !== indexedDB || typeof indexedDB.open !== "function" ||
    typeof IDBKeyRange !== "function" || window.localStorage !== localStorage ||
    !("setItem" in localStorage) || !localStorage.setItem) throw 1;
`;
const features = run(browserFeatures);
assert.equal(features.status, 0, features.stderr);
assert.equal(JSON.parse(features.stdout).ending, "normal", features.stdout);

const functionMetadata =
  body("", "") +
  `
const descriptor = Object.getOwnPropertyDescriptor(Function.prototype, "toString");
const name = Object.getOwnPropertyDescriptor(descriptor.value, "name");
if (typeof Function !== "function" || Object.toString !== descriptor.value ||
    name.value !== "toString" || name.enumerable || name.writable || !name.configurable) throw 1;
`;
native(functionMetadata);
const metadata = run(functionMetadata);
assert.equal(metadata.status, 0, metadata.stderr);
assert.equal(JSON.parse(metadata.stdout).ending, "normal", metadata.stdout);

const finalization =
  body("", "") +
  `
let cleaned = false;
const cleanup = () => { cleaned = true; };
const a = new FinalizationRegistry(cleanup);
const b = new FinalizationRegistry(cleanup);
if (typeof a !== "object" || a === b || a.finalizeAllImmediately !== undefined || cleaned) throw 1;
`;
native(finalization);
const registrySetup = run(finalization);
assert.equal(registrySetup.status, 0, registrySetup.stderr);
assert.equal(JSON.parse(registrySetup.stdout).ending, "normal", registrySetup.stdout);

const mutationSetup =
  body("", "") +
  `
let delivered = false;
const observer = new window.MutationObserver(() => { delivered = true; });
const text = document.createTextNode("");
let read = false;
observer.observe(text, { get characterData() { read = true; return true; } });
text.data = 1;
if (!read || delivered || text.data !== "1") throw 1;
`;
const mutation = run(mutationSetup);
assert.equal(mutation.status, 0, mutation.stderr);
assert.equal(JSON.parse(mutation.stdout).ending, "normal", mutation.stdout);

const storageSource =
  body("", "") +
  `
if (document.cookie !== "key=sample") throw 6;
if (localStorage.getItem("seed") !== "initial" || localStorage.getItem("absent") !== null) throw 1;
localStorage.setItem("flag", true);
if (window.localStorage.getItem("flag") !== "true") throw 2;
if (window.sessionStorage.getItem("flag") !== null) throw 4;
sessionStorage.setItem("flag", "tab");
window.localStorage.removeItem("flag");
if (sessionStorage.getItem("flag") !== "tab") throw 5;
if (localStorage.getItem("flag") !== null || localStorage.getItem("seed") !== "initial") throw 3;
`;
const storage = run(storageSource, {
  random: [],
  platform: "fixture",
  userAgent: "fixture",
  localStorage: [["seed", "initial"]],
  sessionStorage: [],
  documentCookie: "key=sample",
});
assert.equal(storage.status, 0, storage.stderr);
assert.equal(JSON.parse(storage.stdout).ending, "normal", storage.stdout);

const messageErrors =
  body("", "") +
  `
const first = new Error("first");
const second = new Error("second");
const descriptor = Object.getOwnPropertyDescriptor(first, "message");
if (first === second || first.constructor !== Error || first.message !== "first" ||
    second.message !== "second" || !descriptor.writable || descriptor.enumerable || !descriptor.configurable) throw 1;
`;
native(messageErrors);
const messages = run(messageErrors);
assert.equal(messages.status, 0, messages.stderr);
assert.equal(JSON.parse(messages.stdout).ending, "normal", messages.stdout);

const promiseExecutor =
  body("", "") +
  `
let effects = "";
let savedResolve;
const promise = new Promise((resolve, reject) => {
  if (typeof resolve !== "function" || typeof reject !== "function" || resolve === reject) throw 1;
  effects += "executor";
  savedResolve = resolve;
  resolve(1);
  throw "ignored after settlement";
});
if (effects !== "executor" || promise.constructor !== Promise || savedResolve(2) !== undefined) throw 2;
const first = Promise.resolve(3);
if (first.constructor !== Promise || first === Promise.resolve(3)) throw 3;
const pending = first.then(() => { effects += "reaction"; }).catch(() => {});
if (pending === first || pending.constructor !== Promise || effects !== "executor") throw 4;
const handler = () => {};
first.then = function (onFulfilled, onRejected) {
  if (this !== first || onFulfilled !== undefined || onRejected !== handler) throw 5;
  return 3;
};
if (first.catch(handler) !== 3) throw 6;
`;
native(promiseExecutor);
const promise = run(promiseExecutor);
assert.equal(promise.status, 0, promise.stderr);
assert.equal(JSON.parse(promise.stdout).ending, "normal", promise.stdout);

// Template objects are allocated before real source units, even when their
// tagged literal appears later. They must not supply the capture location.
const tagged = body("", "") + "\nfunction tag(parts) { return parts[0]; }\nconst label = tag`later`;";
const withSetup = run(tagged);
assert.equal(withSetup.status, 0, withSetup.stderr);
const setupReport = JSON.parse(withSetup.stdout);
assert.equal(setupReport.syntheticSetupUnits, 1);
assert.equal(setupReport.completedSourceUnits, 3);
assert.deepEqual(Object.entries(native(tagged)), [[setupReport.registration.stack, setupReport.registration.debugId]]);
// A normal JS return alone is insufficient: a replaced stack no longer
// registers the physical constructor frame. Actual setter and data override.
for (const after of ['error.stack = "custom";', 'delete error.stack; error.stack = "custom";']) {
  const source = body("", after);
  assert.deepEqual(Object.keys(native(source)), ["custom"]);
  const result = run(source);
  assert.notEqual(result.status, 0);
  assert.match(result.stderr, /registry key differs/);
}
const replaced = body("", "")
  .replace("new host.Error()", "new obj.Error()")
  .replace("const error", "const obj = {Error: null}; const error");
assert.throws(() => native(replaced), /not a constructor/);
assert.notEqual(run(replaced).status, 0);
const ambiguous = run(body("", "new host.Error();"));
assert.notEqual(ambiguous.status, 0);
assert.match(ambiguous.stderr, /expected one constructor site/);
// A constructor in another function has a different frame, even when it
// ultimately returns an intrinsic Error and the identifier is named Error.
const indirect =
  body("", "").replace("new host.Error()", "new Error()") + "\nfunction Error() { return new window.Error(); }";
const otherFrame = run(indirect);
assert.notEqual(otherFrame.status, 0);
assert.match(otherFrame.stderr, /expected a supported anonymous IIFE/);
// Verify module hoisting and every lookup-table write in V8 and CoreJS.
// UTF-16 indexing must keep the two halves of an astral character distinct.
const alphabet = "b🚲a";
const source =
  body("", "") +
  `
if (i !== undefined || end !== undefined) throw 1;
const letters = ${JSON.stringify(alphabet)}, forward = [], reverse = [];
for (var i = 0, end = letters.length; i < end; ++i)
  (forward[i] = letters[i], reverse[letters.charCodeAt(i)] = i);
if (i !== end || end !== ${alphabet.length}) throw 2;
${Array.from(
  { length: alphabet.length },
  (_, i) =>
    `if (forward[${i}] !== ${JSON.stringify(alphabet[i])} || reverse[${alphabet.charCodeAt(i)}] !== ${i}) throw 3;`
).join("\n")}
`;
native(source);
const loop = run(source);
assert.equal(loop.status, 0, loop.stderr);
assert.equal(JSON.parse(loop.stdout).ending, "normal", loop.stdout);

const views =
  body("", "") +
  `
const view = new Uint8Array(1);
const alias = new Uint8Array(view.buffer);
const methods = {
  read() { return this[0]; },
  get original() { return this; },
  1: 99,
  "-0": 99,
};
const setPrototype = Object.setPrototypeOf || null;
if (typeof setPrototype !== "function") throw 11;
const bindPrototype = setPrototype.bind(undefined, methods);
if (bindPrototype.name !== "bound setPrototypeOf" || bindPrototype.length !== 1) throw 12;
bindPrototype(Uint8Array.prototype);
if (Object.setPrototypeOf(view, methods) !== view) throw 4;
if (Object.getPrototypeOf(view) !== methods || view.original !== view) throw 5;
if (!(view instanceof Uint8Array)) throw 6;
view[0] = 298;
if (view.read() !== 42 || alias[0] !== 42 || view.length !== 1) throw 7;
if (view[1] !== undefined || view["-0"] !== undefined || (1 in view) || !("0" in view)) throw 8;
if (alias.read !== undefined || Object.getOwnPropertyDescriptor(view, "0").value !== 42) throw 9;
Object.setPrototypeOf(view, null);
if (view instanceof Uint8Array || view.read !== undefined || view[0] !== 42) throw 10;
`;
native(views);
const typedArrays = run(views);
assert.equal(typedArrays.status, 0, typedArrays.stderr);
assert.equal(JSON.parse(typedArrays.stdout).ending, "normal", typedArrays.stdout);

const objectHeritage =
  body("", "") +
  `
const base = Object;
class Derived extends base { static own = 42; field = "ordinary"; }
const instance = new Derived({ unused: true });
if (instance.field !== "ordinary" || "unused" in instance || Object.getPrototypeOf(instance) !== Derived.prototype) throw 2;
if (Object.getPrototypeOf(Derived) !== base ||
    Object.getPrototypeOf(Derived.prototype) !== base.prototype ||
    Derived.prototype.constructor !== Derived || Derived.own !== 42) throw 1;
`;
native(objectHeritage);
const objectClass = run(objectHeritage);
assert.equal(objectClass.status, 0, objectClass.stderr);
assert.equal(JSON.parse(objectClass.stdout).ending, "normal", objectClass.stdout);

// NativeError heritage reads the current binding and follows the live heap
// prototype. A local binding with the same name can supply a different base.
const nativeErrorHeritage =
  body("", "") +
  `
const saved = RangeError;
function derive(base) { return class extends base {}; }
const Derived = derive(saved);
if (typeof RangeError !== "function" || typeof TypeError !== "function") throw 1;
if (RangeError !== window.RangeError || TypeError !== window.TypeError || RangeError === TypeError) throw 2;
if (Object.getPrototypeOf(saved) !== Error || Object.getPrototypeOf(saved.prototype) !== Error.prototype) throw 3;
if (Object.getPrototypeOf(Derived) !== saved || Object.getPrototypeOf(Derived.prototype) !== saved.prototype) throw 4;
if (saved.prototype.constructor !== saved || saved.name !== "RangeError" || saved.length !== 1) throw 5;
saved.prototype.message = "changed";
if (Derived.prototype.message !== "changed" || TypeError.prototype.message !== "") throw 6;
(function (RangeError) {
  const Other = derive(RangeError);
  if (Object.getPrototypeOf(Other) !== TypeError || Other.prototype.name !== "TypeError") throw 7;
})(TypeError);
`;
native(nativeErrorHeritage);
const heritage = run(nativeErrorHeritage);
assert.equal(heritage.status, 0, heritage.stderr);
assert.equal(JSON.parse(heritage.stdout).ending, "normal", heritage.stdout);
