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

test("a move, an import-only step and member renames retain their decisions through startup", async () => {
  const dir = path.join(tmp, "rename-imports");
  const root = path.join(dir, "modules");
  const input = path.join(dir, "main.mjs");
  const spec = path.join(dir, "config.yaml");
  mkdirSync(root, { recursive: true });
  writeFileSync(path.join(dir, "dep.mjs"), "export const ready = true;");
  writeFileSync(path.join(dir, "provider.mjs"), 'import "./dep.mjs";');
  writeFileSync(
    spec,
    `main_chunk_id: main
inputs: {root: ., js_list_path: js-files.txt}
unassigned_mode: {main: {kind: inline_in_entry}}
import_order: {main: [values]}
chunk_imports: {provider: [{chunk: dep}]}
`
  );
  writeFileSync(
    path.join(root, "values.yaml"),
    `members:
  - name: amount
    selector:
      binding: {name: a, kind: variable_declarator}
  - name: occupied
    selector:
      binding: {name: b, kind: variable_declarator}
`
  );

  function run(name, flags, stop = false) {
    const out = path.join(dir, name);
    writeFileSync(
      input,
      `import "./provider.mjs";
const a = 42; const b = 9; const occupied = 7;
${stop ? "typeof unavailableHost;" : ""}
export { a, b, occupied };`
    );
    const result = spawnSync(
      process.env.OPERATIONS,
      [
        "--keep-going",
        ...flags,
        "--spec-config",
        spec,
        "--modules-root",
        root,
        "--chunk",
        "main=main.mjs",
        "--chunk",
        "provider=provider.mjs",
        "--chunk",
        "dep=dep.mjs",
        "--sequential",
        input,
        out,
      ],
      { encoding: "utf8" }
    );
    assert.ifError(result.error);
    return { out, status: result.status, verdict: JSON.parse(result.stdout) };
  }

  const off = run("off", ["--renames=off"]);
  assert.equal(off.status, 0, JSON.stringify(off.verdict));
  assert.equal(off.verdict.renameMembers, false);
  assert.deepEqual(off.verdict.accepted, [1, 2]);
  assert.deepEqual(off.verdict.refused, []);
  assert.equal(off.verdict.renames, undefined);
  assert.deepEqual(
    off.verdict.checks.map(({ operation, ids }) => [operation, ids]),
    [
      [1, [1]],
      [2, [2]],
    ]
  );
  assert.deepEqual(off.verdict.checks[1].request, { op: "batch", moves: [], imports: { "provider.mjs": ["dep.mjs"] } });
  assert.deepEqual(off.verdict.guarantees, [
    { operation: 1, level: "all-outcomes", coverage: "covered" },
    { operation: 2, level: "all-outcomes", coverage: "not-applicable" },
  ]);
  assert.match(tree(off.out)["main/values.mjs"], /\bconst\s+a\b/);

  function checkDecisions(verdict) {
    assert.equal(verdict.renameMembers, true);
    assert.deepEqual(verdict.checks, off.verdict.checks);
    assert.deepEqual(verdict.accepted, [1, 2, 3]);
    assert.deepEqual(
      verdict.renames.map(({ binding, to }) => [binding, to]),
      [["a", "amount"]]
    );
    assert.deepEqual(
      verdict.refused.map(({ operation, category, request }) => [
        operation,
        category,
        request.op,
        request.binding,
        request.to,
      ]),
      [[4, "collision", "rename", "b", "occupied"]]
    );
  }

  const partial = run("partial", []);
  assert.equal(partial.status, 2, JSON.stringify(partial.verdict));
  assert.equal(partial.verdict.status, "partial");
  checkDecisions(partial.verdict);
  assert.deepEqual(partial.verdict.guarantees, off.verdict.guarantees);
  assert.equal(partial.verdict.certificateStartup.candidateCertifiedNormal, true);
  const values = tree(partial.out)["main/values.mjs"];
  assert.match(values, /\bconst\s+amount\b/);
  assert.match(values, /\bconst\s+b\b/);
  assert.deepEqual({ ...(await import(path.join(partial.out, "main.mjs"))) }, { a: 42, b: 9, occupied: 7 });

  const stopped = run("stopped", ["--renames=on"], true);
  assert.equal(stopped.status, 1);
  assert.equal(stopped.verdict.status, "rejected");
  assert.match(stopped.verdict.reason, /unavailableHost/);
  checkDecisions(stopped.verdict);
  assert.deepEqual(stopped.verdict.guarantees, [
    { ...off.verdict.guarantees[0], coverage: "before-stop" },
    off.verdict.guarantees[1],
  ]);
  assert.equal(stopped.verdict.certificateStartup, undefined);
  assert.equal(existsSync(stopped.out), false);

  // Keep the accepted count intact but substitute the refused rename for the successful one.
  const mutated = structuredClone(stopped.verdict);
  mutated.accepted[2] = mutated.refused[0].operation;
  assert.throws(() => checkDecisions(mutated), assert.AssertionError);
});
