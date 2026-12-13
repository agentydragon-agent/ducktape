import assert from "node:assert/strict";
import { test } from "node:test";
import { checkMovedResult } from "./moved_result.mjs";

// Two snapshots use 99,999 keys. Charge the small one either before entering
// the length getter or after both getters unwind, across a caught throw.
for (const inside of [true, false]) {
  for (const extra of [1, 2]) {
    test(`nested getters spend ${99999 + extra} keys, last snapshot ${inside ? "in length" : "after resolve"}`, async () => {
      const small = `if (Reflect.ownKeys(new Uint8Array(${extra})).length !== ${extra}) throw 1;`;
      await checkMovedResult({
        provider: "export const p = Promise.resolve(42);",
        entry: `import { p } from "./provider.mjs";
          export const result = (() => {
            const earlier = new Error("earlier");
            const inner = new Error("inner");
            let trace = "";
            const receiver = {
              check: [].every,
              get length() {
                trace += "l";
                if (Reflect.ownKeys(new Uint8Array(50000)).length !== 50000) throw 2;
                throw inner;
              }
            };
            Object.defineProperty(p, "constructor", { get() {
              trace += "c";
              ${inside ? small : ""}
              try { receiver.check(null); } catch (e) {
                if (e !== inner || e === earlier) throw e;
                trace += "!";
              }
              return Promise;
            } });
            if (Object.getOwnPropertyNames(new Uint8Array(49999)).length !== 49999) throw 3;
            try {
              try { throw earlier; }
              finally {
                if (Promise.resolve(p) !== p) throw 4;
                trace += "r";
                ${inside ? "" : small}
              }
            } catch (e) {
              if (e !== earlier || e.message !== "earlier") throw e;
              return { trace, error: e };
            }
          })();
          if (result === null || result.trace !== "cl!r") throw "wrong result";`,
        move: { source: "entry.mjs", units: [1], importOrder: ["provider.mjs"] },
        observe: async (url) => {
          const { result } = await import(url);
          assert.equal(result.trace, "cl!r");
          assert.ok(result.error instanceof Error);
          assert.equal(result.error.message, "earlier");
        },
        failure: extra === 2 ? { end: "stopped", cause: "fuel", reason: /evaluation bound ran out/ } : undefined,
      });
    });
  }
}
