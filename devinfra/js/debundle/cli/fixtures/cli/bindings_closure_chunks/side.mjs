const seed = () => relay();
const relay = () => seed;
const alias = seed;
function reader() {
  function nested() {
    const seed = () => 2;
    return seed();
  }
  return alias() + nested();
}
export { reader };
