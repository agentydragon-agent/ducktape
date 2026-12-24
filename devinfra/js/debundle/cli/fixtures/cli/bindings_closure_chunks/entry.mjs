import { reader as sideReader } from "./side.mjs";
const seed = () => relay();
const relay = () => seed;
const alias = seed;
function reader() {
  function nested() {
    const seed = () => 1;
    return seed();
  }
  return alias() + nested();
}
export { reader, sideReader };
