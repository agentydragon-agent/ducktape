export const events = [];
let shouldThrow = false;

export function setThrowing(value) {
  shouldThrow = value;
}

export function notify() {
  events.push("notify");
}

export function finish(tag) {
  events.push(`finish:${tag}`);
}

export class TextDecoder {
  constructor(label) {
    events.push(`decoder:${label}`);
    if (shouldThrow) throw { marker: "decoder failure" };
  }
}
