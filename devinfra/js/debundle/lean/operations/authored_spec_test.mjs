import assert from "node:assert/strict";
import { copyFileSync, existsSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const source = path.join(import.meta.dirname, "fixtures/resolved/source/main.js");
const config = path.join(import.meta.dirname, "fixtures/resolved/config.yaml");
const modules = path.join(import.meta.dirname, "fixtures/resolved/modules");
const tmp = process.env.TEST_TMPDIR;

function run(name, { entry = source, flags = ["--placement-only"], selectorFlags = [] } = {}) {
  const out = path.join(tmp, name);
  const result = spawnSync(
    process.env.OPERATIONS,
    [
      ...flags,
      "--spec-config",
      config,
      "--modules-root",
      modules,
      "--chunk",
      "main=main.js",
      ...selectorFlags,
      entry,
      out,
    ],
    { encoding: "utf8" }
  );
  assert.ifError(result.error);
  assert.equal(result.signal, null, result.stderr);
  return { out, status: result.status, verdict: JSON.parse(result.stdout) };
}

function tree(dir, prefix = "") {
  const files = {};
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const relative = path.join(prefix, entry.name);
    const file = path.join(dir, entry.name);
    if (entry.isDirectory()) Object.assign(files, tree(file, relative));
    else files[relative] = readFileSync(file, "utf8");
  }
  return files;
}

async function load(dir, file) {
  writeFileSync(path.join(dir, "package.json"), '{"type":"module"}\n');
  return import(pathToFileURL(path.join(dir, file)));
}

test("both graph routes certify a literal exchange beside a live tagged template", async () => {
  const root = path.join(tmp, "template-exchange");
  const owners = path.join(root, "modules");
  mkdirSync(path.join(owners, "main"), { recursive: true });
  const entry = path.join(root, "main.js");
  writeFileSync(
    entry,
    "const left = 40; const right = 2; function tag(s) { return s[0]; } export const label = tag`ok`; export const answer = left + right;"
  );
  const spec = path.join(root, "config.yaml");
  writeFileSync(
    spec,
    `main_chunk_id: main
module_roots: {main: main}
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode: {main: {kind: inline_in_entry}}
import_order: {main: [right]}
`
  );
  writeFileSync(path.join(root, "js-files.txt"), "main.js\n");
  writeFileSync(
    path.join(owners, "main/right.yaml"),
    "members:\n  - name: right\n    selector: {binding: {name: right, kind: variable_declarator}}\n"
  );
  const log = path.join(root, "request.json");
  writeFileSync(log, JSON.stringify([{ source: "main.js", target: "right.mjs", units: [1] }]));
  const original = await load(root, "main.js");
  assert.deepEqual({ ...original }, { label: "ok", answer: 42 });
  for (const [name, args, target] of [
    ["request", [entry, log], "right.mjs"],
    ["authored", ["--spec-config", spec, "--modules-root", owners, "--chunk", "main=main.js", entry], "main/right.mjs"],
  ]) {
    const out = path.join(root, name);
    const result = spawnSync(process.env.OPERATIONS, [...args, out], { encoding: "utf8" });
    assert.ifError(result.error);
    assert.equal(result.status, 0, result.stdout + result.stderr);
    const verdict = JSON.parse(result.stdout);
    assert.equal(verdict.mode, "certified-startup");
    assert.equal(verdict.guarantee, "all-outcomes");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    assert.deepEqual(verdict.modules.toSorted(), ["main.js", target]);
    assert.deepEqual({ ...(await load(out, "main.js")) }, { ...original });
  }
});

