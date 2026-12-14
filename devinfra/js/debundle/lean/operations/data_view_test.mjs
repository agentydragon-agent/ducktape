import assert from "node:assert/strict";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";
import { certifyMove, stageMove, strictRefusal } from "./check_move.mjs";

test("distinct views share a fixed buffer, including later writes in both directions", () => {
  const buffer = new ArrayBuffer(5);
  const view = new DataView(buffer, 1, 3);
  const alias = new DataView(buffer, 1, 3);
  const bytes = new Uint8Array(buffer);
  assert.notEqual(view, alias);
  assert.equal(view.buffer, buffer);
  assert.equal(alias.buffer, buffer);
  assert.equal(view.byteOffset, 1);
  assert.equal(view.byteLength, 3);
  assert.equal(new DataView(buffer, 2, undefined).byteLength, 3);
  assert.equal(Object.getPrototypeOf(view), DataView.prototype);
  assert.equal(view.constructor, DataView);
  assert.ok(ArrayBuffer.isView(view));
  assert.equal(Object.prototype.toString.call(view), "[object DataView]");
  bytes[2] = 41;
  assert.equal(view.getUint8(1), 41);
  assert.equal(alias.setUint8(1, 258), undefined);
  assert.equal(view.getUint8(1), 2);
  assert.deepEqual([...bytes], [0, 0, 2, 0, 0]);
  bytes[2] = 91;
  assert.equal(alias.getUint8(1), 91);
});

test("offset is converted and checked before length; rejected writes leave neighbors untouched", () => {
  const buffer = new ArrayBuffer(4);
  const effects = [];
  const index = (label, value) => ({ valueOf: () => (effects.push(label), value) });
  const view = new DataView(buffer, index("offset", 1.9), index("length", 2.9));
  assert.deepEqual([view.byteOffset, view.byteLength], [1, 2]);
  assert.throws(() => new DataView(buffer, index("outside", 5), index("skipped", 1)), RangeError);
  assert.deepEqual(effects, ["offset", "length", "outside"]);
  assert.throws(() => new DataView(buffer, 1, 4), RangeError);
  assert.throws(() => new DataView(buffer, -1), RangeError);
  const empty = new DataView(buffer, 4);
  assert.equal(empty.byteLength, 0);
  assert.throws(() => empty.getUint8(0), RangeError);
  assert.throws(() => view.setUint8(2, index("byte", 42)), RangeError);
  assert.equal(effects.at(-1), "byte");
  assert.equal(new Uint8Array(buffer)[3], 0);
});

test("prototype lookalikes, proxies and detached buffers cannot supply bytes", () => {
  const buffer = new ArrayBuffer(2);
  const view = new DataView(buffer);
  const offset = Object.getOwnPropertyDescriptor(DataView.prototype, "byteOffset").get;
  for (const receiver of [Object.create(DataView.prototype), new Uint8Array(buffer), new Proxy(view, {})]) {
    assert.throws(() => view.getUint8.call(receiver, 0), TypeError);
    assert.throws(() => offset.call(receiver), TypeError);
  }
  assert.throws(() => new DataView(new Proxy(buffer, {})), TypeError);
  structuredClone(buffer, { transfer: [buffer] });
  assert.equal(view.buffer, buffer);
  assert.throws(() => view.byteLength, TypeError);
  assert.throws(() => view.getUint8(0), TypeError);
  assert.throws(() => new DataView(buffer), TypeError);
});

test("strict startup refuses an unmeasured DataView binding", () => {
  const { entry, operation, out } = stageMove("export const ctor = DataView;", [0]);
  const verdict = strictRefusal(["--host-promise", "ecmascript", entry, operation, out]);
  assert.equal(verdict.reference.end, "stopped");
  assert.equal(verdict.reference.reason, "unsupported host reference DataView");
});

test("a local binding can move without assuming a host constructor", async () => {
  const { entry, operation, out } = stageMove("const DataView = 7; export const result = DataView;", [0]);
  certifyMove(entry, operation, out);
  const api = await import(pathToFileURL(path.join(out, "entry.mjs")));
  assert.equal(api.result, 7);
});
