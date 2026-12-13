import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { dump } from "../../frontend/parser.mjs";
import { topLevelStatements } from "../../frontend/scope_metadata.mjs";

const tmp = process.env.TEST_TMPDIR;
const out = process.env.TEST_UNDECLARED_OUTPUTS_DIR;
assert(tmp && out);
const astFile = path.join(tmp, "ast.json");
function lower(profile, ast) {
  writeFileSync(astFile, JSON.stringify(ast));
  const contract = path.join(tmp, `${profile}.json`);
  writeFileSync(contract, JSON.stringify({ profile }));
  const report = JSON.parse(
    execFileSync(process.env.COREJS, ["--lowering-census", astFile, "--host-contract", contract], {
      encoding: "utf8",
      maxBuffer: 128 * 1024 * 1024,
    })
  );
  assert.equal(report.hostProfile, profile);
  assert(Number.isSafeInteger(report.units) && report.units >= 0);
  assert(Array.isArray(report.lowering_refusals));
  const ordinals = new Set();
  const size = topLevelStatements(ast).length;
  for (const { unit, reason } of report.lowering_refusals) {
    assert(Number.isSafeInteger(unit) && unit >= 0 && unit < size && !ordinals.has(unit));
    assert(typeof reason === "string" && reason.length);
    ordinals.add(unit);
  }
  assert(ordinals.size <= report.units && report.units <= size);
  return report;
}
// Counterfactuals diagnose later blockers, not JavaScript behavior. Treat globals as
// hypothetical module bindings and replace location-sensitive expressions with null.
function stub(ast, kind, name) {
  const copy = structuredClone(ast);
  function visit(value) {
    if (Array.isArray(value)) return value.map(visit);
    if (!value || typeof value !== "object") return value;
    if (kind === "host" && value.type === "Identifier" && value.k === "G" && value.name === name) value.k = "T";
    if (kind === value.type) return { type: "Literal", value: null, lit: "null" };
    for (const [key, child] of Object.entries(value)) value[key] = visit(child);
    return value;
  }
  return visit(copy);
}
function census(corpus, name, profile, ast) {
  const result = lower(profile, ast);
  const retries = {};
  const globals = new Set(
    result.lowering_refusals
      .map(({ cause }) => (cause?.kind === "unsupported_global" ? cause.name : null))
      .filter((name) => name !== null)
  );
  const scenarios = [
    ...[...globals].map((globalName) => [
      `host:${globalName}`,
      "host",
      globalName,
      (cause) => cause?.kind === "unsupported_global" && cause.name === globalName,
    ]),
    [
      "ImportExpression",
      "ImportExpression",
      "",
      (cause) => cause?.kind === "unsupported_linked_expression" && cause.expression === "ImportExpression",
    ],
    [
      "MetaProperty",
      "MetaProperty",
      "",
      (cause) => cause?.kind === "unsupported_linked_expression" && cause.expression === "MetaProperty",
    ],
  ];
  const units = topLevelStatements(ast).map(({ node }) => node);
  for (const [key, kind, stubName, matchesCause] of scenarios) {
    const affected = result.lowering_refusals.filter(({ cause }) => matchesCause(cause));
    if (!affected.length) continue;
    const ordinals = new Set(affected.map(({ unit }) => unit));
    const body = units.map((unit, i) => {
      if (unit.type === "ImportDeclaration") return unit;
      return ordinals.has(i) ? stub(unit, kind, stubName) : { type: "EmptyStatement" };
    });
    const retried = lower(profile, { ...ast, body });
    assert.equal(retried.units, affected.length, `${corpus}/${name}: ${key}`);
    assert(
      retried.lowering_refusals.every(({ unit }) => ordinals.has(unit)),
      `${corpus}/${name}: ${key}`
    );
    const errors = new Map(retried.lowering_refusals.map(({ unit, reason }) => [unit, reason]));
    retries[key] = affected.map(({ unit }) => ({ unit, reason: errors.get(unit) ?? null }));
  }
  const loweredUnits = result.units - result.lowering_refusals.length;
  const status = !result.units ? "empty" : result.lowering_refusals.length ? "refused" : "lowered";
  return { corpus, name, profile, status, loweredUnits, ...result, retries };
}

function source({ corpus, name, profile, file }, parse) {
  const code = readFileSync(file, "utf8");
  let ast;
  try {
    ast = parse(code, { includeOpaqueCaptures: true });
  } catch (error) {
    if (!(error instanceof SyntaxError && Number.isInteger(error.pos))) throw error;
    return { corpus, name, profile, status: "syntax", error: error.message };
  }
  return census(corpus, name, profile, ast);
}

