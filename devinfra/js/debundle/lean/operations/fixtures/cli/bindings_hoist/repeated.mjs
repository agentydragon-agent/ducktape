var value = "first";
var value = "second";
if (true) {
  var shared = "first";
}
if (true) {
  var shared = "second";
}
const eager = value;
function lazy() {
  return shared;
}
export { eager, lazy };
