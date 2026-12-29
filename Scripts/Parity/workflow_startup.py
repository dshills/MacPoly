"""Compare paired workflow_preview.sh startup-only runs against verified full-panel opens.

python3 -B Scripts/Parity/workflow_startup.py --reference .build/p39/reverse \
    .build/p39/startup/{first,reverse} > .build/startup.json

Supply baseline candidate [baseline candidate ...] in matched order, regardless of
launch order. Collect both orders. Exit 1 for any changed pixel, 2 for invalid input.
"""
import argparse
from hashlib import sha256
import json
from math import isfinite
from pathlib import Path
from statistics import median, quantiles
import struct
import sys
import zlib

from workflow_replay_analysis import changed, decode, require

SCENES = ("CinematicWatchMacro", "MidCenturyLounge", "Hypercar", "Autumn", "Mira")


def phases(raw, folder):
    def duration(value):
        return type(value) in (float, int) and isfinite(value) and value >= 0

    require(raw["scene"] == folder.name, f"Wrong scene in {folder}")
    require(type(raw["shaderPreparation"]) is bool and type(raw["rasterReadyAtPanel"]) is bool,
            f"Bad startup flags in {folder}")
    setup, draft, ready = raw["untilPanel"], raw["draft"], raw["ready"]
    gap, observed = raw["largestDraftPollGap"], raw.get("firstRasterObservation")
    require(all(map(duration, (setup, draft, ready, gap))) and 0 < draft <= ready and gap <= draft,
            f"Invalid startup clock in {folder}")
    # Startup.firstRasterObservation is optional. A missing observation is
    # neither proof of a cache miss nor a zero-time readiness observation.
    require((observed is None or duration(observed) and observed <= draft)
            and raw["rasterReadyAtPanel"] == (observed == 0), f"Invalid raster observation in {folder}")
    return dict(entryToPanel=setup, panelToDraft=draft, entryToDraft=setup + draft,
                panelToRasterObservation=observed, observationToDraft=None if observed is None else draft - observed,
                largestDraftPollGap=gap, draftToRefined=ready - draft, entryToRefined=setup + ready)


def capture(folder, reference):
    raw = json.loads((folder / "startup.json").read_bytes())
    times = phases(raw, folder)
    image = decode((folder / "open.png").read_bytes())
    delta = changed(reference, image)
    return dict(folder=str(folder), raw=raw, phasesMS={k: v * 1000 if v is not None else None
                                                     for k, v in times.items()},
                rgbaSHA256=sha256(image).hexdigest(), differentPixels=len(delta),
                maxChannel=max((abs(x - y) for x, y in zip(reference, image)), default=0) if delta else 0)


def summary(series):
    """Pair indices are one-based. Flag tails without trimming any samples."""
    present = [(i, value) for i, value in enumerate(series, 1) if value is not None]
    if not present:
        return dict(count=0)
    values = [v for _, v in present]
    result = dict(count=len(values), median=median(values), min=min(values), max=max(values))
    if len(values) >= 5:
        low, _, high = quantiles(values, n=4, method="inclusive")
        fence = high + 1.5 * (high - low)
        result["slowOutlierPairs"] = [i for i, v in present if v > fence]
    return result


def project(name, reference, anchor, runs):
    image = decode((reference / name / "open.png").read_bytes())
    digest = sha256(image).hexdigest()
    require(anchor["scene"] == name and anchor["samples"][0]["action"] == "open"
            and anchor["rgba"][0] == digest, f"Reference disagrees with replay.json for {name}")
    records = [capture(folder / name, image) for folder in runs]
    pairs = []
    for left, right in zip(records[::2], records[1::2]):
        delta = {}
        for k, a in left["phasesMS"].items():
            b = right["phasesMS"][k]
            delta[k] = None if a is None or b is None else b - a
        pairs.append(dict(baseline=left, candidate=right, deltaMS=delta))
    stats = {}
    for k in records[0]["phasesMS"]:
        stats[k] = dict(baseline=summary([p["baseline"]["phasesMS"][k] for p in pairs]),
                        candidate=summary([p["candidate"]["phasesMS"][k] for p in pairs]),
                        pairedDelta=summary([p["deltaMS"][k] for p in pairs]))
    return dict(referenceSHA256=digest, exact=all(r["differentPixels"] == 0 for r in records),
                pairs=pairs, summaryMS=stats)


def analyze(reference, runs, scenes=SCENES):
    require(len(runs) >= 2 and len(runs) % 2 == 0, "Supply complete baseline/candidate pairs")
    require(len({p.resolve() for p in [reference, *runs]}) == len(runs) + 1,
            "Every run and the reference must be distinct")
    anchors = json.loads((reference / "replay.json").read_bytes())
    projects = {name: project(name, reference, anchors[name], runs) for name in scenes}
    samples = [pair[side] for project in projects.values() for pair in project["pairs"]
               for side in ("baseline", "candidate")]
    require(len({s["raw"]["shaderPreparation"] for s in samples}) == 1, "Mixed shader preparation modes")
    slowest = {}
    for k in ("entryToDraft", "panelToDraft", "entryToRefined", "largestDraftPollGap"):
        sample = max(samples, key=lambda s: s["phasesMS"][k])
        slowest[k] = dict(folder=sample["folder"], ms=sample["phasesMS"][k])
    return dict(reference=str(reference), exact=all(p["exact"] for p in projects.values()),
                captures=len(samples), rasterReadyAtPanel=sum(s["raw"]["rasterReadyAtPanel"] for s in samples),
                slowest=slowest, projects=projects,
                notes=[
                    "Raw seconds from benchmark entry and panel open. Deltas are candidate minus baseline.",
                    "Raster observation checks shared availability. It cannot time shader compilation or scene-specific work.",
                    "Draft and refinement are polled. Only the refined open.png is checked for exact RGBA.",
                    "Slow outliers exceed Q3 + 1.5 IQR with at least five observations. Pair IDs start at 1. No trimming."
                ])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--reference", type=Path, required=True, help="Panel directory with replay.json")
    parser.add_argument("--scene", action="append", choices=SCENES, help="Repeat to limit checks. Defaults to all five.")
    parser.add_argument("runs", nargs="+", type=Path)
    args = parser.parse_args()
    try:
        report = analyze(args.reference, args.runs, args.scene or SCENES)
        print(json.dumps(report, allow_nan=False, indent=2))
    except (OSError, ValueError, KeyError, IndexError, TypeError, OverflowError, struct.error, zlib.error) as error:
        parser.error(str(error))
    sys.exit(0 if report["exact"] else 1)
