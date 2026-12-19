import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, cpSync, existsSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

// 0–38 keep the certified setup, whitespace and location split. 39–398 own
// Parser; 399–440 install its tokenizer methods. 441–446 publish the API.
const [, , bundle, request] = process.argv;
const bytes = readFileSync(bundle);
assert.equal(
  createHash("sha256").update(bytes).digest("hex"),
  "e2478dfecff35578381298798b067b66c0424057a99c4c6ddddc6f6b2fb45eee"
);
const entry = path.join(process.env.TEST_TMPDIR, "entry.mjs");
copyFileSync(bundle, entry);
const out = path.join(process.env.TEST_TMPDIR, "strict");
const artifacts = process.env.TEST_UNDECLARED_OUTPUTS_DIR;
const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, request, out], {
  encoding: "utf8",
  maxBuffer: 32 * 1024 * 1024,
});
assert.ifError(run.error);
const verdict = JSON.parse(run.stdout);
if (artifacts) {
  writeFileSync(path.join(artifacts, "strict.json"), run.stdout);
  copyFileSync(request, path.join(artifacts, "tokenizer.json"));
}
if (verdict.status === "rejected") {
  assert.equal(run.status, 1);
  assert.equal(existsSync(out), false);
}
assert.equal(verdict.status, "accepted", verdict.reason ?? verdict.refusal?.reason);
assert.equal(run.status, 0);
assert.equal(verdict.mode, "certified-startup");
assert.equal(verdict.guarantee, "all-outcomes");
assert.equal(verdict.reference.end, "normal");
assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
if (artifacts) cpSync(out, path.join(artifacts, "strict-tree"), { recursive: true });

const load = (file) => import(pathToFileURL(file));
const original = await load(entry);
const split = await load(path.join(out, "entry.mjs"));
const core = await load(path.join(out, "parser-core.mjs"));
const scanner = await load(path.join(out, "tokenizer.mjs"));
assert.equal(split.Parser, core.Parser);
assert.equal(split.Token, scanner.Token);
assert.deepEqual(Object.keys(split), Object.keys(original));
assert.equal(Object.keys(split).length, 22);

function observe(api) {
  assert.equal(api.Parser.acorn.Parser, api.Parser);
  assert.equal(api.Parser.acorn.Token, api.Token);
  const text = "// head\r\nconst café = /ab+/giu;\ncafé.test('abc')";
  const options = { ecmaVersion: 2024, locations: true, ranges: true };
  const iter = api.tokenizer(text, options);
  assert.ok(iter instanceof api.Parser);
  const first = iter.getToken();
  assert.equal(first.type, api.tokTypes._const);
  const tokens = [first, ...iter];
  const regex = tokens.find((t) => t.type === api.tokTypes.regexp);
  assert.equal(regex.value.pattern, "ab+");
  assert.equal(regex.value.flags, "giu");
  assert.ok(regex.value.value.test("abb"));
  assert.ok(tokens.every((t) => t instanceof api.Token && t.loc instanceof api.SourceLocation));
  assert.deepEqual([first.loc.start.line, first.loc.start.column], [2, 0]);
  assert.equal(iter.getToken().type, api.tokTypes.eof);
  const callbacks = [];
  const ast = api.parse(text, { ...options, onToken: callbacks });
  assert.ok(callbacks.every((t) => t instanceof api.Token));
  assert.equal(callbacks.at(-1).type, api.tokTypes.eof);
  assert.equal(JSON.stringify(callbacks.slice(0, -1)), JSON.stringify(tokens));
  return JSON.stringify({ ast, tokens });
}
assert.equal(observe(split), observe(original));
