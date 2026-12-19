import assert from "node:assert/strict";
import { mkdtempSync } from "node:fs";
import path from "node:path";
import { checkLoadedOwners } from "./replay.mjs";
import { replayD3Shape } from "./d3_shape.mjs";

const output = mkdtempSync(path.join(process.env.TEST_TMPDIR, "d3-min-"));
const { verdict, graph } = await replayD3Shape(output);
assert.equal(verdict.status, "accepted", verdict.reason);
checkLoadedOwners(verdict, graph, 52);
