const letters = "abc";
const table = {};
function register(target, key, value) {
  target[key] = value;
}
for (var index = 0; index < letters.length; index++) {
  var letter = letters[index];
  register(table, letter, "ABC"[index]);
}
function advance() {
  index++;
}
export { advance, index, letter, table };
