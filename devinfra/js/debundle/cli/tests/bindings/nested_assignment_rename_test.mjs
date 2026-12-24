import assert from "node:assert/strict";
import { mkdtempSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { certifyStartup, refuseFirstOperation, strictRefusal } from "../../check_move.mjs";

function fixture(source) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "nested-rename-"));
  const entry = path.join(root, "entry.mjs");
  writeFileSync(entry, source);
  function rename(binding, to) {
    const log = path.join(root, binding + ".json");
    const out = path.join(root, to);
    writeFileSync(log, JSON.stringify([{ op: "rename", module: "entry.mjs", binding, to }]));
    return { args: [entry, log, out], emitted: path.join(out, "entry.mjs") };
  }
  return { root, entry, rename };
}

for (const trigger of ["job", "task"]) {
  test(`startup observes the nested arrow's inferred name when throwing on ${trigger}`, async () => {
    const source = (name) => `let ${name};
      function init() { ${name} = () => 7; }
      init();
      if (${name}.name === "${trigger}") throw "observed";
      export { ${name} as run };`;
    const { root, entry, rename } = fixture(source("task"));
    const { args, emitted } = rename("task", "job");
    const control = path.join(root, "respelled.mjs");
    writeFileSync(control, source("job"));
    async function observe(file) {
      try {
        const { run } = await import(file);
        return [run.name, run()];
      } catch (error) {
        assert.equal(error, "observed");
        return "threw";
      }
    }
    assert.deepEqual(await observe(entry), trigger === "task" ? "threw" : ["task", 7]);
    const expected = await observe(control);
    assert.deepEqual(expected, trigger === "job" ? "threw" : ["job", 7]);
    if (expected === "threw") {
      const verdict = strictRefusal(args);
      assert.equal(verdict.reference?.end, "threw", verdict.reason);
    } else {
      assert.equal(certifyStartup(args).presentation, "common-display");
      assert.deepEqual(await observe(emitted), expected);
    }
  });
}

async function checkMixedWriters(source, invoke) {
  const { rename } = fixture(source);
  const control = rename("init", "setup");
  certifyStartup(control.args);
  const api = await import(control.emitted);
  assert.deepEqual([api.task.name, api.task()], ["task", 7]);
  invoke(api);
  assert.deepEqual([api.task.name, api.task()], ["task", 9]);
  assert.match(refuseFirstOperation(rename("task", "job").args).reason, /function body assigns.*task/);
}

// Checking just the first or last writer would miss one of these orders.
for (const [kind, other, invoke] of [
  ["generator", "function* later() { task = () => 9; }", (api) => api.later().next()],
  ["default", "function later(opts) { ({ run: task = () => 9 } = opts); }", (api) => api.later({})],
]) {
  for (const first of [true, false]) {
    test(`an opaque ${kind} assignment ${first ? "before" : "after"} the concrete writer blocks renaming`, async () => {
      const init = "function init() { task = () => 7; }";
      const writers = first ? [other, init] : [init, other];
      await checkMixedWriters(["let task;", ...writers, "init(); export { task, later };"].join("\n"), invoke);
    });
  }
}

test("an opaque writer inside the same initializer still blocks renaming", async () => {
  await checkMixedWriters(
    `let task;
     function init() {
       task = () => 7;
       return function* () { task = () => 9; };
     }
     const later = init();
     export { task, later };`,
    (api) => api.later().next()
  );
});
