import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { runInNewContext } from "node:vm";

const fresh = ["--reference-fresh-global", "__cache"];

function check(body, flags, reason) {
  const dir = mkdtempSync(path.join(process.env.TEST_TMPDIR, "fresh-"));
  const input = path.join(dir, "main.mjs");
  const moves = path.join(dir, "moves.json");
  const out = path.join(dir, "out");
  writeFileSync(input, "const seed = 4;\n" + body + "\nexport { seed };");
  writeFileSync(moves, JSON.stringify([{ source: "main.mjs", target: "seed.mjs", units: [0] }]));
  const run = spawnSync(process.env.OPERATIONS, [...flags, input, moves, out], { encoding: "utf8" });
  assert.ifError(run.error);
  assert.equal(run.status, reason ? 1 : 0, run.stdout + run.stderr);
  const result = JSON.parse(run.stdout);
  if (reason) {
    assert.equal(result.status, "rejected");
    assert.match(result.reason, reason);
    assert.equal(result.certificateStartup, undefined);
    assert.equal(existsSync(out), false);
  } else {
    const keys = flags.filter((_, i) => flags[i - 1] === "--reference-fresh-global");
    assert.deepEqual(result.referenceFreshGlobals, keys);
    assert.equal(result.reference.end, "normal");
    assert.equal(result.certificateStartup.candidateCertifiedNormal, true);
    assert.equal(result.referenceStringCompilation, undefined);
  }
}

test("an initially missing property retains a live object and can be overwritten", () => {
  const body = `
    const root = globalThis;
    if ("__cache" in root || root.__cache !== undefined) throw 1;
    if (!root.__cache) root.__cache = { n: seed };
    const saved = root.__cache;
    saved.n++;
    if (globalThis.__cache.n !== 5 || saved !== globalThis.__cache) throw 2;
    if ("__other" in root) throw 3;
    root.__other = saved;
    root.__cache = undefined;
    if (!("__cache" in root) || root.__cache !== undefined || root.__other !== saved) throw 4;
    root.__cache = { n: 7 };
    if (root.__cache === saved || saved.n !== 5) throw 5;
  `;
  runInNewContext(body, { seed: 4 });
  check(body, [...fresh, "--reference-fresh-global", "__other"]);
  check(body, [], /globalThis/);
  check(body, fresh, /__other/);
});

test("a fresh slot grants no other globals or dynamic compilation", () => {
  const existing = 'if (typeof globalThis.JSON !== "object") throw 1;';
  runInNewContext(existing);
  check(existing, fresh, /globalThis\.JSON/);
  for (const name of ["JSON", "process", "globalThis", "__proto__", "__defineGetter__"]) {
    check(existing, ["--reference-fresh-global", name], /private fresh global/);
  }
  check(existing, [...fresh, "--host-promise", "typeof-undefined:__cache"], /isolated reference/);
  check('Function("return true")();', [...fresh, "--host-promise", "ecmascript"], /Function/);
});

test("an inherited setter can observe the attempted initialization", () => {
  const body = `
    Object.defineProperty(Object.prototype, "__cache", { set(v) { throw 7; } });
    globalThis.__cache = {};
  `;
  assert.throws(
    () => runInNewContext(body),
    (e) => e === 7
  );
  check(body, [...fresh, "--host-promise", "ecmascript"], /prototype|promise/);
});

test("an absent bare name differs from an own undefined property", () => {
  const absent = "void __cache;";
  assert.throws(() => runInNewContext(absent), { name: "ReferenceError" });
  check(absent, fresh, /__cache/);
  const body = `
    if (typeof __cache !== "undefined" || "__cache" in globalThis) throw 1;
    globalThis.__cache = seed;
    if (typeof __cache !== "number" || __cache !== seed) throw 2;
    globalThis.__cache = undefined;
    if (!("__cache" in globalThis) || __cache !== undefined) throw 3;
    globalThis.__cache = {};
    if (typeof __cache !== "object") throw 4;
  `;
  runInNewContext(body, { seed: 4 });
  check(body, fresh);
  for (const value of ["{}", "false", "null", '"text"', "() => 1"]) {
    const read = `globalThis.__cache = ${value}; if (__cache !== globalThis.__cache) throw 1;`;
    runInNewContext(read);
    check(read, fresh, /__cache/);
  }
});

test("a handed function preserves identity, call receiver and current typeof", () => {
  const body = `
    function read() { "use strict"; return this; }
    globalThis.__cache = read;
    const detached = globalThis.__cache;
    if (typeof __cache !== "function" || detached !== read) throw 1;
    if (globalThis.__cache() !== globalThis || detached() !== undefined) throw 2;
    globalThis.__cache = false;
    if (typeof __cache !== "boolean" || detached !== read) throw 3;
  `;
  runInNewContext(body);
  check(body, fresh);
});

test("a selected property gives no evidence about unknown names or global prototype changes", () => {
  for (const body of [
    'if (typeof __other !== "undefined") throw 1;',
    'if ("__other" in globalThis) throw 1;',
    "if (globalThis.__other !== undefined) throw 1;",
  ]) {
    runInNewContext(body);
    check(body, fresh, /__other/);
  }
  const change = "Object.setPrototypeOf(globalThis, { __cache: 9 }); if (globalThis.__cache !== 9) throw 1;";
  runInNewContext(change);
  check(change, [...fresh, "--host-promise", "ecmascript"], /prototype|setPrototypeOf|host/i);
});
