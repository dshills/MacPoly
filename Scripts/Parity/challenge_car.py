"""Hypercar wheel animation, native reopen and independent Blender delivery check."""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess
import time

from fixtures import ROOT, digest, write_json
from motion import mcp

SOURCE = ROOT / "Examples/HypercarStudioReveal.macpoly"
SPINS = {"FL": 18, "FR": 40, "RL": -9, "RR": 62}
CLIP = "Dynamometer"


def check(condition, reason):
    if not condition:
        raise ValueError(reason)


def inventory(path):
    return {p.relative_to(path): digest(p) for p in path.rglob("*") if p.is_file()}


def expected(name, frame):
    part, corner = name.split("_")
    front = corner[0] == "F"
    sign = 1 if corner[1] == "L" else -1
    wheel = part == "Wheel"
    # One revolution about positive world X. The calipers stay on the chassis.
    angle = SPINS[corner] + sign * 15 * frame if wheel else (90 if front else -90)
    c, s = math.cos(math.radians(angle)), math.sin(math.radians(angle))
    r, width = (1.042, 1.18) if wheel and not front else (1, 1)
    x = (0.845 if front else 0.85) - (0 if wheel else 0.045)
    return [0, -sign*c*r, -s*r, 0, sign*width, 0, 0, 0, 0, -sign*s*r, c*r, 0,
            sign*x, 0.475 if front else 0.49, 1.32 if front else -1.32, 1]


def run(cli, blender, out):
    out.mkdir(parents=True, exist_ok=False)
    os.environ.update(MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    before = inventory(SOURCE)
    package = out / "Roll.macpoly"
    calls = [("clip_create", dict(name=CLIP, fps=24, startFrame=0, endFrame=24))]
    for corner, spin in SPINS.items():
        side = 1 if corner[1] == "L" else -1
        for frame in range(0, 25, 6):
            calls.append(("keyframe_insert", dict(object="Wheel_"+corner, clip=CLIP, channel="rotation",
                                                   frame=frame, value=[0, spin+side*frame*15, -90*side],
                                                   interpolation="linear")))
    calls.extend([("animation_clip", dict(clip=CLIP, activate=True)), ("scene_save", dict(path=str(package)))])
    start = time.perf_counter()
    mcp(cli, SOURCE, calls)
    authored = time.perf_counter() - start
    saved = inventory(package)
    check(all(saved.get(p) == h for p, h in before.items() if p.parts[0] in ("meshes", "materials")),
          "Geometry or material changed during authoring")
    objects = json.loads((SOURCE / "scene.json").read_text())["objects"]
    check(objects == json.loads((package / "scene.json").read_text())["objects"], "Base objects changed")
    requests = [(f, p+"_"+c) for f in range(25) for p in ("Wheel", "Brake") for c in SPINS]
    start = time.perf_counter()
    rows = mcp(cli, package, [("pose_evaluate", dict(clip=CLIP, frame=f, object=n)) for f, n in requests])
    reopened = time.perf_counter() - start
    native = {f"{r['name']}/{r['frame']}": r["worldMatrixColumnMajor"] for r in rows}
    write_json(out / "native.json", native)

    target = out / "Roll.glb"
    command = [cli, "export", package, "--clip", CLIP, "--format", "glb", "--output", target, "--json"]
    denied = subprocess.run(command, capture_output=True, timeout=120)
    receipt = json.loads(denied.stdout)
    write_json(out / "denied.json", receipt)
    losses = {e["lossCode"] for e in receipt["errors"]}
    check(denied.returncode == 4 and not target.exists() and "lighting" in losses, "Expected export refusal")
    start = time.perf_counter()
    approved = subprocess.check_output(command + ["--allow-loss", "lighting", "--allow-loss", "materials"], timeout=120)
    exported = time.perf_counter() - start
    delivery = json.loads(approved)
    write_json(out / "approved.json", delivery)
    check(digest(target) == delivery["outputs"][0]["sha256"], "Delivery digest mismatch")
    with (out / "blender.log").open("w") as log:
        subprocess.run([blender, "-b", "-t", "1", "--factory-startup", "--offline-mode", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", Path(__file__).with_name("challenge_car_blender.py"),
                        "--", out], stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
    reader = json.loads((out / "blender.json").read_text())
    errors = {}
    for endpoint, poses in [("MacPoly", native), ("Blender", reader["poses"])]:
        check(len(poses) == 200, f"{endpoint} missing wheel or brake poses")
        distances = [math.dist(expected(n, f), poses[f"{n}/{f}"]) for f, n in requests]
        check(all(d < 1e-5 for d in distances), f"{endpoint} transform error {max(distances)}")
        errors[endpoint] = max(distances)
    meshes = {o["name"]: o for o in objects if o["kind"] == "mesh"}
    mats = {p.stem: json.loads(p.read_text()) for p in (SOURCE / "materials").glob("*.json")}
    check(reader["objects"].keys() == meshes.keys(), "Mesh objects lost")
    for part, count in [("Wheel", 11888), ("Brake", 2894)]:
        shared = set()
        for c in SPINS:
            name = part+"_"+c
            obj = reader["objects"][name]
            shared.add(obj["mesh"])
            slots = [mats[key]["name"] for key in meshes[name]["materialSlots"]]
            check(obj["slots"] == slots and obj["triangles"] == count, f"{name} geometry or materials changed")
        check(len(shared) == 1, f"{part} copies no longer share a mesh")
    missing = {}
    for m in mats.values():
        result = reader["materials"][m["name"]]
        if m["name"] in {"LiquidCrimsonPaint", "GoldBrakeCaliper", "ForgedBrushedRim", "ForgedCarbonAero", "IntakeMesh"}:
            factors = [*m["baseColorFactor"], m["metallicFactor"], m["roughnessFactor"], m.get("clearcoatFactor", 0)]
            check(math.dist(factors, [*result["color"], result["metal"], result["rough"], result["coat"]]) < 1e-5,
                  f"{m['name']} PBR factors changed")
        if m.get("surfacePattern", "none") != "none" and result["nodes"] == ["BSDF_PRINCIPLED", "OUTPUT_MATERIAL"]:
            missing[m["name"]] = m["surfacePattern"]
    check(inventory(SOURCE) == before and inventory(package) == saved, "Export modified an input")
    report = dict(cliSHA256=digest(cli), blender=reader["version"], documentHash=delivery["documentHash"],
                  seconds=dict(authorSave=authored, reopenAndSample=reopened, export=exported, importGLB=reader["importSeconds"]),
                  matrixError=errors, objects=len(meshes), losses=sorted(losses), plainPatterns=missing,
                  materialStatus="unreported loss" if missing and "materials" not in losses else
                                 "reported loss" if missing else "check appearance")
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.cli.resolve(), args.blender, args.out.resolve())
