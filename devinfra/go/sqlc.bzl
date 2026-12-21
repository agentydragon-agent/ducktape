"""Generate Go bindings from PostgreSQL migrations and named queries."""

load("@io_bazel_rules_go//go:def.bzl", "go_library")

def _basename(f):
    return f.basename

def _generate(ctx):
    config = ctx.actions.declare_file("sqlc.json")

    # sqlc resolves paths relative to the config, Bazel relative to the execroot.
    root = "../" * len(config.dirname.split("/"))
    ctx.actions.write(config, json.encode({
        "version": "2",
        "sql": [{
            "engine": "postgresql",
            "schema": [root + f.path for f in sorted(ctx.files.schema, key = _basename)],
            "queries": [root + f.path for f in ctx.files.queries],
            "gen": {"go": {
                "package": "sqlcdb",
                "out": ".",
                "sql_package": "database/sql",
                "omit_unused_structs": True,
                "initialisms": ["id", "uid", "uri", "url"],
                # Keep optional domain values as pointers when scanning with database/sql.
                "overrides": json.decode(ctx.attr.overrides) + [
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

_sqlc = rule(
    implementation = _generate,
    attrs = {
        "overrides": attr.string(),
        "queries": attr.label_list(allow_files = [".sql"], mandatory = True),
        "schema": attr.label(allow_files = [".sql"], mandatory = True),
        "_sqlc": attr.label(default = Label("@multitool//tools/sqlc"), executable = True, cfg = "exec"),
    },
)

def _go_type(value):
    pointer = value.startswith("*")
    path, _, name = (value[1:] if pointer else value).rpartition(".")
    result = {"type": name, "pointer": pointer}
    if path:
        result["import"] = path
    return result

def sqlc_go_library(name, schema, queries, column_types = {}, db_types = {}, deps = [], srcs = []):
    """Generate sqlcdb with optional Go types keyed by table.column or PostgreSQL type."""
    package = native.package_name()
    overrides = [
        {"column": column, "go_type": _go_type(value)}
        for column, value in column_types.items()
    ] + [
        {"db_type": db_type, "go_type": _go_type(value)}
        for db_type, value in db_types.items()
    ]
    _sqlc(
        name = name + "_generated",
        schema = schema,
        queries = queries,
        overrides = json.encode(overrides),
    )
    go_library(
        name = name,
        srcs = [":" + name + "_generated"] + srcs,
        importpath = "github.com/agentydragon/ducktape/" + package,
        visibility = ["//" + package.rpartition("/")[0] + ":__subpackages__"],
        deps = ["@com_github_google_uuid//:uuid", "@com_github_lib_pq//:pq"] + deps,
    )
