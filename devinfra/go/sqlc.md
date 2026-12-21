# PostgreSQL queries in Bazel

[sqlc_go_library](sqlc.bzl) generates Go bindings for database/sql at build time.
The pinned executable runs on the execution platform. Ordinary builds need neither a
running database nor sqlc on PATH.

## Change a query

Edit a named statement in [MCP Edge](../../agentplane/mcp_edge/internal/sqlcdb/connections.sql)
or [egress history](../../agentplane/egress/internal/history/sqlcdb/history.sql).
Use `:one` for a single row, `:many` for a slice, `:exec` for an error, or `:execrows`
when the affected count matters. Bind values, including limits. Use `sqlc.arg(name)`
when inference would produce an unclear parameter name. Choose between static queries
in Go for different columns, locks, or predicates.

Initialize `sqlcdb.New(db)` once per store. Bind queries with `WithTx` at the
transaction boundary. MCP Edge uses `Bind` to include transactional notifications. Keep
authorization and conversion to domain objects in the caller. Test the query against
the migrated PostgreSQL database: static analysis cannot check all runtime behavior.

To inspect generated types, build the source target. For example:

```sh
bbr build //agentplane/mcp_edge/internal/sqlcdb:sqlcdb_generated
bbr test //agentplane/mcp_edge/...
```

Open the files printed under `bb-out` by bbr, or under `bazel-bin` for a local build.
Keep the generated files out of Git.

## Type conventions

- Use PostgreSQL UUID for UUIDs and timestamptz for instants. The Go types are
  `uuid.UUID` and `time.Time`. Nullable text, UUID, and timestamptz map to pointers.
  Preserve nil versus empty. Use column overrides for exceptions such as version widths.
- Keep opaque JSON as PostgreSQL json and Go `json.RawMessage`. Follow the
  [payload rules](../../agentplane/AGENTS.md#postgresql-payloads) for byte preservation.
- Bind lists as typed arrays, e.g. `ANY(sqlc.arg(ids)::uuid[])`. For parallel arrays
  passed to unnest, fill every slice at the same index and length. PostgreSQL pads
  shorter arrays with NULL. Array nullability and nullable elements differ: egress
  uses varchar[] and bigint[] overrides for pointer elements. Test mixed batches.

## Adopt another service

1. Expose the service's Goose scripts as a filegroup. Use unique zero-padded basenames:
   sqlc receives them in lexical order. Check that static analysis sees the final schema.
   For example, egress needs a checked projection of its v5 fresh-install branch because
   the DDL is inside a DO block. Goose always runs the original. Go migrations need
   separate schema inputs if they change tables.
2. Copy the [MCP Edge package](../../agentplane/mcp_edge/internal/sqlcdb/BUILD.bazel)
   into an internal `sqlcdb` directory. Set the schema and queries. The package path
   determines the import path and visibility to the parent subtree. Use `column_types`
   for specific columns and `db_types` for PostgreSQL types. Values are Go types such
   as `*int64` or fully qualified names like `example.org/model.Status`; add the
   corresponding Bazel targets to `deps`. Keep one generator per package and unique query
   filenames. Add the library to consumer deps. The generated package is managed by
   the macro; keep its Gazelle ignore directive.
3. Run `gazelle --mode=diff agentplane/mcp_edge` with your service path and test the
   service. Once converted, add its import prefix to [sqlconly](../lint/sqlconly/sqlconly.go).
   This nogo analyzer checks direct database/sql method references in production Go
   files. Test fixtures and generated files are exempt.

## Editor setup

For editors using gopls, set GOPACKAGESDRIVER in the editor environment to the
absolute path of an executable wrapper containing:

```sh
#!/bin/sh
exec bazelisk run -- @io_bazel_rules_go//go/tools/gopackagesdriver "$@"
```

Open the Bazel workspace root and restart the language server. The driver needs a
local Bazel workspace. After editing SQL, reload the workspace if the editor retains
old types. Verify that go-to-definition on a generated query opens its generated Go file.
