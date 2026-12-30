"""Q13 Cube and Join Geometry. Build the Debug app first, then choose a fresh --out directory."""
import argparse
from collections import Counter
from itertools import product
import json
import math
import os
from pathlib import Path
import subprocess

from keyboard import ROOT, build_probe
from motion import mcp

# Binary fractions keep all expected corners exactly representable in both engines.
SINGLE = [[dict(size=s, x=0)] for s in (0.125, 1, 3.5, 8)]
SINGLE.append([dict(size=2, x=0, useDefault=True)])
PAIR = [dict(size=0.125, x=-2), dict(size=3.5, x=4)]
CASES = [dict(boxes=boxes, dropFirst=False) for boxes in SINGLE]
CASES += [dict(boxes=boxes, dropFirst=drop) for drop in (False, True) for boxes in (PAIR, PAIR[::-1])]


CASES += [dict(boxes=[dict(size=xyz, x=0)], dropFirst=False)
          for xyz in ([0.125, 1, 3.5], [2, 4, 8], [8, 2, 4])]
BOX_PAIR = [dict(size=[1, 2, 4], x=-2), dict(size=[2, 4, 8], x=4)]
# Retain each branch as one shared copy. Connect B first, but expect A first.
CASES += [dict(boxes=boxes, dropFirst=drop, copies=True)
          for drop in (False, True) for boxes in (BOX_PAIR, BOX_PAIR[::-1])]
# Mix Group Input (a mesh of three loose vertices) and a box.
LOOSE = [[-4, 0, 0], [-5, 2, 1], [-6, -1, 3]]
CASES += [dict(boxes=[BOX_PAIR[1]], dropFirst=False, loose=port, copyLoose=points, copies=solid)
          for port, points, solid in product((0, 1), (False, True), (False, True))]
SHARED = len(CASES)
# Blender permits collapsed cubes. MacPoly promises positive editable dimensions.
CASES += [dict(boxes=[dict(size=size, x=0)], dropFirst=False) for size in (0, -1, 2e6, [4, 0, 1], [2e6, -2, 1])]


def require(ok, message):
    if not ok:
        raise ValueError(message)


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return tuple(a[i-2] * b[i-1] - a[i-1] * b[i-2] for i in range(3))


def dimensions(box):
    size = box["size"]
    return size if isinstance(size, list) else [size] * 3


