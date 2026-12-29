"""Nested shelves. Run after building the Debug MacPoly app and CLI."""
import argparse
from itertools import product
import json
import os
from pathlib import Path
import subprocess

from keyboard import ROOT, build_probe
from motion import mcp


LABELS = {"paired": ["Slot", "Side", "Bank"], "single": ["Left", "Right", "Bank"],
          "disjoint": ["Left", "Right", "Bank"], "color": ["Tint", "Bank"], "mixed": ["Level", "Bank"],
          "scalarVector": ["Axis", "Bank"], "vectorColor": ["Coat", "Bank"],
          "nested": ["Level", "Axis", "Coat", "Tint", "Bank"], "empty": ["Level", "Bank"],
          "sparse": ["Slot", "Side", "Bank"]}
CASES = list(product(LABELS, (False, True), (False, True)))


def graph(layout, reverse, staged):
    steps = []

    def add(kind, label, **settings):
        steps.append(dict(do="add", kind=kind, name=label, settings=settings))

    def wire(source, target, port="Geometry"):
        steps.append({"do": "connect", "from": source, "to": target, "toSocket": port})

    def points(name, step, count=2):
        add("curveLine", name + " line", end=[step * (count - 1), 0, 0])
        add("curveToPoints", name, count=count)
        wire(name + " line", name, "Curve")

    add("primitiveCube", "Unit", size=1)
    points("Sites", 3)
    add("instanceOnPoints", "Pair", alignNormal=False)
    wire("Unit", "Pair", "Instance")
    wire("Sites", "Pair", "Points")
    shared = "Pair"
    if layout in ("paired", "sparse"):
        shared = "Slots"
        add("storeValue", shared, on="instance", name="Slot")
        wire("Pair", shared)
    elif layout == "empty":
        add("storeOnPoints", "Filtered Color", name="Level")
        wire("Sites", "Filtered Color", "Points")
        add("storeOnPoints", "Filtered Flag", name="Orphan")
        wire("Filtered Color", "Filtered Flag", "Points")
        add("instanceOnPoints", "Empty", alignNormal=False)
        wire("Unit", "Empty", "Instance")
        wire("Filtered Flag", "Empty", "Points")
        shared = "Live Pair"
        add("joinGeometry", shared)
        wire("Pair" if reverse else "Empty", shared, "GeometryA")
        wire("Empty" if reverse else "Pair", shared, "GeometryB")
    branches = []
    for branch, x, side in [("Left", -6, 2), ("Right", 6, 5)]:
        if layout == "nested" and branch == "Right":
            # The right pair is one direct mesh alongside the two left instances.
            for i in range(2):
                add("transform", f"Box {i}", translation=[x + 3*i, 0, 0])
                wire("Unit", f"Box {i}")
            add("joinGeometry", "Direct")
            wire("Box 0", "Direct", "GeometryA")
            wire("Box 1", "Direct", "GeometryB")
            branches.append("Direct")
            continue
        add("transform", "Move " + branch, translation=[x, 0, 0])
        wire(shared, "Move " + branch)
        if layout == "nested":
            last = "Move Left"
            for tag in ("Level", "Axis", "Coat", "Tint"):
                add("storeValue", "Inner " + tag, on="instance", name=tag)
                wire(last, "Inner " + tag)
                last = "Inner " + tag
            branches.append(last)
        elif layout == "empty" or (layout in ("single", "color") and branch == "Right"):
            branches.append("Move " + branch)
        else:
            if layout == "color":
                add("storeValue", branch, on="instance", name="Tint")
            elif layout == "mixed":
                add("storeValue", branch, on="instance", name="Level", value=5.25)
            elif layout in ("scalarVector", "vectorColor"):
                add("storeValue", branch, on="instance", name=LABELS[layout][0])
            else:
                add("storeValue", branch, on="instance", name="Side" if layout in ("paired", "sparse") else branch, value=side)
            wire("Move " + branch, branch)
            branches.append(branch)
    add("joinGeometry", "Join")
    if reverse:
        branches.reverse()
    wire(branches[1], "Join", "GeometryB")
    wire(branches[0], "Join", "GeometryA")
    points("Rows", 24, 65 if layout == "sparse" else 2)
    add("storeOnPoints", "Banks", name="Bank")
    wire("Rows", "Banks", "Points")
    outer = "Banks"
    if layout == "nested":
        for tag, value in (("Level", 5.25), ("Axis", 2.5), ("Coat", 0)):
            add("storeOnPoints", "Outer " + tag, name=tag, value=value)
            wire(outer, "Outer " + tag, "Points")
            outer = "Outer " + tag
    elif layout == "empty":
        outer = "Outer Level"
        add("storeOnPoints", outer, name="Level", value=-5.625)
        wire("Banks", outer, "Points")
    elif layout == "color":
        outer = "Outer Tint"
        add("storeOnPoints", outer, name="Tint")
        wire("Banks", outer, "Points")
    elif layout in ("single", "disjoint"):
        for name, value in (("Left", 99.5), ("Right", 44.5)):
            add("storeOnPoints", "Outer " + name, name=name, value=value)
            wire(outer, "Outer " + name, "Points")
            outer = "Outer " + name
    last = "Sparse Shelves" if layout == "sparse" else "Shelves"
    add("instanceOnPoints", last, alignNormal=False)
    wire("Join", last, "Instance")
    wire(outer, last, "Points")
    if staged:
        add("realizeInstances", "Outer", depth=1)
        wire(last, "Outer")
        last = "Outer"
    add("realizeInstances", "Realize")
    wire(last, "Realize")
    wire("Realize", "Group Output")
    return steps


