import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { createHash } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const source = readFileSync(process.argv[2]);
const hash = createHash("sha256").update(source).digest("hex");
console.log("Acorn 8.19.0", source.length, hash);
assert.equal(hash, "e2478dfecff35578381298798b067b66c0424057a99c4c6ddddc6f6b2fb45eee");
const entry = path.join(process.env.TEST_TMPDIR, "entry.mjs");
copyFileSync(process.argv[2], entry);
const root = process.env.TEST_TMPDIR;
const out = path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, "candidate");
mkdirSync(out);
const destination = path.join(root, "strict");
const request = path.join(import.meta.dirname, "acorn_location.json");
const run = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, request, destination], {
  encoding: "utf8",
});
assert.ifError(run.error);
assert.equal(run.status, 1, run.stderr);
const { refusal, status } = JSON.parse(run.stdout);
assert.equal(status, "rejected");
console.log("Strict refusal:", refusal.reason);
assert.equal(
  refusal.scheduleFailure.exactExchange,
  "move changes executable source order: cannot exchange units 31 and 35"
);
assert.equal(refusal.scheduleFailure.pivotUnit, 36);
assert.match(refusal.scheduleFailure.obligation, /including unit 6$/);
assert.equal(refusal.scheduleFailure.obligationCode, "structural_initializer_may_throw_ahead");
assert.equal(existsSync(destination), false);
copyFileSync(entry, path.join(process.env.TEST_UNDECLARED_OUTPUTS_DIR, "original.mjs"));
execFileSync(process.env.ACORN_INSPECT, [entry, request, root, out], { stdio: "inherit" });
assert.deepEqual(readdirSync(out).sort(), ["entry.mjs", "location.mjs", "whitespace.mjs"]);
console.log(
  "Original: units 22–23 and 35–38",
  source.subarray(17708, 18112).toString(),
  source.subarray(19036, 19651).toString()
);
for (const file of ["whitespace.mjs", "location.mjs"]) {
  console.log("Uncertified preview:", file, readFileSync(path.join(out, file), "utf8"));
}
const before = await import(pathToFileURL(entry));
const after = await import(pathToFileURL(path.join(out, "entry.mjs")));
assert.deepEqual(Object.keys(after), Object.keys(before));

assert.equal(Object.keys(before).length, 22);
assert.equal("nextLineBreak" in after, false);
const location = await import(pathToFileURL(path.join(out, "location.mjs")));
const whitespace = await import(pathToFileURL(path.join(out, "whitespace.mjs")));
assert.deepEqual(Object.keys(location), ["Position", "SourceLocation", "getLineInfo"]);
assert.deepEqual(Object.keys(whitespace), ["isNewLine", "nextLineBreak"]);
for (const name of Object.keys(location)) assert.equal(after[name], location[name]);
assert.equal(after.isNewLine, whitespace.isNewLine);

function observe(api) {
  for (const name of Object.keys(location)) assert.equal(api.Parser.acorn[name], api[name]);
  const spot = api.getLineInfo("a\r\nb\u2028😀", 7);
  assert.ok(spot instanceof api.Position);
  const shifted = spot.offset(3);
  assert.ok(shifted instanceof api.Position);
  assert.notEqual(shifted, spot);
  assert.deepEqual([spot.line, spot.column, shifted.line, shifted.column], [3, 2, 3, 5]);

  const code = "// hello\r\n'😀';\u2028let x = 1;";
  const tokens = [];
  const comments = [];
  const options = { ecmaVersion: 2022, locations: true, sourceFile: "demo.js" };
  const ast = api.parse(code, { ...options, onToken: tokens, onComment: comments });
  for (const node of [ast, ...ast.body, ...comments, ...tokens]) {
    assert.ok(node.loc instanceof api.SourceLocation);
    assert.equal(node.loc.source, "demo.js");
    assert.deepEqual(node.loc.start, api.getLineInfo(code, node.start));
    assert.deepEqual(node.loc.end, api.getLineInfo(code, node.end));
  }
  assert.equal(ast.body[0].loc.end.column, 5);
  assert.equal(ast.body[1].loc.start.line, 3);
  assert.equal(comments.length, 1);
  assert.equal(tokens[0].type, api.tokTypes.string);

  const bad = "'😀';\r\nlet = ;";
  let failure;
  assert.throws(
    () => api.parse(bad, options),
    (err) => {
      assert.ok(err instanceof SyntaxError);
      assert.ok(err.loc instanceof api.Position);
      assert.deepEqual(err.loc, api.getLineInfo(bad, err.pos));
      failure = [err.message, err.pos, err.raisedAt, err.loc];
      return true;
    }
  );
  return JSON.stringify({ ast, comments, tokens, failure });
}
assert.equal(observe(after), observe(before));
