import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const tmp = process.env.TEST_TMPDIR;
let runNumber = 0;

const hostSource = `
export const events = [];
export let mode = "normal";
export let observed;
export function configure(next) { mode = next; }
export function register(callback) {
  events.push("register");
  try { callback(true); } catch { events.push("callback-threw"); }
  if (mode === "throw") throw new Error("registration failed");
  return true;
}
export function observe(value) {
  events.push("observe");
  observed = value;
  return value;
}
`;

const entrySource = `
import { observe, register } from "./host.mjs";
export let live = false;
function read(next) {
  live = next;
  return localLater;
  let localLater = false;
}
const savedRegister = register;
const spare = 1;
const savedObserve = observe;
const result = savedRegister(read);
export const observed = savedObserve(live);
export const seen = live;
if (result) { } else throw new Error("false reply");
`;

function prepare(name) {
  const input = path.join(tmp, `${name}-input`);
  mkdirSync(input, { recursive: true });
  writeFileSync(path.join(input, "entry.mjs"), entrySource);
  writeFileSync(path.join(input, "host.mjs"), hostSource);
  return input;
}

function emit(name, input) {
  const operationsFile = path.join(tmp, `${name}-operations.json`);
  const out = path.join(tmp, `${name}-emitted`);
  writeFileSync(
    operationsFile,
    JSON.stringify([
      { source: "entry.mjs", target: "callback.mjs", units: [1, 2] },
      { source: "entry.mjs", target: "saved.mjs", units: [3], importOrder: ["host.mjs"] },
    ])
  );
  const result = spawnSync(process.env.OPERATIONS, [path.join(input, "entry.mjs"), operationsFile, out], {
    encoding: "utf8",
  });
  assert.ifError(result.error);
  assert.equal(result.status, 0, result.stdout + result.stderr);
  assert.equal(JSON.parse(result.stdout).guarantee, "all-outcomes");
  return out;
}

async function run(tree, mode) {
  const fresh = path.join(tmp, `reply-run-${runNumber++}`);
  cpSync(tree, fresh, { recursive: true });
  const host = await import(pathToFileURL(path.join(fresh, "host.mjs")));
  host.configure(mode);
  if (mode === "throw") {
    await assert.rejects(import(pathToFileURL(path.join(fresh, "entry.mjs"))), {
      name: "Error",
      message: "registration failed",
    });
    const callbackPath = path.join(fresh, "callback.mjs");
    const callbackLive = existsSync(callbackPath) ? (await import(pathToFileURL(callbackPath))).live : undefined;
    return { events: host.events, observed: host.observed, callbackLive };
  }
  const entry = await import(pathToFileURL(path.join(fresh, "entry.mjs")));
  return {
    events: host.events,
    observed: host.observed,
    live: entry.live,
    seen: entry.seen,
    result: entry.observed,
  };
}

test("two sequential emitted moves preserve a reentrant reply and the next public read", async () => {
  const input = prepare("reply-trace");
  const output = emit("reply-trace", input);
  for (const tree of [input, output]) {
    assert.deepEqual(await run(tree, "normal"), {
      events: ["register", "callback-threw", "observe"],
      observed: true,
      live: true,
      seen: true,
      result: true,
    });
  }
  assert.deepEqual(await run(input, "throw"), {
    events: ["register", "callback-threw"],
    observed: undefined,
    callbackLive: undefined,
  });
  assert.deepEqual(await run(output, "throw"), {
    events: ["register", "callback-threw"],
    observed: undefined,
    callbackLive: true,
  });

  // The normal reply takes the true branch. This generated-code edit is
  // observationally invisible at runtime; the Lean checker test rejects it.
  const mutant = path.join(tmp, "reply-trace-mutant");
  cpSync(output, mutant, { recursive: true });
  const entryPath = path.join(mutant, "entry.mjs");
  const emittedEntry = readFileSync(entryPath, "utf8");
  assert.match(emittedEntry, /else\s+throw new Error\("false reply"\)/);
  writeFileSync(entryPath, emittedEntry.replace(/else\s+throw new Error\("false reply"\)/, "else { }"));
  assert.deepEqual(await run(mutant, "normal"), {
    events: ["register", "callback-threw", "observe"],
    observed: true,
    live: true,
    seen: true,
    result: true,
  });
});
