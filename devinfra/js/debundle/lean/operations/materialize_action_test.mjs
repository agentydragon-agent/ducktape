import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";

const read = (name) => readFileSync(new URL(name, import.meta.url), "utf8");

test("lean_debundle publishes the requested split with a normal deployment witness", async () => {
  const deployment = JSON.parse(read("fixtures/strict_action/deployment.json"));
  const verdict = JSON.parse(read("strict_split.json"));
  assert.equal(verdict.status, "accepted");
  assert.equal(verdict.mode, "certified-startup");
  assert.equal(verdict.guarantee, "all-outcomes");
  assert.deepEqual(verdict.deployment, deployment);
  assert.equal(verdict.reference.world, "deployment");
  assert.equal(verdict.reference.end, "normal");
  assert.deepEqual(verdict.certificateStartup, { world: "deployment", end: "normal", candidateCertifiedNormal: true });
  assert.deepEqual(
    verdict.moves.map(({ owner, target, units }) => ({ owner, target, units })),
    [{ owner: "math/offset", target: "main/math/offset.mjs", units: [0] }]
  );
  assert.deepEqual(verdict.moves[0].members, { 0: { offset: "adjustment" } });
  assert.deepEqual(verdict.checks[0].ids, [1]);
  assert.deepEqual(verdict.checks[0].request.moves, verdict.moves);
  assert.deepEqual(
    verdict.renames.map(({ binding, to }) => [binding, to]),
    [["offset", "adjustment"]]
  );

  const fixture = path.join(import.meta.dirname, "fixtures/strict_action");
  const manifest = path.join(process.env.TEST_TMPDIR, "modules.json");
  const out = path.join(process.env.TEST_TMPDIR, "cli");
  writeFileSync(manifest, JSON.stringify([path.join(fixture, "modules/input/math/offset.yaml")]));
  const run = spawnSync(
    process.env.OPERATIONS,
    [
      "--renames=on",
      "--deployment",
      path.join(fixture, "deployment.json"),
      "--spec-config",
      path.join(fixture, "config.yaml"),
      "--modules-root",
      path.join(fixture, "modules"),
      "--modules-manifest",
      manifest,
      "--chunk",
      "main=entry.mjs",
      path.join(fixture, "entry.mjs"),
      out,
    ],
    { encoding: "utf8" }
  );
  assert.equal(run.status, 0, run.stdout + run.stderr);
  assert.deepEqual(JSON.parse(run.stdout), verdict);
  for (const file of ["entry.mjs", "main/math/offset.mjs"]) {
    assert.equal(readFileSync(path.join(out, file), "utf8"), read("strict_split/" + file));
  }

  assert.match(read("strict_split/main/math/offset.mjs"), /const adjustment\s*=\s*17/);
  assert.match(read("strict_split/entry.mjs"), /value\s*\+\s*adjustment/);
  assert.match(read("strict_split/entry.mjs"), /import .*from ["']\.\/main\/math\/offset\.mjs["']/);
  Object.defineProperty(globalThis, "navigator", { value: deployment.navigator, configurable: true });
  const input = await import("./fixtures/strict_action/entry.mjs");
  const emitted = await import("./strict_split/entry.mjs");
  assert.deepEqual(Object.keys(emitted), Object.keys(input));
  assert.equal(input.adjust(25), 42);
  for (const value of [-17, 0, 25]) assert.equal(emitted.adjust(value), input.adjust(value));
});
