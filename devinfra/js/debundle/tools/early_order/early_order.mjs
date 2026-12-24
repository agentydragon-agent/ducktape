import { once } from "node:events";
import { readFileSync, readdirSync } from "node:fs";
import path from "node:path";
import { parseArgs } from "node:util";
import { parse } from "yaml";
import { diagnose, reversedPairs } from "./order.mjs";

const read = (file) => readFileSync(file, "utf8");
const canonical = (name) => name.replace(/[A-Z]/g, (c) => c.toLowerCase());

function readSpec(config, root, chunk) {
  if (!chunk) throw new Error("expected --chunk or main_chunk_id");
  const requests = new Map();
  const gaps = [];
  const privateHelpers = [];
  function add(owner, row) {
    if (!Array.isArray(row)) return;
    const edges = [];
    for (const request of row) {
      if (request.chunk !== undefined && request.chunk !== chunk) {
        gaps.push({ kind: "externalChunk", owner, request });
        continue;
      }
      if (!request.module && request.chunk !== chunk) throw new Error(`invalid import in ${owner}`);
      const target = request.module ? canonical(request.module) : null;
      if (edges.includes(target)) gaps.push({ kind: "duplicateImport", owner, target });
      edges.push(target);
    }
    requests.set(owner, edges);
  }
  add(null, config.chunk_imports?.[chunk]);
  const roots = config.module_roots ?? { ".": config.main_chunk_id };
  const files = new Set();
  for (const [directory, id] of Object.entries(roots)) {
    if (id !== chunk) continue;
    if (path.isAbsolute(directory) || directory.split("/").includes("..")) throw new Error("invalid module root");
    const base = path.join(root, directory);
    for (const item of readdirSync(base, { recursive: true, withFileTypes: true })) {
      if (!item.name.endsWith(".yaml") || item.isDirectory()) continue;
      const file = path.join(item.parentPath, item.name);
      const owner = canonical(path.relative(base, file).slice(0, -5));
      if (files.has(owner)) throw new Error(`duplicate module ${owner}`);
      files.add(owner);
      const moduleSpec = parse(read(file));
      if (moduleSpec?.private_helpers) privateHelpers.push(owner);
      add(owner, moduleSpec?.imports);
    }
  }
  const mode = config.unassigned_mode?.[chunk];
  const residual = mode?.kind === "catchall_file" ? canonical(mode.target ?? "residual/unhandled") : null;
  return { chunk, requests, gaps, residual, privateHelpers, mode: mode?.kind };
}

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: {
    "spec-config": { type: "string" },
    "modules-root": { type: "string" },
    chunk: { type: "string" },
    selectors: { type: "string" },
    pairs: { type: "boolean" },
  },
});
if (positionals.length !== 1 || !values["spec-config"] || !values["modules-root"])
  throw new Error(
    "usage: early_order INVENTORY --spec-config CONFIG --modules-root DIR [--chunk ID] [--selectors ROW] [--pairs]"
  );
const config = parse(read(values["spec-config"]));
const spec = readSpec(config, values["modules-root"], values.chunk ?? config.main_chunk_id);
const inventory = JSON.parse(read(positionals[0]));
const selectors = values.selectors === undefined ? undefined : JSON.parse(read(values.selectors));
const report = diagnose(inventory, spec, selectors);
if (values.pairs) {
  for (const pair of reversedPairs(report)) {
    if (!process.stdout.write(JSON.stringify(pair) + "\n")) await once(process.stdout, "drain");
  }
} else console.log(JSON.stringify(report));
