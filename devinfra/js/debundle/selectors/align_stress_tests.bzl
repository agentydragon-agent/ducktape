"""Reproducible alignment stress test sizes and algorithm variants."""

load("@rules_shell//shell:sh_test.bzl", "sh_test")

def align_stress_tests():
    for size in [16, 28, 40, 52, 64, 72, 80]:
        modes = ["memo", "budget"] if size > 64 else ["baseline", "memo", "diff"]
        for mode in modes:
            sh_test(
                name = "align_stress_%s_%d" % (mode, size),
                srcs = ["Selector/align_stress_test.sh"],
                args = ["$(rlocationpath :align_stress_runner)", mode, str(size)],
                data = [":align_stress_runner"],
                use_bash_launcher = True,
            )
