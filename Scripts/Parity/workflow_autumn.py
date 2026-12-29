"""Run from the repository root with Release products and a fresh output directory.

python3 -B Scripts/Parity/workflow_autumn.py .build/DerivedData/Build/Products/Release .build/autumn
"""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from challenge_forest_growth import LIBS
from fixtures import ROOT, digest, write_json
from production_frames import require


FRAMES = list(range(11)) + list(range(9, -1, -1))
SOURCE = ROOT / "docs/milestones/P06-AutumnIsland.macpoly"


def inventory(path):
    return {p.relative_to(path): digest(p) for p in path.rglob("*") if p.is_file()}


def summarize(stages):
    seeks = stages[-len(FRAMES):]
    require([s["name"] for s in seeks] == [f"Seek {i}" for i in FRAMES], "Incomplete seek sequence")
    return stages[:-len(FRAMES)] + [
        dict(name="Seek frames 0 to 10", seconds=sum(s["seconds"] for s in seeks[:11])),
        dict(name="Seek frames 9 to 0", seconds=sum(s["seconds"] for s in seeks[11:]))]


def validate(samples):
    require([row["frame"] for row in samples] == FRAMES, "Wrong timeline")
    counts = []
    final = samples[10]["ids"]
    for row in samples:
        # 860 attempts, density .73 + two repeat increments + .01 per frame.
        expected = (860 * (75 + row["frame"]) + 50) // 100
        ids = row["ids"]
        require(len(set(ids)) == len(ids) == expected and ids == final[:expected],
                f"Wrong growth state at {row['frame']}")
        counts.append(len(ids))
    return counts


def run(products, cli, out, blender):
    require(not any(p in out.parents for p in (products, SOURCE)), "Use an independent output directory")
    original = inventory(SOURCE)
    out.mkdir(parents=True)
    env = dict(os.environ, MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    helper = out / "probe"
    libraries = {lib: digest(products / f"lib{lib}.a") for lib in LIBS}
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-target",
                    "arm64-apple-macos15.0", "-O", "-j", "2", "-module-cache-path", out / "Modules",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    *["-l" + lib for lib in LIBS], "-lc++", "-lz", Path(__file__).with_suffix(".swift"),
                    "-o", helper], check=True, timeout=180)
    subprocess.run([helper, out], cwd=ROOT, env=env, check=True, timeout=60)
    native = json.loads((out / "native.json").read_text())
    counts = validate(native["observations"])
    stages = summarize(native["stages"])
    project = out / "Growth.macpoly"
    saved = inventory(project)
    glb = out / "forest-10.glb"
    start = time.perf_counter()
    result = subprocess.check_output([cli, "export", project, "--format", "glb", "--json", "--output", glb,
                                      "--current-pose", "10", "--allow-loss", "lighting"], env=env, timeout=90)
    stages.append(dict(name="Export frame 10 GLB including CLI startup", seconds=time.perf_counter() - start))
    receipt = json.loads(result)
    write_json(out / "export.json", receipt)
    delivery, = receipt["outputs"]
    require(delivery["frame"] == 10 and digest(glb) == delivery["sha256"] and
            receipt["result"]["exportedClips"] == 0 and receipt["result"]["approvedLosses"] == ["lighting"],
            "Wrong delivery or loss approval")

    home = out / "home"
    home.mkdir()
    env.update(HOME=str(home), BLENDER_USER_CONFIG=str(home / "config"))
    driver = Path(__file__).with_name("workflow_autumn_blender.py")
    with (out / "blender.log").open("x") as log:
        subprocess.run([blender, "-b", "-t", "2", "--factory-startup", "--offline-mode", "--disable-autoexec",
                        "--python-exit-code", "1", "--python", driver, "--", out], env=env,
                       stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
    baked = json.loads((out / "blender.json").read_text())
    require(baked["counts"] == counts and baked["maxRootError"] < 1e-5, "Blender playback changed")
    baked["stages"] = summarize(baked["stages"])
    require(original == inventory(SOURCE) and saved == inventory(project), "Input package changed")
    report = dict(project="Autumn Island", task="Thin woodland, widen crowns, recover, seek and deliver",
                  stages=stages, blender=baked, cliSHA256=digest(cli), librarySHA256=libraries,
                  checks=dict(originalTrees=len(native["roots"]), counts=counts, rejectedFieldVersion=99,
                              undoRedo=True, savedHashMatched=True, unchangedInputs=True,
                              matchingVisibleIDs=True, matchingRenderIDs=True),
                  limitations=[
                      "Single CPU observations, no display or human timings. Validation and helper startup excluded.",
                      "Successful native edits include full evaluation. Reopening uses the same process.",
                      "Blender uses a frozen GLB plus scripted integer visibility keys. Subframes are untested.",
                      "Seek totals cover full graph evaluation in MacPoly and baked frame_set calls in Blender.",
                      "Only placement IDs, visibility and root positions compared across apps. Lighting omitted."])
    write_json(out / "workflow.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--cli", type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.products.resolve(), (args.cli or args.products / "macpoly").resolve(),
        args.out.resolve(), args.blender.resolve())
