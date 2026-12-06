import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { existsSync, mkdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

{
  const certificateFixture = path.join(process.env.TEST_TMPDIR, "authored-certificate");
  const modules = path.join(certificateFixture, "modules");
  mkdirSync(path.join(modules, "main"), { recursive: true });
  const entry = path.join(certificateFixture, "main.js");
  const config = path.join(certificateFixture, "config.yaml");
  const deployment = path.join(certificateFixture, "deployment.json");
  writeFileSync(entry, "const answer = 42; export { answer };");
  writeFileSync(
    config,
    `main_chunk_id: main
module_roots:
  main: main
inputs:
  root: .
  js_list_path: js-files.txt
unassigned_mode:
  main: { kind: inline_in_entry }
import_order:
  main: [answer]
`
  );
  writeFileSync(
    path.join(modules, "main", "answer.yaml"),
    `members:
  - name: answer
    selector:
      binding: { name: answer, kind: variable_declarator }
`
  );
  writeFileSync(path.join(certificateFixture, "js-files.txt"), "main.js\n");
  writeFileSync(deployment, JSON.stringify({ random: [], platform: "Linux", userAgent: "Node fixture" }));
  const certify = (out, promises) =>
    spawnSync(
      process.env.EDITOR_INIT_RUNNER,
      [
        "--check-authored",
        "http://127.0.0.1",
        deployment,
        "--lower-all",
        ...promises.flatMap((id) => ["--host-promise", id]),
        "--spec-config",
        config,
        "--modules-root",
        modules,
        "--chunk",
        "main=main.js",
        entry,
        out,
      ],
      { encoding: "utf8" }
    );
  const certifiedOutput = path.join(certificateFixture, "certified");
  const certified = certify(certifiedOutput, ["standard-globals", "import-meta-absent-env"]);
  assert.equal(certified.status, 0, certified.stderr || certified.stdout);
  const verdict = JSON.parse(certified.stdout);
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(
    verdict.moves.map((move) => move.units),
    [[0]]
  );
  assert.equal((await import(pathToFileURL(path.join(certifiedOutput, "main.js")))).answer, 42);

  const rejectedOutput = path.join(certificateFixture, "incorrect-promises");
  const rejected = certify(rejectedOutput, ["import-meta-absent-env"]);
  assert.equal(rejected.status, 1, rejected.stderr || rejected.stdout);
  assert.match(JSON.parse(rejected.stdout).reason, /requires the exact page host promises/);
  assert.equal(existsSync(rejectedOutput), false);
}

function runModel(name, source, deployment) {
  const input = path.join(process.env.TEST_TMPDIR, `${name}.mjs`);
  writeFileSync(input, source);
  const args = [input];
  let deploymentPath = "";
  if (deployment) {
    deploymentPath = path.join(process.env.TEST_TMPDIR, `${name}-deployment.json`);
    writeFileSync(deploymentPath, JSON.stringify(deployment));
    args.push("http://127.0.0.1", deploymentPath);
  }
  const modeled = JSON.parse(execFileSync(process.env.EDITOR_INIT_RUNNER, args, { encoding: "utf8" }));
  return { input, deploymentPath, modeled };
}

function run(name, source, deployment) {
  const { input, deploymentPath, modeled } = runModel(name, source, deployment);
  const native = JSON.parse(
    execFileSync(
      process.execPath,
      [
        "--input-type=module",
        "-e",
        `import {pathToFileURL} from 'node:url';
        import {readFileSync} from 'node:fs';
        const registrations = [];
        globalThis.window = {Error, DOMException, addEventListener: (type) => registrations.push({target: 'window', type})};
        if (process.argv[2]) {
          const {random, now, platform, userAgent, clipboard, workerType} = JSON.parse(readFileSync(process.argv[2], 'utf8'));
          Object.defineProperty(globalThis, 'navigator', {value: {platform, userAgent}, configurable: true});
          const bytes = new DataView(new ArrayBuffer(8));
          let index = 0;
          if (workerType === 'function' || workerType === 'undefined') {
            Object.defineProperty(globalThis, 'Worker', {
              value: workerType === 'function' ? class Worker {} : undefined, configurable: true,
            });
          }
          if (clipboard) {
            if (clipboard.available) navigator.clipboard = Object.fromEntries(
              ['readText', 'writeText', 'write'].filter(key => clipboard[key]).map(key => [key, () => {}]));
            if (clipboard.item) window.ClipboardItem = class {};
            globalThis.HTMLCanvasElement = class {};
            if (clipboard.toBlob) HTMLCanvasElement.prototype.toBlob = () => {};
          }
          let clock = 0;
          if (now) Date.now = () => now[clock++];
          Math.random = () => {
            const {bits} = random[index++];
            bytes.setBigUint64(0, BigInt('0x' + bits));
            return bytes.getFloat64(0);
          };
        }
        await import(pathToFileURL(process.argv[1]));
        console.log(JSON.stringify(registrations));`,
        input,
        deploymentPath,
      ],
      { encoding: "utf8" }
    )
  );
  return { modeled, native };
}

function assertNormalObservations({ modeled, native }, types) {
  assert.deepEqual(
    native,
    types.map((type) => ({ target: "window", type }))
  );
  assert.equal(modeled.end, "normal", JSON.stringify(modeled));
  assert.deepEqual(modeled.registrations, native);
}

const controllers = run(
  "abort-controller",
  `const a = new AbortController(), b = new AbortController();
  if (a !== b && typeof a === "object") window.addEventListener("fresh controllers", () => {});`
);
assertNormalObservations(controllers, ["fresh controllers"]);
assert.equal(runModel("controller-property", "new AbortController().signal;").modeled.end, "unknown");

const errors = run(
  "error-function",
  `const a = Error("same"), b = Error("same");
  if (typeof a === "object" && a !== b && a.message === b.message) {
    try { throw a; } catch (caught) { if (caught === a) window.addEventListener(caught.message, () => {}); }
  }`
);
assertNormalObservations(errors, ["same"]);
assert.equal(runModel("error-stack", 'Error("message").stack;').modeled.end, "unknown");
assert.equal(runModel("error-cause", 'Error("message", {cause: 42});').modeled.end, "unknown");

const reactEventPresence = runModel(
  "react-event-presence",
  `if ("CompositionEvent" in window && "TextEvent" in window && !("documentMode" in document) &&
      "oninput" in document && document.documentMode === undefined) {
    window.addEventListener("react event capabilities", () => {});
  }`
);
assert.equal(reactEventPresence.modeled.end, "normal", JSON.stringify(reactEventPresence.modeled));
assert.deepEqual(reactEventPresence.modeled.registrations, [{ target: "window", type: "react event capabilities" }]);
assert.equal(runModel("unmeasured-event", `"UnmeasuredEvent" in window;`).modeled.end, "unknown");

assertNormalObservations(
  run(
    "react-event-case",
    `const event = "input";
    window.addEventListener("on" + event[0].toUpperCase() + event.slice(1), () => {});
    window.addEventListener("KeyDown".toLowerCase(), () => {});`
  ),
  ["onInput", "keydown"]
);
assert.equal(runModel("unicode-event-case", `"ß".toUpperCase();`).modeled.end, "unknown");

const shortcuts = run(
  "shortcut-word-regexp",
  String.raw`
  const modifier = /\bCtrlOrCmd\b/gi;
  const label = "ctrlorcmd+CtrlOrCmd+CtrlOrCmd_+xCtrlOrCmd".replace(modifier, "Ctrl");
  const names = "return ENTER".replace(/\b(Enter|Return)\b/i, "Enter");
  if (modifier.lastIndex === 0 && names === "Enter ENTER") window.addEventListener(label, () => {});`
);
assertNormalObservations(shortcuts, ["Ctrl+Ctrl+CtrlOrCmd_+xCtrlOrCmd"]);
for (const [name, source] of [
  ["replacement-capture", String.raw`"Enter".replace(/\b(Enter)\b/, "$1");`],
  ["replacement-overridden", String.raw`const p = /\bAlt\b/; p[Symbol.replace] = () => "hook"; "Alt".replace(p, "X");`],
  [
    "replacement-exec",
    String.raw`const p = /\bAlt\b/; Object.getPrototypeOf(p).exec = () => null; "Alt".replace(p, "X");`,
  ],
]) {
  assert.equal(runModel(name, source).modeled.end, "unknown");
}

const combiningMarkPattern = String.raw`[\u0300-\u036f\ufe20-\ufe2f\u20d0-\u20ff]`;
const combiningMarkRegExp = run(
  "regexp-combining-mark-constructor",
  String.raw`
  const source = "[\\u0300-\\u036f\\ufe20-\\ufe2f\\u20d0-\\u20ff]";
  const regexp = RegExp(source, "g");
  if (regexp.source === source && regexp.flags === "g" && regexp.global &&
      !regexp.ignoreCase && !regexp.multiline && !regexp.unicode && regexp.lastIndex === 0) {
    window.addEventListener("regexp:" + regexp.source + ":" + regexp.flags, () => {});
  }`
);
assertNormalObservations(combiningMarkRegExp, [`regexp:${combiningMarkPattern}:g`]);
const alternateBMPClassRegExp = run(
  "regexp-alternate-BMP-class-constructor",
  String.raw`
  const regexp = RegExp("[a-z]", "g");
  if (regexp.source === "[a-z]" && regexp.flags === "g" && regexp.global && regexp.lastIndex === 0) {
    window.addEventListener("alternate regexp:" + regexp.source + ":" + regexp.flags, () => {});
  }`
);
assertNormalObservations(alternateBMPClassRegExp, ["alternate regexp:[a-z]:g"]);
for (const [name, source] of [
  ["regexp-combining-mark-reversed-range", String.raw`RegExp("[\\u036f-\\u0300\\ufe20-\\ufe2f\\u20d0-\\u20ff]", "g");`],
  ["regexp-combining-mark-unterminated-class", String.raw`RegExp("[\\u0300-\\u036f", "g");`],
  ["regexp-combining-mark-extra-flag", String.raw`RegExp("[\\u0300-\\u036f\\ufe20-\\ufe2f\\u20d0-\\u20ff]", "gi");`],
]) {
  assert.equal(runModel(name, source).modeled.end, "unknown");
}

const split = run(
  "string-split",
  `
  const path = ".labels.selection.".split(".");
  const pieces = "😀x😀".split("😀");
  const units = "😀".split("");
  const capped = "a.b".split(".", 4294967297);
  if (path.length === 4 && path[0] === "" && path[1] === "labels" &&
      path[2] === "selection" && path[3] === "" &&
      pieces.length === 3 && pieces[0] === "" && pieces[1] === "x" && pieces[2] === "" &&
      units.length === 2 && units[0] === "\\uD83D" && units[1] === "\\uDE00" &&
      capped.length === 1 && capped[0] === "a" &&
      "".split("").length === 0 && "".split(".")[0] === "") {
    window.addEventListener("string split pieces", () => {});
  }
  Object.prototype[Symbol.split] = function (value, limit) {
    if (this === "." && value === "a.b" && limit === 0) return "inherited hook";
    throw "incorrect hook arguments";
  };
  const hooked = "a.b".split(".", 0);
  delete Object.prototype[Symbol.split];
  if (hooked === "inherited hook" && "a.b".split(".")[1] === "b") {
    window.addEventListener(hooked, () => {});
  }
  Object.prototype[Symbol.split] = 42;
  try { "a.b".split("."); } catch { window.addEventListener("noncallable hook throws", () => {}); }
  delete Object.prototype[Symbol.split];
`
);
assertNormalObservations(split, ["string split pieces", "inherited hook", "noncallable hook throws"]);

// Registering an editor action appends the action object to a fresh array.
const concat = run(
  "array-concat",
  `
  let actions = [];
  const app = {name: "editor"};
  const next = action => (actions = actions.concat(action), action);
  const stored = next(app);
  if (stored === app && actions.length === 1 && actions[0] === app) {
    window.addEventListener("registered action", () => {});
  }
  let trace = "";
  const receiver = [, "kept", ,];
  const atom = ["not spread"];
  atom[Symbol.isConcatSpreadable] = false;
  class Spreadable {
    get [Symbol.isConcatSpreadable]() { trace += "A"; return 1; }
    get "1"() { trace += "C"; return "inherited"; }
  }
  const source = {__proto__: Spreadable.prototype, get length() { trace += "B"; return 3; }, 0: undefined};
  const result = receiver.concat(atom, source, null);
  if (result.length === 8 && !(0 in result) && result[1] === "kept" && !(2 in result) &&
      result[3] === atom && (4 in result) && result[4] === undefined && result[5] === "inherited" &&
      !(6 in result) && result[7] === null && trace === "ABC") {
    window.addEventListener("holes and spreadability", () => {});
  }
  const same = receiver.concat();
  if (same !== receiver && same.length === 3 && !(0 in same) && same[1] === "kept" && !(2 in same)) {
    window.addEventListener("fresh receiver copy", () => {});
  }
  class Abrupt { get [Symbol.isConcatSpreadable]() { throw "concat hook"; } }
  const abrupt = {__proto__: Abrupt.prototype};
  try { [].concat(abrupt); } catch (caught) { window.addEventListener(caught, () => {}); }
`
);
assertNormalObservations(concat, [
  "registered action",
  "holes and spreadability",
  "fresh receiver copy",
  "concat hook",
]);
const { modeled: unsupportedConcatSpecies } = runModel(
  "concat-custom-constructor",
  `const arrayPrototype = Object.getPrototypeOf([]);
  const objectPrototype = Object.getPrototypeOf(arrayPrototype);
  delete arrayPrototype.constructor;
  delete objectPrototype.constructor;
  objectPrototype.constructor = {};
  const result = [].concat("x");`
);
assert.equal(unsupportedConcatSpecies.end, "unknown", JSON.stringify(unsupportedConcatSpecies));
assert.match(unsupportedConcatSpecies.reason, /requires the intrinsic array species/);

const flat = run(
  "array-flat",
  `
  const letters = [["q", "w"], ["a", "s"]].flat();
  if (letters.length === 4 && letters[0] === "q" && letters[2] === "a") {
    window.addEventListener("keyboard rows", () => {});
  }
  const leaf = ["leaf"];
  const nested = new Array(3);
  nested[1] = leaf;
  nested[Symbol.isConcatSpreadable] = false;
  const source = [nested, 0, "after"];
  delete source[1];
  Object.defineProperty(nested, "0", {get() { source[1] = "added"; nested.push("past length"); return "getter"; }});
  const result = source.flat();
  if (result.length === 4 && result[0] === "getter" && result[1] === leaf &&
      result[2] === "added" && result[3] === "after" && [[leaf]].flat(2)[0] === "leaf") {
    window.addEventListener("live nested indices", () => {});
  }
`
);
assertNormalObservations(flat, ["keyboard rows", "live nested indices"]);
const { modeled: customFlat } = runModel("flat-custom-species", `const a = []; a.constructor = {}; a.flat();`);
assert.equal(customFlat.end, "unknown", JSON.stringify(customFlat));

const push = run(
  "array-push-sidecar",
  `
  const callbacks = [];
  const alias = callbacks;
  const run = () => "actual callback";
  const useMedium = callback => callbacks.push(callback);
  const first = useMedium(run);
  const last = callbacks.push(undefined, 42);
  if (first === 1 && last === 3 && alias.length === 3 && alias[0] === run &&
      (1 in alias) && alias[1] === undefined && alias[2] === 42 && callbacks.push() === 3) {
    window.addEventListener("sidecar callback", () => {});
  }
  const parent = Object.getPrototypeOf(Object.getPrototypeOf([]));
  let seen;
  Object.defineProperty(parent, "0", {
    set(value) {
      seen = value;
      Object.defineProperty(this, "0", {value: "written by setter", writable: true, configurable: true});
    },
    configurable: true,
  });
  const receiver = [];
  const length = receiver.push("inherited setter", "own value");
  delete parent[0];
  if (length === 2 && receiver.length === 2 && receiver[0] === "written by setter" &&
      receiver[1] === "own value" && seen === "inherited setter") {
    window.addEventListener("ordinary indexed Set", () => {});
  }
`
);
assertNormalObservations(push, ["sidecar callback", "ordinary indexed Set"]);
const { modeled: changedPushLength } = runModel(
  "push-needs-length-write",
  `const parent = Object.getPrototypeOf(Object.getPrototypeOf([]));
  Object.defineProperty(parent, "0", {set(value) {}, configurable: true});
  const length = [].push("written by inherited setter");`
);
assert.equal(changedPushLength.end, "unknown", JSON.stringify(changedPushLength));
assert.match(changedPushLength.reason, /requires an additional array length change/);

const objectAssign = run(
  "object-assign-fallback",
  `
  var assign = function() {
    return assign = Object.assign || function() { throw "unexpected fallback"; }, assign.apply(this, arguments);
  };
  const defaults = {async: true, ssr: false};
  const options = assign(defaults, {get ssr() { return true; }}, undefined);
  if (assign === Object.assign && typeof assign === "function" && options === defaults && options.async && options.ssr) {
    window.addEventListener("sidecar assign", () => {});
  }
`
);
assertNormalObservations(objectAssign, ["sidecar assign"]);
for (const fn of ["Object.assign", "String.fromCharCode"]) {
  const { modeled } = runModel(
    `changed-apply-${fn}`,
    `const proto = Object.getPrototypeOf(() => {});
    delete proto.apply;
    proto.apply = function() { return true; };
    const result = ${fn}.apply(null, []);`
  );
  assert.equal(modeled.end, "unknown", JSON.stringify(modeled));
  assert.match(modeled.reason, /after Function\.prototype\.apply changed/);
}

const { modeled: unsupportedSplit } = runModel("split-number-separator", `const parts = "a0b".split(0);`);
assert.equal(unsupportedSplit.end, "unknown", JSON.stringify(unsupportedSplit));
assert.match(unsupportedSplit.reason, /requires primitive string receiver and separator/);

const control = run(
  "module-try",
  `
  let summary = "";
  try { summary += "A"; throw "B"; } catch (caught) { summary += caught; } finally { summary += "C"; }
  for (let i = 0; i < 2; i++) summary += i;
  if (summary === "ABC01") { window.addEventListener(summary, () => {}); }
`
);
assert.deepEqual(control.native, [{ target: "window", type: "ABC01" }]);
assert.equal(control.modeled.end, "normal", JSON.stringify(control.modeled));
assert.deepEqual(control.modeled.registrations, control.native);

const text = run(
  "browser-detection",
  String.raw`
  const result = [/Mac|iPod|iPhone|iPad/.test("Linux x86_64"), /^Win/.test("Windows"),
    /^Win/.test("DarWin"), /\b(android)\b/i.test("x Android!"), /\b(android)\b/i.test("androids"),
    "Device Mac".includes("Mac"), "v rv:".indexOf("rv:"), "🧪X".indexOf("X"), "Alpha".startsWith("al")];
  window.addEventListener("" + result[0] + result[1] + result[2] + result[3] + result[4]
    + result[5] + result[6] + result[7] + result[8], () => {});
`
);
assert.deepEqual(text.native, [{ target: "window", type: "falsetruefalsetruefalsetrue22false" }]);
assert.equal(text.modeled.end, "normal", JSON.stringify(text.modeled));
assert.deepEqual(text.modeled.registrations, text.native);

const identifierPattern = run(
  "constructed-class-sequence",
  String.raw`const source = "^[A-Z_][a-z0-9\\u00C0-\\u00D6\\-]*$";
  const pattern = RegExp(source);
  window.addEventListener("source:" + (pattern.source === source) + ":" + pattern.flags, () => {});`
);
assertNormalObservations(identifierPattern, ["source:true:"]);

// These are the four consecutive initializers in the pinned editor's bidi helper.
const bidiHelper = [
  String.raw`var r7="A-Za-z\xC0-\xD6\xD8-\xF6\xF8-\u02B8\u0300-\u0590\u0800-\u1FFF\u2C00-\uFB1C\uFDFE-\uFE6F\uFEFD-\uFFFF";`,
  String.raw`var U7="\u0591-\u07FF\uFB1D-\uFDFD\uFE70-\uFEFC";`,
  "var l7=new RegExp(`^[^${r7}]*[${U7}]`);",
  "var hs=e=>l7.test(e);",
].join("\n");
const bidi = run(
  "constructed-bidi-regexp",
  bidiHelper +
    String.raw`
  const descriptor = Object.getOwnPropertyDescriptor(l7, "lastIndex");
  const brand = Object.getPrototypeOf(l7) === Object.getPrototypeOf(/x/) &&
    l7.source === ("^[^" + r7 + "]*[" + U7 + "]") && l7.flags === "";
  const index = descriptor.value === 0 && descriptor.writable && !descriptor.enumerable && !descriptor.configurable;
  l7.lastIndex = 2;
  const writable = l7.lastIndex === 2;
  l7.lastIndex = 0;
  window.addEventListener("regexp:" + brand + ":" + index + ":" + writable, () => {});
  window.addEventListener("direction:" + hs("Hello שלום") + ":" + hs("שלום Hello") + ":" +
    hs(" 123?! שלום") + ":" + hs("...") + ":" + hs(" \nשלום") + ":" + hs("😀שלום") + ":" +
    hs("\uD800שלום") + ":" + hs("\uFE70") + ":" + hs("\uFE6Fשלום") + ":" + hs(""), () => {});
  window.addEventListener("lastIndex:" + l7.lastIndex, () => {});
`
);
assertNormalObservations(bidi, [
  "regexp:true:true:true",
  "direction:false:true:true:false:true:false:false:true:false:false",
  "lastIndex:0",
]);

for (const [name, source, reason] of [
  ["invalid-class-sequence", 'RegExp("^[a-z][Z-A]*$");', /unsupported or invalid RegExp constructor pattern/],
  ["descending-range", 'new RegExp("^[^Z-A]*[a-z]");', /unsupported or invalid RegExp constructor pattern/],
  ["unsupported-pattern", 'new RegExp("a|b");', /unsupported or invalid RegExp constructor pattern/],
  ["unsupported-regexp-flags", 'new RegExp("^[^A-Z]*[a-z]", "i");', /unsupported RegExp constructor flags/],
  ["locale-sensitive-case", '"i".toLocaleUpperCase();', /requires locale-independent ASCII/],
  ["non-ascii-case", '"ä".toLocaleUpperCase();', /requires locale-independent ASCII/],
  ["explicit-uppercase-locale", '"i".toLocaleUpperCase("tr");', /unsupported toLocaleUpperCase receiver or arguments/],
]) {
  const { modeled } = runModel(name, source);
  assert.equal(modeled.end, "unknown", JSON.stringify(modeled));
  assert.match(modeled.reason, reason);
}

const uppercase = run(
  "ascii-locale-uppercase",
  `var ws="ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789".toLocaleUpperCase();
  window.addEventListener(ws + ":" + "cd-az09? CD".toLocaleUpperCase(), () => {});`
);
assertNormalObservations(uppercase, ["ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:CD-AZ09? CD"]);

const errorHeritage = run(
  "error-heritage",
  `
  var G7=class extends Error{constructor(e="Couldn't export canvas.",t="CANVAS_ERROR"){super(),this.name=t,this.message=e}};
  var V7=class extends DOMException{constructor(e="Request Aborted"){super(e,"AbortError")}};
  const objectParent = Object.getPrototypeOf;
  const errorProp = Object.getOwnPropertyDescriptor(Error, "prototype");
  const domProp = Object.getOwnPropertyDescriptor(DOMException, "prototype");
  const error = typeof Error === "function" && objectParent(G7) === Error &&
    objectParent(G7.prototype) === Error.prototype && Error.prototype.constructor === Error &&
    Error.prototype.name === "Error" && Error.prototype.message === "";
  const dom = typeof DOMException === "function" && objectParent(V7) === DOMException &&
    objectParent(V7.prototype) === DOMException.prototype && DOMException.prototype.constructor === DOMException &&
    objectParent(DOMException.prototype) === Error.prototype && objectParent(DOMException) === objectParent(Error);
  const descriptors = errorProp.value === Error.prototype && !errorProp.writable && !errorProp.enumerable &&
    !errorProp.configurable && domProp.value === DOMException.prototype && !domProp.writable &&
    !domProp.enumerable && !domProp.configurable;
  const name = Object.getOwnPropertyDescriptor(DOMException.prototype, "name");
  const abort = Object.getOwnPropertyDescriptor(DOMException, "ABORT_ERR");
  const brand = typeof name.get === "function" && name.set === undefined && name.enumerable && name.configurable &&
    DOMException.prototype.ABORT_ERR === 20 && abort.value === 20 && !abort.writable && abort.enumerable &&
    !abort.configurable && DOMException.prototype[Symbol.toStringTag] === "DOMException";
  const aliases = window.Error === Error && window.DOMException === DOMException;
  window.addEventListener("error heritage:" + error + ":" + dom + ":" + descriptors + ":" + brand + ":" + aliases, () => {});
`
);
assertNormalObservations(errorHeritage, ["error heritage:true:true:true:true:true"]);

for (const [name, source] of [
  ["error-construction", 'class E extends Error {} new E("opaque");'],
  ["domexception-construction", 'class E extends DOMException {} new E("opaque", "AbortError");'],
  ["domexception-brand-accessor", "DOMException.prototype.name;"],
]) {
  const { modeled } = runModel(name, source);
  assert.equal(modeled.end, "unknown", JSON.stringify(modeled));
  assert.equal(modeled.ordinal, name === "domexception-brand-accessor" ? 0 : 1, JSON.stringify(modeled));
}

const workerPool = run(
  "pinned-worker-pool-class",
  `
  var WorkerPool = class Pool {
    constructor(value) { this.value = value; }
    static create(url, options = {}) {
      if (!import.meta.url || url === import.meta.url) return null;
      return new Pool(options.value);
    }
    async dispatch(value, options) { return await this.message(value, options); }
    reply(value) { return this.value + value; }
  };
  const create = Object.getOwnPropertyDescriptor(WorkerPool, "create");
  const dispatch = Object.getOwnPropertyDescriptor(WorkerPool.prototype, "dispatch");
  const described = create.writable && !create.enumerable && create.configurable &&
    dispatch.writable && !dispatch.enumerable && dispatch.configurable;
  const receiver = new WorkerPool(6);
  window.addEventListener(WorkerPool.name + ":" + create.value.name + ":" + create.value.length + ":" +
    dispatch.value.name + ":" + dispatch.value.length + ":" + described + ":" + receiver.reply(3), () => {});
`
);
assertNormalObservations(workerPool, ["Pool:create:1:dispatch:2:true:9"]);

const { modeled: eagerClassLocation } = runModel(
  "class-eager-module-location",
  "var Pool = class { static url = import.meta.url; };"
);
assert.equal(eagerClassLocation.end, "unknown", JSON.stringify(eagerClassLocation));
assert.match(eagerClassLocation.reason, /opaque unit/);

const editorClass = `
  class Component { constructor(value) { this.value = value; } }
  const Editor = class XI extends Component {
    constructor(value) {
      super(value);
      this.paste = async text => (await import("@excalidraw/mermaid-to-excalidraw")).parse(text);
    }
    importPlugin() { return import("@excalidraw/mermaid-to-excalidraw"); }
  };
  const editor = new Editor(42);
  window.addEventListener(Editor.name + "," + Editor.length + "," + (Object.getPrototypeOf(Editor) === Component) +
    "," + editor.value + "," + typeof editor.paste, () => {});
`;
assertNormalObservations(run("deferred-bare-import", editorClass), ["XI,1,true,42,function"]);
const componentFactory = `
  function wrap(name, component) { component.displayName = name; return component; }
  const Dialog = wrap("TTDDialogBase", () => import("@excalidraw/mermaid-to-excalidraw"));
  window.addEventListener(Dialog.displayName + "," + typeof Dialog, () => {});
`;
assertNormalObservations(run("pinned-component-import", componentFactory), ["TTDDialogBase,function"]);
const invokedComponent = runModel("pinned-component-called", componentFactory + "Dialog();").modeled;
assert.equal(invokedComponent.end, "unknown");
assert.match(invokedComponent.reason, /unresolved dynamic import/);
const reachedImport = runModel("called-bare-import", editorClass + "editor.importPlugin();").modeled;
assert.equal(reachedImport.end, "unknown", JSON.stringify(reachedImport));
assert.match(reachedImport.reason, /unresolved dynamic import @excalidraw\/mermaid-to-excalidraw from/);

for (const [workerType, available] of [
  ["function", true],
  ["undefined", false],
]) {
  const worker = run(
    "worker-type-" + workerType,
    `var $1=typeof Worker<"u";
    window.addEventListener("worker:" + (typeof Worker) + ":" + $1, () => {});`,
    { random: [], platform: "Test", userAgent: "Test", workerType }
  );
  assertNormalObservations(worker, ["worker:" + workerType + ":" + available]);
}
const { modeled: unobservedWorker } = runModel("worker-type-unobserved", 'var $1=typeof Worker<"u";');
assert.equal(unobservedWorker.end, "unknown", JSON.stringify(unobservedWorker));
assert.match(unobservedWorker.reason, /unsupported host typeof Worker/);

const prototype = run(
  "object-prototype",
  `
  const observed = Object.getPrototypeOf({}) === Object.prototype;
  window.addEventListener("same prototype:" + observed, () => {});
`
);
assertNormalObservations(prototype, ["same prototype:true"]);

const arrayPrototype = run(
  "array-prototype",
  `
  const xs = [5];
  const proto = Array.prototype;
  const initial = proto === Object.getPrototypeOf(xs) && Array.isArray(proto)
    && proto.at === xs.at;
  const replacement = function(index) { return this[index] + 100; };
  proto.at = replacement;
  const replaced = Array.prototype.at === replacement && xs.at === replacement && xs.at(0) === 105;
  const unchangedLength = proto.length === 0 && xs.length === 1;
  delete proto.at;
  window.addEventListener(initial + ":" + replaced + ":" + unchangedLength + ":" + typeof xs.at, () => {});
`
);
assertNormalObservations(arrayPrototype, ["true:true:true:undefined"]);

const apply = run(
  "apply-arraylike",
  `
  let calls = "";
  const args = {
    get length() { calls = calls + "L"; return 2; },
    get 0() { calls = calls + "0"; return 65; },
    get 1() { calls = calls + "1"; return 0x10042; },
  };
  const text = String.fromCharCode.apply(null, args);
  window.addEventListener(calls + ":" + text, () => {});
`
);
assertNormalObservations(apply, ["L01:AB"]);

const emptyWeakMap = run(
  "empty-weak-map",
  `
  const empty = new WeakMap([]);
  const baseline = new WeakMap();
  if (empty !== baseline && Object.getPrototypeOf(empty) === Object.getPrototypeOf(baseline)) {
    window.addEventListener("empty weak map", () => {});
  }
`
);
assertNormalObservations(emptyWeakMap, ["empty weak map"]);

const { modeled: populatedWeakMap } = runModel("weak-map-object-entries", `new WeakMap([[{}, 1]]);`);
assert.equal(populatedWeakMap.end, "unknown", JSON.stringify(populatedWeakMap));
assert.match(populatedWeakMap.reason, /requires an empty Array iterable/);

const liveSet = run(
  "set-for-each-live",
  `const values = new Set(["first", -0, 0/0]);
  const receiver = {};
  const returned = values.add("second").add("first").add(0).add(0/0) === values;
  let observed = "";
  const result = values.forEach(function(value, sameValue, set) {
    if (this !== receiver || set !== values || !Object.is(value, sameValue)) throw "callback arguments";
    if (value === "first") {
      set.add("during first");
      set.add(undefined);
    }
    if (value === "second") set.add("during second").add("during first");
    observed += ":" + value;
    if (value === 0) observed += Object.is(value, -0) ? "negative" : "positive";
  }, receiver);
  if (returned && result === undefined && values.size === 7)
    window.addEventListener(observed, () => {});`
);
assertNormalObservations(liveSet, [":first:0positive:NaN:second:during first:undefined:during second"]);

const stoppedSet = run(
  "set-for-each-throw",
  `const values = new Set(["first", "second"]);
  let visited = "";
  try {
    values.forEach(value => {
      visited += value;
      throw "callback";
    });
  } catch (reason) {
    window.addEventListener(visited + ":" + reason, () => {});
  }
  try { new Set().forEach(); }
  catch { window.addEventListener("empty set validates callback", () => {}); }
  try { ({visit: values.forEach}).visit(() => {}); }
  catch { window.addEventListener("forEach validates receiver", () => {}); }`
);
assertNormalObservations(stoppedSet, ["first:callback", "empty set validates callback", "forEach validates receiver"]);

for (const [name, source, reason] of [
  ["object-value", "new Set().add({});", /unimplemented host function Set\.prototype\.add/],
  [
    "delete-during-callback",
    `const values = new Set(["x"]); values.forEach(value => values.delete(value));`,
    /host function Set\.prototype\.delete/,
  ],
]) {
  const { modeled } = runModel(`set-${name}`, source);
  assert.equal(modeled.end, "unknown");
  assert.match(modeled.reason, reason);
}

const maps = run(
  "primitive-maps",
  `
  const original = [["z", "KeyZ"], ["y", "KeyY"], ["z", "last"], [NaN, null], [-0, "zero"]];
  const shortcut = new Map(original);
  original[2][1] = "changed";
  const empty = new Map();
  const proto = Object.getPrototypeOf(empty);
  if (shortcut !== empty && Object.getPrototypeOf(shortcut) === proto && proto.constructor === Map &&
      shortcut.get("z") === "last" && shortcut.get("y") === "KeyY" && shortcut.get("x") === undefined &&
      shortcut.get(NaN) === null && shortcut.get(+0) === "zero" && empty.get("z") === undefined) {
    window.addEventListener("primitive map", () => {});
  }
  try { Object.create(proto).get("z"); }
  catch { window.addEventListener("map brand", () => {}); }
`
);
assertNormalObservations(maps, ["primitive map", "map brand"]);

const mapWrites = run(
  "react-event-map",
  `
  const m = new Map(), alias = m;
  if (m.set("keydown", "onKeyDown") === m && alias.get("keydown") === "onKeyDown" &&
      m.set(-0, "first").set(0, "last").get(-0) === "last" && m.set(NaN, true).get(NaN)) {
    window.addEventListener("primitive map writes", () => {});
  }
  try { Object.create(Object.getPrototypeOf(m)).set("x", true); }
  catch { window.addEventListener("map write brand", () => {}); }`
);
assertNormalObservations(mapWrites, ["primitive map writes", "map write brand"]);
assert.equal(runModel("map-set-object", `new Map().set("key", {});`).modeled.end, "unknown");

const customMap = run(
  "custom-map-set",
  `
  let calls = "";
  const proto = Object.getPrototypeOf(new Map());
  delete proto.set;
  proto.set = function (key, value) { calls += key + value; };
  const map = new Map([["z", "KeyZ"], ["y", "KeyY"]]);
  window.addEventListener(calls + ":" + map.get("z"), () => {});
`
);
assert.deepEqual(customMap.native, [{ target: "window", type: "zKeyZyKeyY:undefined" }]);
assert.equal(customMap.modeled.end, "unknown", JSON.stringify(customMap.modeled));
assert.match(customMap.modeled.reason, /intrinsic Map\.prototype\.set/);

const sets = run(
  "primitive-sets",
  `
  const input = ["iframe", "embeddable", "image"];
  const editor = new Set(input);
  input[0] = "changed";
  const mixed = new Set([NaN, NaN, -0, 0, false, "0", undefined, null]);
  const empty = new Set();
  const proto = Object.getPrototypeOf(empty);
  if (editor !== empty && Object.getPrototypeOf(editor) === proto && proto.constructor === Set &&
      editor.size === 3 && editor.has("iframe") && editor.has("image") && !editor.has("changed")) {
    window.addEventListener("editor set", () => {});
  }
  if (mixed.size === 6 && mixed.has(NaN) && mixed.has(-0) && mixed.has(+0) &&
      mixed.has(false) && mixed.has("0") && mixed.has(null) && mixed.has(undefined)) {
    window.addEventListener("same value zero", () => {});
  }
  try { Object.create(proto).has("image"); }
  catch { window.addEventListener("set brand", () => {}); }
  Object.defineProperty(proto, "add", {
    get() { throw "empty constructor read add"; }
  });
  if (empty.size === 0 && new Set(null).size === 0 && new Set(undefined).size === 0) {
    window.addEventListener("empty set", () => {});
  }
`
);
assertNormalObservations(sets, ["editor set", "same value zero", "set brand", "empty set"]);

const replacedSetAdd = run(
  "replaced-set-add",
  `
  let observed = "";
  const proto = Object.getPrototypeOf(new Set());
  delete proto.add;
  proto.add = function (value) { observed += value; };
  const set = new Set(["a", "b"]);
  window.addEventListener(observed + ":" + set.size, () => {});
`
);
assert.deepEqual(replacedSetAdd.native, [{ target: "window", type: "ab:0" }]);
assert.equal(replacedSetAdd.modeled.end, "unknown", JSON.stringify(replacedSetAdd.modeled));
assert.match(replacedSetAdd.modeled.reason, /intrinsic Set\.prototype\.add/);

const customSetIterator = run(
  "custom-set-iterator",
  `
  const input = ["ignored"];
  input[Symbol.iterator] = () => ({ next: () => ({ done: true }) });
  const set = new Set(input);
  window.addEventListener("empty:" + set.size, () => {});
`
);
assert.deepEqual(customSetIterator.native, [{ target: "window", type: "empty:0" }]);
assert.equal(customSetIterator.modeled.end, "unknown", JSON.stringify(customSetIterator.modeled));
assert.match(customSetIterator.modeled.reason, /intrinsic Array iterator/);

const alias = run(
  "aliased",
  `
  const input = [-1.9, 2147483648, 4294967297, NaN, Infinity];
  const crc = new Int32Array(input);
  input[0] = 42;
  window.addEventListener(
    "copy:" + crc[0] + ":" + crc[1] + ":" + crc[2] + ":" + crc[3] + ":" + crc[4], () => {});

  const bytes = new Uint8Array(4);
  const signed = new Int32Array(bytes.buffer);
  const unsigned = new Uint32Array(bytes.buffer);
  window.addEventListener(
    "start:" + signed[0] + ":" + bytes.length + ":" + signed.byteLength + ":" + bytes.buffer.byteLength + ":" +
    unsigned.byteOffset, () => {});
  bytes[0] = 258.9;
  bytes[3] = -1.2;
  window.addEventListener("bytes:" + bytes[0] + ":" + bytes[3] + ":" + signed[0] + ":" + unsigned[0], () => {});
  const words = new Uint16Array(bytes.buffer);
  window.addEventListener("words:" + words.length + ":" + words[0] + ":" + words[1], () => {});
  signed[0] = -4294967298.7;
  window.addEventListener("signed:" + signed[0] + ":" + unsigned[0] + ":" + bytes[0] + ":" + bytes[3], () => {});
  unsigned[0] = 4294967299.8;
  window.addEventListener("unsigned:" + signed[0] + ":" + unsigned[0] + ":" + bytes[0] + ":" + bytes[3], () => {});
  bytes[0] = "257";
  bytes[1] = true;
  bytes[2] = undefined;
  bytes[4] = 9;
  window.addEventListener("coercion:" + bytes[0] + ":" + bytes[1] + ":" + bytes[2] + ":" + bytes[4], () => {});

  words[1] = 66051.9;
  const table = new Uint16Array([258, 24577, 65537.9, -1.2]);
  window.addEventListener(
    "word write:" + words[1] + ":" + bytes[2] + ":" + bytes[3] + ":" + unsigned[0] +
    ":" + table[0] + ":" + table[1] + ":" + table[2] + ":" + table[3], () => {});
`
);
assertNormalObservations(alias, [
  "copy:-1:-2147483648:1:0:0",
  "start:0:4:4:4:0",
  "bytes:2:255:-16777214:4278190082",
  "words:2:2:65280",
  "signed:-2:4294967294:254:255",
  "unsigned:3:3:3:0",
  "coercion:1:1:0:undefined",
  "word write:515:3:2:33751297:258:24577:1:65535",
]);

const custom = run(
  "custom-iterator",
  `
  const input = [1, 2];
  input[Symbol.iterator] = () => ({next: () => ({done: true})});
  const array = new Int32Array(input);
  window.addEventListener("custom:" + array.length, () => {});
`
);
assert.deepEqual(custom.native, [{ target: "window", type: "custom:0" }]);
assert.equal(custom.modeled.end, "unknown", JSON.stringify(custom.modeled));
assert.match(custom.modeled.reason, /intrinsic Array iterator/);

const typedStringElement = run(
  "numeric-typed-array-domain",
  `
  const bytes = new Uint8Array(["257"]);
  window.addEventListener("converted:" + bytes[0], () => {});
`
);
assert.deepEqual(typedStringElement.native, [{ target: "window", type: "converted:1" }]);
assert.equal(typedStringElement.modeled.end, "unknown", JSON.stringify(typedStringElement.modeled));
assert.match(typedStringElement.modeled.reason, /own numeric data properties/);

const deployment = {
  platform: "Linux x86_64",
  userAgent: "Pinned browser for the fixture",
  random: [
    { bits: "3fe0000000000000", radix36: "0.i" },
    { bits: "3fd0000000000000", radix36: "0.9" },
  ],
};
for (const available of [false, true]) {
  const d = {
    ...deployment,
    random: [],
    clipboard: { available, readText: false, writeText: true, write: true, item: true, toBlob: true },
  };
  const caps = run(
    "clipboard-" + available,
    `
    const readable = "clipboard" in navigator && "readText" in navigator.clipboard;
    const writable = "clipboard" in navigator && "writeText" in navigator.clipboard;
    const files = "clipboard" in navigator && "write" in navigator.clipboard && "ClipboardItem" in window && "toBlob" in HTMLCanvasElement.prototype;
    window.addEventListener(readable ? "read" : "noRead", () => {});
    window.addEventListener(writable ? "write" : "noWrite", () => {});
    window.addEventListener(files ? "files" : "noFiles", () => {});
  `,
    d
  );
  assertNormalObservations(caps, ["noRead", available ? "write" : "noWrite", available ? "files" : "noFiles"]);
}
const clockDeployment = { ...deployment, random: [], now: [1700000000001, 1700000000007] };
const clock = run(
  "date-now",
  `window.addEventListener(Date.now() + 6 === Date.now() ? 'clock' : 'wrong', () => {});`,
  clockDeployment
);
assertNormalObservations(clock, ["clock"]);
assert.equal(clock.modeled.nowConsumed, 2);
assert.equal(runModel("date-clock-unused", "Date.now();", clockDeployment).modeled.end, "unknown");
assert.equal(
  runModel("date-clock-exhausted", "Date.now(); Date.now(); Date.now();", clockDeployment).modeled.end,
  "unknown"
);
const random = run(
  "random-input",
  `
  const reactSuffix = Math.random().toString(36).slice(2);
  const marker = Math.random().toString(36).slice(2);
  window.addEventListener("random:" + reactSuffix + ":" + marker, () => {});
  window.addEventListener(navigator.platform + ":" + navigator.userAgent, () => {});
`,
  deployment
);
assertNormalObservations(random, ["random:i:9", "Linux x86_64:Pinned browser for the fixture"]);
assert.equal(random.modeled.randomConsumed, 2);

const utf16 = run(
  "utf16-slice",
  `
  const text = "a😀z";
  const first = text.slice(1, 2);
  const second = text.slice(2, 3);
  window.addEventListener(first.length + ":" + second.length + ":" + (first + second) + ":" + text.slice(-1), () => {});
  window.addEventListener(text.slice(-Infinity, 1) + ":" + text.slice(Infinity) + ":" + text.slice(3, 1), () => {});
`
);
assertNormalObservations(utf16, ["1:1:😀:z", "a::"]);

const extra = runModel("extra-random", "Math.random(); Math.random(); Math.random();", deployment).modeled;
assert.equal(extra.end, "unknown", JSON.stringify(extra));
assert.equal(extra.randomConsumed, 2);
assert.match(extra.reason, /Math.random exhausted/);

const missing = runModel("missing-random", "Math.random();", deployment).modeled;
assert.equal(missing.end, "unknown", JSON.stringify(missing));
assert.equal(missing.randomConsumed, 1);
assert.match(missing.reason, /unused Math.random/);

const differentBits = runModel("different-bits", "const n = 0.5000000000000001; n.toString(36);", deployment).modeled;
assert.equal(differentBits.end, "unknown", JSON.stringify(differentBits));
assert.equal(differentBits.randomConsumed, 0);
assert.match(differentBits.reason, /no radix-36 observation for these Number bits/);

const traversal = run(
  "array-methods",
  `const xs = [2,,4];
  const mapped = xs.map(function(value, index, array) {
    if (index === 0) array[2] = 5;
    return value + this.offset;
  }, {offset: 2});
  const total = mapped.reduce((sum, value, index) => sum + index + value);
  let result = "";
  mapped.forEach((value, index) => { result += index + ":" + value + ","; });
  window.addEventListener(result + total + ":" + (1 in mapped), () => {});`
);
assertNormalObservations(traversal, ["0:4,2:7,13:false"]);

const filtered = run(
  "array-filter",
  `const source = [2,,4,5];
  let visited = "";
  const result = source.filter(function(value, i, array) {
    visited += i;
    if (i === 0) { array[2] = this.replacement; array[4] = 9; }
    return i === 0 ? "" : i === 2 ? {} : 1;
  }, {replacement: 7});
  window.addEventListener(visited + ":" + result.length + ":" + result[0] + ":" + result[1], () => {});`
);
assertNormalObservations(filtered, ["023:2:7:5"]);
const sortable = [{ rank: "\uE000" }, { rank: "\u{10000}" }, { rank: "a" }];
const sortOrder = [...sortable].sort((left, right) => (left.rank > right.rank ? 1 : -1));
const sortObservation = {
  property: "rank",
  keys: sortable.map(({ rank }) => Array.from({ length: rank.length }, (_, index) => rank.charCodeAt(index))),
  order: sortOrder.map((item) => sortable.indexOf(item)),
};
const sortDeployment = { random: [], platform: "Test", userAgent: "Test", arraySorts: [sortObservation] };
const sortSetup = `const items = ${JSON.stringify(sortable)}; const [last, middle, first] = items;`;
const sorted = run(
  "array-sort-observed",
  `${sortSetup}
  const result = items.filter(() => true);
  const returned = result.sort((left,right)=>left.rank>right.rank?1:-1);
  if (returned === result && result[0] === first && result[1] === middle && result[2] === last && items[0] === last)
    window.addEventListener("sort uses UTF-16 and preserves identities", () => {});`,
  sortDeployment
);
assertNormalObservations(sorted, ["sort uses UTF-16 and preserves identities"]);
const strictSort = run(
  "array-sort-readonly-index",
  `${sortSetup}
  Object.defineProperty(items, "1", {writable: false});
  try { items.sort((left,right)=>left.rank>right.rank?1:-1); }
  catch {
    if (items[0] === first && items[1] === middle && items[2] === first)
      window.addEventListener("strict sort stops after the first write", () => {});
  }`,
  sortDeployment
);
assertNormalObservations(strictSort, ["strict sort stops after the first write"]);
for (const [name, setup, comparator, reason] of [
  [
    "effectful",
    "",
    "(left,right)=>(window.addEventListener('unexpected',()=>{}),left.rank>right.rank?1:-1)",
    /pure two-parameter/,
  ],
  [
    "accessor",
    `Object.defineProperty(items[0], "rank", {get() {window.addEventListener("unexpected", () => {}); return "z";}});`,
    "(left,right)=>left.rank>right.rank?1:-1",
    /own string data property/,
  ],
  ["hole", "delete items[1];", "(left,right)=>left.rank>right.rank?1:-1", /dense array/],
  ["observation", `items[0].rank = "different";`, "(left,right)=>left.rank>right.rank?1:-1", /input keys differ/],
]) {
  const { modeled } = runModel(`array-sort-${name}`, `${sortSetup}${setup}items.sort(${comparator});`, sortDeployment);
  assert.equal(modeled.end, "unknown");
  assert.match(modeled.reason, reason);
  assert.deepEqual(modeled.registrations, []);
}
const wrongSortOrder = runModel(
  "array-sort-wrong-permutation",
  `${sortSetup}items.sort((left,right)=>left.rank>right.rank?1:-1);`,
  { ...sortDeployment, arraySorts: [{ ...sortObservation, order: [0, 1, 2] }] }
).modeled;
assert.equal(wrongSortOrder.end, "unknown");
assert.match(wrongSortOrder.reason, /ascending UTF-16 permutation/);

const tiedSort = runModel(
  "array-sort-duplicate-keys",
  `${sortSetup}items[2].rank = items[1].rank; items.sort((left,right)=>left.rank>right.rank?1:-1);`,
  {
    ...sortDeployment,
    arraySorts: [
      { ...sortObservation, keys: [sortObservation.keys[0], sortObservation.keys[1], sortObservation.keys[1]] },
    ],
  }
).modeled;
assert.equal(tiedSort.end, "unknown");
assert.match(tiedSort.reason, /comparison keys are repeated/);

const customFilter = runModel("filter-species", `const xs = [1]; xs.constructor = {}; xs.filter(() => true);`);
assert.equal(customFilter.modeled.end, "unknown");

const enumeration = run(
  "enumerable-values",
  `const o = {get first() { delete this.later; return 4; }, later: 5, tail: 7};
  Object.defineProperty(o, "hidden", {value: 11});
  const keys = Object.keys(o);
  const values = Object.values(o);
  window.addEventListener(keys.length + ":" + keys[1] + ":" + values.length + ":" + values[1], () => {});`
);
assertNormalObservations(enumeration, ["3:later:2:7"]);

const includes = run(
  "array-includes",
  `const marker = {};
  const xs = [NaN, -0, 8, marker];
  delete xs[2];
  window.addEventListener("" + xs.includes(NaN) + xs.includes(0) + xs.includes(undefined) + xs.includes(marker) +
    xs.includes({}), () => {});`
);
assertNormalObservations(includes, ["truetruetruetruefalse"]);

const reactVersion = run(
  "react-version",
  `const version = "19.3.0";
  if (Number(version.split(".")[0]) > 17 && Number() === 0 && Number(null) === 0 &&
      Number(false) === 0 && Number(true) === 1 && Number("12", 99) === 12 &&
      Number(undefined) !== Number(undefined) && 1 / Number("-0") < 0) {
    window.addEventListener("react-version", () => {});
  }`
);
assertNormalObservations(reactVersion, ["react-version"]);

const clz32 = run(
  "math-clz32",
  `window.addEventListener("clz32:" + typeof Math.clz32 + ":" + !!Math.clz32 + ":" + Math.clz32() + ":" +
    Math.clz32(0) + ":" + Math.clz32(1) + ":" + Math.clz32(-1) + ":" +
    Math.clz32(0x80000000) + ":" + Math.clz32(4294967297) + ":" +
    Math.clz32("4") + ":" + Math.clz32(0.75), () => {});`
);
assertNormalObservations(clz32, ["clz32:function:true:32:32:31:0:0:31:29:32"]);

const reactDevtools = run(
  "react-devtools-absent",
  `window.addEventListener(typeof __REACT_DEVTOOLS_GLOBAL_HOOK__, () => {});`
);
assertNormalObservations(reactDevtools, ["undefined"]);

const channel = runModel(
  "message-channel",
  `
  const features = typeof performance.now + ":" + typeof setTimeout + ":" + typeof clearTimeout + ":" + typeof setImmediate;
  const channel = new MessageChannel();
  const left = channel.port1;
  const right = channel.port2;
  const callback = () => { window.addEventListener("delivered", () => {}); };
  window.addEventListener("features:" + features, () => {});
  window.addEventListener("ports:" + (left === channel.port1) + ":" + (left !== right), () => {});
  window.addEventListener("initial:" + (left.onmessage === null), () => {});
  left.onmessage = callback;
  window.addEventListener("retained:" + (left.onmessage === callback), () => {});
  left.onmessage = null;
  window.addEventListener("cleared:" + (left.onmessage === null), () => {});
`
).modeled;
assert.equal(channel.end, "normal", JSON.stringify(channel));
assert.deepEqual(channel.messageChannels, { created: 1, startedPorts: 1 });
assert.deepEqual(
  channel.calls.filter((call) => ["MessageChannel", "port1", "port2", "onmessage"].includes(call)),
  ["MessageChannel", "port1", "port2", "port1", "onmessage", "onmessage"]
);
assert.deepEqual(
  channel.registrations,
  [
    "features:function:function:function:undefined",
    "ports:true:true",
    "initial:true",
    "retained:true",
    "cleared:true",
  ].map((type) => ({ target: "window", type }))
);

const nullHandler = runModel(
  "null-message-handler",
  "const channel = new MessageChannel(); channel.port1.onmessage = null;"
).modeled;
assert.equal(nullHandler.end, "normal", JSON.stringify(nullHandler));
assert.deepEqual(nullHandler.messageChannels, { created: 1, startedPorts: 1 });
assert.deepEqual(nullHandler.calls, ["MessageChannel", "port1", "onmessage"]);

const nonCallable = runModel(
  "not-callable",
  "const channel = new MessageChannel(); channel.port1.onmessage = {};"
).modeled;
assert.equal(nonCallable.end, "unknown", JSON.stringify(nonCallable));
assert.match(nonCallable.reason, /MessagePort.onmessage needs a callable/);
assert.deepEqual(nonCallable.calls, ["MessageChannel", "port1"]);

const listenerArguments = run(
  "listener-arguments",
  `const noop = () => {};
  const options = {get capture() { return false; }};
  window.addEventListener("a", noop);
  window.addEventListener("b", noop, false);
  window.addEventListener("c", {handleEvent: noop}, options);
  window.addEventListener("d", null, true);`
);
assertNormalObservations(listenerArguments, ["a", "b", "c", "d"]);
assert.deepEqual(listenerArguments.modeled.listenerArguments, [
  { listenerKind: "function", option: "omitted" },
  { listenerKind: "function", option: false },
  { listenerKind: "object", option: "object" },
  { listenerKind: "object", option: true },
]);

const extrema = run(
  "throttle-extrema",
  `
  if (Math.max(0, 60000) === 60000 && Math.min(1, -2, -1) === -2 &&
      1 / Math.max(-0, 0) > 0 && 1 / Math.min(0, -0) < 0 &&
      Math.max() === -1 / 0 && Math.min() === 1 / 0) {
    window.addEventListener("numeric extrema", () => {});
  }`
);
assertNormalObservations(extrema, ["numeric extrema"]);
assert.equal(runModel("coercing-max", "Math.max({valueOf(){ return 1; }});").modeled.end, "unknown");

const queued = run(
  "queue-microtask",
  `
  const callback = () => {};
  if (typeof queueMicrotask === "function" && queueMicrotask(callback) === undefined) {
    queueMicrotask(callback);
    window.addEventListener("two queued", () => {});
  }`
);
assertNormalObservations(queued, ["two queued"]);
assert.equal(queued.modeled.queuedMicrotasks, 2);

const intrinsicEquality = run(
  "react-intrinsic-equality",
  `
  const equal = typeof Object.is === "function" ? Object.is : () => false;
  const one = {}, two = {}, nan = 0 / 0;
  if (equal(nan, nan) && !equal(0, -0) && equal(one, one) && !equal(one, two) &&
      !equal(one, 1) && equal(undefined) && equal(2, 2, 5) && Math.LN2 === 0.6931471805599453) {
    window.addEventListener("same value", () => {});
  }`
);
assertNormalObservations(intrinsicEquality, ["same value"]);

const component = run("uri-component", `window.addEventListener(encodeURIComponent("🖉 %/<A>!*'()~"), () => {});`);
assertNormalObservations(component, ["%F0%9F%96%89%20%25%2F%3CA%3E!*'()~"]);
