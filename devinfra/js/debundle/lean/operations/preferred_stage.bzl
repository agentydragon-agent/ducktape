"""Test targets for the selected-receipt and common-entry integration overlay."""

load("@aspect_rules_js//js:defs.bzl", "js_test")
load("@rules_lean//lean:defs.bzl", "lean_library", "lean_proof_test")
load("//devinfra/js/debundle/lean:executable_test.bzl", "test_runner")

def preferred_stage_tests(proof_module_test_lib):
    """Register after all three private dependency targets are present."""
    lean_library(
        name = "operations_stage_choice",
        testonly = True,
        srcs = ["Operations/StageChoice.lean"],
        module_system = True,
        deps = [":operations_selected_receipt", ":operations_selector_readback"],
    )
    proof_module_test_lib(
        name = "operations_stage_choice_proof",
        testonly = True,
        src = "Operations/StageChoiceProof.lean",
        module = "Operations.StageChoiceProof",
        deps = [":operations_graph_trace", ":operations_preferred_branch_proof", ":operations_stage_choice"],
    )
    lean_proof_test(
        name = "stage_choice_axioms_test",
        modules = ["Operations.StageChoiceProof"],
        required_theorems = ["EsmSplit.Approaches.Operations.StageChoice.Bound.selected"],
        deps = [":operations_stage_choice_proof"],
    )
    test_runner(
        name = "preferred_stage_runner",
        src = "Operations/PreferredStageTest.lean",
        module_system = True,
        deps = [
            ":operations_common_entry",
            ":operations_corpus_batch_fixture",
            ":operations_installed_startup",
            ":operations_prepared_readback",
            ":operations_scalar_startup",
            ":operations_stage_choice",
            "//devinfra/js/debundle/lean:corejs_syntax_match",
            "//devinfra/js/debundle/lean:estree_emit",
        ],
    )
    js_test(
        name = "preferred_stage_test",
        data = [":preferred_stage_runner"] + native.glob([
            "fixtures/cli/arithmetic_order/**",
            "fixtures/cli/captures_startup/**",
        ]),
        entry_point = "preferred_stage_test.mjs",
        env = {"COMMON_STAGE": "$(rootpath :preferred_stage_runner)"},
    )
