import { execFileSync } from "node:child_process";
import { appendFileSync, cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";

// Add a second disjoint peer to the same physical marker module. Keep the
// original checked selectors/import orders for both proposed placements.
const fixture = path.join(import.meta.dirname, "fixtures/cli/captures_startup");
const extended = mkdtempSync(path.join(os.tmpdir(), "extended-captures-"));
try {
  cpSync(fixture, extended, { recursive: true, dereference: true });
  for (const entry of ["capture.mjs", "constant.mjs", "write.mjs"]) {
    const file = path.join(extended, entry);
    writeFileSync(file, readFileSync(file, "utf8").replace("const marker =", "const peer = 9;\nconst marker ="));
  }
  appendFileSync(path.join(extended, "modules/marker.yaml"), "  - selector: { binding: { name: peer } }\n");
  execFileSync(process.env.REACHED_INTERVAL, [fixture, extended], { stdio: "inherit" });
} finally {
  rmSync(extended, { recursive: true, force: true });
}
