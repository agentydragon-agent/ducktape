# YAML 2.9.1

Run `bbr test //devinfra/js/debundle/lean/integration/library_splits:operations_yaml_test`.
The [consumer](yaml_test.mjs) bundles the full ESM entry with esbuild 0.28.2
and checks the minified bytes by digest. The [replay](../operations_ladder/replay.mjs)
uses only `--host-promise ecmascript`. Both entries expose the same 30 names.
The consumer parses and stringifies a configuration with the named exports,
then parses the result through the default namespace.

## Recovery on this pin

The [independent measurement](https://app.buildbuddy.io/invocation/b86fc0b9-9709-44d1-a2c0-620f4ff3cae6)
counted 73 inputs with positive `bytesInOutput` in esbuild's metafile for the
103,834-byte bundle. Startup completed normally across 256 units. The entry
loaded three modules including itself.

- [nodes/identity](modules/main/nodes/identity.yaml) recovers one complete
  implementation file. The dependency-free `browser/dist/nodes/identity.js`
  contributes 658 bytes. Its 16 exports match the selected binding names:
  seven symbol constants and nine predicates.
- [namespace](modules/main/namespace.yaml) groups four units of bundler glue:
  two helpers, the namespace object and its export registration. Keeping this
  setup first preserves its order relative to the symbol initializers.
- The remaining 236 units share the entry. The parser, composer and stringifier
  still run there. No further upstream file recovery is claimed.
