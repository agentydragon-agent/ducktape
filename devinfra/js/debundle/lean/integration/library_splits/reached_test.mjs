import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { spawnSync } from "node:child_process";
import { mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";

const [name, bundle] = process.argv.slice(2);
const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "reached-"));
function run(args) {
  const result = spawnSync(process.env.REACHED, args, { encoding: "utf8" });
  assert.ifError(result.error);
  process.stdout.write(result.stdout);
  assert.equal(result.status, 0, result.stderr);
}
if (name === "raw") {
  const entry = path.join(root, "entry.mjs");
  writeFileSync(
    entry,
    `
    const table = new WeakMap([]);
    const key = new WeakMap([]);
    const barrier = new WeakMap([]);
    const alias = (new WeakMap([]), table);
    export const pair = [key, alias, barrier];
  `
  );
  const move = (target, unit, importOrder) => ({ source: "entry.mjs", target, units: [unit], importOrder });
  const log = path.join(root, "operations.json");
  writeFileSync(
    log,
    JSON.stringify([
      move("table.mjs", 0),
      move("key.mjs", 1),
      { op: "batch", moves: [move("alias.mjs", 3, ["table.mjs"])] },
    ])
  );
  run(["raw", entry, log]);
} else {
  const spec = path.join(import.meta.dirname, name);
  const fixtures = JSON.parse(readFileSync(new URL("./reached_inputs.json", import.meta.url)));
  const { sha256, identifierSpans, promises, rows } = fixtures[name];
  const source =
    name === "d3_shape"
      ? await (await import("./operations_ladder/d3_shape.mjs")).buildD3Shape(root)
      : name === "marked"
        ? readFileSync(new URL(import.meta.resolve("marked")))
        : readFileSync(bundle);
  assert.equal(createHash("sha256").update(source).digest("hex"), sha256);
  const entry = path.join(root, ["acorn", "semver", "zod"].includes(name) ? name + ".min.mjs" : "entry.mjs");
  writeFileSync(entry, source);
  const flags =
    process.env.LIBRARY_MODE === "winner_startup_"
      ? [...promises.flatMap((id) => ["--host-promise", id]), ...(fixtures[name].referenceFlags ?? [])]
      : promises;
  run([name, entry, spec, String(identifierSpans), String(rows), ...flags]);
}
