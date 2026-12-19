import { execFileSync } from "node:child_process";
import path from "node:path";

execFileSync(process.env.REACHED_CALL, [path.join(import.meta.dirname, "fixtures/cli/captures_startup")], {
  stdio: "inherit",
});