const identity = ({ corpus, name, profile }) => ({ corpus, name, profile });

// Reconcile the persisted rows against the inventory, not just against a row count.
export function reconcile(inventory, rows, shard, shards) {
  assert(Number.isSafeInteger(shards) && shards > 0);
  assert(Number.isSafeInteger(shard) && shard >= 0 && shard < shards);
  const ids = inventory.map(identity);
  assert.equal(new Set(ids.map((id) => JSON.stringify(id))).size, ids.length, "duplicate census input");
  const expected = ids.filter((_, i) => i % shards === shard);
  assert.deepEqual(rows.map(identity), expected, "incomplete or misplaced census rows");
  const count = (status) => rows.filter((row) => row.status === status).length;
  const summary = {
    attempted: rows.length,
    parsed: rows.length - count("syntax"),
    syntaxRefused: count("syntax"),
    refused: count("refused"),
    empty: count("empty"),
    lowered: count("lowered"),
    refusedUnits: rows.reduce((n, row) => n + (row.lowering_refusals?.length ?? 0), 0),
    loweredUnits: rows.reduce((n, row) => n + (row.loweredUnits ?? 0), 0),
  };
  assert.equal(summary.parsed, summary.refused + summary.empty + summary.lowered);
  assert(summary.loweredUnits > 0, `shard ${shard} lowered no executable units: ${JSON.stringify(summary)}`);
  return summary;
}

export function runShard(inventory, shard, shards, dir, parse = dump) {
  const output = path.join(dir, "lowering-census.jsonl");
  const manifest = { shard, shards, inputs: inventory.map(identity) };
  writeFileSync(path.join(dir, "lowering-manifest.json"), JSON.stringify(manifest));
  writeFileSync(output, "");
  for (let i = 0; i < inventory.length; i++) {
    if (i % shards !== shard) continue;
    const row = source(inventory[i], parse);
    appendFileSync(output, JSON.stringify(row) + "\n");
  }
  const rows = readFileSync(output, "utf8")
    .split("\n")
    .filter(Boolean)
    .map((line) => JSON.parse(line));
  const summary = reconcile(inventory, rows, shard, shards);
  console.log(`Lowering census shard ${shard}/${shards}: ${JSON.stringify(summary)}`);
  return summary;
}

function main() {
  const shard = Number(process.env.TEST_SHARD_INDEX ?? 0);
  const shards = Number(process.env.TEST_TOTAL_SHARDS ?? 1);
  if (process.env.TEST_SHARD_STATUS_FILE) writeFileSync(process.env.TEST_SHARD_STATUS_FILE, "");
  const inventory = [];
  function add(corpus, name, profile, file) {
    inventory.push({ corpus, name, profile, file });
  }
  const corpusRoot = path.dirname(process.env.CORPUS_MANIFEST);
  const manifest = JSON.parse(readFileSync(process.env.CORPUS_MANIFEST, "utf8"));
  const caseDirs = manifest.filter(({ path: p }) => p.endsWith("/expect.yaml")).map(({ path: p }) => path.dirname(p));
  for (const dir of caseDirs) {
    const list = path.join(corpusRoot, dir, "js-files.txt");
    const files = existsSync(list)
      ? readFileSync(list, "utf8").split(/\r?\n/).filter(Boolean)
      : manifest
          .map(({ path: p }) => p)
          .filter((p) => p.startsWith(`${dir}/`) && p.endsWith(".js"))
          .map((p) => p.slice(dir.length + 1));
    for (const file of files) {
      add("debundle", `${dir}/${file}`, "empty", path.join(corpusRoot, dir, file));
    }
  }
  const libraries = path.join(tmp, "libraries");
  mkdirSync(libraries);
  execFileSync(process.env.LIBRARY_PREPARE, [libraries], { stdio: "inherit" });
  for (const file of readdirSync(libraries)
    .filter((p) => p.endsWith(".mjs"))
    .sort()) {
    add("libraries", file, "ecmascript", path.join(libraries, file));
  }
  const bundle = process.env.EXCALIDRAW_OUTPUTS.split(" ").find((p) => p.endsWith("/bundle"));
  assert(bundle);
  for (const file of readdirSync(bundle, { recursive: true })
    .filter((p) => p.endsWith(".js"))
    .sort()) {
    add("excalidraw", file, "browser-page", path.join(bundle, file));
  }
  runShard(inventory, shard, shards, out);
}

if (import.meta.main) main();
