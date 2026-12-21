"""Generate Go bindings from MCP Edge's embedded migrations."""

def _generate(ctx):
    config = ctx.actions.declare_file("sqlc.json")

    # sqlc resolves paths relative to the config, Bazel relative to the execroot.
    root = "../" * len(config.dirname.split("/"))
    ctx.actions.write(config, json.encode({
        "version": "2",
        "sql": [{
            "engine": "postgresql",
            "schema": sorted([root + f.path for f in ctx.files.schema]),
            "queries": [root + f.path for f in ctx.files.queries],
            "gen": {"go": {
                "package": "sqlcdb",
                "out": ".",
                "sql_package": "database/sql",
                "omit_unused_structs": True,
                "initialisms": ["id", "uid", "uri", "url"],
                # Keep optional domain values as pointers when scanning with database/sql.
                "overrides": [
                    {"column": "external_connection.version", "go_type": "int64"},
                    {"column": "connection_enrollment.version", "go_type": "int64"},
                    {"column": "connection_enrollment.connection_version", "go_type": {"type": "int64", "pointer": True}},
                    {"db_type": "text", "nullable": True, "go_type": {"type": "string", "pointer": True}},
                    {"db_type": "uuid", "nullable": True, "go_type": {"import": "github.com/google/uuid", "type": "UUID", "pointer": True}},
                    {"db_type": "timestamptz", "nullable": True, "go_type": {"import": "time", "type": "Time", "pointer": True}},
                ],
            }},
        }],
    }))
    outputs = [ctx.actions.declare_file(f) for f in ["db.go", "models.go"] + [q.basename + ".go" for q in ctx.files.queries]]
    ctx.actions.run(
        executable = ctx.executable._sqlc,
        arguments = ["generate", "-f", config.path],
        inputs = [config] + ctx.files.queries + ctx.files.schema,
        outputs = outputs,
        mnemonic = "SqlcGenerate",
    )
    return [DefaultInfo(files = depset(outputs))]

generate = rule(
    implementation = _generate,
    attrs = {
        "queries": attr.label_list(allow_files = [".sql"], mandatory = True),
        "schema": attr.label(allow_files = [".sql"], mandatory = True),
        "_sqlc": attr.label(default = Label("@multitool//tools/sqlc"), executable = True, cfg = "exec"),
    },
)
