import assert from "node:assert/strict";
import { test } from "node:test";
import { checkMovedResult } from "./moved_result.mjs";

function move(initializer, observe, failure, value = "Promise.resolve(42)") {
  return checkMovedResult({
    provider: `export const p = ${value};`,
    entry: `import { p } from "./provider.mjs";
      export const result = (() => { ${initializer} })();
      ${failure ? "" : 'if (result === null || result.trace !== "crc!" || result.same !== p) throw "wrong result";'}
      export { p };`,
    move: { source: "entry.mjs", units: [1], importOrder: ["provider.mjs"] },
    observe,
    failure,
  });
}

test("Promise.resolve checks the constructor synchronously and returns the imported Promise", async () => {
  await move(
    `
    let trace = "";
    const other = new Promise(() => {});
    Object.defineProperty(p, "then", { get() { trace += "t"; throw 31; } });
    Object.defineProperty(p, "constructor", { get() {
      trace += "c";
      if (Promise.resolve(other) !== other) throw 32;
      if (trace !== "c") throw 17;
      return Promise;
    } });
    const same = Promise.resolve(p);
    if (same !== p) throw 33;
    trace += "r";
    try { Promise.resolve(p); } catch (error) {
      if (error !== 17) throw error;
      trace += "!";
    }
    Promise.reject(p).catch(() => {});
    if (trace !== "crc!") throw 34;
    return { trace, same };
  `,
    async (url) => {
      const { p, result } = await import(url);
      assert.equal(result.trace, "crc!");
      assert.equal(result.same, p);
    }
  );
});

test("an uncaught constructor getter throw prevents publication", async () => {
  await move(
    `
    Object.defineProperty(p, "constructor", { get() { throw 17; } });
    return Promise.resolve(p);
  `,
    (url) => assert.rejects(import(url), (error) => error === 17),
    { end: "threw" }
  );
});

for (const [label, value, constructor] of [
  ["different constructor", "Promise.resolve(42)", "{ value: undefined }"],
  ["prototype lookalike", "Object.create(Object.getPrototypeOf(Promise.resolve(0)))", "{ get() { throw 17; } }"],
]) {
  test(`Promise.resolve requires ordinary resolution for a ${label}`, async () => {
    await move(
      `
      let trace = "";
      Object.defineProperty(p, "constructor", ${constructor});
      Object.defineProperty(p, "then", { get() { trace += "t"; } });
      const resolved = Promise.resolve(p);
      return [resolved === p, trace];
    `,
      async (url) => assert.deepEqual((await import(url)).result, [false, "t"]),
      { end: "stopped", cause: "model", reason: /thenable semantics/ },
      value
    );
  });
}
