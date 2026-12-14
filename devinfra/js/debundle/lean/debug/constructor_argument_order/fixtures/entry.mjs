export const log = { order: "" };

function Box(value) {
  log.order += "C";
  this.value = value;
  this.previous = item;
}

function select() {
  log.order += "S";
  return Box;
}

function sample() {
  log.order += "A";
  return log.order;
}

export var item = new (select())(sample());
export const observed = (log.order += "R");
