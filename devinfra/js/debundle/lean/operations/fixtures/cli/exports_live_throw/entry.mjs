let count = 0;
function writeThenThrow(value) {
  count = value;
  throw 7;
}
const snapshot = count;
function read() {
  return count;
}
export { count, count as alias, snapshot, writeThenThrow, read };
