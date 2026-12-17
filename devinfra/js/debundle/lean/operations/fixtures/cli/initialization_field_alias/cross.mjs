import { field } from "./field.mjs";
var Bounds = class Local {};
field(Bounds, "cache", 42);
var Alias = Bounds;
export { Alias, Bounds };
