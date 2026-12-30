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
from production_frames import decode as decode_draft

SCENES = ("CinematicWatchMacro", "MidCenturyLounge", "Hypercar", "Autumn", "Mira")


def phases(raw, folder):
    def duration(value):
        return type(value) in (float, int) and isfinite(value) and value >= 0

    require(raw["scene"] == folder.name, f"Wrong scene in {folder}")
    require(type(raw["shaderPreparation"]) is bool and type(raw["rasterReadyAtPanel"]) is bool,
            f"Bad startup flags in {folder}")
    require(raw.get("rasterScope", "legacyViewport") in ("legacyViewport", "offscreen"), f"Unknown raster scope in {folder}")
    setup, draft, ready = raw["untilPanel"], raw["draft"], raw["ready"]
    gap, observed = raw["largestDraftPollGap"], raw.get("firstRasterObservation")
    require(all(map(duration, (setup, draft, ready, gap))) and 0 < draft <= ready and gap <= draft,
            f"Invalid startup clock in {folder}")
    # Startup.firstRasterObservation is optional. A missing observation is
    # neither proof of a cache miss nor a zero-time readiness observation.
    require((observed is None or duration(observed) and observed <= draft)
            and raw["rasterReadyAtPanel"] == (observed == 0), f"Invalid raster observation in {folder}")
    read, editor = raw.get("packageRead"), raw.get("editorInit")
    if "packageRead" in raw or "editorInit" in raw:
        require(duration(read) and duration(editor) and read + editor <= setup, f"Invalid setup times in {folder}")
    frame, verification = raw.get("frameSelection"), raw.get("verificationHash")
    if "frameSelection" in raw or "verificationHash" in raw:
        require(all(map(duration, (read, editor, frame, verification))) and read + editor + frame + verification <= setup,
                f"Invalid frame or hash timing in {folder}")
    return dict(packageRead=read, editorInit=editor, frameSelection=frame, verificationHash=verification,
                entryToPanel=setup, panelToDraft=draft, entryToDraft=setup + draft,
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
    # Older captures have only the refined image. A partially missing set
    # must never downgrade a draft comparison to a refined-only check.
    drafts = [folder / name / "draft.png" for folder in runs]
    verify_drafts = any(p.exists() for p in drafts) or any("editorInit" in r["raw"] for r in records)
    if verify_drafts:
        baseline = decode_draft(drafts[0], 768, 432)
        require(any(baseline[i:i+4] != baseline[:4] for i in range(4, len(baseline), 4)), "Blank draft")
        for path, record in zip(drafts, records):
            pixels = baseline if path == drafts[0] else decode_draft(path, 768, 432)
            record["draftSHA256"] = sha256(pixels).hexdigest()
            record["draftDifferentPixels"] = len(changed(baseline, pixels))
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
    return dict(referenceSHA256=digest, draftsChecked=verify_drafts,
                exact=all(r["differentPixels"] == 0 and not r.get("draftDifferentPixels") for r in records),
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
    require(len({p["draftsChecked"] for p in projects.values()}) == 1, "Mixed draft coverage across projects")
    require(len({"editorInit" in s["raw"] for s in samples}) == 1, "Mixed setup timing coverage")
    require(len({"frameSelection" in s["raw"] for s in samples}) == 1, "Mixed frame timing coverage")
    scopes = {s["raw"].get("rasterScope", "legacyViewport") for s in samples}
    require(len(scopes) == 1, "Mixed raster readiness scopes")
    slowest = {}
    for k in ("entryToDraft", "panelToDraft", "entryToRefined", "largestDraftPollGap"):
        sample = max(samples, key=lambda s: s["phasesMS"][k])
        slowest[k] = dict(folder=sample["folder"], ms=sample["phasesMS"][k])
    return dict(reference=str(reference), exact=all(p["exact"] for p in projects.values()),
                captures=len(samples), rasterScope=scopes.pop(),
                rasterReadyAtPanel=sum(s["raw"]["rasterReadyAtPanel"] for s in samples),
                slowest=slowest, projects=projects,
                notes=[
                    "Raw seconds from benchmark entry and panel open. Deltas are candidate minus baseline.",
                    "Offscreen checks ordinary raster readiness. Legacy captures used the viewport check, which can also require stage shaders. Neither times scene-specific work.",
                    "Draft and refinement are polled. Refinements use the replay anchor. Captured drafts use the first baseline draft.",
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
