import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { cpSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

const root = path.join(process.env.TEST_TMPDIR, "retained-reply-emitted");
execFileSync(process.env.GRAPH_RETAINED_REPLY_EMITTER, [root], { stdio: "inherit" });
const model = JSON.parse(readFileSync(path.join(root, "observations.json"), "utf8"));

async function observe(tree, throwMiddle) {
  const directory = mkdtempSync(path.join(process.env.TEST_TMPDIR, "reply-realm-"));
  const source = path.join(root, tree);
  cpSync(source, directory, { recursive: true });
  const history = [];
  globalThis.record = (value) => history.push(`argument:${value}`);
  globalThis.first = (callback) => {
    history.push("first");
    try {
      callback(true);
    } catch (error) {
      assert.equal(error.name, "ReferenceError");
      history.push("first-callback-threw");
    }
    return true;
  };
  globalThis.middle = (callback) => {
    history.push("middle");
    try {
      callback(true);
    } catch (error) {
      assert.equal(error.name, "ReferenceError");
      history.push("middle-callback-threw");
      if (throwMiddle) throw new Error("middle failed");
    }
    return true;
  };
  globalThis.last = (value) => {
    history.push(`last:${value}`);
    return value;
  };
  let namespace;
  let error;
  try {
    namespace = await import(pathToFileURL(path.join(directory, "entry.mjs")).href);
  } catch (caught) {
    error = caught;
  } finally {
    delete globalThis.record;
    delete globalThis.first;
    delete globalThis.middle;
    delete globalThis.last;
    rmSync(directory, { recursive: true, force: true });
  }
  if (throwMiddle) {
    assert.equal(error?.message, "middle failed");
  } else if (error) {
    throw error;
  }
  return { history, namespace, error };
}

test("printed finite-reply graph matches checked source observations", async () => {
  for (const tree of ["original", "emitted"]) {
    const normal = await observe(tree, false);
    assert.deepEqual(normal.history, model.normalHistory, `${tree}: normal request history`);
    assert.deepEqual(
      {
        firstState: normal.namespace.firstState,
        argument: normal.namespace.argument,
        lastResult: normal.namespace.lastResult,
        finalArgument: normal.namespace.finalArgument,
      },
      model.normalExports,
      `${tree}: normal live cells and result`
    );

    const throwing = await observe(tree, true);
    assert.deepEqual(throwing.history, model.throwHistory, `${tree}: throwing request history`);
    assert.equal(model.throwArgumentMutation, true);
    assert.ok(throwing.history.includes("argument:true"), `${tree}: mutation before the throw`);
    assert.equal(model.throwLastResultInitialized, false);
    assert.equal(model.throwReachedLastRequest, false);
    assert.ok(!throwing.history.some((event) => event.startsWith("last:")), `${tree}: skipped suffix call`);
  }
});
