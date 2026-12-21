import { readFile, writeFile } from "node:fs/promises";
import { PGlite } from "@electric-sql/pglite";
import { pgDump } from "@electric-sql/pglite-tools/pg_dump";

const [, , output, baseline] = process.argv;
const sql = await readFile(baseline, "utf8");
if (/^-- \+goose Down/m.test(sql)) throw new Error("expected forward-only baseline");

async function schema() {
  const pg = new PGlite();
  try {
    await pg.exec(
      "CREATE TEMP TABLE egress_goose_version(version_id bigint, is_applied boolean); INSERT INTO egress_goose_version VALUES (0,true)"
    );
    await pg.exec(sql);
    const dump = await pgDump({ pg, args: ["--schema-only", "--schema=public", "--no-owner", "--no-acl"] });
    return (await dump.text()).replace(/^\\(?:un)?restrict .*$/gm, "");
  } finally {
    await pg.close();
  }
}
console.time("schema");
const result = await schema();
console.timeEnd("schema");
if (result !== (await schema())) throw new Error("non-reproducible schema");
await writeFile(output, result);
