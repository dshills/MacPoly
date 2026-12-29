"""Deliver a textured copy of the animated Hypercar and verify it in Blender."""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess
import time

import challenge_car as car
from challenge_car import check
from fixtures import digest, write_json
from motion import mcp, scene_objects


def load(path):
    return json.loads(path.read_text())


def materials(package):
    return {p.stem: load(p) for p in (package / "materials").glob("*.json")}


def run(cli, blender, out):
    out.mkdir(parents=True, exist_ok=False)
    os.environ.update(OMP_NUM_THREADS="2", OPENBLAS_NUM_THREADS="2", VECLIB_MAXIMUM_THREADS="2")
    source = out / "unbaked"
    car.run(cli, blender, source)
    original = source / "Roll.macpoly"
    inventory = car.inventory(original)
    library = materials(original)
    patterned = {key for key, mat in library.items() if mat.get("surfacePattern", "none") != "none"}
    parts = [name for name, obj in scene_objects(original).items() if patterned.intersection(obj.get("materialSlots", []))]
    check(len(parts) == 6 and len(patterned) == 2, "Unexpected Hypercar pattern inventory")

    # An incomplete delivery must be refused even when the five area lights are acknowledged.
    def export(package, receipt):
        command = [cli, "export", package, "--clip", car.CLIP, "--format", "glb", "--output", out / "Roll.glb",
                   "--allow-loss", "lighting", "--json"]
        result = subprocess.run(command, capture_output=True, timeout=120)
        body = json.loads(result.stdout)
        write_json(out / receipt, body)
        return result.returncode, body

    code, refused = export(original, "control.json")
    check(code == 4 and not (out / "Roll.glb").exists() and
          {e["lossCode"] for e in refused["errors"]} == {"materials"}, "Unbaked export escaped preflight")

    package = out / "Roll.macpoly"
    start = time.perf_counter()
    unwrap, bake, _ = mcp(cli, original, [
        ("uv_unwrap_and_pack", dict(object="Underside", textureSize=1024, paddingPixels=2)),
        ("texture_set", dict(objects=parts, size=1024, padding=2, name="Bodywork")),
        ("scene_save", dict(path=str(package)))])
    bake_time = time.perf_counter() - start
    write_json(out / "bake.json", dict(unwrap=unwrap, bake=bake))
    check({name for group in bake["sets"] for name in group["objects"]} == set(parts), "Incomplete bake")
    check(unwrap["overlappingFaceCount"] == 0, "Overlapping underside UVs")
    updated = materials(package)
    slots = {}
    for name, obj in scene_objects(package).items():
        if obj["kind"] != "mesh":
            continue
        bound = [updated[key] for key in obj["materialSlots"]]
        check(all(mat.get("surfacePattern", "none") == "none" for mat in bound), f"Live pattern on {name}")
        slots[name] = [mat["name"] for mat in bound]

    saved = car.inventory(package)
    start = time.perf_counter()
    code, receipt = export(package, "approved.json")
    exported = time.perf_counter() - start
    warnings = receipt["warnings"]
    check(code == 0 and not receipt["errors"] and "pattern" not in json.dumps(warnings).lower()
          and {w["lossCode"] for w in warnings if w.get("lossCode")} == {"lighting"},
          "Baked delivery failed or still reports a pattern loss")
    check(digest(out / "Roll.glb") == receipt["outputs"][0]["sha256"], "GLB digest mismatch")
    check(car.inventory(original) == inventory and car.inventory(package) == saved, "An input changed")

    with (out / "blender.log").open("w") as log:
        subprocess.run([blender, "-b", "-t", "2", "--factory-startup", "--offline-mode", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", Path(__file__).with_name("challenge_car_bake_blender.py"),
                        "--", out], stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
    reader = load(out / "blender.json")
    before = load(source / "blender.json")
    check(slots.keys() == reader["objects"].keys() == before["objects"].keys(), "Mesh object set changed")
    for name, obj in reader["objects"].items():
        check(obj["slots"] == slots[name], f"Material binding changed on {name}")
        if name not in parts:
            check(obj["slots"] == before["objects"][name]["slots"], f"Unrelated material changed on {name}")
        check(obj["triangles"] == before["objects"][name]["triangles"], f"Triangle count changed on {name}")
    for prefix in ("Wheel_", "Brake_"):
        check(len({reader["objects"][prefix+c]["mesh"] for c in car.SPINS}) == 1, f"Lost shared {prefix} mesh")
    poses = reader["poses"]
    distances = [math.dist(car.expected(p+c, f), poses[f"{p}{c}/{f}"])
                 for f in range(25) for p in ("Wheel_", "Brake_") for c in car.SPINS]
    check(all(d < 1e-5 for d in distances), "Baking changed the wheel animation")
    report = dict(parts=parts, objects=len(slots), matrixError=max(distances), cliSHA256=digest(cli),
                  blender=reader["version"], textures=load(out / "textures.json"), bytes=receipt["outputs"][0]["bytes"],
                  seconds=dict(unwrapBakeSave=bake_time, reopenExport=exported, importGLB=reader["importSeconds"]))
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.cli.resolve(), args.blender, args.out.resolve())
