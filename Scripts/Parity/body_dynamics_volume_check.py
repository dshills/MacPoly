"""Validate full M9 frame sequences. Pass Lean, Seat and Run directories in that order."""
import csv
import math
import sys
from pathlib import Path


def check(folder, name, count, windows):
    with (folder / "volume.csv").open() as file:
        rows = [{k: float(v) for k, v in row.items()} for row in csv.DictReader(file)]
    if [r["frame"] for r in rows] != list(range(count)):
        raise ValueError(f"{name} needs every frame 0 through {count - 1}")
    if not all(math.isfinite(v) for r in rows for v in r.values()):
        raise ValueError("Non-finite measurement")
    for r in rows:
        if any(r[key] != 0 for key in ("flips", "fallback", "fixedMM")):
            raise ValueError(f"{name} unsafe frame {r['frame']}")
        if (r["seatAddedMM"] > 1e-6 or r["tangentMM"] > 1e-6 or r["rimMM"] > 0.1
                or max(r["correctionMM"], r["topMM"]) > 3.000001 or r["worstMM"] > 1):
            raise ValueError(f"{name} limit exceeded at {r['frame']}")
        if r["cageMM"] + 1e-6 < r["boneMM"] * 0.30:
            raise ValueError(f"{name} excessive suppression at {r['frame']}")
    for label, first, last in windows:
        case = rows[first:last + 1]
        before, after = [max(abs(r[k]) for r in case) for k in ("boneML", "cageML")]
        print(f"{label:10s} {first:3}–{last:3}  peak absolute change {before:.6f} → {after:.6f} mL")
        if after >= before:
            raise ValueError(f"Failed to reduce {label} peak")
    for key in ("boneMM", "cageMM", "correctionMM", "compressionMM", "topMM", "tangentMM", "seatAddedMM",
                "rimMM", "fixedMM", "worstMM", "insideBefore"):
        r = max(rows, key=lambda r: r[key])
        print(f"  {key:15s} {r[key]:10.6f}    first at {int(r['frame'])}")
    for key in ("insideBefore", "insideAfter", "newNear", "remote"):
        print(f"  {key:15s} {sum(r[key] for r in rows):6.0f} samples")
    times = sorted(r["solveMS"] for r in rows)
    print(f"  Solve only p95 {times[math.ceil(.95 * len(rows))-1]:.4f} ms")


if __name__ == "__main__":
    lean, seat, run = map(Path, sys.argv[1:])
    check(lean, "Lean", 106, [("Lean", 22, 55), ("Recline", 56, 92)])
    check(seat, "Seat", 61, [("Sit/stand", 0, 60), ("Transfer", 20, 57)])
    check(run, "Run", 18, [("Run", 0, 17)])
