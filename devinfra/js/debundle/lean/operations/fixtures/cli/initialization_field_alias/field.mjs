const define = Object.defineProperty;
const writeField = (target, key, value) =>
  key in target
    ? define(target, key, { value, writable: true, enumerable: true, configurable: true })
    : (target[key] = value);
const field = (target, key, value) => (writeField(target, key, value), value);
export { field };
