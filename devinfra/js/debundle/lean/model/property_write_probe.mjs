import { dump } from "../frontend/parser.mjs";
import { execFileSync } from "node:child_process";
import { writeFileSync } from "node:fs";
import vm from "node:vm";
import path from "node:path";

const cases = {
  inherited:
    'const target={x:1}; const receiver={}; console.log(Reflect.set(target,"x",2,receiver),target.x,receiver.x);',
  locked:
    'const receiver={}; Object.defineProperty(receiver,"x",{value:8,writable:false}); console.log(Reflect.set({x:1},"x",2,receiver),receiver.x);',
  setter:
    'let calls=0; const r={}; const marker={}; const t={set x(v){calls++;console.log(this===r,v);throw marker;}}; try {Reflect.set(t,"x",2,r);}catch(e){console.log(e===marker,calls);}',
  falseTrap:
    'let calls=0; const p=new Proxy({},{set(){calls++;return false;}}); console.log(Reflect.set(p,"x",1),calls);',
  strictTrap:
    "let calls=0; const p=new Proxy({},{set(){calls++;return false;}}); try {p.x=1;} catch(e){console.log(e instanceof TypeError,calls);}",
  strictSetter:
    "let calls=0; const marker={}; const t={set x(v){calls++;throw marker;}}; try{t.x=2;}catch(e){console.log(e===marker,calls);}",
  strictData: "const t={x:1}; const child=Object.create(t); child.x=2; console.log(t.x,child.x);",
};
for (const [name, body] of Object.entries(cases)) {
  const source = '"use strict";' + body;
  const output = [];
  vm.runInNewContext(source, { console: { log: (...args) => output.push(args.join(" ")) } });
  const file = path.join(process.env.TEST_TMPDIR, "source.jsonl");
  writeFileSync(
    file,
    JSON.stringify({
      ...dump(source, { includeOpaqueCaptures: true }),
      hostBindings: ["Reflect", "Proxy", "TypeError"],
      hostMembers: [["Reflect", "set"]],
    }) + "\n"
  );
  const model = JSON.parse(execFileSync(process.env.COREJS, ["--ast", file], { encoding: "utf8" }));
  console.log(name, JSON.stringify({ node: output, model: { out: model.out, end: model.end, detail: model.detail } }));
}
