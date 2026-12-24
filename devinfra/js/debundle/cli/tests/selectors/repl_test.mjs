import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { once } from "node:events";
import { copyFileSync, cpSync, readFileSync, unlinkSync, writeFileSync } from "node:fs";
import path from "node:path";
import { createInterface } from "node:readline";
import { test } from "node:test";

const root = path.join(process.env.TEST_TMPDIR, "relay");
const entry = path.join(root, "entry.mjs");
const spec = path.join(root, "config.yaml");
const modules = path.join(root, "modules");
const chunks = ["main=entry.mjs", "relay=relay.mjs", "provider=provider.mjs"];

function coldTrial({ manifest, chunks }, status, flags = []) {
  const args = [
    "--equivalence-only",
    ...flags,
    "--trial-only",
    "--spec-config",
    spec,
    "--modules-root",
    modules,
    ...(manifest ? ["--modules-manifest", manifest] : []),
    ...chunks.flatMap((chunk) => ["--chunk", chunk]),
    entry,
  ];
  const result = spawnSync(process.env.DEBUNDLE, args, { encoding: "utf8" });
  assert.ifError(result.error);
  assert.equal(result.status, status === "provisional" ? 0 : 1, result.stdout + result.stderr);
  const verdict = JSON.parse(result.stdout);
  assert.equal(verdict.status, status);
  return verdict;
}

async function startSession(t, flags = []) {
  const child = spawn(process.env.DEBUNDLE, [...flags, "--repl", entry]);
  t.after(() => child.kill());
  const closed = once(child, "close");
  let stderr = "";
  child.stderr.setEncoding("utf8").on("data", (data) => (stderr += data));
  const lines = createInterface({ input: child.stdout })[Symbol.asyncIterator]();

  async function receive() {
    const line = await lines.next();
    assert.ok(!line.done, "Unexpected EOF: " + stderr);
    return JSON.parse(line.value);
  }

  // Wait for each flushed reply before sending more input or closing stdin.
  const ready = await receive();
  assert.equal(ready.event, "ready", JSON.stringify(ready));
  assert.equal(ready.version, 1);
  const { snapshot } = ready;
  assert.equal(typeof snapshot, "string");
  assert.ok(snapshot.length > 0);

  async function send(row, status) {
    child.stdin.write((typeof row === "string" ? row : JSON.stringify(row)) + "\n");
    const result = await receive();
    assert.equal(result.event, "result");
    assert.equal(result.snapshot, snapshot);
    if (typeof row !== "string") assert.equal(result.id, row.id);
    assert.equal(result.status, status, JSON.stringify(result));
    if (status === "error") {
      assert.equal(typeof result.reason, "string");
      assert.equal(result.verdict, undefined);
    }
    return result.verdict;
  }

  async function finish() {
    child.stdin.end();
    assert.deepEqual(await closed, [0, null], stderr);
    assert.ok((await lines.next()).done, "Unexpected extra stdout");
    const events = stderr.trim().split("\n").map(JSON.parse);
    const stages = events.filter(({ event }) => event === "progress").map(({ stage }) => stage);
    assert.equal(stages.filter((stage) => stage === "parse").length, 1, stderr);
    assert.equal(stages.filter((stage) => stage === "discover").length, 1, stderr);
    assert.ok(!stages.includes("startup") && !stages.includes("publish"), stderr);
    return events.filter(({ event }) => event === "finding");
  }

  return { snapshot, send, finish };
}

