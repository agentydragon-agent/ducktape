const scale = () => relay();
const relay = () => scale;
const alias = scale;
function mul(value) {
  const q = 99;
  function nested() {
    const spare = () => value;
    return spare();
  }
  return value * alias() + nested() + hidden;
}
function unrelated() {
  return spare();
}
const spare = () => 1;
const s = 1;
const r = s;
const q = r;
const hidden = q;
export { mul as result, unrelated };
