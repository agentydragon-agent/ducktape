import { initial } from "./entry.mjs";
export function write() {
  initial = (write.calls++, 3);
}
