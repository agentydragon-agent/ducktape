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
    assert.deepEqual(result.referenceFreshGlobals, ["__cache", "__other"]);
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
