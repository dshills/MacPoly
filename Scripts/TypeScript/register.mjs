// Lets a script anywhere write: import { run } from "macpoly"
import { registerHooks } from "node:module";

const library = new URL("./macpoly.ts", import.meta.url).href;
registerHooks({
  resolve: (name, context, next) => (name === "macpoly" ? { url: library, shortCircuit: true } : next(name, context)),
});
