import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { debundle } from "../../check_move.mjs";
import { binding, specArgs, stageSpec } from "./selector_spec.mjs";

function move(body, observe, failure, value = "Promise.resolve(42)") {
  return (async () => {
    const entry = `const p = ${value};
      export const result = (() => { ${body} })();
      export { p };`;
    const staged = stageSpec(entry, [], {
      owners: {
        provider: [binding("p")],
        result: [binding("result")],
      },
      ownerImportsByName: { result: [{ module: "provider" }] },
      host: { builtins: ["ecmascript"] },
    });
    const verdict = debundle(specArgs(staged), failure ? 1 : 0);
    assert.equal(verdict.mode, "certified_startup");
    assert.equal(verdict.guarantee, "all_outcomes", verdict.reason);
    await observe(pathToFileURL(staged.entry));
    if (failure) {
      assert.equal(verdict.status, "rejected");
      assert.equal(verdict.certificateStartup, undefined);
      assert.equal(verdict.reference.end, failure.end, JSON.stringify(verdict.reference));
      if (failure.cause) assert.equal(verdict.reference.cause, failure.cause);
      if (failure.reason) assert.equal(verdict.reference.reason, failure.reason);
      assert.equal(existsSync(staged.out), false);
      return;
    }
    assert.equal(verdict.status, "accepted");
    assert.ok(verdict.guarantees.length > 0);
    assert.ok(verdict.guarantees.every(({ coverage }) => coverage === "covered"));
    assert.equal(verdict.reference.end, "normal");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.ok(verdict.modules.includes("main/provider.mjs"));
    assert.ok(verdict.modules.includes("main/result.mjs"));
    await observe(pathToFileURL(path.join(staged.out, "entry.mjs")));
  })();
}

test("Promise.resolve reads constructor on each call and reuses the imported Promise", async () => {
  await move(
    `
    let log = "";
    const marker = {};
    const other = new Promise(() => {});
    Object.defineProperty(p, "then", { get() { throw "unexpected then"; } });
    Object.defineProperty(p, "constructor", { get() {
      log += "get ";
      if (Promise.resolve(other) !== other) throw "wrong nested result";
      if (log !== "get ") throw marker;
      return Promise;
    } });
    const same = Promise.resolve(p);
    if (same !== p) throw "wrong Promise";
    log += "returned ";
    let caught;
    try { Promise.resolve(p); } catch (error) { caught = error; log += "caught"; }
    Promise.reject(p).catch(() => {});
    if (caught !== marker || log !== "get returned get caught") throw "wrong exception";
    return { log, same, marker, caught };
    `,
    async (url) => {
      const { p, result } = await import(url);
      assert.equal(result.log, "get returned get caught");
      assert.equal(result.same, p);
      assert.equal(result.caught, result.marker);
    }
  );
});

test("a moved resolve call adopts an imported thenable after setup", async () => {
  await move(
    `
    let ready = false;
    const result = Promise.resolve(p).then(v => [ready, v]);
    ready = true;
    return result;
    `,
    async (url) => assert.deepEqual(await (await import(url)).result, [true, 17]),
    undefined,
    "{value: 17, then(resolve) { resolve(this.value); }}"
  );
});

test("an uncaught constructor getter throw prevents publication", async () => {
  await move(
    `
    Object.defineProperty(p, "constructor", { get() { throw 17; } });
    return Promise.resolve(p);
    `,
    async (url) => {
      // Keep the thrown Promise out of any async return that would adopt it.
      let caught;
      try {
        await import(url);
      } catch (error) {
        caught = error;
      }
      assert.equal(caught, 17);
    },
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
      let log = "";
      Object.defineProperty(p, "constructor", ${constructor});
      Object.defineProperty(p, "then", { get() { log += "then"; } });
      const resolved = Promise.resolve(p);
      if (resolved === p || log !== "then") throw "wrong lookup";
      return [resolved === p, log];
      `,
      async (url) => assert.deepEqual((await import(url)).result, [false, "then"]),
      undefined,
      value
    );
  });
}
