import assert from "node:assert/strict";
import { copyFileSync, mkdirSync, readFileSync, readdirSync, writeFileSync } from "node:fs";
import path from "node:path";
import { observeModule } from "../../TestSupport/observe_module.mjs";
import { acorn } from "../../translation/parser.mjs";
import { parseModule, topLevelStatements } from "../../translation/scope_metadata.mjs";

const tmp = process.env.TEST_TMPDIR;
const bundle = process.env.EXCALIDRAW_OUTPUTS.split(" ").find((file) => file.endsWith("/bundle"));
const editor = "chunk-PN7KOLDJ.js";
const source = readFileSync(path.join(bundle, editor), "utf8");
const units = topLevelStatements(parseModule(source, acorn.parse).ast).map(({ node }) => node);
const text = ({ start, end }) => source.slice(start, end);
const decl = (ordinal) => units[ordinal].declarations[0];
const printDecl = (ordinal) => `${units[ordinal].kind} ${text(decl(ordinal))};`;
const imports = units.slice(1, 5);
for (const node of imports) {
  assert.equal(node.type, "ImportDeclaration");
  copyFileSync(path.join(bundle, node.source.value), path.join(tmp, node.source.value));
}

const jsx = decl(332).id.name;
const createIcon = decl(679).id.name;
const tablerIconProps = decl(680).id.name;
const plusPromoIcon = decl(682).id.name;
const helper = "initializePlusPromoIcon";
const initializer = decl(682).init;
assert.equal(initializer.callee.name, createIcon);
assert.equal(initializer.arguments[1].name, tablerIconProps);
assert.equal(initializer.arguments[0].callee.expressions[1].object.name, jsx);
assert.equal(units[675].expression.expressions[0].arguments[1].value, "rg");

const icons = "editor/packages/excalidraw/components/icons.mjs";
const stockTree = process.env.EXCALIDRAW_STOCK_OPERATIONS_TREE;
function ownerNamespaceObservers() {
  const files = [];
  function collect(directory) {
    for (const entry of readdirSync(directory, { withFileTypes: true })) {
      const file = path.join(directory, entry.name);
      if (entry.isDirectory()) collect(file);
      else if (entry.isFile() && /\.(?:m?js)$/.test(entry.name)) files.push(file);
    }
  }
  collect(stockTree);
  const observers = [];
  const requestsOwner = (importer, request) =>
    request.startsWith(".") && path.posix.normalize(path.posix.join(path.posix.dirname(importer), request)) === icons;
  function scan(node, importer) {
    if (!node || typeof node !== "object") return;
    if (Array.isArray(node)) {
      for (const child of node) scan(child, importer);
      return;
    }
    if (node.type === "ImportDeclaration" && requestsOwner(importer, node.source.value)) {
      if (node.specifiers.some((specifier) => specifier.type === "ImportNamespaceSpecifier")) {
        observers.push(`${importer}: namespace import of ${node.source.value}`);
      }
    }
    if (node.type === "ExportAllDeclaration" && requestsOwner(importer, node.source.value)) {
      observers.push(`${importer}: export-star from ${node.source.value}`);
    }
    if (
      node.type === "ImportExpression" &&
      node.source.type === "Literal" &&
      typeof node.source.value === "string" &&
      requestsOwner(importer, node.source.value)
    ) {
      observers.push(`${importer}: dynamic namespace import of ${node.source.value}`);
    }
    for (const child of Object.values(node)) scan(child, importer);
  }
  for (const file of files) {
    const importer = path.relative(stockTree, file).split(path.sep).join("/");
    const ast = parseModule(readFileSync(file, "utf8"), acorn.parse).ast;
    scan(ast.body, importer);
  }
  return observers;
}
assert.deepEqual(ownerNamespaceObservers(), [], "owner exports would be visible through a namespace or export-star");
mkdirSync(path.join(tmp, path.dirname(icons)), { recursive: true });
const clsx = units[2];
const clsxPath = path.posix.relative(path.dirname(icons), clsx.source.value);
const iconImports = [
  text(clsx).replace(text(clsx.source), JSON.stringify(clsxPath)),
  `import { ${jsx} } from "../../../../jsx-runtime.mjs";`,
];
const iconFactory = [679, 680].map(printDecl);
const write = (file, contents) => writeFileSync(path.join(tmp, file), contents);
write("package.json", '{"type":"module"}');
write("jsx-runtime.mjs", [...imports.map(text), ...[16, 17, 332].map(printDecl), `export { ${jsx} };`].join("\n"));

// The synthetic reader can observe the private var through a native ESM cycle.
write(
  "cyclic-reader.mjs",
  `import { readIcon } from "./${editor}";
   export const early = readIcon();
   export { readIcon as readFromEditor } from "./${editor}";
   console.log("early", typeof early);`
);
const probe = path.join(tmp, "probe.mjs");
function writeProbe(mode) {
  const ownerCatch =
    mode === "whole-binding"
      ? `const owner = await import("./${icons}");
       const ownerCellUndefined = owner[${JSON.stringify(plusPromoIcon)}] === undefined;`
      : "";
  const ownerErrorField = mode === "whole-binding" ? ", ownerCellUndefined" : "";
  writeFileSync(
    probe,
    `export const result = await (async () => {
     try {
       const entry = await import("./${editor}");
       const { early, readFromEditor } = await import("./cyclic-reader.mjs");
       const owner = await import("./${icons}");
       const icon = entry.readIcon();
       return {
         earlyUndefined: early === undefined,
         linkedReader: readFromEditor === entry.readIcon,
         sameIcon: readFromEditor() === icon && entry.readIcon() === icon,
         entryExports: Object.keys(entry),
         ownerExports: Object.keys(owner),
         ownerCellMatches: owner[${JSON.stringify(plusPromoIcon)}] === icon,
         svg: [icon.type, icon.props.viewBox, icon.props.className, icon.props.children.type],
         children: icon.props.children.props.children.map(child => child.type),
       };
     } catch (error) {
       ${ownerCatch}
       if (error === globalThis.iconError) return { error: error.name, sameError: true${ownerErrorField} };
       if (error.name === "TypeError" && error.message.includes("defaultOptions")) {
         return { error: error.name, roughAssignment: true${ownerErrorField} };
       }
       return { unexpected: String(error) };
     }
   })();`
  );
}

