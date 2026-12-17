try {
  var Math = { PI: "primary" };
} catch {
  Math = { PI: "fallback" };
}
function replace(value) {
  Math.PI = value;
}
const eager = Math.PI + "-read";
function lazy() {
  return Math.PI;
}
export { replace, eager, lazy };
