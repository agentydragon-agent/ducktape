throw "interrupted";
const hidden = true;
export function read() {
  if (hidden) throw "interrupted";
}