function observe(mode, ...preloads) {
  const makeBody = text(initializer);
  const iconSources = [...iconImports, ...iconFactory, `export { ${createIcon}, ${tablerIconProps} };`];
  if (mode === "same-site") iconSources.push(`export const ${helper} = () => (${makeBody});`);
  if (mode === "whole-binding") {
    iconSources.push(`export var ${plusPromoIcon};`);
    iconSources.push(`export function ${helper}() { return ${plusPromoIcon} = (${makeBody}); }`);
  }
  if (mode === "eager") iconSources.push(`export const ${helper} = (${makeBody});`);
  write(icons, iconSources.join("\n"));

  const fromIcons =
    mode === "original"
      ? `${createIcon}, ${tablerIconProps}`
      : mode === "whole-binding"
        ? `${plusPromoIcon}, ${helper}`
        : helper;
  const value = mode === "original" ? makeBody : mode === "same-site" ? `${helper}()` : helper;
  const site = mode === "whole-binding" ? `${helper}();` : `${units[682].kind} ${plusPromoIcon} = ${value};`;
  write(
    editor,
    [
      ...imports.map(text),
      `import { ${jsx} } from "./jsx-runtime.mjs";`,
      'import "./cyclic-reader.mjs";',
      `import { ${fromIcons} } from "./${icons}";`,
      printDecl(674),
      text(units[675]),
      site,
      `export function readIcon() { return ${plusPromoIcon}; }`,
      'console.log("editor complete");',
    ].join("\n")
  );
  writeProbe(mode);
  return observeModule(probe, ...preloads.map((file) => path.join(tmp, file)));
}

const ordinaryIcon = {
  earlyUndefined: true,
  linkedReader: true,
  sameIcon: true,
  entryExports: ["readIcon"],
  ownerExports: null,
  ownerCellMatches: false,
  svg: ["svg", "0 0 24 24", "", "g"],
  children: ["path", "rect", "line", "path", "path"],
};
function expectedIcon(mode, overrides = {}) {
  const ownerExports = [
    createIcon,
    tablerIconProps,
    ...(mode === "whole-binding" ? [plusPromoIcon] : []),
    ...(mode === "original" ? [] : [helper]),
  ].sort();
  return {
    ...ordinaryIcon,
    ownerExports,
    ownerCellMatches: mode === "whole-binding",
    ...overrides,
  };
}
const complete = "early undefined\neditor complete\n";
for (const mode of ["original", "same-site", "whole-binding", "eager"]) {
  assert.deepEqual(
    observe(mode),
    {
      output: complete,
      exports: { result: expectedIcon(mode) },
    },
    mode
  );
}

write(
  "effect-order.mjs",
  `const define = Object.defineProperty;
   define(Function.prototype, "rg", { value: 0, configurable: true });
   Object.defineProperty = function (target, key, descriptor) {
     if (key === "rg" && typeof target === "function") {
       console.log("ShapeCache");
       define(Object.prototype, "mirror", { get() { console.log("icon options"); return true; } });
     }
     return define(target, key, descriptor);
   };`
);
for (const mode of ["original", "same-site", "whole-binding"]) {
  assert.deepEqual(observe(mode, "effect-order.mjs"), {
    output: "early undefined\nShapeCache\nicon options\neditor complete\n",
    exports: { result: expectedIcon(mode, { svg: ["svg", "0 0 24 24", "rtl-mirror", "g"] }) },
  });
}
assert.deepEqual(observe("eager", "effect-order.mjs"), {
  output: "early undefined\nShapeCache\neditor complete\n",
  exports: { result: expectedIcon("eager") },
});

write(
  "icon-throws.mjs",
  `globalThis.iconError = new RangeError("path key");
   Object.defineProperty(Object.prototype, "key", {
     get() {
       console.log(this.stroke, this.d, this.fill);
       throw globalThis.iconError;
     }
   });`
);
write("rough-throws.mjs", 'Object.defineProperty(Object.prototype, "defaultOptions", { value: 0 });');
const iconThrow = {
  output: "early undefined\nnone M0 0h24v24H0z none\n",
  exports: { result: { error: "RangeError", sameError: true } },
};
for (const mode of ["original", "same-site", "whole-binding"]) {
  const ownerCellUndefined = mode === "whole-binding" ? { ownerCellUndefined: true } : {};
  assert.deepEqual(observe(mode, "icon-throws.mjs"), {
    ...iconThrow,
    exports: { result: { ...iconThrow.exports.result, ...ownerCellUndefined } },
  });
  assert.deepEqual(observe(mode, "rough-throws.mjs", "icon-throws.mjs"), {
    output: "early undefined\n",
    exports: {
      result: { error: "TypeError", roughAssignment: true, ...ownerCellUndefined },
    },
  });
}
assert.deepEqual(observe("eager", "rough-throws.mjs", "icon-throws.mjs"), iconThrow);
