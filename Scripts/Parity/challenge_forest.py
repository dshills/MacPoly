"""Export frozen Autumn Island snapshots and check actual Blender geometry and colors."""
import argparse
import json
import math
import os
from pathlib import Path
import struct
import subprocess
import time

from fixtures import ROOT, digest, write_json
from production_frames import require

COUNTS = {0: 645, 10: 731}


def native_reader(package, products, out):
    source = Path(__file__).with_suffix(".swift")
    reader = out / "native"
    libs = ["PolyEvaluation", "PolyStorage", "PolyAutomation", "PolyCore", "PolyGeometry"]
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-target",
                    "arm64-apple-macos15.0", "-O", "-j", "2", "-module-cache-path", out / "Modules",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    *["-l" + lib for lib in libs], "-lc++", "-lz", source, "-o", reader],
                   timeout=180, check=True)
    subprocess.run([reader, package, out], timeout=60, check=True)


def export(cli, package, out):
    times = {}
    command = [cli, "export", package, "--format", "glb", "--json", "--output"]
    for name, extra, code, error in (("animated", [], 3, "GLB_PLACEMENT_UNSUPPORTED"),
                                     ("lighting", ["--current-pose", "0"], 4, "loss.lighting")):
        target = out / f"{name}.glb"
        denied = subprocess.run([*command, target, *extra], capture_output=True, timeout=120)
        receipt = json.loads(denied.stdout)
        write_json(out / f"{name}-refused.json", receipt)
        require(denied.returncode == code and not target.exists() and
                [e["code"] for e in receipt["errors"]] == [error], f"Expected {error} refusal")
    for frame in COUNTS:
        target = out / f"forest-{frame}.glb"
        start = time.perf_counter()
        result = subprocess.check_output([*command, target, "--current-pose", str(frame),
                                          "--allow-loss", "lighting"], timeout=120)
        times[frame] = time.perf_counter() - start
        receipt = json.loads(result)
        write_json(out / f"export-{frame}.json", receipt)
        delivery, = receipt["outputs"]
        require(delivery["frame"] == frame and digest(target) == delivery["sha256"] and
                receipt["result"]["exportedClips"] == 0, "Wrong GLB snapshot")
    return times


def shared_geometry(path):
    # A glTF mesh binds materials to geometry. Even a distinct mesh per tint
    # can reference the same vertex and index accessors.
    with path.open("rb") as stream:
        magic, version, size, length, tag = struct.unpack("<4sIII4s", stream.read(20))
        require((magic, version, size, tag) == (b"glTF", 2, path.stat().st_size, b"JSON"), "Bad GLB")
        graph = json.loads(stream.read(length))
    nodes = [n for n in graph["nodes"] if n.get("name", "").startswith("Placement_")]
    variants = {n["mesh"] for n in nodes}
    geometry = {tuple((p["indices"], tuple(sorted(p["attributes"].items())))
                      for p in graph["meshes"][index]["primitives"]) for index in variants}
    require(len(geometry) == 1, "GLB lost shared geometry")
    return len(variants)


def compare(frame, native, actual, colors):
    require(len(native) == COUNTS[frame] and native.keys() == actual.keys(), f"Tree IDs at {frame}")
    worst = dict(matrix=0, bounds=0, color=0)
    mesh_for_tint = {}

    def check(key, metric, source, dest):
        error = math.dist(source, dest)
        require(error < 1e-5, f"Frame {frame}, tree {key}, {metric} error {error}")
        worst[metric] = max(worst[metric], error)

    for key, tree in native.items():
        imported = actual[key]
        check(key, "matrix", tree["matrix"], imported["matrix"])
        check(key, "bounds", tree["bounds"], imported["bounds"])
        tint = tuple(tree["tint"])
        mesh = imported["mesh"]
        require(mesh_for_tint.setdefault(tint, mesh) == mesh, "Repeated tint lost shared mesh")
        for role, triangles in (("crown", 24), ("bark", 28)):
            slot = imported["materials"][role]
            require(slot["triangles"] == triangles, f"Incorrect {role} geometry")
            check(key, "color", [a*b for a, b in zip(colors[role], tint)], slot["color"])
    require(len(set(mesh_for_tint.values())) == len(mesh_for_tint), "Distinct tints collapsed")
    return dict(count=len(actual), tintedMeshes=len(mesh_for_tint), maxError=worst)


def run(package, products, out, blender):
    require(package not in out.parents, "Choose a directory outside the project")
    out.mkdir(parents=True)
    os.environ.update(MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    cli = products / "macpoly"

    def inventory():
        return {p.relative_to(package): digest(p) for p in package.rglob("*") if p.is_file()}

    before = inventory()
    objects = json.loads((package / "scene.json").read_text())["objects"]
    host, = [o for o in objects if o["name"] == "Autumn Island"]
    colors = {}
    for role, slot in (("crown", 0), ("bark", 4)):
        path = package / "materials" / (host["materialSlots"][slot] + ".json")
        colors[role] = json.loads(path.read_text())["baseColorFactor"]
    native_reader(package, products, out)
    times = export(cli, package, out)
    require(before == inventory(), "Export modified the input package")
    with (out / "blender.log").open("w") as log:
        subprocess.run([blender, "-b", "-t", "2", "--factory-startup", "--offline-mode", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", Path(__file__).with_name("challenge_forest_blender.py"),
                        "--", out], stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
    report = dict(cliSHA256=digest(cli), manifestSHA256=before[Path("manifest.json")], frames={})
    previous = {}
    for frame in COUNTS:
        native = json.loads((out / f"native-{frame}.json").read_text())
        imported = json.loads((out / f"blender-{frame}.json").read_text())
        trees = imported["trees"]
        metrics = compare(frame, native, trees, colors)
        path = out / f"forest-{frame}.glb"
        require(shared_geometry(path) == metrics["tintedMeshes"], "Tint variants changed across import")
        require(all(native.get(k) == v for k, v in previous.items()), "Existing trees changed during growth")
        previous = native
        report["blender"] = imported["version"]
        report["frames"][frame] = dict(**metrics, bytes=path.stat().st_size,
                                       exportSeconds=times[frame], importSeconds=imported["seconds"])
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path)
    parser.add_argument("products", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.package.resolve(), args.products.resolve(), args.out.resolve(), args.blender)
