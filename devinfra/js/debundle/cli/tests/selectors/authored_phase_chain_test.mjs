import assert from "node:assert/strict";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const root = process.env.TEST_TMPDIR;
const entry = path.join(root, "main.js");
const runtime = path.join(root, "runtime.mjs");
const modules = path.join(root, "modules");
const spec = path.join(root, "config.yaml");
mkdirSync(path.join(modules, "main"), { recursive: true });
mkdirSync(path.join(modules, "runtime"), { recursive: true });

writeFileSync(
  entry,
  `import { finish, notify, TextDecoder } from "./runtime.mjs";
notify();
const tag = 7;
const reader = new TextDecoder("utf-8");
void reader;
finish(tag);
`
);
writeFileSync(
  runtime,
  `export const events = [];
let shouldThrow = false;
export function setThrowing(value) { shouldThrow = value; }
export function notify() { events.push("notify"); }
export function finish(tag) { events.push("finish:" + tag); }
export class TextDecoder {
  constructor(label) {
    events.push("decoder:" + label);
    if (shouldThrow) throw { marker: "decoder failure" };
  }
}
`
);

writeFileSync(
  spec,
  `main_chunk_id: main
module_roots: {main: main, runtime: runtime}
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode:
  main: {kind: inline_in_entry}
  runtime: {kind: inline_in_entry}
import_order:
  main: [prepare, reader, tail]
  runtime: []
chunk_imports:
  main: [{module: tail}, {module: reader}, {module: prepare}, {chunk: runtime}]
  runtime: []
`
);

writeFileSync(
  path.join(modules, "main", "prepare.yaml"),
  `imports: [{chunk: runtime}]
members:
  - selector: {binding: {name: tag, kind: variable_declarator}}
source_matches:
  - match: "notify();"
    claim_statement: true
    exact: true
`
);
writeFileSync(
  path.join(modules, "main", "reader.yaml"),
  `imports: [{module: prepare}, {chunk: runtime}]
members:
  - selector: {binding: {name: reader, kind: variable_declarator}}
source_matches:
  - match: "void reader;"
    claim_statement: true
    exact: true
`
);
writeFileSync(
  path.join(modules, "main", "tail.yaml"),
  `imports: [{module: reader}, {module: prepare}, {chunk: runtime}]
source_matches:
  - match: "finish(tag);"
    claim_statement: true
    exact: true
`
);

function split() {
  const out = path.join(root, "out");
  const result = spawnSync(
    process.env.DEBUNDLE,
    [
      "--spec-config",
      spec,
      "--modules-root",
      modules,
      "--chunk",
      "main=main.js",
      "--chunk",
      "runtime=runtime.mjs",
      entry,
      out,
    ],
    { encoding: "utf8" }
  );
  assert.ifError(result.error);
  assert.equal(result.signal, null, result.stderr);
  return { out, status: result.status, verdict: JSON.parse(result.stdout), stderr: result.stderr };
}

function observe(entryFile, runtimeFile, shouldThrow) {
  const probe = `
const runtime = await import(${JSON.stringify(pathToFileURL(runtimeFile).href)});
runtime.setThrowing(${shouldThrow});
try {
  await import(${JSON.stringify(pathToFileURL(entryFile).href)});
  runtime.events.push("complete");
} catch (error) {
  runtime.events.push(error?.marker === "decoder failure" ? "same throw" : "other throw");
}
console.log(JSON.stringify(runtime.events));
`;
  const result = spawnSync(process.execPath, ["--input-type=module", "-e", probe], { encoding: "utf8" });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stderr);
  return JSON.parse(result.stdout);
}

test("authored selectors retain an import prefix and sequence named owners", () => {
  const result = split();
  assert.equal(result.status, 0, JSON.stringify(result.verdict) + result.stderr);
  assert.equal(result.verdict.mode, "certified-startup");
  assert.equal(result.verdict.guarantee, "all-outcomes");
  assert.equal(result.verdict.certificateStartup.candidateCertifiedNormal, true);
  assert.deepEqual(Object.fromEntries(result.verdict.moves.map(({ owner, units }) => [owner, units])), {
    prepare: [1, 2],
    reader: [3, 4],
    tail: [5],
  });
  assert.deepEqual(result.verdict.checks[0].request.imports["main.js"], [
    "main/tail.mjs",
    "main/reader.mjs",
    "main/prepare.mjs",
    "runtime.mjs",
  ]);
  assert.match(readFileSync(path.join(result.out, "main.js"), "utf8"), /from ["']\.\/runtime\.mjs["']/);
  assert.match(readFileSync(path.join(result.out, "main/reader.mjs"), "utf8"), /import ["']\.\/prepare\.mjs["']/);
  assert.deepEqual(observe(entry, runtime, false), ["notify", "decoder:utf-8", "finish:7", "complete"]);
  assert.deepEqual(observe(path.join(result.out, "main.js"), path.join(result.out, "runtime.mjs"), false), [
    "notify",
    "decoder:utf-8",
    "finish:7",
    "complete",
  ]);
  assert.deepEqual(observe(entry, runtime, true), ["notify", "decoder:utf-8", "same throw"]);
  assert.deepEqual(observe(path.join(result.out, "main.js"), path.join(result.out, "runtime.mjs"), true), [
    "notify",
    "decoder:utf-8",
    "same throw",
  ]);
});
