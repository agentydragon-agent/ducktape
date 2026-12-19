"""End-to-end tests of the installation selected by OfferGraph."""

load("@aspect_rules_js//js:defs.bzl", "js_test")
load("//devinfra/js/debundle/lean:executable_test.bzl", "test_runner")

def offer_disk_tests():
    """Check physical output and import the promoted modules with Node."""
    test_runner(
        name = "offer_disk_runner",
        src = "Operations/OfferDiskTest.lean",
        module_system = True,
        deps = [
            ":operations_offer_graph",
            ":operations_offer_readback",
            ":operations_scalar_startup",
            ":operations_scalar_tree",
        ],
    )
    js_test(
        name = "offer_disk_test",
        data = [":offer_disk_runner"],
        entry_point = "offer_disk_test.mjs",
        env = {"OFFER_DISK": "$(rootpath :offer_disk_runner)"},
    )
