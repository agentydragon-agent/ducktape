import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { certifyMove, refuseMove, refuseStagedSchedule, stageMove } from "./check_move.mjs";

async function checkCapture(source, index) {
  const { entry, operation, out } = stageMove(source, [index]);
  certifyMove(entry, operation, out);
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const api = await import(pathToFileURL(file));
    assert.equal(api.read(), api.item);
  }
}

test("creating a reader captures the cell without observing the regex yet", async () => {
  await checkCapture("const read = () => item; const item = /word/g; export { read, item };", 1);
});

test("aliasing a hoisted reader can cross a scalar or regex without invoking it", async () => {
  const prefix = "function get() { return item; } const read = get;";
  await checkCapture(prefix + " const item = 5; export { read, item };", 2);
  await checkCapture(prefix + " const item = /word/g; export { read, item };", 2);
});

test("a lexical reader can be copied after its declaration, including through a chain", async () => {
  const prefix = "const get = () => item; ";
  const suffix = " const item = /word/g; export { read, item };";
  await checkCapture(prefix + "const read = get;" + suffix, 2);
  await checkCapture(prefix + "const copy = get; const read = copy;" + suffix, 3);
  await checkCapture(prefix + "const gap = 1; const read = get;" + suffix, 3);
});

test("calling the reader or copying the regex itself hits the temporal dead zone", async () => {
  for (const input of ["get()", "item"]) {
    const source = `const get = () => item; const read = ${input}; const item = /word/g; export { read, item };`;
    const { entry, operation, out } = stageMove(source, [2]);
    refuseStagedSchedule([entry, operation, out], "structural_moved_region_access");
    await assert.rejects(import(pathToFileURL(entry)), ReferenceError);
  }
});

test("an early call or write would change access to an uninitialized binding", () => {
  const eager = "function get() { return item; } const read = get(); const item = /word/g; export { read, item };";
  assert.match(refuseMove(eager, [2]).reason, /linked state already exposes the region/);
  const write = "item = 9; let item = /word/g; export { item };";
  assert.match(refuseMove(write, [1]).reason, /assignment to imported binding item/);
});

test("a thrown reader exposes the cell even after startup fails", async () => {
  const source = "throw () => item; const item = /word/g; export { item };";
  const { entry, operation, out } = stageMove(source, [1]);
  refuseStagedSchedule([entry, operation, out], "structural_moved_region_access");
  await assert.rejects(import(pathToFileURL(entry)), (read) => {
    assert.throws(read, ReferenceError);
    return true;
  });
});

const nativeGlobals = ["--host-promise", "ecmascript"];
const reader = "var box = {read: () => item}; ";
const marker = " var item = /tag/; export {box, aux, item};";

test("a literal RegExp construction cannot invoke a stored reader", async () => {
  const source = reader + "var aux = new RegExp('x');" + marker;
  const { entry, operation, out } = stageMove(source, [2]);
  execFileSync(process.env.CONSTRUCTION_BUDGET, [entry, operation]);
  certifyMove(entry, operation, out, nativeGlobals);
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const { box, aux, item } = await import(pathToFileURL(file));
    assert.equal(box.read(), item);
    assert.equal(item.source, "tag");
    assert.equal(aux.source, "x");
  }
  refuseMove(source, [2]);
});

test("evaluating a constructor argument can read the previous value", async () => {
  const source = reader + "var aux = new RegExp(box.read());" + marker;
  const { entry, operation, out } = stageMove(source, [2]);
  refuseStagedSchedule([...nativeGlobals, entry, operation, out], "structural_moved_region_access");
  const { aux, item } = await import(pathToFileURL(entry));
  assert.equal(aux.source, "(?:)");
  assert.notEqual(aux.source, new RegExp(item).source);
});

test("a reassigned constructor can observe the previous value", async () => {
  const source =
    "function RegExp() {} " +
    reader +
    "RegExp = function () { box.seen = box.read(); }; var aux = new RegExp('x');" +
    marker;
  const { entry, operation, out } = stageMove(source, [4]);
  refuseStagedSchedule([...nativeGlobals, entry, operation, out], "structural_moved_region_access");
  const { box, item } = await import(pathToFileURL(entry));
  assert.equal(box.seen, undefined);
  assert.equal(box.read(), item);
});

