import { execFileSync } from "node:child_process";

export function parseFile(file) {
  return JSON.parse(
    execFileSync(process.env.NATIVE_JS, ["parse", file], { encoding: "utf8", maxBuffer: 16 * 1024 * 1024 })
  );
}
