import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

// The importer checks the moved initializer's result inside certified startup.
// Node separately executes the original and any published graph.
async function checkMove(body, expected, stop) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "resources-"));
  const entry = path.join(root, "entry.mjs");
  const log = path.join(root, "move.json");
  const out = path.join(root, "out");
  writeFileSync(path.join(root, "provider.mjs"), `export const result = (() => { ${body} })();`);
  writeFileSync(
    entry,
    `import { result } from "./provider.mjs";
    if (result !== ${JSON.stringify(expected)}) throw "wrong result";
    export { result };`
  );
  writeFileSync(log, JSON.stringify([{ source: "provider.mjs", target: "worker.mjs", units: [0] }]));
  const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, log, out], {
    encoding: "utf8",
  });
  assert.ifError(run.error);
  assert.equal(run.status, stop ? 1 : 0, run.stdout + run.stderr);
  const verdict = JSON.parse(run.stdout);
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes", verdict.reason);
  assert.equal((await import(pathToFileURL(entry))).result, expected);
  if (stop) {
    assert.equal(verdict.status, "rejected");
    assert.equal(verdict.certificateStartup, undefined);
    assert.equal(verdict.reference.end, "stopped", JSON.stringify(verdict.reference));
    assert.equal(verdict.reference.cause, stop.cause);
    assert.match(verdict.reference.reason, stop.reason);
    assert.equal(existsSync(out), false);
    return;
  }
  assert.equal(verdict.reference.end, "normal");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(verdict.modules.toSorted(), ["entry.mjs", "provider.mjs", "worker.mjs"]);
  assert.equal((await import(pathToFileURL(path.join(out, "entry.mjs")))).result, expected);
}

test("apply visits a throwing index before spending fuel on the rest of a sparse list", async () => {
  await checkMove(
    `
    let trace = "";
    function target() { trace += "bad"; }
    function probe(size) {
      const list = {
        get length() { trace += "l"; return size; },
        get 0() { trace += "0"; throw 17; },
        get 1() { trace += "bad"; }
      };
      try { target.apply(null, list); }
      catch (e) { if (e !== 17) throw e; trace += "!"; }
    }
    probe(32768);
    probe(32769);
    probe(1000000);
    probe("1000000");
    return trace;
  `,
    "l0!l0!l0!l0!"
  );
});

test("apply exhausts fuel on visited holes before a distant getter", async () => {
  await checkMove(
    `
    function target() { throw 31; }
    try { target.apply(null, { length: 1000000, get 100000() { throw 29; } }); }
    catch (e) { return e; }
  `,
    29,
    { cause: "fuel", reason: /evaluation bound ran out/ }
  );
});

test("an effectful apply length conversion is distinct from exhaustion", async () => {
  await checkMove(
    `
    function target() { throw 31; }
    const length = { valueOf() { throw 23; } };
    try { target.apply(null, { length, get 0() { throw 17; } }); }
    catch (e) { return e; }
  `,
    23,
    { cause: "reference-world", reason: /unsupported apply length conversion/ }
  );
});

test("dense Set and Map snapshots consume the entry past 4096", async () => {
  await checkMove(
    `
    function entries(first, last) {
      let items = [first];
      while (items.length < 4096) items = items.concat(items);
      items.push(last);
      return items;
    }
    const keys = new Set(entries(1, 2));
    const values = new Map(entries([1, "old"], [1, "updated"]));
    if (keys.size !== 2 || !keys.has(2)) throw 1;
    return values.get(1);
  `,
    "updated"
  );
});

for (const name of ["Map", "Set"]) {
  test(`${name} refuses a sparse snapshot without materializing its declared length`, async () => {
    await checkMove(
      `
      const input = new Array(4294967295);
      Object.defineProperty(input, "0", { get() { throw 37; } });
      try { new ${name}(input); } catch (e) { return e; }
    `,
      37,
      { cause: "model", reason: new RegExp(name + " requires a dense array") }
    );
  });
}

