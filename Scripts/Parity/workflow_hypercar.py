"""Automated track-width revision, save, reopen and GLB delivery in both editors.

    python3 -B Scripts/Parity/workflow_hypercar.py /path/to/macpoly .build/new-directory

Blender starts from a one-time GLB conversion of the unedited production car.
Each timed stage includes one fresh process. Preparation, undo and rejection
controls and independent reimports stay outside the matched stage totals.
"""
import argparse
import json
import math
import os
from pathlib import Path
import subprocess
import time

from challenge_car import SOURCE, SPINS, check, expected, inventory
from fixtures import digest, write_json
from motion import mcp

PARTS = [part+"_"+corner for part in ("Wheel", "Brake") for corner in SPINS]
STAGES = ["Open, edit eight offsets and save", "Reopen and inspect", "Reopen and export GLB"]


def timed(stages, task, *args):
    start = time.perf_counter()
    result = task(*args)
    stages.append(dict(name=STAGES[len(stages)], seconds=time.perf_counter()-start))
    return result


def verify(poses, revised=True):
    errors = []
    for name in PARTS:
        m = expected(name, 0)
        if revised:
            # Absolute hub locations are independent of the relative edit commands.
            x = {"Wheel_F": .865, "Wheel_R": .880, "Brake_F": .820, "Brake_R": .835}
            m[12] = x[name[:-1]] * (1 if name.endswith("L") else -1)
        delta = math.dist(m, poses[name])
        check(delta < 1e-5, f"{name} transform error {delta}")
        errors.append(delta)
    return max(errors)


def export(cli, package, out, approved):
    command = [cli, "export", package, "--format", "glb", "--output", out, "--json"]
    if approved:
        command += ["--allow-loss", "lighting", "--allow-loss", "materials"]
    result = subprocess.run(command, capture_output=True, timeout=120)
    receipt = json.loads(result.stdout)
    write_json(out.with_suffix(".json"), receipt)
    losses = {e["lossCode"] for e in receipt["warnings" if approved else "errors"] if e.get("lossCode")}
    check(losses == {"lighting", "materials"}, f"Unexpected GLB losses: {losses}")
    if approved:
        check(result.returncode == 0 and digest(out) == receipt["outputs"][0]["sha256"], "GLB digest mismatch")
    else:
        check(result.returncode == 4 and not out.exists(), "Unapproved export was published")
    return receipt


def run(cli, out, blender):
    out.mkdir(parents=True, exist_ok=False)
    os.environ.update(MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1",
                      OMP_NUM_THREADS="2", OPENBLAS_NUM_THREADS="2", VECLIB_MAXIMUM_THREADS="2")
    environment = dict(os.environ, BLENDER_USER_RESOURCES=str(out / "blender-home"))
    environment.pop("DYLD_LIBRARY_PATH", None)

    def background(stage):
        args = [blender, "-b", "-t", "2", "--factory-startup", "--offline-mode", "--disable-autoexec",
                "--python-exit-code", "1", "--python", Path(__file__).resolve().with_name("workflow_hypercar_blender.py"),
                "--", stage, out]
        with (out / (stage+".log")).open("w") as log:
            subprocess.run(args, check=True, stdout=log, stderr=subprocess.STDOUT, timeout=180, env=environment)
        return json.loads((out / (stage+".json")).read_text())

    baseline = inventory(SOURCE)
    package = out / "Wide.macpoly"
    offsets = {"FL": .020, "FR": -.020, "RL": .030, "RR": -.030}
    edits = [("object_transform", dict(object=n, translation=[offsets[n[-2:]], 0, 0], relative=True)) for n in PARTS]
    scene = json.loads((SOURCE / "scene.json").read_text())
    inspect = [("pose_evaluate", dict(object=o["name"])) for o in scene["objects"] if o["kind"] == "mesh"]
    stages, reference = [], []
    timed(stages, mcp, cli, SOURCE, edits+[("scene_save", dict(path=str(package)))])
    rows = timed(stages, mcp, cli, package, inspect)
    matrices = {r["name"]: r["worldMatrixColumnMajor"] for r in rows}
    native = verify(matrices)
    write_json(out / "poses.json", rows)
    saved = json.loads((package / "scene.json").read_text())
    for obj in scene["objects"]:
        if obj["name"] in PARTS:
            obj["transform"]["translation"][0] += offsets[obj["name"][-2:]]
    check(scene == saved, "Unexpected native scene edits")
    after = inventory(package)

    def assets(files):
        return {k: v for k, v in files.items() if k.parts[0] in ("meshes", "materials")}

    check(assets(baseline) == assets(after), "Mesh or material data changed")

    export(cli, package, out / "Rejected.glb", False)
    delivery = timed(stages, export, cli, package, out / "Wide.glb", True)
    initial = export(cli, SOURCE, out / "Original.glb", True)
    control = mcp(cli, SOURCE, edits+[("scene_undo", dict(steps=8))]+[("scene_redo", {})]*8)
    write_json(out / "undo.json", control)
    check(control[8]["semanticHash"] == initial["documentHash"] != delivery["documentHash"] and
          control[-1]["semanticHash"] == delivery["documentHash"], "Undo or redo changed the scene")
    check(inventory(SOURCE) == baseline and inventory(package) == after, "A project changed during export")

    original = background("prepare")
    timed(reference, background, "edit")
    reopened = timed(reference, background, "verify")
    timed(reference, background, "export")
    errors = dict(native=native)
    models = original["models"]
    check(len(models) == 39 and models.keys() == matrices.keys(), "Conversion lost meshes")
    verify({n: obj["matrix"] for n, obj in models.items()}, False)
    for label, result in [("blend", reopened), ("macpolyGLB", background("macpoly")),
                          ("blenderGLB", background("blender"))]:
        actual = result["models"]
        check(actual.keys() == models.keys(), label+" mesh set changed")
        errors[label] = verify({n: obj["matrix"] for n, obj in actual.items()})
        for name, obj in actual.items():
            before = models[name]
            check(obj["slots"] == before["slots"] and obj["triangles"] == before["triangles"],
                  f"{label} material slots or triangle count changed on {name}")
            check(math.dist(obj["matrix"], matrices[name]) < 1e-5, f"{label} disagrees with MacPoly on {name}")
            if name not in PARTS:
                check(math.dist(obj["matrix"], before["matrix"]) < 1e-5, f"{label} moved {name}")
        for part in ("Wheel_", "Brake_"):
            check(len({actual[part+c]["mesh"] for c in SPINS}) == 1, label+" broke mesh sharing")

    report = dict(project="Hypercar Studio Reveal", task="Widen front track 40 mm and rear track 60 mm with brakes",
                  stages=stages, cliSHA256=digest(cli), sourceManifestSHA256=baseline[Path("manifest.json")],
                  blender=dict(version=original["version"], stages=reference),
                  checks=dict(meshObjects=39, wheelAndBrakeTransforms=8, maxHubMatrixError=errors,
                              unchangedNativeAssets=True, sharedMeshes=True, undoRedo=True, rejectedUnapprovedGLB=True,
                              glbSHA256=digest(out / "Wide.glb")),
                  limitations=["Single automated wall-time run per tool including process starts. No human editing times.",
                               "Blender starts from an offline GLB conversion. GLB omits lighting and two live patterns.",
                               "Setup, rollback checks and final independent GLB imports are outside the timed stages.",
                               "Mesh counts, triangle counts, material slots and transforms checked. Appearance and clearance untested."])
    write_json(out / "workflow.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve(), args.blender)