test("certified selector publication keeps accepted owners and their renamed captures", async () => {
  const root = path.join(tmp, "selector-publication");
  const owners = path.join(root, "modules");
  mkdirSync(path.join(owners, "main"), { recursive: true });
  const entry = path.join(root, "main.js");
  writeFileSync(entry, "const seed = 7; const read = () => seed; const copy = seed; export { read, copy };");
  const spec = path.join(root, "config.yaml");
  writeFileSync(
    spec,
    `main_chunk_id: main
module_roots: {main: main}
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode: {main: {kind: inline_in_entry}}
import_order: {main: [seed, reader, copy]}
`
  );
  writeFileSync(path.join(root, "js-files.txt"), "main.js\n");
  function owner(id, binding, name, imports = "") {
    writeFileSync(
      path.join(owners, "main", id + ".yaml"),
      `${imports}members:\n  - name: ${name}\n    selector: {binding: {name: ${binding}, kind: variable_declarator}}\n`
    );
  }
  owner("seed", "seed", "renamedSeed");
  owner("reader", "read", "read");
  owner("copy", "copy", "copy");
  const original = await load(root, "main.js");
  function invoke(name, ...flags) {
    const out = path.join(root, name);
    const result = spawnSync(
      process.env.OPERATIONS,
      [
        "--renames=on",
        ...flags,
        "--spec-config",
        spec,
        "--modules-root",
        owners,
        "--chunk",
        "main=main.js",
        entry,
        out,
      ],
      { encoding: "utf8" }
    );
    assert.ifError(result.error);
    assert.equal(result.signal, null, result.stderr);
    return { out, status: result.status, verdict: JSON.parse(result.stdout) };
  }
  async function verify({ out, status, verdict }, partial) {
    assert.equal(status, partial ? 2 : 0, JSON.stringify(verdict));
    assert.equal(verdict.mode, "certified-startup");
    assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
    const owners = partial ? ["seed", "reader"] : ["seed", "reader", "copy"];
    assert.deepEqual(
      verdict.moves.map(({ id, chunk, owner, units }) => [id, chunk, owner, units]),
      owners.map((owner, i) => [i + 1, "main", owner, [i]])
    );
    assert.deepEqual(
      verdict.checks.map(({ ids }) => ids),
      partial ? [[1], [2]] : [[1, 2, 3]]
    );
    assert.deepEqual(
      verdict.checks.flatMap(({ request }) => request.moves),
      verdict.moves
    );
    assert.deepEqual(verdict.moves[0].members, { 0: { seed: "renamedSeed" } });
    assert.deepEqual(verdict.renames, [
      { op: "rename", chunk: "main", owner: "seed", module: "main/seed.mjs", binding: "seed", to: "renamedSeed" },
    ]);
    const files = tree(out);
    assert.deepEqual(Object.keys(files).sort(), ["main.js", ...owners.map((id) => `main/${id}.mjs`)].sort());
    assert.match(files["main/seed.mjs"], /const renamedSeed\s*=\s*7/);
    assert.match(files["main/reader.mjs"], /=>\s*renamedSeed/);
    assert.match(files[partial ? "main.js" : "main/copy.mjs"], /const copy\s*=\s*renamedSeed/);
    const output = await load(out, "main.js");
    assert.equal(output.read(), original.read());
    assert.equal(output.copy, original.copy);
  }
  await verify(invoke("strict"), false);
  const atomic = invoke("atomic", "--keep-going");
  await verify(atomic, false);
  assert.deepEqual(atomic.verdict.accepted, [1, 2, 3, 4]);
  // Redirect the capture to an existing binding. With the same graph
  // and ordinals the refusal must still point to the rename after the batch.
  owner("seed", "seed", "copy");
  const redirected = invoke("redirected");
  assert.equal(redirected.status, 1, JSON.stringify(redirected.verdict));
  assert.equal(redirected.verdict.refusal.operation, 4);
  assert.match(redirected.verdict.reason, /copy.*already names a binding/);
  assert.equal(existsSync(redirected.out), false);
  owner("seed", "seed", "renamedSeed");
  // Valid selector, but its declared imports omit the actual provider.
  owner("copy", "copy", "copy", "imports: [{module: reader}]\n");
  const strict = invoke("rejected");
  assert.equal(strict.status, 1, JSON.stringify(strict.verdict));
  assert.equal(existsSync(strict.out), false);
  const retained = invoke("retained", "--keep-going");
  await verify(retained, true);
  assert.ok(retained.verdict.batchRefusal);
  assert.deepEqual(
    retained.verdict.batchMoves.map(({ id }) => id),
    [1, 2, 3]
  );
  assert.deepEqual(retained.verdict.accepted, [1, 2, 4]);
  assert.deepEqual(
    retained.verdict.refused.map((r) => [r.operation, r.request.owner]),
    [[3, "copy"]]
  );
});

