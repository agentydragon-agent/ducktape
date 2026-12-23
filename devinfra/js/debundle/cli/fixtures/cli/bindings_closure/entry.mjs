const scale = () => relay();
const relay = () => scale;
function mul(value) {
  return value * scale();
}
function unrelated() {
  return 1;
}
export { mul as result, unrelated };
