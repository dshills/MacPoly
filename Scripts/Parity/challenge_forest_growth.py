"""Measure actual native changes and deliver step visibility at the observed ticks."""
import argparse
import json
import os
from pathlib import Path
import subprocess
import time

from challenge_forest_motion import check_snapshot
from fixtures import ROOT, digest, write_json
from production_frames import require

STEP = 27_720_000 // 24
LIBS = ("PolyEvaluation", "PolyStorage", "PolyAutomation", "PolyCore", "PolyGeometry")


def schedule(samples, initial, final):
    ticks = {i*STEP//4 for i in range(41)}
    ticks.update(i*STEP + STEP//2 + offset for i in range(10)
                 for offset in (-STEP//1000, -1, 1, STEP//1000))
    require([row["tick"] for row in samples] == sorted(ticks), "Missing or unordered native samples")
    frames = {row["tick"]//STEP: set(row["ids"]) for row in samples if row["tick"] % STEP == 0}
    require(frames[0] == initial.keys() and frames[10] == final.keys(), "Different frozen endpoints")
    previous, arrivals = set(), {}
    for row in samples:
        tick, ids = row["tick"], set(row["ids"])
        # Simulation chooses the nearest even frame on an exact tie.
        index = round(tick/STEP)
        expected = (860*(75+index) + 50)//100
        require(len(ids) == len(row["ids"]) == expected and ids == frames[index], f"Wrong state at tick {tick}")
        require(previous <= ids <= final.keys(), f"Replaced or unknown tree at tick {tick}")
        if tick:
            arrivals.update({k: tick for k in ids - previous})
        previous = ids
    require(arrivals.keys() == final.keys() - initial.keys() and len(arrivals) == 86, "Unexpected arrivals")
    return dict(ticksPerFrame=STEP, arrivals=arrivals, counts=[len(frames[i]) for i in range(11)])


def run(package, products, source, out, blender):
    require(not any(p in out.parents for p in (package, products, source)), "Choose an independent directory")
    out.mkdir(parents=True)
    receipt = json.loads((source / "report.json").read_text())
    require(receipt["manifestSHA256"] == digest(package / "manifest.json"), "Wrong editable package")
    document, initial = check_snapshot(source, 0, 645)
    later, final = check_snapshot(source, 10, 731)
    require(document == later and all(final.get(k) == v for k, v in initial.items()), "Different trees")
    write_json(out / "final.json", final)
    helper = out / "growth"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-target",
                    "arm64-apple-macos15.0", "-O", "-j", "2", "-module-cache-path", out / "Modules",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    *["-l" + lib for lib in LIBS], "-lc++", "-lz", Path(__file__).with_suffix(".swift"),
                    "-o", helper], check=True, timeout=180)
    start = time.perf_counter()
    subprocess.run([helper, package, out], check=True, timeout=180)
    timings = dict(sample=time.perf_counter()-start)
    samples = json.loads((out / "samples.json").read_text())
    timeline = schedule(samples, initial, final)
    write_json(out / "births.json", timeline)
    config = out / "config"
    config.mkdir()
    project = out / "Autumn-growth.blend"
    driver = Path(__file__).with_name("challenge_forest_growth_blender.py")
    for mode in ("make", "check"):
        start = time.perf_counter()
        with (out / (mode + ".log")).open("x") as log:
            subprocess.run([blender, "-b", "-t", "2", "--factory-startup", "--offline-mode",
                            "--disable-autoexec", "--python-exit-code", "1", "--python", driver,
                            "--", mode, source, out], env=dict(os.environ, BLENDER_USER_CONFIG=str(config)),
                           stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180)
        timings[mode] = time.perf_counter()-start
        if mode == "make":
            saved = digest(project)
    require(digest(project) == saved, "Verification changed the Blender project")
    report = json.loads((out / "verified.json").read_text())
    require(report["lateArrivalRejected"] and report["seeks"] == len(samples)*2, "Incomplete check")
    report.update(documentHash=document, nativeSamples=len(samples), counts=timeline["counts"],
                  animated=len(timeline["arrivals"]), blendSHA256=saved, bytes=project.stat().st_size,
                  librarySHA256={lib: digest(products / f"lib{lib}.a") for lib in LIBS}, seconds=timings)
    write_json(out / "report.json", report)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("package", type=Path, help="Edited Autumn.macpoly from challenge_environment.sh")
    parser.add_argument("products", type=Path, help="Matching build products directory")
    parser.add_argument("source", type=Path, help="Frozen delivery from challenge_forest.py")
    parser.add_argument("out", type=Path, help="New output directory")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    run(args.package.resolve(), args.products.resolve(), args.source.resolve(), args.out.resolve(), args.blender)
