// The former stand-in path could leave these unsupported BigInt literals opaque.
const factor = 2n;
export const total = Number(3n * factor);
export function describe(value) {
  return `total ${value}`;
}