test("authored selectors resolve in Lean and preserve the input module's behavior", async () => {
  const { out, status, verdict } = run("authored");
  assert.equal(status, 0, JSON.stringify(verdict));
  assert.deepEqual(
    verdict.moves.map(({ owner, target, units, importOrder }) => ({ owner, target, units, importOrder })),
    [
      { owner: "geometry/size", target: "main/geometry/size.mjs", units: [0, 1], importOrder: [] },
      {
        owner: "geometry/area",
        target: "main/geometry/area.mjs",
        units: [2],
        importOrder: ["main/geometry/size.mjs"],
      },
      {
        owner: "text/describe",
        target: "main/text/describe.mjs",
        units: [4, 5],
        importOrder: ["main/geometry/area.mjs"],
      },
    ]
  );

  const original = path.join(tmp, "original");
  mkdirSync(original);
  copyFileSync(source, path.join(original, "main.js"));
  const before = await load(original, "main.js");
  const after = await load(out, "main.js");
  assert.deepEqual(Object.keys(after).sort(), Object.keys(before).sort());
  assert.equal(after.describe(), before.describe());
  assert.equal(after.width, before.width);
});

test("authored keep-going publishes accepted moves and reports a refused rename", () => {
  const { out, status, verdict } = run("keep-going", { flags: ["--placement-only", "--keep-going"] });
  assert.equal(status, 2, JSON.stringify(verdict));
  assert.equal(verdict.status, "partial");
  assert.deepEqual(
    verdict.moves.map(({ owner }) => owner),
    ["geometry/size", "geometry/area", "text/describe"]
  );
  assert.ok(verdict.renames.length > 0);
  assert.ok(verdict.refused.some(({ category }) => category === "collision"));
  assert.ok(existsSync(path.join(out, "main/geometry/size.mjs")));
});

test("a string read implies Window presence, but an undefined read does not", () => {
  const deployment = path.join(tmp, "presence.json");
  const entry = path.join(tmp, "main.js");
  const declarations = readFileSync(source, "utf8").replace('console.log("start");', "");
  const check = (name, mode, startup, expected) => {
    const features = { windowPresence: { mode } };
    writeFileSync(deployment, JSON.stringify({ version: 1, profile: "window", features, startup }));
    writeFileSync(entry, declarations + `if (("mode" in self) !== ${mode} || window.mode !== ${expected}) throw 1;`);
    return run(name, { entry, flags: ["--lower-all", "--deployment", deployment] });
  };
  const string = { windowStrings: { mode: "demo" } };
  const undef = { windowUndefined: ["mode"] };
  for (const { status, verdict } of [
    check("present-string", true, string, '"demo"'),
    check("absent-undefined", false, undef, "undefined"),
    check("present-undefined", true, undef, "undefined"),
  ]) {
    assert.equal(status, 0, JSON.stringify(verdict));
  }
  const { status, verdict, out } = check("absent-string", false, string, '"demo"');
  assert.equal(status, 1, JSON.stringify(verdict));
  assert.match(verdict.reason, /startup\.windowStrings: mode is absent from Window/);
  assert.equal(verdict.reference, undefined);
  assert.equal(existsSync(out), false);
});

test("a Window startup property cannot be both a string and undefined", () => {
  const deployment = path.join(tmp, "deployment.json");
  const entry = path.join(tmp, "main.js");
  const declarations = readFileSync(source, "utf8").replace('console.log("start");', "");
  const check = (name, startup, expected) => {
    writeFileSync(deployment, JSON.stringify({ version: 1, profile: "window", startup }));
    writeFileSync(entry, declarations + `if (window.mode !== ${expected}) throw 1;`);
    return run(name, { entry, flags: ["--lower-all", "--deployment", deployment] });
  };
  const windowStrings = { mode: "demo" };
  const windowUndefined = ["mode"];
  for (const { status, verdict } of [
    check("string", { windowStrings, windowUndefined: ["other"] }, '"demo"'),
    check("undefined", { windowUndefined }, "undefined"),
  ]) {
    assert.equal(status, 0, JSON.stringify(verdict));
    assert.equal(verdict.reference.end, "normal");
  }
  const { status, verdict, out } = check("conflict", { windowStrings, windowUndefined }, "undefined");
  assert.equal(status, 1);
  assert.match(verdict.reason, /startup\.windowUndefined: mode also has a value in startup\.windowStrings/);
  assert.equal(verdict.reference, undefined);
  assert.equal(existsSync(out), false);
});

