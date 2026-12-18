import assert from "node:assert/strict";
import { mkdtempSync, readFileSync } from "node:fs";
import path from "node:path";
import { replay } from "../operations_ladder/replay.mjs";

function consume(api) {
  const config = api.parse("port: 80\nfeatures: [true, false]\n");
  const text = api.stringify(config);
  return {
    exports: Object.keys(api),
    parsed: JSON.stringify(config),
    text,
    roundTrip: JSON.stringify(api.default.parse(text)),
  };
}

const output = mkdtempSync(path.join(process.env.TEST_TMPDIR, "yaml-"));
const { verdict } = await replay(
  output,
  "yaml",
  readFileSync(process.argv[2], "utf8"),
  "c63ef1b6ffb75c99c50206a440339617d53ead07f3d59e1f3bacdce30c5de392",
  consume,
  import.meta.dirname
);
assert.equal(verdict.status, "accepted", verdict.reason);
