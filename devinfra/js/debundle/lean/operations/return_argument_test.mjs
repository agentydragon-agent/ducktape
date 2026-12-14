import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import path from "node:path";
import { pathToFileURL } from "node:url";

const spelling = "function () { /* live */ return value; }";
for (const [control, expected] of [
  ["normal", "L" + spelling + spelling + "R|psf"],
  ["missing", "missing"],
  ["early", "p"],
  ["late", "ps"],
]) {
  const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, control));
  const source = `
    function marker() {}
    function make(value){ return ${spelling}; }
    export const selected = make(7);
    export const other = make(9);
    export let events = "";
    function prefix(){events += "p"; ${control === "early" ? "throw events;" : ""} return "L";}
    function suffix(){events += "s"; ${control === "late" ? "throw events;" : ""} return "R";}
    function finish(a,b,c){events += "f"; return a+b+c;}
    function again(a,b,c){return finish(a+b, selected + "", c);}
    function present(x){return again(prefix(), x + "", suffix());}
    export const result = present(${control === "missing" || control === "early" ? "marker" : "selected"});
  `;
  writeFileSync(path.join(root, "entry.mjs"), source);
  execFileSync(process.env.RETURN_ARGUMENT_RUNNER, [root, control], { stdio: "inherit" });
  assert.equal(readFileSync(path.join(root, "result"), "utf8"), expected);
  assert.equal(existsSync(path.join(root, "split")), control === "normal");
  if (control === "missing") continue;
  for (const dir of control === "normal" ? ["", "split"] : [""]) {
    const loaded = import(pathToFileURL(path.join(root, dir, "entry.mjs")).href);
    if (control !== "normal") {
      await assert.rejects(loaded, (error) => error === expected);
      continue;
    }
    const mod = await loaded;
    assert.equal(mod.result + "|" + mod.events, expected);
    assert.notEqual(mod.selected, mod.other);
    assert.deepEqual([mod.selected(), mod.other()], [7, 9]);
    assert.equal(String(mod.selected), spelling);
  }
}

const root = mkdtempSync(path.join(process.env.TEST_TMPDIR, "swap"));
writeFileSync(
  path.join(root, "entry.mjs"),
  `
  function marker() {}
  function make(value){ return ${spelling}; }
  export const selected = make(7);
  export const other = make(9);
  export let active = selected;
  export let events = "";
  function change(){ events += "p"; active = other; return active(); }
  function restore(){ events += "s"; active = selected; return active(); }
  function finish(a,b,c){ events += "f"; return a+b+c; }
  function again(a,b,c){ return finish(a+b, active + "", c); }
  function start(){ return again(change(), active + "", restore()); }
  export const result = start();
`
);
execFileSync(process.env.RETURN_ARGUMENT_RUNNER, [root, "swap"], { stdio: "inherit" });
const expected = readFileSync(path.join(root, "result"), "utf8");
for (const dir of ["", "split"]) {
  const mod = await import(pathToFileURL(path.join(root, dir, "entry.mjs")).href);
  assert.equal(mod.active, mod.selected);
  assert.notEqual(mod.selected, mod.other);
  assert.equal(mod.result, "9" + spelling + spelling + "7");
  assert.equal(mod.result + "|" + mod.events, expected);
}

const aliasRoot = mkdtempSync(path.join(process.env.TEST_TMPDIR, "alias"));
writeFileSync(
  path.join(aliasRoot, "entry.mjs"),
  `
  function marker() {}
  function make(value){ return ${spelling}; }
  const alias = make;
  export const direct = make(7);
  export const viaAlias = alias(7);
`
);
execFileSync(process.env.RETURN_ARGUMENT_RUNNER, [aliasRoot, "alias"], { stdio: "inherit" });
for (const dir of ["", "split"]) {
  const mod = await import(pathToFileURL(path.join(aliasRoot, dir, "entry.mjs")).href);
  assert.notEqual(mod.direct, mod.viaAlias);
  assert.deepEqual([mod.direct(), mod.viaAlias()], [7, 7]);
  assert.equal(String(mod.viaAlias), spelling);
}

const inlineRoot = mkdtempSync(path.join(process.env.TEST_TMPDIR, "inline"));
const callback = "function (arg) { /* same spelling */ events += arg; throw events; }";
writeFileSync(
  path.join(inlineRoot, "entry.mjs"),
  `
  function marker() {}
  function show(value) { /* live */ return value.toString(); }
  export let events = "";
  function mark(label) { events += label; return label; }
  function select(left, first, second, right) { return show(first); }
  export const result = select(mark("p"), ${callback}, ${callback}, mark("s"));
`
);
execFileSync(process.env.RETURN_ARGUMENT_RUNNER, [inlineRoot, "inline"], { stdio: "inherit" });
const observed = readFileSync(path.join(inlineRoot, "result"), "utf8");
for (const dir of ["", "split"]) {
  const mod = await import(pathToFileURL(path.join(inlineRoot, dir, "entry.mjs")).href);
  assert.equal(mod.result, callback);
  assert.equal(mod.events, "ps");
  assert.equal(mod.result + "|" + mod.events, observed);
}
