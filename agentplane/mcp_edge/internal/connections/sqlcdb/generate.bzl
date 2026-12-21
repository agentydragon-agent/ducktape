"""Probe sqlc's PostgreSQL analyzer against MCP Edge's embedded migrations."""

def _generate(ctx):
    config = ctx.actions.declare_file("sqlc.json")
    query = ctx.file.queries

    # sqlc resolves paths relative to the config, Bazel relative to the execroot.
    root = "../" * len(config.dirname.split("/"))
    ctx.actions.write(config, json.encode({
        "version": "2",
        "sql": [{
            "engine": "postgresql",
            "schema": sorted([root + f.path for f in ctx.files.schema]),
            "queries": root + query.path,
            "gen": {"go": {
                "package": "sqlcdb",
                "out": ".",
                "sql_package": "database/sql",
                "omit_unused_structs": True,
            }},
        }],
    }))
    outputs = [ctx.actions.declare_file(f) for f in ["db.go", "models.go", query.basename + ".go"]]
    ctx.actions.run(
        executable = ctx.executable._sqlc,
        arguments = ["generate", "-f", config.path],
        inputs = [config, query] + ctx.files.schema,
        outputs = outputs,
        mnemonic = "SqlcGenerate",
    )
    return [DefaultInfo(files = depset(outputs))]

generate = rule(
    implementation = _generate,
    attrs = {
        "queries": attr.label(allow_single_file = [".sql"], mandatory = True),
        "schema": attr.label(allow_files = [".sql"], mandatory = True),
        "_sqlc": attr.label(default = Label("@multitool//tools/sqlc"), executable = True, cfg = "exec"),
    },
)
