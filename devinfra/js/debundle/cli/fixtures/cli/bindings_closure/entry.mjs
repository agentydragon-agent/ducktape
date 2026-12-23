const scale = () => relay();
const relay = () => scale;
function mul(value) {
  return value * scale();
}
export { mul as result };
