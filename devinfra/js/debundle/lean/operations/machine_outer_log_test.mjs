import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";

for (const fail of [false, true]) {
  const source = `
    function invoke(fn) { return fn(); }
    export var live;
    async function mark() { live = 4; await 0; live = 9; }
    function use(flag) { if (flag) throw live; return live; }
    const first = invoke(mark);
    const flag = ${fail};
    export const result = use(flag);
  `;
  const machine = JSON.parse(execFileSync(process.env.OUTER_LOG_RUNNER, [source], { encoding: "utf8" }));
  const actual = await import(`data:text/javascript,${encodeURIComponent(source)}`).then(
    ({ result, live }) => [result, live],
    (error) => [error]
  );
  assert.deepEqual(actual, fail ? [4] : [4, 9]);
  assert.deepEqual(machine, actual);
}
