import { sA, sB } from "./provider_module.mjs";
function makeConfig() {
  return { propKeyA: sA, propKeyB: sB };
}
console.log(makeConfig().propKeyA + ":" + makeConfig().propKeyB);
export { makeConfig };
