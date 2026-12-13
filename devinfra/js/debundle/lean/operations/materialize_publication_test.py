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
    manifest = tmp_path / "modules.json"
    manifest.write_text(json.dumps([str(modules / "main" / "answer.yaml")]))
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
            "--modules-manifest",
            str(manifest),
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
    # An adjacent file not in the action inputs must not affect the split.
    (entry.parent / "modules/main/undeclared.yaml").write_text("invalid: [")
    main()
    verdict = json.loads(report.read_bytes())
    assert verdict["status"] == "accepted"
    assert verdict["guarantee"] == "all-outcomes"
    assert verdict["reference"]["end"] == "normal"
    assert (out / "main.js").is_file()
    assert (out / "main" / "answer.mjs").is_file()


@pytest.mark.parametrize("mode", ["strict", "ordinary", "keep-going"])
def test_staged_selector_ownership(
    authored_materialization: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch, mode: str
) -> None:
    entry, out, report = authored_materialization
    root = entry.parent
    keep = mode == "keep-going"
    args = [*sys.argv, "--frame-map"]
    if mode == "strict":
        deployment = root / "deployment.json"
        deployment.write_text(json.dumps({"version": 1, "profile": "window", "startup": {}}))
        args.extend(["--deployment", str(deployment)])
    if keep:
        args.append("--keep-going")
    monkeypatch.setattr(sys, "argv", args)
    entry.write_text(
        "const left = 7; const right = 7; "
        'function skipped(load) { return load ? import("./main/skipped.mjs") : 4; } '
        "export { left, right, skipped };"
    )
    config = root / "config.yaml"
    text = config.read_text().replace("  main: main", "  main: main\n  other: main")
    config.write_text(text.replace("[answer]", "[skipped, answer]") if keep else text)

    def selector(folder: str, owner: str, name: str, kind: str = "variable_declarator") -> str:
        path = root / "modules" / folder / f"{owner}.yaml"
        path.parent.mkdir(exist_ok=True)
        path.write_text(f"members:\n  - name: {name}\n    selector: {{binding: {{name: {name}, kind: {kind}}}}}\n")
        return str(path)

    left = selector("main", "answer", "left")
    right = selector("other", "answer", "right")
    skipped = [selector("main", "skipped", "skipped", "function_declaration")] if keep else []
    manifest = root / "modules.json"
    # Both declared roots can supply the same owner. Change only the manifest,
    # leaving the entry, filenames, values and number of selected units fixed.
    candidates = []
    for ordinal, selected in enumerate([left, right]):
        manifest.write_text(json.dumps([*skipped, selected]))
        # The production executable must ignore the fixture's environment.
        monkeypatch.setenv("CANDIDATE_DIR", str(root / "nonexistent"))
        main()
        verdict = json.loads(report.read_bytes())
        assert verdict["status"] == ("partial" if keep else "accepted")
        assert verdict["moves"][0]["units"] == [ordinal]
        assert verdict["certificateStartup"]
        assert verdict["frameMap"]
        candidates.append(out.rename(root / f"candidate-{ordinal}"))

    assert (candidates[0] / "main/answer.mjs").read_bytes() != (candidates[1] / "main/answer.mjs").read_bytes()
    args[args.index("--operations") + 1] = executable("STAGE_FIXTURE")
    monkeypatch.setenv("CANDIDATE_DIR", str(candidates[1]))
    main()
    assert json.loads(report.read_bytes()) == verdict
    out.rename(root / "matching")

    monkeypatch.setenv("CANDIDATE_DIR", str(candidates[0]))
    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    rejected = json.loads(str(exc.value).partition("\n")[2])
    assert rejected["status"] == "rejected"
    assert "differs from its generated ESTree" in rejected["reason"]
    assert rejected["moves"] == verdict["moves"]
    assert rejected["checks"] == verdict["checks"]
    if keep:
        assert rejected["accepted"] == [2]
        assert [item["operation"] for item in rejected["refused"]] == [1]
    assert "certificateStartup" not in rejected
    assert "frameMap" not in rejected
    assert not out.exists()
    assert not report.exists()
    assert not list(root.glob(".split-proof-*"))


