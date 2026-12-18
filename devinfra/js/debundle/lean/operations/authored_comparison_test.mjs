import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { pathToFileURL } from "node:url";

test("compare both fixed attempts and one plain receipt for the same capture", async () => {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "comparison-"));
  const dir = path.join(root, "input");
  cpSync(path.join(import.meta.dirname, "fixtures/cli/scalar_authored"), dir, { recursive: true, dereference: true });
  const selected = path.join(dir, "main.js");
  const before = readFileSync(selected, "utf8");
  const stale = path.join(root, "stale.js");
  writeFileSync(stale, before + "// same result\n");
  const check = (name, reference, fuel, startup, receipt) => {
    const out = path.join(root, name);
    mkdirSync(out);
    const text = execFileSync(process.env.AUTHORED_COMPARISON, [dir, out, reference, String(fuel)], {
      encoding: "utf8",
    });
    const lines = text.trim().split("\n");
    for (const flag of [false, true]) {
      const why = "inference needs one source and no declared import lists";
      assert.ok(lines.includes(`plan retain=${flag} old=${why} new=${why} tree=none`), text);
      assert.ok(
        lines.some((line) => line.startsWith(`plan retain=${flag} old=main.mjs: imports: missing `)),
        text
      );
      assert.ok(
        lines.includes(`fixed retain=${flag} old=all-outcomes scalar=all-outcomes startup=${startup} fuel=${fuel}`),
        text
      );
    }
    assert.ok(lines.includes(`receipt retain=false ${receipt}`), text);
    assert.equal(existsSync(path.join(out, "emitted")), receipt === "result=14.000000");
    return path.join(out, "emitted/main.mjs");
  };
  const entry = check("baseline", selected, 128, "14.000000/jobs=0", "result=14.000000");
  assert.equal((await import(pathToFileURL(entry))).result, 14);
  check("short", selected, 1, "fuel", "refused=machine evaluation exhausted");
  check("stale", stale, 128, "14.000000/jobs=0", "refused=captured bytes differ from selected source");
  check("stale-short", stale, 1, "fuel", "refused=captured bytes differ from selected source");
  assert.match(before, /a = 2/);
  writeFileSync(selected, before.replace("a = 2", "a = 5"));
  check("changed", selected, 128, "17.000000/jobs=0", "refused=unexpected live result");
});
