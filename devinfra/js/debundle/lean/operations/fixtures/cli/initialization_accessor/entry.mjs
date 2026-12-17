function readValue() {
  return state.value;
}
var state = { value: "before" };
const before = readValue();
let calls = 0;
if (true) {
  var state = {
    get value() {
      calls++;
      return "after";
    },
  };
}
const after = readValue();
export { before, after, calls };
