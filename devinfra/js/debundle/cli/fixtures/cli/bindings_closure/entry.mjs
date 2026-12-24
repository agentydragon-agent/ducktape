const scale = () => relay();
const relay = () => scale;
const alias = scale;
function mul(value) {
  function nested() {
    const spare = () => value;
    return spare();
  }
  return value * alias() + nested();
}
function unrelated() {
  return spare();
}
const spare = () => 1;
export { mul as result, unrelated };
