import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const entry = path.join(process.env.TEST_TMPDIR, "input.mjs");
const out = path.join(process.env.TEST_TMPDIR, "out");
mkdirSync(out);
const source = `let flag = false;
let spare = false;
function commit() { flag = true; }
export { flag as selected, spare as backup, commit };`;
writeFileSync(entry, source);
execFileSync(process.env.DISPLAY_MOVE_RUNNER, [entry, out], { stdio: "inherit" });

const load = (file) => import(pathToFileURL(file).href);
const cellsSource = readFileSync(path.join(out, "cells.mjs"), "utf8");
assert.match(cellsSource, /let changed = false/);
assert.match(cellsSource, /function commit\(\) \{ changed = true; \}/);
for (const mod of [await load(entry), await load(path.join(out, "entry.mjs"))]) {
  assert.deepEqual(Object.keys(mod), ["backup", "commit", "selected"]);
  assert.equal(mod.commit.name, "commit");
  assert.equal(mod.selected, false);
  assert.equal(mod.backup, false);
  assert.equal(mod.commit(), undefined);
  assert.equal(mod.selected, true);
  assert.equal(mod.backup, false);
}

// A different cell starts out indistinguishable but misses the callback's write.
const rebound = path.join(out, "rebound.mjs");
writeFileSync(rebound, source.replace("flag as selected", "spare as selected"));
const wrong = await load(rebound);
assert.equal(wrong.selected, false);
wrong.commit();
assert.equal(wrong.selected, false);

// The host catches the callback's reason and can immediately see the write.
const abrupt = path.join(process.env.TEST_TMPDIR, "abrupt.mjs");
const thrownOut = path.join(process.env.TEST_TMPDIR, "throw");
mkdirSync(thrownOut);
writeFileSync(abrupt, source.replace("flag = true;", 'flag = true; throw "written";'));
execFileSync(process.env.DISPLAY_MOVE_RUNNER, [abrupt, thrownOut, "throw"], { stdio: "inherit" });
for (const mod of [await load(abrupt), await load(path.join(thrownOut, "entry.mjs"))]) {
  const saved = mod.commit;
  assert.equal(mod.selected, false);
  assert.throws(
    () => saved(),
    (reason) => reason === "written"
  );
  assert.equal(saved.name, "commit");
  assert.equal(mod.selected, true);
  assert.equal(mod.backup, false);
}

// Deliver the registered closure synchronously while late is uninitialized.
const early = path.join(process.env.TEST_TMPDIR, "early.mjs");
const earlyOut = path.join(process.env.TEST_TMPDIR, "early");
mkdirSync(earlyOut);
const earlySource = source.replace("flag = true; }", "flag = true; return late; } register(commit); let late = false;");
writeFileSync(early, earlySource);
execFileSync(process.env.DISPLAY_MOVE_RUNNER, [early, earlyOut, "tdz"], { stdio: "inherit" });

async function observe(file) {
  let saved;
  let result;
  globalThis.register = (fn) => {
    assert.equal(saved, undefined);
    saved = fn;
    try {
      result = fn();
    } catch (e) {
      assert.ok(e instanceof ReferenceError);
      result = e.message;
    }
  };
  try {
    const mod = await load(file);
    assert.equal(saved, mod.commit);
    assert.equal(saved.name, "commit");
    assert.equal(mod.selected, true);
    assert.equal(mod.backup, false);
    assert.equal(saved(), false);
    return result;
  } finally {
    delete globalThis.register;
  }
}

const message = await observe(early);
assert.match(message, /late/);
assert.equal(await observe(path.join(earlyOut, "entry.mjs")), message);
const swapped = path.join(process.env.TEST_TMPDIR, "swapped.mjs");
writeFileSync(
  swapped,
  earlySource.replace("register(commit); let late = false;", "let late = false; register(commit);")
);
assert.equal(await observe(swapped), false);

// Snapshot the first write before a second call can overwrite it.
const two = path.join(process.env.TEST_TMPDIR, "two.mjs");
const twoOut = path.join(process.env.TEST_TMPDIR, "two");
mkdirSync(twoOut);
const twoSource = `let flag = false;
let spare = false;
function commit() { flag = true; return late; }
function other() { flag = true; return late; }
register(commit);
let late = flag;
export { flag as selected, flag as alias, spare as backup, commit, commit as again, other };`;
writeFileSync(two, twoSource);
execFileSync(process.env.DISPLAY_MOVE_RUNNER, [two, twoOut, "two"], { stdio: "inherit" });
assert.match(readFileSync(path.join(twoOut, "cells.mjs"), "utf8"), /let late = changed/);

async function deliverTwice(file, expected, callback) {
  let saved;
  globalThis.register = (fn) => {
    assert.equal(saved, undefined);
    saved = fn;
    assert.throws(() => fn(), { name: "ReferenceError", message });
  };
  try {
    const mod = await load(file);
    assert.equal(saved, mod[callback]);
    assert.equal(saved.name, callback);
    assert.equal(mod.again, mod.commit);
    assert.notEqual(mod.other, mod.commit);
    assert.equal(mod.selected, true);
    assert.equal(mod.alias, true);
    assert.equal(mod.backup, false);
    assert.equal(saved(), expected);
    assert.equal(mod.selected, true);
    assert.equal(mod.backup, false);
  } finally {
    delete globalThis.register;
  }
}

await deliverTwice(two, true, "commit");
await deliverTwice(path.join(twoOut, "entry.mjs"), true, "commit");
const redirected = path.join(process.env.TEST_TMPDIR, "redirected.mjs");
writeFileSync(redirected, twoSource.replace("let late = flag", "let late = spare"));
await deliverTwice(redirected, false, "commit");
const other = path.join(process.env.TEST_TMPDIR, "other.mjs");
writeFileSync(other, twoSource.replace("register(commit)", "register(other)"));
await deliverTwice(other, true, "other");
