"""Audit one M10 replay. All distances in the CSV are millimetres."""
import csv
import math
import sys
from pathlib import Path


def check(folder, flags):
    run = "--run" in flags
    frames = list(range(18 if run else 23))
    if "--sample" in flags:
        frames = [i for i in frames if i in (0, 5, 10, 14, 16, 17, 20, 22)]
    peaks = []
    for support in ([0] if run else [0, 50, 100]):
        path = folder if run else folder / str(support)
        with (path / "contact.csv").open() as f:
            rows = [{k: float(v) for k, v in row.items()} for row in csv.DictReader(f)]
        if [r["frame"] for r in rows] != frames:
            raise ValueError(f"Incomplete pressure study in {path}")
        for r in rows:
            if not all(math.isfinite(v) for v in r.values()) or r["support"] != support / 100:
                raise ValueError("Invalid or mismatched sample")
            if (r["flips"] or r["fixedMM"] or r["fallback"] or r["passes"] > 32 or
                    r["residualMM"] > 1.001e-5 or r["worstNewMM"] > 1 or r["panelGapMM"] < -1 or
                    r["bodyMM"] > 1.500001 or max(r["clothMM"],r["panelShiftMM"]) > 2.500001):
                raise ValueError(f"Unsupported contact at {path}, frame {int(r['frame'])}")
            if "--off" in flags and (r["bodyMM"] or r["clothMM"] or r["panelShiftMM"] or
                                     r["oneMM"] != r["twoMM"] or r["before"] != r["after"]):
                raise ValueError("Residual pressure with response disabled")
        if run and not flags.intersection({"--high", "--theo", "--blouse"}):
            control = rows[0]
            if abs(control["runControlBeforeMM"] + 0.03825041448) > 1e-5:
                raise ValueError("M9 control no longer matched")
            if "--off" not in flags and control["runControlAfterMM"] < 0:
                raise ValueError("The M9 control is still inside")
        peak = max(r["twoMM"] for r in rows if run or 15 <= r["frame"] <= 21)
        peaks.append(peak)
        before = max(rows, key=lambda r: r["baselineWorstMM"])
        print(path.name, len(rows), "frames, movement peak", round(peak,6),
              "mm, previous negative samples", int(sum(r["before"] for r in rows)),
              "deepest", round(before["baselineWorstMM"],4), "mm at", int(before["frame"]),
              "new near", int(sum(r["newNear"] for r in rows)), "remote", int(sum(r["remote"] for r in rows)),
              "panel minimum", round(min(r["panelGapMM"] for r in rows),4), "mm")
    if not run and not (peaks[0] > peaks[1] > peaks[2] and peaks[2] < 1e-5):
        raise ValueError(f"Support sweep failed {peaks}")


if __name__ == "__main__":
    try:
        check(Path(sys.argv[1]), set(sys.argv[2:]))
    except ValueError as error:
        raise SystemExit(str(error)) from error
