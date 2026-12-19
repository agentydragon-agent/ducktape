"""Profile the reached fixture runner on its pinned library inputs.

Run from the workspace root with the reached fixture targets available.
Mark the fixture runner's private phase definition @[noinline] for a stable
native symbol. Each dump is one completed call to that function. Compare
the two post-link continuations inside that dump, not whole-program Ir.
"""

import argparse
import gzip
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

PACKAGE = Path("devinfra/js/debundle/lean/integration/library_splits")
OPERATIONS = Path("devinfra/js/debundle/lean/operations")


def capture(*argv: str) -> str:
    return subprocess.check_output(argv, text=True).strip()


def comparison(dump: Path) -> dict[str, int]:
    """Read two inclusive call edges, excluding their enclosing observer."""
    fields = {
        ("_Reached_commonVisit", "_Reached_certify"): "common",
        ("_PreparedLayout_resume", "_PreparedLayout_finish"): "original",
    }
    names: dict[str, str] = {}
    edges: list[tuple[str, str, int, int]] = []
    caller = callee = ""
    calls = None
    with dump.open() as stream:
        for line in stream:
            if line.startswith("events:") and line.strip() != "events: Ir":
                raise ValueError("expected a single instruction counter")
            if match := re.fullmatch(r"(c?fn)=\((\d+)\)(?: (.+))?\n", line):
                kind, key, symbol = match.groups()
                if symbol:
                    names[key] = symbol
                if kind == "fn":
                    caller = key
                else:
                    callee = key
            elif line.startswith("calls="):
                calls = int(line.split()[0][6:])
            elif calls is not None and line[0] in "+-*0123456789":
                edges.append((caller, callee, calls, int(line.split()[-1])))
                calls = None
    result = {}
    for (parent, child), route in fields.items():
        selected = [(n, cost) for u, v, n, cost in edges if names[u].endswith(parent) and names[v].endswith(child)]
        if sum(n for n, _ in selected) != 1:
            raise ValueError(f"expected one {route} continuation in {dump}")
        result[route] = sum(cost for _, cost in selected)
    return result


def profile(name: str, destination: Path) -> None:
    fixture = json.loads((PACKAGE / "reached_inputs.json").read_text())[name]
    source = (
        "@d3_polygon_bundle//:dist/d3-polygon.min.mjs"
        if name == "d3_polygon"
        else f"//{PACKAGE}:real_bundles/{name}.min.mjs"
    )
    runner = f"//{OPERATIONS}:library_reached_runner"
    subprocess.run(["bazelisk", "build", "--remote_download_outputs=toplevel", runner, source], check=True)
    root = Path(capture("bazelisk", "info", "execution_root"))
    exe = root / capture("bazelisk", "cquery", "--output=files", runner)
    bundle = (root / capture("bazelisk", "cquery", "--output=files", source)).read_bytes()
    if hashlib.sha256(bundle).hexdigest() != fixture["sha256"]:
        raise ValueError(f"{name}: different bundle")
    symbols = {line.split()[-1] for line in capture("nm", "--defined-only", str(exe)).splitlines()}
    phases = [s for s in symbols if s.endswith("__phase") and "LibraryReachedTest" in s]
    if len(phases) != 1:
        raise ValueError(f"expected one native reached phase, found {phases}")
    destination.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as staging:
        work = Path(staging)
        entry = work / ("entry.mjs" if name == "d3_polygon" else f"{name}.min.mjs")
        entry.write_bytes(bundle)
        subprocess.run(
            [
                "valgrind",
                "--tool=callgrind",
                "--collect-atstart=no",
                f"--toggle-collect={phases[0]}",
                f"--dump-after={phases[0]}",
                f"--callgrind-out-file={work}/cost",
                str(exe),
                name,
                str(entry),
                str(PACKAGE / name),
                str(fixture["identifierSpans"]).lower(),
                str(fixture["rows"]),
                *fixture["promises"],
            ],
            check=True,
        )
        attempts = ["ordinary", "source-order"] if name == "zod" else ["ordinary"]
        dumps = sorted(work.glob("cost.*"))
        if len(dumps) != len(attempts):
            raise ValueError(f"{name}: expected {len(attempts)} phase dumps, found {dumps}")
        for attempt, dump in zip(attempts, dumps, strict=True):
            print(json.dumps({"library": name, "attempt": attempt, "rows": fixture["rows"], "Ir": comparison(dump)}))
            with dump.open("rb") as src, gzip.open(destination / f"{name}-{attempt}.cg.gz", "wb") as dst:
                shutil.copyfileobj(src, dst)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("name", choices=["acorn", "d3_polygon", "zod"])
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    profile(args.name, args.destination)
