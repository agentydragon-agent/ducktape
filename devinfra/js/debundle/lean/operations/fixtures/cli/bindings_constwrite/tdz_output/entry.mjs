import { write } from "./writer.mjs";
write.calls = 0;
let caught;
try {
  write();
} catch (error) {
  caught = error;
}
const initial = 1;
export { initial, write, caught };
