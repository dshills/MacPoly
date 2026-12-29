"""Measure time to a common full-frame error limit. Use Blender Python."""
import argparse
import json
from pathlib import Path
from statistics import median

import numpy as np
from challenge_controls import SCENES, TRIALS, render, rms
from production_cycles import cycles_timing, mac_timing, save
from studio_compare import read
from verify import file_hash, require

# Independent from the 256-sample controls and the trials below.
REFERENCE = (7301, 7302)
LEVELS = {
    64: {"macpoly": (16384, 24576), "cycles": (6101, 6102)},
    128: {"macpoly": (32768, 40960), "cycles": (6201, 6202)},
    256: TRIALS,
}
TARGETS = (0.05, 0.08)
# Predefine disjoint additional MacPoly ranges for the two controls
# that missed the tighter threshold in the first sweep.
EXTRA = {"Hypercar": {512: (49152, 57344), 1024: (65536, 73728)},
         "Lounge": {512: (49152, 57344)}}


def acquire(name, folder, cli, blender):
    identity = file_hash(cli)
    require(file_hash(folder / (name + ".json")) == SCENES[name][2], "Changed scene")
    for seed in REFERENCE:
        render(name, folder, "cycles", seed, cli, blender, spp=1024)
    # Reverse the second sweep to balance order. The original 256 spp pairs
    # must already be present, with their original absolute receipt paths.
    sweep = [(64, "macpoly"), (64, "cycles"), (128, "cycles"), (128, "macpoly")]
    for index, order in enumerate((sweep, reversed(sweep))):
        for spp, engine in order:
            render(name, folder, engine, LEVELS[spp][engine][index], cli, blender, spp=spp)
    for spp, starts in EXTRA.get(name, {}).items():
        for start in starts:
            render(name, folder, "macpoly", start, cli, blender, spp=spp)
    require(file_hash(cli) == identity, "CLI changed during sweep")


def load_frame(folder, name, engine, spp, trial):
    triangles, document, _ = SCENES[name]
    path = folder / f"{engine}-{spp}-{trial}.exr"
    receipt = json.loads(path.with_suffix(".json").read_bytes())
    if engine == "cycles":
        settings = json.loads(path.with_suffix(".settings.json").read_bytes())
        seconds = cycles_timing(receipt, settings, spp, trial, fixture=name + ".json", triangles=triangles)["seconds"]
    else:
        require(not receipt["warnings"], "Unexpected render warning")
        seconds = mac_timing(receipt, path, spp, trial, document)["renderAndEncodeSeconds"]
    rgb, alpha = read(path)
    require(rgb.shape == (560, 800, 3) and np.all(alpha == 1) and np.isfinite(rgb).all()
            and np.ptp(rgb) > 0 and rgb.mean() > 0, f"Invalid control {path}")
    return rgb.astype(np.float64), dict(trial=trial, seconds=seconds, sha256=file_hash(path))


def first_passing(rows, target):
    # Require both individual frames to pass. Never report a pooled image
    # against the duration of a single frame or extrapolate an untested rate.
    for spp in sorted(rows):
        pair = rows[spp]
        require(len(pair) == 2, "Expected a pair")
        if all(0 <= item["relativeRMS"] <= target for item in pair):
            return dict(spp=spp, medianSeconds=median(item["seconds"] for item in pair))
    return None


def compare(name, folder, original):
    for source in (folder, original):
        require(file_hash(source / (name + ".json")) == SCENES[name][2], "Changed control")
    refs = [load_frame(folder, name, "cycles", 1024, seed) for seed in REFERENCE]
    a, b = (frame for frame, _ in refs)
    reference = (a + b) * 0.5
    scale = rms(reference)
    noise = rms(a - b) / (2 * scale)
    require(0 < noise < min(TARGETS), "Duplicate or excessively noisy reference")
    report = dict(reference=[info for _, info in refs], estimatedReferenceNoise=noise)
    for engine in TRIALS:
        rows = {}
        schedule = {spp: trials[engine] for spp, trials in LEVELS.items()}
        if engine == "macpoly":
            schedule.update(EXTRA.get(name, {}))
        for spp, trials in schedule.items():
            pair = []
            for trial in trials:
                frame, info = load_frame(original if spp == 256 else folder, name, engine, spp, trial)
                require(not any(np.array_equal(frame, ref) for ref in (a, b)), "Reference reused as trial")
                if pair:
                    require(not np.array_equal(previous, frame), "Duplicate frame")
                previous = frame
                info["relativeRMS"] = rms(frame - reference) / scale
                pair.append(info)
            rows[spp] = pair
        report[engine] = dict(trials=rows, firstPass={f"{target:.0%}": first_passing(rows, target)
                                                     for target in TARGETS})
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--original", type=Path, help="Existing 256 spp controls if stored separately")
    parser.add_argument("--render", action="store_true")
    parser.add_argument("--scene", choices=SCENES, action="append")
    parser.add_argument("--cli", type=Path, default=Path(".build/DerivedData/Build/Products/Release/macpoly"))
    parser.add_argument("--blender", default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    root = args.root.resolve()
    original = (args.original or root).resolve()
    for name in args.scene or SCENES:
        folder = root / ("pair-" + name)
        if args.render:
            acquire(name, folder, args.cli.resolve(), args.blender)
        result = compare(name, folder, original / folder.name)
        save(folder / "quality.json", result)
        print(name, result["estimatedReferenceNoise"], *(result[key]["firstPass"] for key in TRIALS))