test("Window profile and feature values cannot silently mask startup data", () => {
  const deployment = path.join(tmp, "masked.json");
  const entry = path.join(tmp, "main.js");
  writeFileSync(entry, readFileSync(source, "utf8").replace('console.log("start");', ""));
  const check = (name, startup) => {
    const features = { outsideEvent: true };
    writeFileSync(deployment, JSON.stringify({ version: 1, profile: "window", features, startup }));
    return run(name, { entry, flags: ["--lower-all", "--deployment", deployment] });
  };
  for (const [result, reason] of [
    [check("identity", { windowUndefined: ["document"] }), /startup\.windowUndefined: document conflicts/],
    [check("masked", { windowStrings: { event: "click" } }), /startup\.windowStrings: event conflicts/],
  ]) {
    assert.equal(result.status, 1);
    assert.match(result.verdict.reason, reason);
    assert.equal(existsSync(result.out), false);
  }
  const consistent = check("same", { windowUndefined: ["event"] });
  assert.equal(consistent.status, 0, JSON.stringify(consistent.verdict));
});

test("typeof-only startup evidence cannot override a known global binding", () => {
  const deployment = path.join(tmp, "binding.json");
  const entry = path.join(tmp, "main.js");
  writeFileSync(entry, readFileSync(source, "utf8").replace('console.log("start");', ""));
  const check = (name) => {
    const startup = { undefinedGlobals: [name] };
    writeFileSync(deployment, JSON.stringify({ version: 1, profile: "window", startup }));
    return run(name, { entry, flags: ["--lower-all", "--deployment", deployment] });
  };
  const { status, verdict, out } = check("document");
  assert.equal(status, 1);
  assert.match(verdict.reason, /startup\.undefinedGlobals: document has a non-undefined startup binding/);
  assert.equal(existsSync(out), false);
  const unanswered = check("optionalShim");
  assert.equal(unanswered.status, 0, JSON.stringify(unanswered.verdict));
});

test("a model stop blocks certified publication after a rename collision", () => {
  const entry = path.join(tmp, "main.js");
  // Keep the moved declarations in order and stop in the retained entry.
  const declarations = readFileSync(source, "utf8").replace('console.log("start");', "");
  writeFileSync(entry, declarations + "\nconst items = [1]; items.length = 0;");
  const { out, status, verdict } = run("stopped", { entry, flags: ["--keep-going"] });
  assert.equal(status, 1, JSON.stringify(verdict));
  assert.equal(verdict.status, "rejected");
  assert.ok(verdict.renames.length > 0);
  assert.ok(verdict.refused.some(({ category }) => category === "collision"));
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.reference.end, "stopped");
  assert.equal(verdict.reference.cause, "model");
  assert.equal(verdict.certificateStartup, undefined);
  assert.equal(existsSync(out), false);
});

test("sequential authored steps publish the same modules as one batch", () => {
  const batch = run("batch");
  const sequential = run("sequential", { selectorFlags: ["--sequential"] });
  assert.equal(batch.status, 0, JSON.stringify(batch.verdict));
  assert.equal(sequential.status, 0, JSON.stringify(sequential.verdict));
  assert.deepEqual(tree(sequential.out), tree(batch.out));
});

test("explicit exclusions may leave no moves after reading every declared selector", async () => {
  const owners = ["geometry/size", "geometry/area", "text/describe"];
  const manifest = path.join(tmp, "selectors.json");
  const entry = path.join(tmp, "main.js");
  writeFileSync(
    entry,
    'const width = 3, height = 4; const area = width * height; const label = "size: "; export function describe() { return label + area; }'
  );
  writeFileSync(manifest, JSON.stringify(owners.map((owner) => path.join(modules, "main", owner + ".yaml"))));
  const { out, status, verdict } = run("all-excluded", {
    entry,
    flags: [],
    selectorFlags: ["--modules-manifest", manifest, ...owners.flatMap((owner) => ["--exclude", "main::" + owner])],
  });
  assert.equal(status, 0, JSON.stringify(verdict));
  assert.deepEqual(Object.keys(tree(out)), ["main.js"]);
  assert.equal((await load(out, "main.js")).describe(), "size: 12");
});

test("a move that needs an excluded authored owner is refused", () => {
  const { out, status, verdict } = run("excluded", { selectorFlags: ["--exclude", "main::geometry/area"] });
  assert.equal(status, 1, JSON.stringify(verdict));
  assert.equal(verdict.status, "rejected");
  assert.equal(verdict.refusal.primaryCause, "excluded-dependency");
  assert.deepEqual(
    verdict.refusal.missingDependencies.map(({ owner, readerOwner, status }) => [owner, readerOwner, status]),
    [["geometry/area", "text/describe", "excluded"]]
  );
  assert.equal(existsSync(out), false);
});

