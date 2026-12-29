"""Return the edited Autumn Island forest through a static frame-10 GLB."""
import argparse
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import time

from challenge_forest import shared_geometry
from fixtures import ROOT, digest, write_json
from production_frames import require


def load(path):
    return json.loads(path.read_text())


def inspect_glb(path, final):
    with path.open("rb") as stream:
        magic, version, size, length, tag = struct.unpack("<4sIII4s", stream.read(20))
        require((magic, version, size, tag) == (b"glTF", 2, path.stat().st_size, b"JSON"), "Invalid GLB")
        graph = json.loads(stream.read(length))
    require(not graph.get("animations"), "Expected a static delivery")
    keys = set()
    for node in graph["nodes"]:
        if node.get("name", "").startswith("Placement_"):
            key = node["extras"]["macpolyStableID"]
            require(key not in keys and node["name"] == "Placement_" + key, "Invalid GLB identity")
            keys.add(key)
    require(keys == final.keys() and shared_geometry(path) == 633, "Wrong GLB inventory or sharing")


def shape(tree):
    # Canonicalize cyclic permutations and face order, preserving winding, slot and multiplicity.
    result = []
    for points in tree["geometry"]:
        faces = []
        for i in range(0, len(points), 3):
            a, b, c = map(tuple, points[i:i+3])
            faces.append(min((a, b, c), (b, c, a), (c, a, b)))
        result.append(sorted(faces))
    return result


def check(trees, final, prototype):
    require(trees.keys() == final.keys() and len(trees) == 731, "Wrong tree inventory")
    worst_matrix = worst_color = 0
    variants = {}
    for key, tree in trees.items():
        require(shape(tree) == prototype, f"Changed oriented triangles on {key}")
        error = math.dist(tree["matrix"], final[key]["matrix"])
        require(error < 1e-5, f"Moved tree {key}: {error}")
        worst_matrix = max(worst_matrix, error)
        tint = tuple(final[key]["tint"])
        pair = tuple(tuple(c) for c in tree["colors"])
        require(len(pair) == 2, "Missing material")
        for color, factor in zip(pair, [(0.93, 0.92, 0.93, 1), (0.4, 0.14, 0.05, 1)]):
            error = math.dist(color, [a*b for a, b in zip(tint, factor)])
            require(error < 1e-5, f"Changed tint {key}: {error}")
            worst_color = max(worst_color, error)
        require(variants.setdefault(tint, pair) == pair, "Inconsistent colors")
    require(len(set(variants.values())) == len(variants) == 633, "Collapsed tints")
    return dict(placements=len(trees), variants=len(variants), maxMatrixError=worst_matrix,
                maxColorError=worst_color, orientedTriangles=52*len(trees))


def mesh_count(trees, final, mode, out):
    if mode == "native":
        objects = load(out / "Autumn-10.macpoly/scene.json")["objects"]
        meshes = {obj["name"].removeprefix("Placement_"): obj["meshID"]
                  for obj in objects if obj["name"].startswith("Placement_")}
    else:
        meshes = {key: tree["mesh"] for key, tree in trees.items()}
    require(meshes.keys() == final.keys(), "Missing placement mesh")
    by_tint = {}
    for key, mesh in meshes.items():
        tint = tuple(final[key]["tint"])
        require(by_tint.setdefault(tint, mesh) == mesh, "Repeated tint lost mesh sharing")
    count = len(set(by_tint.values()))
    require(count == (1 if mode == "export" else 633), f"Unexpected mesh count in {mode}")
    return count


def negative(trees, final, prototype):
    key = next(iter(trees))
    original = trees[key]
    for kind, message in [("matrix", "Moved tree"), ("colors", "Changed tint"),
                          ("geometry", "Changed oriented triangles")]:
        tree = json.loads(json.dumps(original))
        if kind == "matrix":
            tree[kind][12] += 0.01
        elif kind == "colors":
            tree[kind][0][0] += 0.01
        else:
            face = tree[kind][0]
            face[0], face[1] = face[1], face[0]
        trees[key] = tree
        try:
            check(trees, final, prototype)
        except ValueError as exc:
            require(str(exc).startswith(message), str(exc))
        else:
            raise ValueError(f"Missed corrupted {kind}")
        finally:
            trees[key] = original


def run(growth, edit, products, out, blender):
    require(not any(p in out.parents for p in (growth, edit, products)), "Use an independent folder")
    source = edit / "Autumn-crowns.blend"
    receipt = load(edit / "report.json")
    require(receipt["sourceSHA256"] == digest(growth / "Autumn-growth.blend") and
            receipt["blendSHA256"] == digest(source), "Wrong growth or edit project")
    final = load(growth / "final.json")
    out.mkdir(parents=True)
    config = out / "config"
    config.mkdir()
    helper = out / "reader"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-target",
                    "arm64-apple-macos15.0", "-O", "-j", "2", "-module-cache-path", out / "Modules",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    "-lPolyExchange", "-lPolyStorage", "-lPolyEvaluation", "-lPolyAutomation",
                    "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz", Path(__file__).with_suffix(".swift"),
                    Path(__file__).with_name("challenge_forest_measure.swift"), "-o", helper], check=True, timeout=180)
    target = out / "Autumn-10.glb"
    driver = Path(__file__).with_name("challenge_forest_return_blender.py")
    report = dict(frame=10, animated=False, seconds={}, sourceSHA256=receipt["blendSHA256"],
                  exchangeSHA256=digest(products / "libPolyExchange.a"))
    env = dict(os.environ, BLENDER_USER_CONFIG=str(config), MACPOLY_SIMULATE_NO_METAL="1",
               MACPOLY_ISOLATED_DEFAULTS="1")
    for mode in ("export", "reimport", "native"):
        command = [helper, out] if mode == "native" else [
            blender, "-b", "-t", "2", "--factory-startup", "--offline-mode", "--disable-autoexec",
            "--python-exit-code", "1", "--python", driver, "--", mode, source, out]
        start = time.perf_counter()
        with (out / (mode + ".log")).open("x") as log:
            subprocess.run(command, env=env, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
        report["seconds"][mode] = time.perf_counter() - start
        trees = load(out / (mode + ".json"))
        if mode == "export":
            report.update(bytes=target.stat().st_size, glbSHA256=digest(target),
                          blender=(out / "export.version").read_text())
            inspect_glb(target, final)
            sample = next(iter(trees.values()))
            prototype = shape(sample)
            require(list(map(len, prototype)) == [24, 28], "Unexpected triangle counts")
            crown = sample["geometry"][0]
            dims = [min(p[1] for p in crown), max(p[1] for p in crown), max(math.hypot(x, z) for x, _, z in crown)]
            require(math.dist(dims, [0.4, 2.6, 0.775]) < 1e-5, "Missing crown edit")
        report[mode] = check(trees, final, prototype)
        report[mode]["meshes"] = mesh_count(trees, final, mode, out)
        if mode == "native":
            negative(trees, final, prototype)
            report["rejected"] = ["translation", "tint", "winding"]
            report["importWarnings"] = len(load(out / "import.json")["warnings"])
    require(digest(target) == report["glbSHA256"] and digest(source) == receipt["blendSHA256"], "File changed")
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("growth", type=Path, help="Native growth measurements from challenge_forest_growth.py")
    parser.add_argument("edit", type=Path, help="Edited project from challenge_forest_edit.py")
    parser.add_argument("products", type=Path, help="Matching build products directory")
    parser.add_argument("out", type=Path, help="New output directory")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.growth.resolve(), args.edit.resolve(), args.products.resolve(), args.out.resolve(), args.blender)
