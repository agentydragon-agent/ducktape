const width = 6;
const height = 7;
const area = (scale) => width * height * scale;
const label = "area";
function describe() {
  return label + ": " + area(1);
}
export { describe };
