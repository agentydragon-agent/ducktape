// Smoke tests: call a bundle's exported API (or the entry module of a split of it) and print what it computed.
//
//   node smoke.mjs <lodash|acorn|semver|zod> <path to the module>
//
// Prints one line of JSON: {"ok":true,"value":…} or {"ok":false,"error":"<ErrorName>: <first line>"}.
// A split is behaving like the bundle when both print the same line.
import { pathToFileURL } from "node:url";

const tests = {
  lodash: ({ chunk, groupBy }) => ({
    chunks: chunk([1, 2, 3], 2),
    groups: groupBy([1, 2, 3], (n) => n % 2),
  }),
  acorn: ({ parse }) => {
    const program = parse("const x = 1 + 2", { ecmaVersion: 2022 });
    const { id, init } = program.body[0].declarations[0];
    return [id.name, init.left.value, init.operator, init.right.value];
  },
  semver: ({ semver }) => [semver.satisfies("1.2.3", "^1.0.0"), semver.satisfies("2.0.0", "^1.0.0")],
  zod: zodSmoke,
};

export function zodSmoke({ z }) {
  const schema = z.object({ name: z.string() });
  const registry = z.registry();
  const registeredSchema = z.string();
  registry.add(registeredSchema, { id: "smoke:string", title: "String" });
  const metadata = registry.get(registeredSchema);
  const wasRegistered = registry.has(registeredSchema);
  registry.remove(registeredSchema);
  const wasRemoved = !registry.has(registeredSchema) && registry.get(registeredSchema) === undefined;
  registry.add(registeredSchema, { title: "cleared" });
  registry.clear();
  const wasCleared = !registry.has(registeredSchema) && registry.get(registeredSchema) === undefined;
  return {
    parsed: schema.parse({ name: "sample" }),
    safeParseSuccess: schema.safeParse({ name: 1 }).success,
    registry: {
      wasRegistered,
      metadata: { id: metadata.id, title: metadata.title },
      wasRemoved,
      wasCleared,
      sharedGlobal: z.globalRegistry === z.core.globalRegistry,
    },
  };
}

export async function smoke(name, modulePath) {
  try {
    const api = await import(pathToFileURL(modulePath).href);
    return { ok: true, value: tests[name](api) };
  } catch (error) {
    return { ok: false, error: `${error?.name ?? "Error"}: ${String(error?.message ?? error).split("\n")[0]}` };
  }
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [name, modulePath] = process.argv.slice(2);
  process.stdout.write(`${JSON.stringify(await smoke(name, modulePath))}\n`);
}
