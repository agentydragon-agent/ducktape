import { execFileSync } from "node:child_process";
import path from "node:path";

execFileSync(process.env.PREPARED_CAPTURE_PLAN, [path.join(import.meta.dirname, "fixtures/cli/captures_startup")], {
  stdio: "inherit",
});