test("a throwing constructor can expose the reader before the write", async () => {
  const source = "function RegExp() { throw box; } " + reader + "var aux = new RegExp('x');" + marker;
  const { entry, operation, out } = stageMove(source, [3]);
  refuseStagedSchedule([...nativeGlobals, entry, operation, out], "structural_moved_region_access");
  await assert.rejects(import(pathToFileURL(entry)), (box) => {
    assert.equal(box.read(), undefined);
    return true;
  });
});

const factory = "function build(s) { return new RegExp(s); } ";
const invoke = "var aux = build('x');";

test("a closed factory can cross independent initializers without invoking a stored reader", async () => {
  for (const [value, expected] of [
    ["/tag/", /tag/],
    ["7", 7],
    ["{tag: 1}", { tag: 1 }],
  ]) {
    const source = factory + reader + invoke + ` var item = ${value}; export {box, aux, item};`;
    const { entry, operation, out } = stageMove(source, [3]);
    execFileSync(process.env.CONSTRUCTION_BUDGET, [entry, operation]);
    certifyMove(entry, operation, out, nativeGlobals);
    for (const file of [entry, path.join(out, "entry.mjs")]) {
      const { box, aux, item } = await import(pathToFileURL(file));
      assert.equal(box.read(), item);
      assert.deepEqual(item, expected);
      assert.equal(aux.source, "x");
    }
  }
  refuseMove(factory + reader + invoke + marker, [3]);
});

test("a saved factory still constructs a fresh instance after rebinding", async () => {
  const source =
    factory +
    reader +
    "const saved = build; var aux = saved('x');" +
    marker +
    " build = null; export { saved, build };";
  const { entry, operation, out } = stageMove(source, [4]);
  execFileSync(process.env.CONSTRUCTION_BUDGET, [entry, operation]);
  certifyMove(entry, operation, out, nativeGlobals);
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const { aux, saved, build } = await import(pathToFileURL(file));
    assert.equal(build, null);
    assert.equal(aux.source, "x");
    aux.lastIndex = 5;
    const next = saved("x");
    assert.equal(next.source, "x");
    assert.equal(next.lastIndex, 0);
    assert.notEqual(next, aux);
  }
});

test("factory arguments, side effects and changes to the callee can observe an early write", async () => {
  for (const [source, index, observe] of [
    [factory + reader + "var aux = build(box.read());" + marker, 3, ({ aux }) => assert.equal(aux.source, "(?:)")],
    [
      "function build(s) { box.seen = box.read(); return new RegExp(s); } " + reader + invoke + marker,
      3,
      ({ box }) => assert.equal(box.seen, undefined),
    ],
    [factory + reader + "build = () => box.read();" + invoke + marker, 4, ({ aux }) => assert.equal(aux, undefined)],
  ]) {
    const { entry, operation, out } = stageMove(source, [index]);
    refuseStagedSchedule([...nativeGlobals, entry, operation, out], "structural_moved_region_access");
    observe(await import(pathToFileURL(entry)));
  }
});

test("a shadowed factory constructor can throw the reader before initialization", async () => {
  const source = "function RegExp() { throw box; } " + factory + reader + invoke + marker;
  const { entry, operation, out } = stageMove(source, [4]);
  refuseStagedSchedule([...nativeGlobals, entry, operation, out], "structural_moved_region_access");
  await assert.rejects(import(pathToFileURL(entry)), (box) => {
    assert.equal(box.read(), undefined);
    return true;
  });
});

test("an empty class can cross a property read after a prefix", async () => {
  for (const kind of ["var", "const"]) {
    const decl = `${kind} y = class {};`;
    for (const body of [`var x = Math.PI; ${decl} void 0;`, `${decl} var x = Math.PI;`]) {
      const { entry, operation, out } = stageMove(`1; ${body} export { x, y };`, [0, 2]);
      certifyMove(entry, operation, out, nativeGlobals);
      for (const file of [entry, path.join(out, "entry.mjs")]) {
        const { x, y } = await import(pathToFileURL(file));
        assert.equal(x, Math.PI);
        assert.equal(y.prototype.constructor, y);
        assert.equal(y.name, "y");
      }
    }
  }
});

test("static initialization can observe or overwrite the crossed binding", () => {
  for (const member of ["static seen = x;", "static { x = 0; }"]) {
    const source = `1; var x = Math.PI; var y = class { ${member} }; void 0; export { x, y };`;
    refuseMove(source, [0, 2], nativeGlobals);
  }
});
