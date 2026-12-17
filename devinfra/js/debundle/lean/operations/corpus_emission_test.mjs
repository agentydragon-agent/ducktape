import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { runSpec } from "./cli_fixture.mjs";

async function load(file) {
  return import(pathToFileURL(file).href);
}

test("Proxy construction preserves argument effects and defers handler lookup", async () => {
  const { entry, out } = runSpec("emission_proxy");
  const source = await load(entry);
  const emitted = await load(path.join(out, "entry.mjs"));
  const proxyModule = await load(path.join(out, "main/proxy.mjs"));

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
    const { entry, out } = runSpec(`emission_return_object_${placement}`);
    const source = await load(entry);
    const emitted = await load(path.join(out, "entry.mjs"));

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

test("a moved node:path import remains loadable by the Node consumer", async () => {
  const { entry, out } = runSpec("emission_node_builtin", { ecmascript: true });
  const source = await load(entry);
  const emitted = await load(path.join(out, "entry.mjs"));

  for (const api of [source, emitted]) {
    assert.equal(api.readBase(), "example");
    assert.equal(api.pathBase("/tmp/sample"), "sample");
  }
});

test("a reserved module export name keeps the same returned object identity", async () => {
  const { entry, out } = runSpec("emission_reserved_import");
  const source = await load(entry);
  const emitted = await load(path.join(out, "entry.mjs"));
  const implementation = await load(path.join(out, "main/implementation.mjs"));

  assert.equal(source.getImplementation().value, "impl-value");
  assert.equal(emitted.getImplementation(), implementation.default);
  assert.equal(implementation.default.value, "impl-value");
});

test("a use-site match keeps the decorator helper with its selected class layout", async () => {
  const { entry, out } = runSpec("emission_use_site");
  const source = await load(entry);
  const emitted = await load(path.join(out, "entry.mjs"));
  const model = await load(path.join(out, "main/model.mjs"));
  const helper = await load(path.join(out, "main/decorate_helper.mjs"));

  assert.equal(emitted.Greeting, model.Greeting);
  assert.equal(typeof helper.decorateMember, "function");
  for (const api of [source, emitted]) {
    assert.equal(new api.Greeting().greet(), "hi!");
  }
});

test("per_atomic_group remains a strict refusal until its ownership model is supported", async () => {
  // The legacy corpus accepts this leading-import layout. Once selector
  // resolution proves generated groups, replace this refusal with an assertion
  // that the emitted write.mjs exports result === source.result (41).
  const { entry, out, verdict } = runSpec("emission_per_atomic_group", {
    entry: "write.mjs",
    ecmascript: true,
    expected: 1,
  });
  const source = await load(entry);

  assert.equal(source.result, 41);
  assert.equal(verdict.status, "rejected");
  assert.match(verdict.reason, /per_atomic_group/);
  assert.equal(existsSync(out), false);
});

test("safe local shadowing survives an authored rename", async () => {
  const { entry, out } = runSpec("emission_rename_capture", {
    entry: "safe.mjs",
    config: "safe.yaml",
    flags: ["--renames=on"],
  });
  const source = await load(entry);
  const emitted = await load(path.join(out, "safe.mjs"));

  for (const api of [source, emitted]) {
    assert.equal(api.source_value, "A");
    assert.equal(api.read(), "undefined");
  }
});

test("a rename cannot capture a sibling binding", async () => {
  const { entry, out, verdict } = runSpec("emission_rename_capture", {
    entry: "collision.mjs",
    config: "collision.yaml",
    flags: ["--renames=on"],
    expected: 1,
  });
  const source = await load(entry);

  assert.deepEqual([source.origin_name, source.sibling_name], ["A", "R"]);
  assert.equal(verdict.status, "rejected");
  assert.match(verdict.reason, /sibling_name/);
  assert.equal(existsSync(out), false);
});

for (const placement of ["chunk", "module"]) {
  test(`a rename cannot capture a nested parameter in ${placement} placement`, async () => {
    const { entry, out, verdict } = runSpec(`emission_rename_nested_${placement}`, {
      flags: ["--renames=on"],
      expected: 1,
    });
    const source = await load(entry);

    assert.equal(source.read("B"), "AB");
    assert.equal(verdict.status, "rejected");
    assert.match(verdict.reason, /taken_name/);
    assert.equal(existsSync(out), false);
  });
}

test("a shadowed parameter remains safe when its outer binding is renamed", async () => {
  const { entry, out } = runSpec("emission_rename_shadowed_parameter", {
    flags: ["--renames=on"],
  });
  const source = await load(entry);
  const emitted = await load(path.join(out, "entry.mjs"));

  for (const api of [source, emitted]) {
    assert.equal(api.source_value, "A");
    assert.equal(api.read("B"), "B");
  }
});