test(
  "interactive layout trials recover from errors and match fresh checks on the loaded graph",
  { timeout: 30000 },
  async (t) => {
    cpSync(path.join(import.meta.dirname, "../../fixtures/cli/bindings_class_relay"), root, {
      recursive: true,
      dereference: true,
    });
    const first = await startSession(t);
    const request = { op: "try", snapshot: first.snapshot, spec, modules, chunks };
    // Edit the same spec in place between rows. A refused write must leave the original live imports intact.
    writeFileSync(spec, readFileSync(path.join(root, "read.yaml")));
    const read = coldTrial(request, "provisional");
    assert.deepEqual(await first.send({ ...request, id: "read" }, "provisional"), read);
    // The same chunk now points at a file that imports read instead of declaring it.
    const swapped = {
      ...request,
      id: "swapped",
      chunks: ["main=entry.mjs", "relay=provider.mjs", "provider=relay.mjs"],
    };
    const missing = coldTrial(swapped, "rejected");
    assert.match(missing.reason, /no match for exact binding `read`/);
    assert.deepEqual(await first.send(swapped, "rejected"), missing);
    assert.deepEqual(await first.send({ ...request, id: "restored" }, "provisional"), read);
    writeFileSync(spec, readFileSync(path.join(root, "write.yaml")));
    const write = coldTrial(request, "rejected");
    assert.match(write.reason, /assignment to imported binding/);
    assert.deepEqual(await first.send({ ...request, id: "write" }, "rejected"), write);

    await first.send("{", "error");
    await first.send({ ...request, id: "unknown", op: "publish" }, "error");
    await first.send({ ...request, id: "malformed", chunks: 1 }, "error");
    await first.send({ ...request, id: "override", entry: path.join(root, "provider.mjs") }, "error");

    writeFileSync(spec, readFileSync(path.join(root, "whole.yaml")));
    const manifest = path.join(root, "selectors.json");
    writeFileSync(manifest, JSON.stringify([path.join(modules, "whole", "owner.yaml")]));
    // Discovery would also load this overlapping selector. The manifest must be authoritative.
    copyFileSync(path.join(modules, "read", "owner.yaml"), path.join(modules, "whole", "extra.yaml"));
    const whole = { ...request, id: "whole", manifest, chunks: chunks.toReversed() };
    const expected = coldTrial(whole, "provisional");
    assert.deepEqual(await first.send(whole, "provisional"), expected);
    const findings = await first.finish();
    assert.deepEqual(
      findings.filter(({ kind }) => kind === "refusal").map(({ id }) => id),
      ["swapped", "write"]
    );
    assert.ok(findings.every(({ id }) => ["read", "swapped", "restored", "write", "whole"].includes(id)));

    const flags = ["--renames=on"];
    const renamed = coldTrial(whole, "provisional", flags);
    const second = await startSession(t, flags);
    assert.notEqual(second.snapshot, first.snapshot);
    // The dependency was loaded before ready. Editing it cannot mix new source into this session.
    const provider = path.join(root, "provider.mjs");
    unlinkSync(provider);
    writeFileSync(provider, "export {};\n");
    coldTrial(whole, "rejected", flags);
    await second.send(whole, "error");
    assert.deepEqual(await second.send({ ...whole, snapshot: second.snapshot, id: "again" }, "provisional"), renamed);
    const recovered = await second.finish();
    assert.ok(recovered.every(({ id }) => id === "again"));
  }
);

test("REPL startup failures report a JSON refusal without advertising a snapshot", () => {
  for (const args of [
    ["--repl", path.join(root, "missing.mjs")],
    ["--placement-only", "--repl", entry],
    ["--repl"],
    ["--repl", entry, "extra"],
  ]) {
    const result = spawnSync(process.env.DEBUNDLE, args, { encoding: "utf8" });
    assert.ifError(result.error);
    assert.equal(result.status, 1, result.stderr);
    assert.equal(result.stdout, "");
    const events = result.stderr.trim().split("\n").map(JSON.parse);
    const failures = events.filter(({ event }) => event === "finding");
    assert.equal(failures.length, 1, result.stderr);
    assert.equal(failures[0].kind, "refusal");
    assert.ok(failures[0].claims.reason);
    if (args[1]?.endsWith("missing.mjs")) assert.match(failures[0].claims.reason, /missing\.mjs/);
  }
});
