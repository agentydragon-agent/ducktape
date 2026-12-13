import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdtempSync, writeFileSync } from "node:fs";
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
  writeFileSync(log, JSON.stringify([{ source: "provider.mjs", target: "result.mjs", units: [0] }]));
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
    assert.equal(verdict.reference.module, "provider.mjs");
    assert.equal(verdict.reference.ordinal, 0);
    assert.equal(verdict.reference.position, 0);
    assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "after-stop" }]);
    assert.equal(verdict.reference.cause, stop.cause);
    assert.match(verdict.reference.reason, stop.reason);
    assert.equal(existsSync(out), false);
    return;
  }
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.reference.end, "normal");
  assert.deepEqual(verdict.guarantees, [{ operation: 1, level: "all-outcomes", coverage: "covered" }]);
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(verdict.modules.toSorted(), ["entry.mjs", "provider.mjs", "result.mjs"]);
  assert.equal((await import(pathToFileURL(path.join(out, "entry.mjs")))).result, expected);

  // A copied provider and an unused result module would pass the API check.
  // Only change the moved binding, then require the importer to see it.
  const changed = path.join(root, "changed");
  cpSync(out, changed, { recursive: true });
  writeFileSync(path.join(changed, "result.mjs"), "export const result = null;");
  await assert.rejects(import(pathToFileURL(path.join(changed, "entry.mjs"))), (error) => error === "wrong result");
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

test("two individually affordable snapshots share the typed-array key allowance", async () => {
  await checkMove(
    `
    const view = new Uint8Array(50000);
    const first = Object.getOwnPropertyNames(view);
    if (first.length !== 50000 || first[49999] !== "49999") throw 1;
    view.extra = 1;
    try {
      try { return Reflect.ownKeys(view).length; }
      finally { throw 31; }
    } catch (e) { return e; }
  `,
    31,
    { cause: "fuel", reason: /evaluation bound ran out/ }
  );
});

// The callback adds the 50,001st key. Its write and its exact reply must
// survive host dispatch before the next snapshot can use the remaining keys.
for (const throws of [false, true]) {
  for (const first of [49999, 50000]) {
    test(`typed-array snapshots total ${first + 50001} keys across a ${throws ? "caught throw" : "return"}`, async () => {
      await checkMove(
        `
        const count = Reflect.ownKeys(new Uint8Array(${first})).length;
        const view = new Uint8Array(50000);
        const marker = {};
        let written, caught = false;
        try {
          const match = [marker].some(item => {
            written = item;
            view.saved = item;
            ${throws ? "throw item;" : "return true;"}
          });
          if (!match) throw 1;
        } catch (e) {
          if (e !== marker) throw e;
          caught = true;
        }
        if (caught !== ${throws} || written !== marker || view.saved !== marker) throw 2;
        const keys = Object.getOwnPropertyNames(view);
        if (keys[50000] !== "saved") throw 3;
        return count + keys.length;
      `,
        first + 50001,
        first === 50000 ? { cause: "fuel", reason: /evaluation bound ran out/ } : undefined
      );
    });
  }
}

for (const extra of [false, true]) {
  test(`a forwarding getter spends keys before the outer snapshot (extra key: ${extra})`, async () => {
    await checkMove(
      `
      const view = new Uint8Array(50000);
      const marker = {};
      let calls = 0;
      const proxy = new Proxy(view, { get ownKeys() {
        calls++;
        if (calls === 1) {
          if (Reflect.ownKeys(view).length !== 50000) throw 1;
          ${extra ? "view.extra = 1;" : ""}
          return undefined;
        }
        view[0] = 7;
        throw marker;
      } });
      const keys = Reflect.ownKeys(proxy);
      if (keys.length !== ${extra ? 50001 : 50000} || keys[49999] !== "49999") throw 2;
      const tag = Symbol("tag");
      view[tag] = 1;
      if (Object.getOwnPropertySymbols(view)[0] !== tag) throw 3;
      // Even with no keys left, a throwing lookup never requests a snapshot.
      try { Reflect.ownKeys(proxy); } catch (e) {
        if (e !== marker || calls !== 2) throw 4;
        return view[0];
      }
    `,
      7,
      extra ? { cause: "fuel", reason: /evaluation bound ran out/ } : undefined
    );
  });
}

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

test("a throwing ownKeys lookup keeps its effects on both sides of the key budget", async () => {
  await checkMove(
    `
    let trace = "";
    function probe(size) {
      const view = new Uint8Array(size);
      const marker = {};
      const proxy = new Proxy(view, { get ownKeys() {
        trace += "g";
        view[0] = 7;
        throw marker;
      } });
      try { Reflect.ownKeys(proxy); trace += "bad"; }
      catch (e) {
        if (e !== marker || view[0] !== 7) throw 18;
        trace += "c";
      }
    }
    probe(99999);
    probe(100000);
    probe(100001);
    return trace;
  `,
    "gcgcgc"
  );
});

for (const size of [99999, 100000]) {
  test(`a forwarding getter adds the last key to a ${size}-element view before the budget check`, async () => {
    // Native JS always reaches the finalizer. At one key over the allowance,
    // running it in the checker would let its throw replace exhaustion.
    await checkMove(
      `
      let trace = "";
      const view = new Uint8Array(${size});
      const proxy = new Proxy(view, { get ownKeys() {
        trace += "g";
        view.extra = 1;
        return null;
      } });
      try {
        try {
          const keys = Reflect.ownKeys(proxy);
          trace += keys.length + ":" + keys[${size}];
        } finally {
          trace += "f";
          throw 31;
        }
      } catch (e) {
        if (e !== 31) throw e;
        return trace;
      }
    `,
      `g${size + 1}:extraf`,
      size === 100000 ? { cause: "fuel", reason: /evaluation bound ran out/ } : undefined
    );
  });
}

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
