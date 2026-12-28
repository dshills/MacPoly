"""Nested shelves. Run after building the Debug MacPoly app and CLI."""
import argparse
from itertools import product
import json
import os
from pathlib import Path
import subprocess

from keyboard import ROOT, build_probe
from motion import mcp


def graph(reverse, staged):
    steps = []

    def add(kind, label, **settings):
        steps.append(dict(do="add", kind=kind, name=label, settings=settings))

    def wire(source, target, port="Geometry"):
        steps.append({"do": "connect", "from": source, "to": target, "toSocket": port})

    def points(name, step):
        add("curveLine", name + " line", end=[step, 0, 0])
        add("curveToPoints", name, count=2)
        wire(name + " line", name, "Curve")

    add("primitiveCube", "Unit", size=1)
    points("Sites", 3)
    add("instanceOnPoints", "Pair", alignNormal=False)
    wire("Unit", "Pair", "Instance")
    wire("Sites", "Pair", "Points")
    add("storeValue", "Slots", on="instance", name="Slot")
    wire("Pair", "Slots")
    for branch, x, side in [("Left", -6, 2), ("Right", 6, 5)]:
        add("transform", "Move " + branch, translation=[x, 0, 0])
        wire("Slots", "Move " + branch)
        add("storeValue", branch, on="instance", name="Side", value=side)
        wire("Move " + branch, branch)
    add("joinGeometry", "Join")
    wire("Left" if reverse else "Right", "Join", "GeometryB")
    wire("Right" if reverse else "Left", "Join", "GeometryA")
    points("Rows", 24)
    add("storeOnPoints", "Banks", name="Bank")
    wire("Rows", "Banks", "Points")
    add("instanceOnPoints", "Shelves", alignNormal=False)
    wire("Join", "Shelves", "Instance")
    wire("Banks", "Shelves", "Points")
    last = "Shelves"
    if staged:
        add("realizeInstances", "Outer", depth=1)
        wire(last, "Outer")
        last = "Outer"
    add("realizeInstances", "Realize")
    wire(last, "Realize")
    wire("Realize", "Group Output")
    return steps


def edits(steps):
    index = dict(version=1, groups=[], sockets=[], nodes=[dict(id="i", op="index", inputs={}, muted=False)],
                 outputs=dict(value="i"))
    return [("geo_nodes_edit_graph", dict(object="Cube", steps=steps))] + [
        ("geo_nodes_edit_fields", dict(object="Cube", node=name, programJSON=json.dumps(index)))
        for name in ("Slots", "Banks")]


def script_run(work, cli, project, calls, output):
    script = work / "shelves.py"
    lines = ['import macpoly', 'with macpoly.script("Shelves", needs=["tools.run"]) as scene:']
    for tool, args in calls:
        payload = {("program_json" if key == "programJSON" else key): value for key, value in args.items()}
        lines.append(f'    scene.tools.{tool}(**{payload!r})')
    script.write_text("\n".join(lines) + "\n")
    return subprocess.run([cli, "script", "run", script, "--project", project, "--libraries", ROOT / "Scripts",
                           "--allow", "tools.run", "--output", output], capture_output=True, text=True, timeout=60)


def generate(work, cli):
    project = work / "source.macpoly"
    bad = graph(False, False)
    next(s for s in bad if s.get("name") == "Right")["settings"]["name"] = ""
    refused = edits(bad)[:1]
    if not mcp(cli, project, refused, expect_error=True)[0]["isError"]:
        raise ValueError("MCP accepted an empty name")
    failed = work / "invalid.macpoly"
    if not script_run(work, cli, project, refused, failed).returncode or failed.exists():
        raise ValueError("Python wrote a project for an invalid graph")
    for i, case in enumerate(product((False, True), repeat=2)):
        calls = edits(graph(*case))
        mcp(cli, project, calls + [("scene_save", dict(path=str(work / f"mcp-{i}.macpoly"), saveCopy=True))])
        result = script_run(work, cli, project, calls, work / f"python-{i}.macpoly")
        if result.returncode:
            raise ValueError(result.stderr)


def check(cases, route):
    # Coordinates and labels define the answer even if both renderers make the same mistake.
    expected = sorted([24*bank + x + 3*slot + dx, y, z, slot, side, bank]
                      for bank, (x, side), slot, dx, y, z in product(
                          range(2), [(-6, 2), (6, 5)], range(2), *[(-0.5, 0.5)]*3))
    if len(cases) != 4:
        raise ValueError(f"{route} missing cases")
    for i, case in enumerate(cases):
        if case["faces"] != 48 or case["edges"] != 96 or sorted(case["rows"]) != expected:
            raise ValueError(f"{route} case {i} changed shelf geometry or tags")


def run(work, derived, blender):
    work.mkdir(parents=True)
    exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([exe, work, "source"], check=True, env=env, timeout=60)
    generate(work, derived / "Build/Products/Debug/macpoly")
    subprocess.run([exe, work, "check"], check=True, env=env, timeout=60)
    for route in ("editor", "mcp", "python"):
        check(json.loads((work / f"{route}.json").read_text()), route)
    profile = work / "profile"
    profile.mkdir()
    subprocess.run([blender, "-b", "--factory-startup", "--offline-mode", "-t", "1", "--disable-autoexec",
                    "--python-exit-code", "1", "--python", Path(__file__).with_name("geometry_shelves_blender.py").resolve(),
                    "--", work], check=True, timeout=90,
                   env=dict(os.environ, HOME=str(profile), BLENDER_USER_RESOURCES=str(profile)))
    reference = json.loads((work / "blender.json").read_text())
    check(reference["cases"], "Blender")
    print(f'PASS 4 shelf graphs, editor/MCP/Python and Blender {reference["version"]} {reference["build"]}')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build/DerivedData")
    parser.add_argument("--blender", type=Path, default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    run(args.out.resolve(), args.derived_data.resolve(), args.blender)
