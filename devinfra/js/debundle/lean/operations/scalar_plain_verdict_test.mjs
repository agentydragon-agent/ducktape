import { execFileSync } from "node:child_process";
import path from "node:path";
import { test } from "node:test";

test("the legacy plain attempt on the authored split reaches all-outcomes", () => {
  execFileSync(process.env.PLAIN_VERDICT, [path.join(import.meta.dirname, "fixtures/cli/scalar_authored")], {
    stdio: "inherit",
  });
});
