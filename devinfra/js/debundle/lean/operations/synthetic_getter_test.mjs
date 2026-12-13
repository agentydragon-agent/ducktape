import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync, mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

// Object.assign requests the property through the model's host protocol.
// The program owns the getter and its effects, including the thrown object.
function fixture(tape, receiver = "source", rethrow = false) {
  return `
    function make(tape, token, target, state) {
      const source = {
        get feature() {
          if (this !== ${receiver}) throw "receiver";
          if (state.reads >= tape.length) throw "missing";
          const reply = tape[state.reads];
          state.reads++;
          if (reply === "throw") {
            state.progress = state.reads;
            throw token;
          }
          return reply;
        }
      };
      return source;
    }
    const tape = ${JSON.stringify(tape)};
    const token = {};
    const state = {reads: 0, progress: 0};
    let caught = false;
    const target = {};
    const source = make(tape, token, target, state);
    if (!("feature" in source) || "other" in source || state.reads !== 0) throw "membership";
    Object.assign(target, source);
    if (target.feature !== 11) throw "first";
    Object.assign(target, source);
    if (target.feature !== 22) throw "second";
    try {
      Object.assign(target, source);
      state.progress = 99;
    } catch (error) {
      if (error !== token) throw error;
      caught = true;
      if (${rethrow}) throw error;
    }
    const reads = state.reads, progress = state.progress;
    if (!caught || reads !== 3 || progress !== 3 || target.feature !== 22) throw "effects";
    if (reads !== tape.length) throw "surplus";
    export {reads, progress, caught, target};
  `;
}

function split(source) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "getter-"));
  const entry = path.join(root, "entry.mjs");
  const ops = path.join(root, "move.json");
  const out = path.join(root, "out");
  writeFileSync(entry, source);
  writeFileSync(ops, JSON.stringify([{ source: "entry.mjs", target: "accessor.mjs", units: [0] }]));
  const result = spawnSync(process.env.OPERATIONS, ["--host-promise", "ecmascript", entry, ops, out], {
    encoding: "utf8",
  });
  assert.ifError(result.error);
  const verdict = JSON.parse(result.stdout);
  return { entry, out, verdict, status: result.status };
}

const exact = [11, 22, "throw"];
test("membership skips the getter; repeated copies preserve writes up to the throw", async () => {
  const { entry, out, verdict, status } = split(fixture(exact));
  assert.equal(status, 0, JSON.stringify(verdict));
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.equal(verdict.certificateStartup.candidateCertifiedNormal, true);
  for (const file of [entry, path.join(out, "entry.mjs")]) {
    const { reads, progress, caught, target } = await import(pathToFileURL(file).href);
    assert.deepEqual([reads, progress, caught, target.feature], [3, 3, true, 22]);
  }
});

for (const [reason, source] of [
  ["receiver", fixture(exact, "target")],
  ["missing", fixture(exact.slice(0, 2))],
  ["surplus", fixture([...exact, 44])],
  ["second", fixture([11, 11, "throw"])],
  ["uncaught", fixture(exact, "source", true)],
]) {
  test("refuse " + reason, async () => {
    const { entry, out, verdict, status } = split(source);
    await assert.rejects(import(pathToFileURL(entry).href), (e) =>
      reason === "uncaught" ? typeof e === "object" : e === reason
    );
    assert.equal(status, 1, JSON.stringify(verdict));
    assert.equal(verdict.reference.end, "threw", JSON.stringify(verdict));
    assert.equal(verdict.certificateStartup, undefined);
    assert.equal(existsSync(out), false);
  });
}
