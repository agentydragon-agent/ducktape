import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { build, version } from "esbuild";

const manifest = fileURLToPath(import.meta.resolve("yaml/package.json"));
assert.equal(JSON.parse(readFileSync(manifest, "utf8")).version, "2.9.1");
assert.equal(version, "0.28.2");

// The complete ESM entry includes both the named exports and the default namespace.
const { outputFiles } = await build({
  absWorkingDir: path.dirname(manifest),
  entryPoints: ["./browser/index.js"],
  bundle: true,
  minify: true,
  format: "esm",
  platform: "neutral",
  target: "es2022",
  write: false,
});
writeFileSync(process.argv[2], outputFiles[0].contents);
