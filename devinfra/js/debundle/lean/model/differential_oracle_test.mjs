import assert from "node:assert/strict";
import { checkCompletion } from "./differential_oracle.mjs";

const node = { end: "normal", out: ["before", "after"], detail: "" };
const job = { label: "named", node, result: node };
checkCompletion(job);
const stop = { detail: "unsupported host reference JSON.stringify", region: 2, left: 0, out: ["before"] };
const stopped = { ...job, expectEnd: "unknown", result: { ...stop, end: "unknown" }, expectedStop: stop };
checkCompletion(stopped);

for (const result of [
  stopped.result,
  { ...stopped.result, out: [] },
  { ...node, end: "throw" },
  { ...node, out: ["before"] },
]) {
  assert.throws(() => checkCompletion({ ...job, result }), /named/);
}
for (const mutation of [{ region: 1 }, { left: 1 }, { detail: "other" }, { out: [] }, { out: ["wrong"] }, node]) {
  assert.throws(() => checkCompletion({ ...stopped, result: { ...stopped.result, ...mutation } }), /named/);
}
assert.throws(() => checkCompletion({ ...stopped, expectedStop: undefined }), /missing boundary/);
