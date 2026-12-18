const initial = 1;
function write() {
  initial = (write.calls++, 3);
}
write.calls = 0;
export { initial, write };
