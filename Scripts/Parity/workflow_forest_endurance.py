"""Exercise Autumn Island edits against one repeatedly replaced disposable package.

python3 -B Scripts/Parity/workflow_forest_endurance.py .build/DerivedData/Build/Products/Release .build/endurance
Use a new output directory on a volume permitting atomic package replacement.
"""
import argparse
import json
import math
import os
from pathlib import Path
from statistics import median
import subprocess

from fixtures import ROOT, digest, write_json
from production_frames import require

SOURCE = ROOT / "docs/milestones/P06-AutumnIsland.macpoly"
LIBS = ("PolyEvaluation", "PolyStorage", "PolyAutomation", "PolyCore", "PolyGeometry")


def inventory(folder):
    return {p.relative_to(folder): digest(p) for p in folder.rglob("*") if p.is_file()}


def distribution(values):
    data = sorted(values)
    require(data and all(math.isfinite(v) and v > 0 for v in data), "Invalid timing")
    return dict(samples=len(data), median=median(data), p95=data[math.ceil(.95 * len(data)) - 1],
                p99=data[math.ceil(.99 * len(data)) - 1], worst=data[-1])


def check_sessions(rows, initial_generation):
    # Compute the selected fraction from the authored edit schedule, independently of the evaluator.
    def trees(density, frame):
        return round(860 * min(1, density / 100 + .02 + frame / 100))

    prior = 98
    for block, row in enumerate(rows):
        expected = []
        for step in range(40):
            index = (step + 7 * block) % 40
            frame, density = index * 7 % 11, 55 + index % 30
            expected.extend([trees(density, frame), trees(prior, frame), trees(density, frame),
                             trees(density, (frame + 4) % 11), trees(density, (frame + 9) % 11)])
            prior = density
        expected.append(trees(prior, block % 11))
        require(expected == row["counts"], f"Incorrect live or reopened forest in session {block+1}")
        require(row["generation"] == initial_generation + block + 1, "Skipped save generation")
        require(row["peakBytes"] >= row["footprintBytes"] > 0, "Invalid physical footprint")
        for label in ("editMS", "undoMS", "redoMS", "seekMS"):
            require(len(row[label]) == (80 if label == "seekMS" else 40), f"Incomplete {label}")


def window(rows):
    return dict(footprintMedianBytes=median(r["footprintBytes"] for r in rows),
                footprintMinBytes=min(r["footprintBytes"] for r in rows),
                footprintMaxBytes=max(r["footprintBytes"] for r in rows),
                cacheEndEstimateBytes=rows[-1]["cacheBytes"],
                seekMS=distribution([ms for row in rows for ms in row["seekMS"]]))


def report(products, out, sessions):
    rows = json.loads((out / "samples.json").read_text())
    require(len(rows) == sessions, "Incomplete run")
    source = json.loads((SOURCE / "manifest.json").read_text())
    check_sessions(rows, source["generation"])
    target = out / "Working.macpoly"
    saved = json.loads((target / "manifest.json").read_text())
    require(source["documentUUID"] == saved["documentUUID"] and
            rows[-1]["generation"] == saved["generation"], "Wrong final document")
    members = inventory(target)
    require(all(members.get(Path(entry["path"])) == entry["sha256"] for entry in saved["inventory"]),
            "Corrupt final package member")
    timings = {key: distribution([ms for row in rows for ms in row[key]])
               for key in ("editMS", "undoMS", "redoMS", "seekMS")}
    timings.update({key: distribution([row[key] for row in rows]) for key in ("saveMS", "reopenMS")})
    # The shifted edit schedule repeats every 40 sessions. Compare like-for-like samples.
    periods = [window(rows[i:i+40]) for i in range(0, sessions, 40)]
    memory = dict(periods=periods, peakFootprintBytes=max(row["peakBytes"] for row in rows),
                  peakHistoryEstimateBytes=max(row["historyBytes"] for row in rows),
                  lastPeriodMedianChangeBytes=periods[-1]["footprintMedianBytes"] - periods[-2]["footprintMedianBytes"],
                  lastPeriodCacheChangeBytes=rows[-1]["cacheBytes"] - rows[-41]["cacheBytes"])
    result = dict(project="Autumn Island", sessions=sessions, editUndoRedoCycles=40 * sessions,
                  staleWritesRefused=sessions, checkedForests=201 * sessions, timings=timings, memory=memory,
                  checks=dict(referenceTrees=860, stableIDs=True, transforms=True, tints=True,
                              countRange=[min(min(r["counts"]) for r in rows), max(max(r["counts"]) for r in rows)],
                              savedGenerations=[rows[0]["generation"], rows[-1]["generation"]],
                              verifiedMembers=len(saved["inventory"])),
                  librarySHA256={lib: digest(products / f"lib{lib}.a") for lib in LIBS},
                  limitations=[
                      "Single CPU process, full evaluations, no display. Transaction timings include evaluation.",
                      "One warm evaluator across reopens. Each session starts fresh undo history.",
                      "Footprint includes collected timing records and a fixed reference forest after history release.",
                      "Cache and undo estimates differ from physical allocations. Each period covers 40 sessions.",
                      "A stable working set cannot rule out smaller leaks."])
    write_json(out / "report.json", result)
    print(json.dumps(result, indent=2))


def run(products, out, sessions):
    require(not any(p in out.parents for p in (products, SOURCE)), "Use independent output")
    require(sessions in (80, 120, 160, 200, 240), "Run at least two full schedule periods")
    original = inventory(SOURCE)
    out.mkdir(parents=True)
    probe = out / "probe"
    subprocess.run(["xcrun", "swiftc", "-parse-as-library", "-swift-version", "6", "-target",
                    "arm64-apple-macos15.0", "-O", "-j", "2", "-module-cache-path", out / "Modules",
                    "-I", products, "-L", products, "-I", ROOT / "Sources/PolyGeometry/include",
                    *["-l" + lib for lib in LIBS], "-lc++", "-lz", Path(__file__).with_suffix(".swift"),
                    "-o", probe], check=True, timeout=180)
    env = dict(os.environ, MACPOLY_SIMULATE_NO_METAL="1", MACPOLY_ISOLATED_DEFAULTS="1")
    subprocess.run([probe, out, str(sessions)], cwd=ROOT, env=env, check=True, timeout=900)
    require(original == inventory(SOURCE), "Source package changed")
    report(products, out, sessions)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("products", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--sessions", type=int, default=120)
    args = parser.parse_args()
    run(args.products.resolve(), args.out.resolve(), args.sessions)
