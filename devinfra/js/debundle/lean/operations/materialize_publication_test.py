import json
import os
import sys
from pathlib import Path

import pytest
import pytest_bazel
from python.runfiles import runfiles

from devinfra.js.debundle.lean.operations.materialize import main


def runfile(key: str) -> str:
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
            runfile("OPERATIONS_CORE"),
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


def test_bazel_materialization_outputs() -> None:
    tree = Path(runfile("VERDICT_TREE"))
    verdict = json.loads(Path(runfile("VERDICT_REPORT")).read_bytes())
    assert verdict["status"] == "accepted"
    assert verdict["certificateStartup"]["candidateCertifiedNormal"]
    assert (tree / "main.js").is_file()
    assert {p.relative_to(tree).as_posix() for p in tree.rglob("*.mjs")} == {m["target"] for m in verdict["moves"]}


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


def test_interrupted_verdict_write(
    authored_materialization: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    report.write_text('{"status":"accepted","old":true}')

    def interrupted(path: Path, data: bytes) -> int:
        # Let Operations finish and publish. Fail only after some report bytes reach disk.
        assert json.loads(data)["certificateStartup"]["candidateCertifiedNormal"]
        assert (out / "main/answer.mjs").is_file()
        assert not report.exists()
        # Inject the failure only in a fresh file in the driver's private directory.
        assert path.parent.parent == report.parent
        assert path.parent.name.startswith(".verdict-")
        with path.open("xb") as pending:
            pending.write(data[:12])
        raise OSError("interrupted verdict write")

    monkeypatch.setattr(Path, "write_bytes", interrupted)
    before = set(report.parent.iterdir())
    with pytest.raises(OSError, match="interrupted verdict write"):
        main()
    assert not report.exists()
    assert (out / entry.name).is_file()
    assert set(report.parent.iterdir()) == (before - {report}) | {out}


def test_missing_report_parent_prevents_publication(authored_materialization: tuple[Path, Path, Path]) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    sys.argv[sys.argv.index("--report") + 1] = str(report.parent / "missing/verdict.json")
    with pytest.raises(FileNotFoundError):
        main()
    assert not out.exists()


@pytest.mark.parametrize("via_symlink", [False, True], ids=["direct", "symlink-parent"])
def test_report_cannot_overwrite_previous_tree(
    authored_materialization: tuple[Path, Path, Path], via_symlink: bool
) -> None:
    entry, out, _ = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    out.mkdir()
    previous = out / entry.name
    previous.write_text("export const answer = 1;")
    parent = out
    if via_symlink:
        parent = out.with_name("reports")
        parent.symlink_to(out, target_is_directory=True)
    sys.argv[sys.argv.index("--report") + 1] = str(parent / previous.name)
    with pytest.raises(ValueError, match="outside"):
        main()
    assert previous.read_text() == "export const answer = 1;"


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
    sys.argv[sys.argv.index("--operations") + 1] = runfile("STAGE_FIXTURE")
    main()
    assert json.loads(report.read_bytes()) == original
    published = tree(out)
    assert published == tree(candidate)

    # Change only the staged initializer, preserving the syntax and size.
    module = candidate / "main/answer.mjs"
    text = module.read_text()
    assert "42" in text
    module.write_text(text.replace("42", "43", 1))
    neighbor = report.with_name("notes.txt")
    neighbor.write_text("unrelated")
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
    assert neighbor.read_text() == "unrelated"
    assert not list(report.parent.glob(".verdict-*"))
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