test("typed arrays share the byte budget across element widths and preserve aliased tail writes", async () => {
  await checkMove(
    `
    const bytes = new Uint8Array(4194304);
    const words = new Uint16Array(bytes.buffer, 4194302, 1);
    const other = new Uint16Array(1048577);
    if (bytes[4194303] !== 0 || words[0] !== 0) throw 1;
    words[0] = 257;
    if (bytes[4194302] !== 1 || bytes[4194303] !== 1) throw 2;
    bytes[4194303] = 0;
    bytes[4194302] = 0;
    if (words[0] !== 0 || bytes[4194304] !== undefined) throw 3;
    if (other[1048576] !== 0 || other.length !== 1048577) throw 4;
    return words.buffer.byteLength;
  `,
    4194304
  );
});

test("copies keep their own bytes and an invalid byte length throws synchronously", async () => {
  await checkMove(
    `
    const original = [4, 5];
    const copy = new Uint8Array(original);
    original[0] = 8;
    new Uint8Array(copy.buffer)[1] = 9;
    if (copy[0] !== 4 || copy[1] !== 9 || original[1] !== 5) throw 1;
    try { new Uint32Array(9007199254740991); } catch (e) { return "caught"; }
  `,
    "caught"
  );
});

test("an over-budget backing store stops before a JavaScript catch can run", async () => {
  await checkMove(
    `
    try { return new Uint32Array(1048577).byteLength; }
    catch (e) { return -1; }
  `,
    4194308,
    { cause: "reference-world", reason: /4194308 bytes.*4194304-byte buffer budget/ }
  );
});

test("typed-array own keys put indices before stored strings and symbols", async () => {
  await checkMove(
    `
    const view = new Uint8Array(3);
    const first = Symbol("tag");
    const second = Symbol("tag");
    view[first] = 1;
    view.z = 2;
    view[second] = 3;
    view["01"] = 4;
    view.a = 5;
    const keys = Reflect.ownKeys(view);
    if (keys.length !== 8 || keys[6] !== first || keys[7] !== second) throw 1;
    const names = Object.getOwnPropertyNames(view);
    if (names.length !== 6 || names.join() !== "0,1,2,z,01,a") throw 2;
    for (let i = 0; i < names.length; i++) {
      if (keys[i] !== names[i]) throw 3;
    }
    return Object.keys(view).join();
  `,
    "0,1,2,z,01,a"
  );
});

test("a typed-array key list may use the entire allowance", async () => {
  await checkMove("return Reflect.ownKeys(new Uint8Array(100000)).length;", 100000);
});

for (const query of ["Reflect.ownKeys", "Object.getOwnPropertyNames", "Object.keys"]) {
  test(`${query} stops before expanding an over-budget typed-array key list`, async () => {
    await checkMove(
      `
      const view = new Uint8Array(100000);
      view.extra = 1;
      try { return ${query}(view).length; }
      catch (e) { return -1; }
    `,
      100001,
      { cause: "fuel", reason: /evaluation bound ran out/ }
    );
  });
}

test("a throwing Proxy trap lookup precedes the target's key budget check", async () => {
  await checkMove(
    `
    const view = new Uint8Array(100001);
    const proxy = new Proxy(view, { get ownKeys() { throw 17; } });
    try { Reflect.ownKeys(proxy); } catch (e) { return e; }
  `,
    17
  );
});

test("a forwarding Proxy cannot bypass the typed-array key budget", async () => {
  await checkMove(
    `
    const proxy = new Proxy(new Uint8Array(100001), {});
    try { return Reflect.ownKeys(proxy).length; } catch (e) { return -1; }
  `,
    100001,
    { cause: "fuel", reason: /evaluation bound ran out/ }
  );
});

test("a symbol-only query on a large typed array needs no index keys", async () => {
  await checkMove(
    `
    const view = new Uint8Array(1048577);
    const token = Symbol("tag");
    view[token] = 1;
    const symbols = Object.getOwnPropertySymbols(view);
    return symbols.length === 1 && symbols[0] === token;
  `,
    true
  );
});
