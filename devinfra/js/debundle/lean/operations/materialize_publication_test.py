import json
import os
import sys
from pathlib import Path

import pytest
import pytest_bazel
from python.runfiles import runfiles

from devinfra.js.debundle.lean.operations.materialize import main


def executable(key: str) -> str:
    context = runfiles.Create()
    assert context is not None
    path = context.Rlocation(os.environ[key])
    assert path is not None
    return path


@pytest.fixture
def authored_materialization(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> tuple[Path, Path, Path]:
    entry = tmp_path / "main.js"
    config = tmp_path / "config.yaml"
    modules = tmp_path / "modules"
    (modules / "main").mkdir(parents=True)
    config.write_text(
        """main_chunk_id: main
module_roots:
  main: main
inputs:
  root: .
  js_list_path: js-files.txt
unassigned_mode:
  main: { kind: inline_in_entry }
import_order:
  main: [answer]
"""
    )
    (modules / "main" / "answer.yaml").write_text(
        """members:
  - name: answer
    selector:
      binding: { name: answer, kind: variable_declarator }
"""
    )
    (tmp_path / "js-files.txt").write_text("main.js\n")
    out = tmp_path / "output"
    report = tmp_path / "verdict.json"
    monkeypatch.setattr(
        sys,
        "argv",
        [
            "materialize",
            "--operations",
            executable("OPERATIONS_CORE"),
            "--entry",
            str(entry),
            "--config",
            str(config),
            "--modules-root",
            str(modules),
            "--out",
            str(out),
            "--report",
            str(report),
            "--chunk",
            "main",
            "main.js",
            "--renames",
            "off",
        ],
    )
    return entry, out, report


def test_materialize_certified_program(authored_materialization: tuple[Path, Path, Path]) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    main()
    verdict = json.loads(report.read_bytes())
    assert verdict["status"] == "accepted"
    assert verdict["guarantee"] == "all-outcomes"
    assert verdict["reference"]["end"] == "normal"
    assert (out / "main.js").is_file()
    assert (out / "main" / "answer.mjs").is_file()


def test_staged_module_readback(
    authored_materialization: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    candidate = out.with_name("candidate")
    # Only the test executable may read this variable. The CLI must print
    # the original tree even though the candidate does not exist yet.
    monkeypatch.setenv("CANDIDATE_DIR", str(candidate))
    monkeypatch.setattr(sys, "argv", [*sys.argv, "--frame-map"])
    main()
    original = json.loads(report.read_bytes())
    assert original["status"] == "accepted"
    assert original["certificateStartup"]["candidateCertifiedNormal"]
    assert original["frameMap"]
    out.rename(candidate)

    def tree(directory: Path) -> dict[Path, bytes]:
        return {p.relative_to(directory): p.read_bytes() for p in directory.rglob("*") if p.is_file()}

    # A matching candidate must pass the same readback and promotion path.
    sys.argv[sys.argv.index("--operations") + 1] = executable("STAGE_FIXTURE")
    main()
    assert json.loads(report.read_bytes()) == original
    published = tree(out)
    assert published == tree(candidate)

    # Change only the staged initializer, preserving the syntax and size.
    module = candidate / "main/answer.mjs"
    text = module.read_text()
    assert "42" in text
    module.write_text(text.replace("42", "43", 1))
    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    verdict = json.loads(str(exc.value).partition("\n")[2])
    assert verdict["status"] == "rejected"
    assert verdict["reference"]["end"] == "normal"
    assert "output module main/answer.mjs differs from its generated ESTree" in verdict["reason"]
    assert "certificateStartup" not in verdict
    assert "frameMap" not in verdict
    assert not report.exists()
    assert tree(out) == published
    assert not list(out.parent.glob(".split-proof-*"))


def test_failed_retry_invalidates_previous_verdict(authored_materialization: tuple[Path, Path, Path]) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    main()
    assert json.loads(report.read_bytes())["status"] == "accepted"
    published = (out / "main" / "answer.mjs").read_bytes()

    # The new program passes startup, but cannot replace the nonempty output directory.
    entry.write_text("const answer = 43; export { answer };")
    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    verdict = json.loads(str(exc.value).partition("\n")[2])
    assert verdict["status"] == "rejected"
    assert verdict["reference"]["end"] == "normal"
    assert "directory not empty" in verdict["reason"].lower()
    assert (out / "main" / "answer.mjs").read_bytes() == published
    assert not report.exists()


def test_materialize_reads_window_deployment(
    authored_materialization: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    entry, out, report = authored_materialization
    entry.write_text('const answer = 42; if (navigator.userAgent !== "Test Agent") throw 0; export { answer };')
    deployment = {"version": 1, "profile": "window", "navigator": {"userAgent": "Test Agent"}}
    config = entry.with_name("deployment.json")
    config.write_text(json.dumps(deployment))
    monkeypatch.setattr(sys, "argv", [*sys.argv, "--deployment", str(config)])
    main()
    verdict = json.loads(report.read_bytes())
    assert verdict["guarantee"] == "all-outcomes"
    assert verdict["deployment"] == deployment
    assert verdict["certificateStartup"]["world"] == "deployment"
    assert (out / "main" / "answer.mjs").is_file()


def test_materialize_refuses_an_exact_split_with_incomplete_execution(
    authored_materialization: tuple[Path, Path, Path],
) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; typeof unmodeledGlobal; export { answer };")
    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    _, _, output = str(exc.value).partition("\n")
    verdict = json.loads(output)
    assert verdict["status"] == "rejected"
    assert verdict["guarantee"] == "all-outcomes"
    assert verdict["reference"]["end"] == "stopped"
    assert verdict["reference"]["ordinal"] == 1
    assert not out.exists()
    assert not report.exists()


if __name__ == "__main__":
    pytest_bazel.main()
