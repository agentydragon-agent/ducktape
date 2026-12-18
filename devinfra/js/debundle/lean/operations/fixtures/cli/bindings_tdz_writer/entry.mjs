let hits = 0;
function rhs() {
  hits++;
  return 3;
}
function write() {
  target = rhs();
}
let caught;
try {
  write();
} catch (error) {
  caught = error;
}
const target = 1;
export { caught, hits, target, write };