@pytest.mark.parametrize("fault", ["corrupt", "stale", "rename"])
def test_failed_publication_with_previous_success(
    authored_materialization: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch, fault: str
) -> None:
    entry, out, report = authored_materialization
    monkeypatch.setattr(sys, "argv", [*sys.argv, "--frame-map"])
    entry.write_text("const answer = 42; export { answer };")
    main()
    previous = json.loads(report.read_bytes())
    assert previous["status"] == "accepted"
    assert previous["certificateStartup"]["candidateCertifiedNormal"]
    assert previous["frameMap"]
    original = {p.relative_to(out): p.read_bytes() for p in out.rglob("*") if p.is_file()}

    if fault != "corrupt":
        entry.write_text("const answer = 43; export { answer };")
    if fault != "rename":
        candidate = out.rename(out.with_name("candidate"))
        monkeypatch.setenv("CANDIDATE_DIR", str(candidate))
        argv = sys.argv.copy()
        argv[argv.index("--operations") + 1] = executable("STAGE_FIXTURE")
        monkeypatch.setattr(sys, "argv", argv)
        if fault == "corrupt":
            with (candidate / "main/answer.mjs").open("a") as module:
                module.write("\n0;\n")

    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    verdict = json.loads(str(exc.value).partition("\n")[2])
    assert verdict["status"] == "rejected"
    assert verdict["reference"]["end"] == "normal"
    assert "certificateStartup" not in verdict
    assert "frameMap" not in verdict
    assert not list(out.parent.glob(".split-proof-*"))
    if fault == "rename":
        assert "directory not empty" in verdict["reason"].lower()
        assert {p.relative_to(out): p.read_bytes() for p in out.rglob("*") if p.is_file()} == original
    else:
        assert "output module main/answer.mjs differs from its generated ESTree" in verdict["reason"]
        assert not out.exists()
    assert not report.exists()


@pytest.mark.parametrize(
    ("selectors", "reason"),
    [
        (["modules/main/answer.yml"], "expected a .yaml selector"),
        (["modules/main2/answer.yaml"], "outside configured module_roots"),
        (["modules-other/main/answer.yaml"], "outside modules root"),
        (["modules/main/answer.yaml", "modules/other/answer.yaml"], "outside configured module_roots"),
        ([], "no declared selector modules"),
    ],
)
def test_rejects_unconsumed_selectors(
    authored_materialization: tuple[Path, Path, Path], selectors: list[str], reason: str
) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    original = entry.parent / "modules/main/answer.yaml"
    contents = original.read_bytes()
    original.unlink()
    files = [entry.parent / selector for selector in selectors]
    for file in files:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(contents)
    entry.with_name("modules.json").write_text(json.dumps([str(file) for file in files]))
    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    verdict = json.loads(str(exc.value).partition("\n")[2])
    assert verdict["status"] == "rejected"
    assert reason in verdict["reason"]
    if files:
        assert str(files[-1]) in verdict["reason"]
    assert not out.exists()
    assert not report.exists()


def test_chunk_imports_without_selectors(
    authored_materialization: tuple[Path, Path, Path], monkeypatch: pytest.MonkeyPatch
) -> None:
    entry, out, report = authored_materialization
    entry.write_text('import { answer } from "./dep.js"; export { answer };')
    entry.with_name("dep.js").write_text("export const answer = 42;")
    config = entry.with_name("config.yaml")
    config.write_text(
        "main_chunk_id: main\ninputs: { root: ., js_list_path: js-files.txt }\n"
        "unassigned_mode: {}\nchunk_imports: { main: [{chunk: dep}] }\n"
    )
    entry.with_name("modules.json").write_text("[]")
    monkeypatch.setattr(sys, "argv", [*sys.argv, "--chunk", "dep", "dep.js"])
    main()
    assert json.loads(report.read_bytes())["certificateStartup"]["candidateCertifiedNormal"]
    assert set(out.iterdir()) == {out / "main.js", out / "dep.js"}
    assert "./dep.js" in (out / "main.js").read_text()


@pytest.mark.parametrize(
    ("order", "diagnostic"),
    [("{answer: 1}", "expected a YAML sequence"), ("[answer, unavailable]", "unavailable owner unavailable")],
)
def test_invalid_import_order(authored_materialization: tuple[Path, Path, Path], order: str, diagnostic: str) -> None:
    entry, out, report = authored_materialization
    entry.write_text("const answer = 42; export { answer };")
    config = entry.with_name("config.yaml")
    config.write_text(config.read_text().replace("[answer]", order))
    with pytest.raises(RuntimeError, match="Operations exited 1") as exc:
        main()
    verdict = json.loads(str(exc.value).partition("\n")[2])
    assert verdict["status"] == "rejected"
    assert f"import_order.main: {diagnostic}" in verdict["reason"]
    assert "certificateStartup" not in verdict
    assert not out.exists()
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
