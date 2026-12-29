"""First fixed sample counts meeting both image and analytic constraints in every trial."""
import argparse
import hashlib
import json
import math
from pathlib import Path
from statistics import fmean, median

from production_frames import require
from window_gloss_compare import asymmetry_mse, collect, image_error, measure
from window_release import gray

LOW = (64, 128, 256, 512, 1024, 2048, 4096)
HIGH = (8192, 16384, 32768, 65536)
TARGETS = (.05, .02)


def average(frames):
    return tuple(map(fmean, zip(*frames)))


def score(pixels, target):
    mean, _ = measure(dict(pixels=pixels))
    return dict(error=image_error(pixels, target)["relativeRMSE"],
                bias=mean / fmean(target) - 1,
                symmetry=math.sqrt(asymmetry_mse(pixels) / fmean(v*v for v in target)))


def passing(rows, limit):
    return len(rows) == 4 and all(
        row["error"] <= limit and abs(row["bias"]) <= .02 and row["symmetry"] <= limit
        for row in rows)


def curve(report, engine, levels, target, seen):
    cycles = engine in ("CPU", "METAL")
    common = dict(side=48)
    if cycles:
        common.update(backend=engine, device="CPU" if engine == "CPU" else "GPU",
                      filter="BLACKMAN_HARRIS", width=1.5, sky=204 / 512, maxBounces=4,
                      denoise=False, adaptive=False, persistent=True)
        require(report["selected"] and report["warmup"]["seed"] == 90 and
                report["warmup"]["spp"] == 64, "Missing warmup or device")
    else:
        common.update(engine=engine, batch=16, budget=0, glassPane=True)
        require(report["device"] and (report["device"] == "CPU") == (engine == "cpu"),
                "Unexpected native device")
    require(all(report[k] == v for k, v in common.items()), "Settings changed")
    rows = report["rows"]
    require(len(rows) == len(levels)*4, "Expected four complete sweeps")
    groups = {count: [] for count in levels}
    for i, row in enumerate(rows):
        trial, index = divmod(i, len(levels))
        count = (levels if trial % 2 == 0 else levels[::-1])[index]
        if cycles:
            require((row["spp"], row["seed"], row["side"], row["glossy"]) ==
                    (count, 40 + trial, 48, 0), "Unexpected Cycles trial")
            pixels = row["pixels"]
            mean, grain = measure(row)
            require(math.isclose(mean, row["mean"]) and math.isclose(grain, row["grain"]),
                    "Inconsistent EXR summary")
            # Blender stores scanlines from the bottom.
            pixels = [v for y in reversed(range(48)) for v in pixels[y*48:(y+1)*48]]
            seconds = row["seconds"]
        else:
            require((row["samples"], row["start"]) == (count, 262144 + trial * 8192),
                    "Unexpected native sample interval")
            seconds = row["elapsed"]
            require(0 <= row["preparation"] <= seconds == row["next"], "Invalid fixed-work time")
            rgb = row["rgb"]
            require(len(rgb) == 48*48*3 and all(type(v) in (float, int) and math.isfinite(v)
                                                and v >= 0 for v in rgb), "Invalid RGB")
            pixels = gray(rgb)
        require(type(seconds) in (float, int) and math.isfinite(seconds) and seconds > 0,
                "Invalid elapsed time")
        key = tuple(pixels)
        require(key not in seen, "Repeated capture")
        seen.add(key)
        groups[count].append(dict(seconds=seconds, trial=trial, **score(pixels, target)))
    return groups


def first(groups, limit):
    for count in sorted(groups):
        rows = groups[count]
        if passing(rows, limit):
            times = [row["seconds"] for row in rows]
            return dict(spp=count, medianSeconds=median(times), rangeSeconds=[min(times), max(times)],
                        worstError=max(r["error"] for r in rows), worstBias=max(abs(r["bias"]) for r in rows),
                        worstSymmetry=max(r["symmetry"] for r in rows))
    return None


def compare(root, holdout):
    hashes = {}

    def read(path):
        raw = path.read_bytes()
        hashes[str(path.relative_to(root)) if path != holdout else "holdout"] = hashlib.sha256(raw).hexdigest()
        return json.loads(raw)

    source = read(holdout)
    refs = collect(source, "holdout")
    frames = [refs[0, 8192, seed].pixels for seed in range(100, 124)]
    target = average(frames)
    half_a, half_b = average(frames[:12]), average(frames[12:])
    noise = .5 * math.sqrt(fmean((a-b)**2 for a, b in zip(half_a, half_b)) / fmean(v*v for v in target))
    curves, devices = {}, {}
    for engine in ("CPU", "METAL", "cpu", "metal"):
        groups = {}
        seen = set(frames)
        if engine.isupper():
            for folder, levels in (("cycles", LOW), ("high", HIGH)):
                report = read(root / f"{folder}-{engine}/report.json")
                require(all(report[k] == source[k] for k in ("build", "blender")), "Blender build changed")
                require(devices.setdefault(engine, report["selected"]) == report["selected"], "Device changed")
                groups.update(curve(report, engine, levels, target, seen))
        else:
            report = read(root / f"native-{engine}.json")
            devices[engine] = report["device"]
            groups = curve(report, engine, LOW, target, seen)
        curves[engine] = groups
    thresholds = {str(limit): {name: first(groups, limit) for name, groups in curves.items()}
                  for limit in TARGETS}
    return dict(holdoutMean=fmean(target), splitNoise=noise, devices=devices, build=source["build"],
                thresholds=thresholds, curves=curves, inputSHA256=hashes)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("root", type=Path)
    p.add_argument("holdout", type=Path)
    args = p.parse_args()
    result = compare(args.root, args.holdout)
    with (args.root / "quality.json").open("x") as stream:
        print(json.dumps(result, allow_nan=False, indent=2), file=stream)
    print(json.dumps(result["thresholds"], indent=2))
