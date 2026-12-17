import assert from "node:assert/strict";
import { test } from "node:test";
import { runSpec } from "./cli_fixture.mjs";

test("Proxy construction preserves argument effects and defers handler lookup", async () => {
  const { entry, importOutput } = runSpec("emission_proxy", { ecmascript: true });
  const source = await import(entry);
  const emitted = await importOutput();
  const proxyModule = await importOutput("main/proxy.mjs");

  for (const api of [source, emitted]) {
    assert.equal(api.constructed, "target-key,handler-key");
    assert.notEqual(api.proxy, api.target);
    assert.equal(api.read(), 3);
    assert.equal(api.events(), "target-key,handler-key,lookup:get,trap:value");
  }
  assert.equal(emitted.proxy, proxyModule.proxy);
});

for (const placement of ["local", "residual", "sibling"]) {
  test(`returned object properties keep their binding through ${placement} placement`, async () => {
    const { entry, importOutput } = runSpec("emission_return_object", { config: `${placement}.yaml` });
    const source = await import(entry);
    const emitted = await importOutput();

    const owner = { local: "result", residual: "residual", sibling: "provider" }[placement];
    assert.equal((await importOutput(`main/${owner}.mjs`)).label, emitted.label);
    assert.equal((await importOutput("main/result.mjs")).makeResult, emitted.makeResult);
    for (const api of [source, emitted]) {
      const first = api.makeResult();
      const second = api.makeResult();
      assert.deepEqual(Object.keys(first), ["label"]);
      assert.equal(first.label, "foo");
      assert.equal(first.label, api.readLabel());
      assert.notEqual(first, second);
    }
  });
}

test("node:path is outside the relative module graph", async () => {
  const { entry, verdict } = runSpec("emission_node_builtin", { expected: 1 });
  const source = await import(entry);
  assert.equal(source.readBase(), "example");
  assert.equal(source.pathBase("/tmp/sample"), "sample");
  assert.match(verdict.reason, /expected a relative module request/);
});

test("a reserved module export name keeps the same returned object identity", async () => {
  const { entry, importOutput } = runSpec("emission_reserved_import");
  const source = await import(entry);
  const emitted = await importOutput();
  const implementation = await importOutput("main/implementation.mjs");

  assert.equal(source.getImplementation().value, "impl-value");
  assert.equal(emitted.getImplementation(), implementation.default);
  assert.equal(implementation.default.value, "impl-value");
});

test("a use-site match keeps the decorator helper with its selected class layout", async () => {
  const { entry, importOutput } = runSpec("emission_use_site");
  const source = await import(entry);
  const emitted = await importOutput();
  const model = await importOutput("main/model.mjs");
  const helper = await importOutput("main/decorate_helper.mjs");

  assert.equal(emitted.Greeting, model.Greeting);
  assert.equal(typeof helper.decorateMember, "function");
  for (const api of [source, emitted]) {
    assert.equal(new api.Greeting().greet(), "hi!");
  }
});

test("per_atomic_group remains a strict refusal until its ownership model is supported", async () => {
  // The legacy corpus accepts this leading-import layout. Keep that success as
  // a TODO until selector resolution can prove the generated atomic groups.
  const { entry, verdict } = runSpec("emission_per_atomic_group", {
    entry: "write.mjs",
    ecmascript: true,
    expected: 1,
  });
  const source = await import(entry);

  assert.equal(source.result, 41);
  assert.match(verdict.reason, /per_atomic_group/);
});

// An accepted split alone does not show that a rename ran. Observe the
// chosen spelling in the report and in the generated module.
for (const [entry, result] of [
  ["safe.mjs", "undefined"],
  ["parameter.mjs", "B"],
]) {
  test(`the shadowing local in ${entry} permits the outer rename`, async () => {
    const {
      entry: original,
      importOutput,
      verdict,
    } = runSpec("emission_rename_capture", {
      entry,
      config: "safe.yaml",
      flags: ["--renames=on"],
    });
    assert.deepEqual(
      verdict.renames.map(({ binding, to }) => [binding, to]),
      [["source_value", "taken_name"]]
    );
    assert.equal((await importOutput("main/value.mjs")).taken_name, "A");
    for (const api of [await import(original), await importOutput()]) {
      assert.equal(api.source_value, "A");
      assert.equal(api.read("B"), result);
    }
  });
}

test("a reference to the outer binding would be captured by the parameter", async () => {
  const { entry, verdict } = runSpec("emission_rename_capture", {
    entry: "capture.mjs",
    config: "safe.yaml",
    flags: ["--renames=on"],
    expected: 1,
  });
  assert.equal((await import(entry)).read("B"), "AB");
  assert.match(verdict.reason, /`taken_name` already names/);
});

test("a rename cannot capture a sibling binding", async () => {
  const { entry, verdict } = runSpec("emission_rename_capture", {
    entry: "collision.mjs",
    config: "collision.yaml",
    flags: ["--renames=on"],
    expected: 1,
  });
  const source = await import(entry);

  assert.deepEqual([source.origin_name, source.sibling_name], ["A", "R"]);
  assert.match(verdict.reason, /`sibling_name` already names/);
});