def check(boxes, row, loose=None, copyLoose=False, copies=False):
    """Check loose vertex order and every oriented polygon independently of box vertex numbering."""
    vertices = list(map(tuple, row["vertices"]))
    faces = row["faces"]
    if loose is not None:
        # Direct mesh components precede realized copies. Components of
        # the same kind stay in displayed input order.
        first = loose == 0 if copyLoose == copies else not copyLoose
        start = 0 if first else len(vertices) - len(LOOSE)
        require(row["vertices"][start:start+len(LOOSE)] == LOOSE, "loose vertex loss, reordering or displacement")
        base = len(LOOSE) if first else 0
        vertices = vertices[base:len(vertices) if first else start]
        faces = [[v - base for v in face] for face in faces]
    expected = {}
    for box in boxes:
        half = [side / 2 for side in dimensions(box)]
        x = box["x"]
        corners = [(x + dx, y, z) for dx, y, z in product(*[(-h, h) for h in half])]
        for axis in range(3):
            for sign in (-1, 1):
                plane = (x if axis == 0 else 0) + sign * half[axis]
                side = frozenset(p for p in corners if p[axis] == plane)
                expected[side] = tuple(sign if i == axis else 0 for i in range(3))
    require(len(vertices) == len(set(vertices)) == 8 * len(boxes), "vertex count or duplicates")
    require(len(faces) == len(expected) == 6 * len(boxes), "face count")
    edges, areas, volumes = Counter(), [], []
    for face in faces:
        require(len(face) == len(set(face)) == 4 and
                all(type(i) is int and 0 <= i < len(vertices) for i in face), "invalid quad")
        points = [vertices[i] for i in face]
        normal = expected.pop(frozenset(points), None)
        require(normal is not None, "missing, duplicate or misplaced face")
        edges.update(zip(face, face[1:] + face[:1]))
        a, b, c, d = points
        for u, v in [(b, c), (c, d)]:
            area_vector = cross(sub(u, a), sub(v, a))
            require(dot(normal, area_vector) > 0, "inverted or crossed quad")
            areas.append(math.hypot(*area_vector) / 2)
            volumes.append(dot(a, area_vector))
    require(len(edges) == 24 * len(boxes) and
            all(n == edges[j, i] == 1 for (i, j), n in edges.items()), "unpaired edge")
    area, volume = math.fsum(areas), math.fsum(volumes) / 6
    expected_area = sum(2 * (x*y + y*z + z*x) for x, y, z in map(dimensions, boxes))
    require(math.isclose(area, expected_area, rel_tol=1e-12), "surface area")
    require(math.isclose(volume, sum(math.prod(dimensions(b)) for b in boxes), rel_tol=1e-12), "signed volume")
    require(row.get("edges") == len(edges) // 2, "unexpected edge count")
    return dict(vertices=len(row["vertices"]), edges=len(edges) // 2, faces=len(faces), area=area, volume=volume)


def steps(boxes, dropFirst, copies=False, loose=None, copyLoose=False):
    edits, branches = [], []

    def connect(source, target, socket="Geometry"):
        edits.append({"do": "connect", "from": source, "to": target, "toSocket": socket})

    if copies or copyLoose:
        edits.append(dict(do="add", kind="curveLine", name="Line", settings=dict(end=[1, 0, 0])))
        edits.append(dict(do="add", kind="curveToPoints", name="Origin", settings=dict(count=1)))
        connect("Line", "Origin", "Curve")
    for i, box in enumerate(boxes):
        name = f"Box {i}"
        settings = {} if box.get("useDefault") else dict(size=box["size"])
        edits.append(dict(do="add", kind="primitiveCube", name=name, settings=settings))
        if box["x"]:
            move = f"Move {i}"
            edits.append(dict(do="add", kind="transform", name=move, settings=dict(translation=[box["x"], 0, 0])))
            connect(name, move)
            name = move
        branches.append(name)
    if loose is not None:
        branches.insert(loose, "Group Input")
    for i, name in enumerate(branches):
        if (copyLoose if i == loose else copies):
            copy = f"Copy {i}"
            edits.append(dict(do="add", kind="instanceOnPoints", name=copy))
            connect("Origin", copy, "Points")
            connect(name, copy, "Instance")
            branches[i] = copy
    if len(branches) == 2:
        edits.append(dict(do="add", kind="joinGeometry", name="Join"))
        for i in ((1, 0) if copies or copyLoose else (0, 1)):
            connect(branches[i], "Join", ("GeometryA", "GeometryB")[i])
        joined = "Join"
        if copies or copyLoose:
            joined = "Realize"
            edits.append(dict(do="add", kind="realizeInstances", name=joined))
            connect("Join", joined)
        if dropFirst:
            edits.append(dict(do="add", kind="deleteGeometry", name="Cut", settings=dict(domain="face")))
            connect(joined, "Cut")
            connect("Cut", "Group Output")
        else:
            connect(joined, "Group Output")
    else:
        connect(branches[0], "Group Output")
    return edits


def run(work, derived, blender):
    work.mkdir(parents=True)
    (work / "cases.json").write_text(json.dumps(CASES))
    cli = derived / "Build/Products/Debug/macpoly"
    exe = build_probe(derived, work, Path(__file__).with_suffix(".swift"))
    env = dict(os.environ, MACPOLY_ISOLATED_DEFAULTS="1", MACPOLY_RECOVERY_DIR=str(work / "recovery"))
    subprocess.run([exe, work, "create"], env=env, check=True, timeout=60)
    project = work / "source.macpoly"
    script = work / "edit.py"
    invalid = steps([dict(size=[1, 2], x=0)], False)
    refusal = mcp(cli, project, [("geo_nodes_edit_graph", dict(object="Cube", steps=invalid))], expect_error=True)
    require(refusal[0]["isError"], "MCP accepted invalid size")
    script.write_text('import macpoly\nwith macpoly.script("Bad size", needs=["tools.run"]) as scene:\n'
                      + f'    scene.tools.geo_nodes_edit_graph(object="Cube", steps={invalid!r})\n')
    failed = work / "invalid.macpoly"
    proc = subprocess.run([cli, "script", "run", script, "--project", project, "--output", failed,
                           "--libraries", ROOT / "Scripts", "--allow", "tools.run"], capture_output=True, timeout=60)
    require(proc.returncode and not failed.exists(), "script wrote a project after invalid size")
    for i, case in enumerate(CASES):
        calls = [("geo_nodes_edit_graph", dict(object="Cube", steps=steps(**case)))]
        if case["dropFirst"]:
            fields = dict(object="Cube", node="Cut", programJSON=(work / "index.json").read_text())
            calls.append(("geo_nodes_edit_fields", fields))
        mcp(cli, project, calls + [("scene_save", dict(path=str(work / f"mcp-{i}.macpoly"), saveCopy=True))])
        script_calls = [(tool, {("program_json" if key == "programJSON" else key): value
                                for key, value in args.items()}) for tool, args in calls]
        script.write_text('import macpoly\nwith macpoly.script("Boxes", needs=["tools.run"]) as scene:\n'
                          + "".join(f'    scene.tools.{tool}(**{args!r})\n' for tool, args in script_calls))
        subprocess.run([cli, "script", "run", script, "--project", project, "--output", work / f"python-{i}.macpoly",
                        "--libraries", ROOT / "Scripts", "--allow", "tools.run"], check=True, timeout=60)
    subprocess.run([exe, work, "inspect"], env=env, check=True, timeout=60)
    (work / "blender_cases.json").write_text(json.dumps(CASES[:SHARED + 1]))
    profile = work / "profile"
    profile.mkdir()
    subprocess.run([blender, "-b", "-t", "1", "--factory-startup", "--disable-autoexec", "--python-exit-code", "1",
                    "--python", Path(__file__).with_name("cube_join_blender.py").resolve(), "--", work],
                   env=dict(os.environ, HOME=str(profile), BLENDER_USER_RESOURCES=str(profile)), check=True, timeout=90)
    reference = json.loads((work / "blender.json").read_text())
    captures = {name: json.loads((work / f"{name}.json").read_text()) for name in ("native", "mcp", "python")}
    captures["blender"] = reference.pop("rows")
    collapsed = captures["blender"].pop()
    require(len(collapsed["vertices"]) == 8 and all(v == [0, 0, 0] for v in collapsed["vertices"])
            and len(collapsed["faces"]) == 6 and all(len(face) == 4 for face in collapsed["faces"]),
            "Blender zero-size behavior changed")
    results = {}
    for name, rows in captures.items():
        count = SHARED if name == "blender" else len(CASES)
        require(len(rows) == count, f"{name} missing captures")
        results[name] = []
        for i, (case, row) in enumerate(zip(CASES, rows)):
            boxes = [dict(box, size=[min(1e6, max(1e-5, x)) for x in dimensions(box)])
                     for box in case["boxes"]]
            if name != "blender":
                require(row["sizes"] == [b["size"] for b in boxes], f"{name} case {i}: saved size")
            try:
                options = {key: value for key, value in case.items() if key not in ("boxes", "dropFirst")}
                results[name].append(check(boxes[1:] if case["dropFirst"] else boxes, row, **options))
            except ValueError as error:
                raise ValueError(f"{name} case {i}: {error}") from error
        require(results[name] == results["native"][:count], f"{name} measurement difference")
    report = dict(blender=reference, surfaces=list(results), measurements=results["native"][:SHARED],
                  macpolyBounds=results["native"][SHARED:], blenderZero="8 coincident vertices, 6 quads")
    (work / "report.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print(json.dumps(report))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--derived-data", type=Path, default=ROOT / ".build/DerivedData")
    parser.add_argument("--blender", type=Path, default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    run(args.out.resolve(), args.derived_data.resolve(), args.blender)
