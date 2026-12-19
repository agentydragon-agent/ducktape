"""Run a full library's existing CLI and native checks with an offline motion audit."""

load("@aspect_rules_js//js:defs.bzl", "js_test")

_RUNNER = "//devinfra/js/debundle/lean/operations:library_comparison_runner"

def comparison_test(name, data, env, compare = True, **kwargs):
    js_test(
        name = name,
        data = data + ([_RUNNER, "comparison_expectations.cjs"] if compare else []),
        env = env | ({"LIBRARY_COMPARISON": "$(rootpath %s)" % _RUNNER} if compare else {}),
        **kwargs
    )