test("authored chunk imports preserve provider order and refuse missing or reordered providers", async () => {
  const dir = path.join(tmp, "chunk-imports");
  mkdirSync(path.join(dir, "lib"), { recursive: true });
  copyFileSync(source, path.join(dir, "lib/input.js"));
  writeFileSync(path.join(dir, "before.js"), 'console.log("before");\n');
  const entry = path.join(dir, "main.js");
  writeFileSync(entry, 'import "./before.js";\nimport { describe } from "./lib/input.js";\nexport { describe };\n');
  const specModules = path.join(import.meta.dirname, "fixtures/resolved/modules");
  const before = { chunk: "before" };
  const providerOwner = { chunk: "provider", module: "text/describe" };
  const provider = { chunk: "provider" };

  function runChunk(name, imports) {
    const spec = path.join(dir, `${name}.yaml`);
    writeFileSync(
      spec,
      `main_chunk_id: main\nmodule_roots: {main: provider}\ninputs: {root: ., js_list_path: js-files.txt}\nunassigned_mode:\n  main: {kind: inline_in_entry}\n  provider: {kind: inline_in_entry}\nimport_order:\n  main: []\n  provider: [geometry/size, geometry/area, text/describe]\nchunk_imports:\n  main: ${JSON.stringify(imports)}\n`
    );
    const out = path.join(dir, name);
    const result = spawnSync(
      process.env.OPERATIONS,
      [
        "--placement-only",
        "--spec-config",
        spec,
        "--modules-root",
        specModules,
        "--chunk",
        "main=main.js",
        "--chunk",
        "before=before.js",
        "--chunk",
        "provider=lib/input.js",
        entry,
        out,
      ],
      { encoding: "utf8" }
    );
    assert.ifError(result.error);
    assert.equal(result.signal, null, result.stderr);
    return { out, status: result.status, verdict: JSON.parse(result.stdout) };
  }

  const accepted = runChunk("ordered", [before, providerOwner, provider]);
  assert.equal(accepted.status, 0, JSON.stringify(accepted.verdict));
  const emitted = readFileSync(path.join(accepted.out, "main.js"), "utf8");
  assert.deepEqual(
    [...emitted.matchAll(/^import .*?["'](.+?)["']/gm)].map((match) => match[1]),
    ["./before.js", "./lib/provider/text/describe.mjs", "./lib/input.js"]
  );
  assert.equal((await load(accepted.out, "main.js")).describe(), "area: 42");

  const missing = runChunk("missing-provider", [before, providerOwner]);
  assert.equal(missing.status, 1, JSON.stringify(missing.verdict));
  assert.equal(missing.verdict.status, "rejected");
  assert.equal(existsSync(missing.out), false);

  const swapped = runChunk("reordered-providers", [providerOwner, provider, before]);
  assert.equal(swapped.status, 1, JSON.stringify(swapped.verdict));
  assert.equal(swapped.verdict.status, "rejected");
  assert.equal(existsSync(swapped.out), false);
});

function authoredLog(name, sourceText, owners, flags = []) {
  const dir = path.join(tmp, name);
  const input = path.join(dir, "main.mjs");
  const root = path.join(dir, "modules");
  const spec = path.join(dir, "config.yaml");
  const out = path.join(dir, "out");
  mkdirSync(root, { recursive: true });
  writeFileSync(input, sourceText);
  writeFileSync(
    spec,
    `main_chunk_id: main
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode: {main: {kind: inline_in_entry}}
import_order: {main: [${owners.join(", ")}]}
`
  );
  for (const owner of owners) {
    writeFileSync(
      path.join(root, owner + ".yaml"),
      `members:
  - name: ${owner}
    selector:
      binding: { name: ${owner}, kind: function_declaration }
`
    );
  }
  const run = spawnSync(
    process.env.OPERATIONS,
    ["--keep-going", "--spec-config", spec, "--modules-root", root, "--chunk", "main=main.mjs", ...flags, input, out],
    { encoding: "utf8" }
  );
  assert.ifError(run.error);
  return { status: run.status, verdict: JSON.parse(run.stdout), out, input };
}

for (const sequential of [false, true]) {
  test("one guarantee per checked group, sequential=" + sequential, async () => {
    const { status, verdict, out } = authoredLog(
      "cycle-" + sequential,
      `
    function even(n) { return n === 0 || odd(n - 1); }
    function odd(n) { return n !== 0 && even(n - 1); }
    function result(n) { return even(n); }
    export { result };`,
      ["even", "odd", "result"],
      sequential ? ["--sequential"] : []
    );
    assert.equal(status, 0, JSON.stringify(verdict));
    assert.deepEqual(verdict.accepted, [1, 2, 3]);
    assert.deepEqual(
      verdict.checks.map(({ ids }) => ids),
      sequential ? [[1, 2], [3]] : [[1, 2, 3]]
    );
    assert.deepEqual(
      verdict.guarantees.map(({ operation }) => operation),
      sequential ? [1, 3] : [1]
    );
    const { result } = await import(path.join(out, "main.mjs"));
    assert.equal(result(4), true);
    assert.equal(result(5), false);
  });
}

test("a refused batch still identifies its first owner after only the second survives", async () => {
  const { status, verdict, out } = authoredLog(
    "first-refused",
    `
    function blocked(useLoader) { return useLoader ? import("./main/blocked.mjs") : 4; }
    function usable() { return 9; }
    export { blocked, usable };`,
    ["blocked", "usable"]
  );
  assert.equal(status, 2, JSON.stringify(verdict));
  assert.deepEqual(verdict.accepted, [2]);
  assert.deepEqual(verdict.batchRefusal.implicated, [1], JSON.stringify(verdict.batchRefusal));
  assert.deepEqual(
    verdict.refused.map(({ operation, request }) => [operation, request.owner]),
    [[1, "blocked"]]
  );
  assert.deepEqual(
    verdict.batchRefusal.implicated.map((n) => verdict.batchMoves[n - 1].owner),
    ["blocked"]
  );
  assert.deepEqual(
    verdict.moves.map(({ id, owner }) => [id, owner]),
    [[2, "usable"]]
  );
  assert.deepEqual(
    verdict.guarantees.map(({ operation }) => operation),
    [2]
  );
  const entry = await import(path.join(out, "main.mjs"));
  assert.equal(entry.blocked() + entry.usable(), 13);
});

function replayChecks({ verdict, input, out }) {
  const requests = verdict.checks.map(({ request }) => request);
  const log = path.join(path.dirname(input), "replay.json");
  writeFileSync(log, JSON.stringify(requests));
  const replay = out + "-replay";
  const result = spawnSync(process.env.OPERATIONS, [input, log, replay], { encoding: "utf8" });
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.deepEqual(tree(replay), tree(out));
  return replay;
}

test("accepted requests replay an import redeclaration across an intervening refusal", async () => {
  const run = authoredLog(
    "forward",
    `
    function first() { return last(); }
    function blocked(useLoader) { return useLoader ? import("./main/blocked.mjs") : first; }
    function last() { return blocked(false) === first ? 12 : 0; }
    export { first, blocked, last };`,
    ["first", "blocked", "last"]
  );
  const { status, verdict } = run;
  assert.equal(status, 2, JSON.stringify(verdict));
  assert.deepEqual(verdict.accepted, [1, 3], JSON.stringify(verdict));
  assert.deepEqual(
    verdict.refused.map(({ operation }) => operation),
    [2]
  );
  const [before, after] = verdict.checks.map(({ request }) => request);
  assert.deepEqual(before.moves[0].importOrder, ["main.mjs"]);
  assert.deepEqual(after.imports["main/first.mjs"], ["main/last.mjs"]);
  assert.deepEqual(verdict.moves[0].importOrder, ["main/last.mjs"]);
  const replay = replayChecks(run);
  for (const dir of [run.out, replay]) {
    const { first, blocked } = await import(path.join(dir, "main.mjs"));
    assert.equal(first(), 12);
    assert.equal(blocked(false), first);
  }
});

test("an import-only step has no moved units even when its provider stops", async () => {
  const dir = path.join(tmp, "import-only");
  const modules = path.join(dir, "modules");
  mkdirSync(modules, { recursive: true });
  const spec = path.join(dir, "config.yaml");
  const input = path.join(dir, "main.mjs");
  const provider = path.join(dir, "provider.mjs");
  writeFileSync(input, 'import {answer} from "./provider.mjs"; export {answer};');
  writeFileSync(
    spec,
    `main_chunk_id: main
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode: {}
chunk_imports: {main: [{chunk: provider}]}
`
  );
  for (const stop of [true, false]) {
    writeFileSync(provider, (stop ? "typeof unavailableHost;" : "") + "export const answer = 31;");
    const out = path.join(dir, stop ? "stopped" : "normal");
    const result = spawnSync(
      process.env.OPERATIONS,
      [
        "--keep-going",
        "--spec-config",
        spec,
        "--modules-root",
        modules,
        "--chunk",
        "main=main.mjs",
        "--chunk",
        "provider=provider.mjs",
        input,
        out,
      ],
      { encoding: "utf8" }
    );
    const verdict = JSON.parse(result.stdout);
    assert.equal(result.status, stop ? 1 : 0, result.stdout);
    assert.deepEqual(verdict.accepted, [1]);
    assert.equal(verdict.guarantees[0].coverage, "not-applicable");
    assert.deepEqual(verdict.checks[0].request, { op: "batch", moves: [], imports: { "main.mjs": ["provider.mjs"] } });
    if (stop) {
      assert.equal(verdict.reference.end, "stopped");
      assert.match(verdict.reason, /unavailableHost/);
      assert.equal(existsSync(out), false);
      assert.equal(verdict.certificateStartup, undefined);
    } else {
      const replay = replayChecks({ input, out, verdict });
      assert.equal((await import(path.join(replay, "main.mjs"))).answer, 31);
    }
  }
});

test("authored startup uses unchanged callable names in both reference and deployment checks", async () => {
  const dir = path.join(tmp, "authored-names");
  mkdirSync(path.join(dir, "modules/main"), { recursive: true });
  const spec = path.join(dir, "config.yaml");
  writeFileSync(
    spec,
    `main_chunk_id: main
module_roots: {main: main}
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode:
  main: {kind: inline_in_entry}
import_order:
  main: [handler]
`
  );
  const entry = path.join(dir, "main.js");
  const deployment = path.join(dir, "window.json");
  writeFileSync(deployment, JSON.stringify({ version: 1, profile: "window", startup: {} }));
  const owner = path.join(dir, "modules/main/handler.yaml");
  writeFileSync(
    owner,
    `members:
  - name: processItem
    selector:
      binding: { name: handler, kind: variable_declarator }
`
  );
  for (const profile of ["reference", "deployment", "placement-deployment", "diagnostic"]) {
    const flags = profile.endsWith("deployment") ? ["--lower-all", "--deployment", deployment] : [];
    if (profile === "placement-deployment" || profile === "diagnostic") flags.unshift("--placement-only");
    for (const [which, init] of [
      ["inferred", "function () {}"],
      ["fixed", "function handler() {}"],
    ]) {
      writeFileSync(entry, `const handler = ${init}; if (handler.name !== "handler") throw 7; export { handler };`);
      const out = path.join(dir, profile + which);
      const result = spawnSync(
        process.env.OPERATIONS,
        [
          ...flags,
          "--renames=on",
          "--spec-config",
          spec,
          "--modules-root",
          path.join(dir, "modules"),
          "--chunk",
          "main=main.js",
          entry,
          out,
        ],
        { encoding: "utf8" }
      );
      assert.ifError(result.error);
      const verdict = JSON.parse(result.stdout);
      if (profile === "diagnostic") {
        assert.equal(result.status, 0, result.stdout);
        assert.equal(verdict.certificateStartup, undefined);
        if (which === "inferred") {
          assert.deepEqual(
            verdict.unsafeNameChanges.map((r) => r.category),
            ["observable-name"]
          );
          assert.deepEqual(verdict.unsafeNameChanges[0].request, verdict.renames[0]);
          await assert.rejects(load(out, "main.js"), (error) => error === 7);
        } else {
          assert.equal(verdict.unsafeNameChanges, undefined);
          assert.equal((await load(out, "main.js")).handler.name, "handler");
        }
      } else if (which === "inferred") {
        assert.equal(result.status, 1, result.stdout);
        assert.match(verdict.reason, /handler.*observable name/);
        assert.equal(verdict.certificateStartup, undefined);
        assert.equal(existsSync(out), false);
      } else {
        assert.equal(result.status, 0, result.stdout);
        assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
        if (profile.endsWith("deployment")) assert.equal(verdict.certificateStartup.candidateReplayMatched, true);
        assert.match(readFileSync(path.join(out, "main/handler.mjs"), "utf8"), /const processItem = function handler/);
        assert.equal((await load(out, "main.js")).handler.name, "handler");
      }
    }
  }
});
