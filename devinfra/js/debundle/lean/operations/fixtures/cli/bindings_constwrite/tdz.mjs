function write() {
  initial = (write.calls++, 3);
}
write.calls = 0;
let caught;
try {
  write();
} catch (error) {
  caught = error;
}
const initial = 1;
export { initial, write, caught };
