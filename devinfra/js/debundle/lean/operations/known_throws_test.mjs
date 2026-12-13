import assert from "node:assert/strict";
import { test } from "node:test";
import { checkMovedResult } from "./moved_result.mjs";

function split(initializer, check, observe, failure) {
  return checkMovedResult({
    provider: `export const result = (${initializer})();`,
    entry: `import { result } from "./provider.mjs";
      ${check}
      export const observed = result;`,
    observe,
    failure,
  });
}

test("invalid callbacks throw after length but before indexed reads or species", async () => {
  const initializer = `() => {
    let trace = "";
    let first, second, borrowed, mapped;
    try { [].some(null); } catch (e) { first = e; trace += "s"; }
    try { [].every(); } catch (e) { second = e; trace += "e"; }
    const receiver = {
      check: [].some,
      get length() { trace += "l"; return "1"; },
      get 0() { trace += "i"; throw 42; }
    };
    try { receiver.check({}); } catch (e) { borrowed = e; trace += "b"; }
    const items = [1];
    Object.defineProperty(items, "constructor", { get() { trace += "c"; throw 43; } });
    Object.defineProperty(items, "0", { get() { trace += "i"; throw 44; } });
    try { items.map(null); } catch (e) { mapped = e; trace += "m"; }
    const broken = { check: [].every, get length() { trace += "g"; throw 17; } };
    try { broken.check(); } catch (e) { if (e !== 17) throw e; trace += "t"; }
    trace += "!";
    return { trace, first, second, borrowed, mapped };
  }`;
  await split(initializer, 'if (result === null || result.trace !== "selbmgt!") throw "wrong result";', async (url) => {
    const { observed } = await import(url);
    assert.equal(observed.trace, "selbmgt!");
    for (const key of ["first", "second", "borrowed", "mapped"]) assert.ok(observed[key] instanceof TypeError, key);
  });
});

test("an uncaught invalid callback prevents graph publication", async () => {
  await split("() => [].every()", "", (url) => assert.rejects(import(url), TypeError), { end: "threw" });
});

test("an object-valued length needs conversion before checking the callback", async () => {
  const initializer = `() => {
    const receiver = { check: [].some, length: { valueOf() { throw 17; } } };
    try { receiver.check(null); } catch (e) { return e; }
  }`;
  await split(
    initializer,
    'if (result !== 17) throw "wrong throw";',
    async (url) => {
      assert.equal((await import(url)).observed, 17);
    },
    { end: "stopped", cause: "reference-world", reason: /primitive length conversion/ }
  );
});
