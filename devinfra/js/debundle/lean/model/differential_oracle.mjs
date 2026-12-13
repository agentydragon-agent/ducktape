import assert from "node:assert/strict";

// Only deliberately sliced generator jobs may encounter an unplanned boundary.
export function checkStop({ label, result, node, expectedStop }) {
  const { detail, out, region, left } = result;
  assert.equal(result.end, "unknown", label);
  assert(detail && !/^(model|world):/.test(detail), `${label}: invalid stop: ${detail}`);
  assert(Number.isInteger(region) && region > 0, `${label}: missing stop position`);
  assert(out.length > 0, `${label}: stopped without progress at ${region}: ${detail}`);
  assert.deepEqual(out, node.out.slice(0, out.length), `${label}: differs before stop at ${region}: ${detail}`);
  if (expectedStop) {
    assert.deepEqual({ detail, region, left, out }, expectedStop, `${label}: wrong replay boundary`);
  }
}

export function checkCompletion(job) {
  const { label, result, node, expectEnd, expectedStop } = job;
  if (expectEnd === "unknown") {
    assert(expectedStop, `${label}: missing boundary`);
    checkStop(job);
    return;
  }
  assert(!expectedStop, `${label}: unexpected boundary specification`);
  assert(["normal", "throw"].includes(result.end), `${label}: ${result.end}: ${result.detail}`);
  if (expectEnd != null) assert.equal(result.end, expectEnd, label);
  assert.equal(result.end, node.end, label);
  assert.equal(result.detail, node.detail, label);
  assert.deepEqual(result.out, node.out, label);
}