def edits(steps):
    calls = [("geo_nodes_edit_graph", dict(object="Cube", steps=steps))]
    for step in steps:
        name = step.get("name")
        label = step.get("settings", {}).get("name")
        if name == "Sparse Shelves":
            nodes = [dict(id="i", op="index", inputs={}, muted=False),
                     dict(id="cut", op="constant", inputs={}, muted=False, value={"int": {"_0": 62}}),
                     dict(id="keep", op="greaterThan", inputs={"a": "i", "b": "cut"}, muted=False)]
            program = dict(version=1, groups=[], sockets=[], nodes=nodes, outputs=dict(selection="keep"))
            calls.append(("geo_nodes_edit_fields", dict(object="Cube", node=name, programJSON=json.dumps(program))))
            continue
        if name in ("Slots", "Banks", "Inner Level") or (name == "Left" and label in ("Level", "Axis")):
            field = dict(id="i", op="index", inputs={}, muted=False)
        elif name in ("Empty", "Filtered Flag"):
            field = dict(id="i", op="constant", inputs={}, muted=False, value={"bool": {"_0": name == "Filtered Flag"}})
        elif name == "Filtered Color" or (label in ("Tint", "Axis", "Coat") and name != "Outer Axis"):
            if label == "Tint" or name == "Filtered Color":
                value = [1, 1, 1, 1] if name == "Outer Tint" else [0.25, 0.5, 0.75, 0.625]
            elif label == "Coat" and name in ("Right", "Outer Coat"):
                value = [0.875, 0.25, 0.5, 0.625]
            else:
                value = [0.25, 0.5, 0.75]
            kind = "vec3" if len(value) == 3 else "color"
            field = dict(id="i", op="constant", inputs={}, muted=False, value={kind: {"_0": value}})
        else:
            continue
        output = "selection" if name == "Empty" else "value"
        program = dict(version=1, groups=[], sockets=[], nodes=[field], outputs={output: "i"})
        calls.append(("geo_nodes_edit_fields", dict(object="Cube", node=name, programJSON=json.dumps(program))))
    return calls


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
    bad = graph("paired", False, False)
    next(s for s in bad if s.get("name") == "Right")["settings"]["name"] = ""
    refused = edits(bad)[:1]
    if not mcp(cli, project, refused, expect_error=True)[0]["isError"]:
        raise ValueError("MCP accepted an empty name")
    failed = work / "invalid.macpoly"
    if not script_run(work, cli, project, refused, failed).returncode or failed.exists():
        raise ValueError("Python wrote a project for an invalid graph")
    for i, case in enumerate(CASES):
        calls = edits(graph(*case))
        mcp(cli, project, calls + [("scene_save", dict(path=str(work / f"mcp-{i}.macpoly"), saveCopy=True))])
        result = script_run(work, cli, project, calls, work / f"python-{i}.macpoly")
        if result.returncode:
            raise ValueError(result.stderr)


def check(cases, route):
    # Coordinates and labels define the answer even if both renderers make the same mistake.
    if len(cases) != len(CASES):
        raise ValueError(f"{route} missing cases")
    for i, (case, (layout, _, _)) in enumerate(zip(cases, CASES)):
        expected = []
        banks = (63, 64) if layout == "sparse" else (0, 1)
        for bank, (x, side), slot in product(banks, [(-6, 2), (6, 5)], range(2)):
            # The outer points supply Right only if neither inner branch authored it.
            left = 2 if x < 0 else 0
            right = 44.5 if layout == "single" else (5 if x > 0 else 0)
            if layout == "color":
                tags = [0.25, 0.5, 0.75, 0.625, bank] if x < 0 else [0, 0, 0, 0, bank]
            elif layout == "nested":
                if x < 0:
                    tags = [slot, 0.25, 0.5, 0.75, 0.25, 0.5, 0.75, 1, 0.25, 0.5, 0.75, 0.625, bank]
                else:
                    tags = [5.25, 2.5, 2.5, 2.5, 0.875, 0.25, 0.5, 0.625, 0, 0, 0, 0, bank]
            elif layout == "empty":
                tags = [-5.625, bank]
            elif layout == "mixed":
                tags = [slot if x < 0 else 5.25, bank]
            elif layout == "scalarVector":
                tags = [slot, slot, slot, bank] if x < 0 else [0.25, 0.5, 0.75, bank]
            elif layout == "vectorColor":
                tags = [0.25, 0.5, 0.75, 1, bank] if x < 0 else [0.875, 0.25, 0.5, 0.625, bank]
            else:
                tags = [slot, side, bank] if layout in ("paired", "sparse") else [left, right, bank]
            for dx, y, z in product((-0.5, 0.5), repeat=3):
                expected.append([24*bank + x + 3*slot + dx, y, z, *tags])
        expected.sort()
        if route != "Blender" and case["sources"] != (6 if layout == "nested" else 8):
            raise ValueError(f"{route} case {i} lost realized copy IDs")
        if case["faces"] != 48 or case["edges"] != 96 or sorted(case["rows"]) != expected:
            raise ValueError(f"{route} case {i} changed shelf geometry or tags")


def run(work, derived, blender):
    work.mkdir(parents=True)
    exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([exe, work, "source"], check=True, env=env, timeout=60)
    labels = [LABELS[layout] for layout, _, _ in CASES]
    (work / "labels.json").write_text(json.dumps(labels))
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
    print(f'PASS {len(CASES)} shelf graphs, editor/MCP/Python and Blender {reference["version"]} {reference["build"]}')


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build/DerivedData")
    parser.add_argument("--blender", type=Path, default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    run(args.out.resolve(), args.derived_data.resolve(), args.blender)
