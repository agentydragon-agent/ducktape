export const freshGlobals = ["__zod_globalConfig", "__zod_globalRegistry"];
export const zodHost = [
  "--host-promise",
  "ecmascript",
  "--host-promise",
  "ecmascript-global",
  "--host-promise",
  "native-object-freeze",
  "--reference-error-realm",
  "node",
  "--reference-string-compilation",
  "--reference-absent-global",
  "navigator",
  ...freshGlobals.flatMap((key) => ["--reference-fresh-global", key]),
];
