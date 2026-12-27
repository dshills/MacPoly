"""Compare full --contacts runs from body-dynamics-poses.swift."""
import csv
import math
import sys
from pathlib import Path


def read(folder):
    with (Path(folder) / "motion.csv").open() as file:
        rows = [{k: float(v) for k, v in row.items()} for row in csv.DictReader(file)]
    cases = {s: [r for r in rows if r["support"] == s] for s in [-1, 0, 0.5, 1]}
    for case in cases.values():
        assert [r["frame"] for r in case] == list(range(106)), "Need all 106 frames"
        assert all(math.isfinite(v) for row in case for v in row.values())
    assert sum(r["inside"] for r in cases[-1]) > 0, "Require the unmasked contact scan"
    return cases


def peak(case, field, start=0, end=105):
    return max(abs(row[field]) for row in case[start:end + 1])


def compare(before, after):
    assert [r["inside"] for r in before[-1]] == [r["inside"] for r in after[-1]]
    for label, first, last in [("stop", 15, 21), ("lean", 22, 55), ("recline", 56, 92),
                               ("whole", 0, 105), ("end", 105, 105)]:
        old, new = [peak(run[0], "volumeDeltaML", first, last) for run in (before, after)]
        print(f"{label:8} | absolute mesh change (mL) | {old:8.3f} → {new:8.3f}")
        if label in ("lean", "recline"):
            assert new < old
    for name, run in [("M4", before), ("M5", after)]:
        baseline = run[-1]
        worst = max(baseline, key=lambda r: r["inside"])
        print(name, "baseline inside samples", int(sum(r["inside"] for r in baseline)),
              "max", int(worst["inside"]), "frame", int(worst["frame"]))
        for case in run.values():
            assert peak(case, "rimMM") <= 0.1
            assert peak(case, "inversions") == peak(case, "added") == 0
        for field in ["leftYmm", "rightYmm", "rightZmm"]:
            assert peak(run[1], field) < 0.00001
        vertical = peak(run[0], "rightYmm")
        stop = [peak(run[s], "rightZmm", 15, 21) for s in (0, 0.5, 1)]
        print(name, "peak |Y| (mm)", round(vertical, 4),
              "stop |Z| (mm) at support 0/0.5/1", [round(v, 4) for v in stop])
        assert vertical > 1
        assert stop[0] > stop[1] > stop[2]


if __name__ == "__main__":
    compare(read(sys.argv[1]), read(sys.argv[2]))
