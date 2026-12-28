"""Check mirrored Object Info through the editor controller, MCP and Python using disposable saves."""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess

from keyboard import ROOT, build_probe
from motion import mcp
from object_info_check import canonical, counts_match, world_volume


def edit(shared, cycle=False):
    def link(a, b):
        return {"do": "connect", "from": a, "to": b, "toSocket": "Geometry"}
    steps = [dict(do="add", kind="objectInfo", name="Read",
                  settings=dict(object="Mirror", space="relative", asInstance=shared))]
    if shared:
        steps += [dict(do="add", kind="realizeInstances", name="Realize"),
                  link("Realize" if cycle else "Read", "Realize")]
    steps.append(link("Realize" if shared else "Read", "Group Output"))
    return dict(object="Cube", steps=steps)


def check(row):
    # Tetrahedron base area 1, height 3. Apply the signed scale determinant.
    expected = (1 * 3 / 3) * (-1.5 * 0.75 * 2)
    points = [[3, -2, 4], [1.5, -2, 4], [3, -0.5, 4], [2.625, -1.8125, 10]]
    faces = [[0, 2, 1], [0, 1, 3], [0, 3, 2], [1, 2, 3]]
    if not counts_match(row, 4) or row["output"] != points or canonical(row["outputFaces"]) != canonical(faces):
        raise ValueError(f"Unexpected positions, counts or oriented triangles: {row}")
    volume = world_volume(row, [[int(i == j) for j in range(4)] for i in range(4)])
    if not math.isclose(volume, expected, rel_tol=1e-12):
        raise ValueError(f"Expected {expected}, got {volume}")
    return volume


def run(work, derived):
    work.mkdir(parents=True)
    cli = derived / "Build/Products/Debug/macpoly"
    exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([exe, work, "create"], env=env, check=True, timeout=60)
    source = work / "source.macpoly"
    tool = "geo_nodes_edit_graph"

    def script(args, mode):
        path = work / f"{mode}.py"
        path.write_text('import macpoly\nwith macpoly.script("Mirror", needs=["tools.run"]) as scene:\n'
                        + f'    scene.tools.{tool}(**{args!r})\n')
        output = work / f"python-{mode}.macpoly"
        result = subprocess.run([cli, "script", "run", path, "--project", source, "--output", output,
                                 "--libraries", ROOT / "Scripts", "--allow", "tools.run"],
                                env=env, capture_output=True, text=True, timeout=60)
        if mode == "invalid":
            if not result.returncode or output.exists() or "cycle" not in (result.stderr + result.stdout).lower():
                raise ValueError(f"Expected script cycle refusal without a save: {result}")
        elif result.returncode:
            raise ValueError(result.stderr or result.stdout)

    invalid = edit(True, cycle=True)
    refused, = mcp(cli, source, [(tool, invalid)], expect_error=True)
    if not refused["isError"] or "cycle" not in refused["content"][0]["text"].lower():
        raise ValueError(f"Expected MCP cycle refusal: {refused}")
    script(invalid, "invalid")
    for mode in ("direct", "realized"):
        args = edit(mode == "realized")
        result = mcp(cli, source, [(tool, args), ("scene_undo", {}), ("scene_redo", {}),
                                   ("scene_save", dict(path=str(work / f"mcp-{mode}.macpoly"), saveCopy=True))])
        if result[0]["faces"] != 4 or result[0]["copies"] != 0:
            raise ValueError(f"Unexpected MCP geometry: {result[0]}")
        if (result[1]["history"]["undoCount"] != 0 or result[2]["history"]["undoCount"] != 1
                or result[1]["semanticHash"] == result[2]["semanticHash"]):
            raise ValueError("Expected one reversible MCP graph edit")
        script(args, mode)
    subprocess.run([exe, work, "inspect"], env=env, check=True, timeout=60)
    rows = json.loads((work / "captures.json").read_text())
    volumes = {f"{route}-{mode}": check(rows[f"{route}-{mode}"]) for route in ("native", "mcp", "python")
               for mode in ("direct", "realized")}
    report = dict(signedVolumes=volumes, undo=["native", "mcp"], cycleRefused=["native", "mcp", "python"])
    (work / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build/DerivedData")
    args = parser.parse_args()
    run(args.out.resolve(), args.derived_data.resolve())
