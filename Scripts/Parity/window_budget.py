"""Compare warmed CPU window renders at a fixed deadline, alternating the order of two XCTest bundles."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
from statistics import fmean, median
import subprocess

from window_gloss_compare import collect, image_error, measure


def checked(trial, seconds, start):
    if (trial["seconds"], trial["start"], trial["side"], trial["batch"]) != (seconds, start, 48, 8):
        raise ValueError("Wrong window timing settings")
    frames, ends = trial["frames"], trial["ends"]
    if not (len(frames) == len(ends) >= 2 and ends[-2] <= seconds < ends[-1]
            and all(math.isfinite(b) and a < b for a, b in zip([0] + ends, ends))):
        raise ValueError("Missing or inconsistent deadline crossing")
    for frame in frames:
        measure(dict(pixels=frame))
    if len(set(map(tuple, frames))) != len(frames):
        raise ValueError("Duplicate sample block")
    return frames[:-1]


def compare(old, new, target, seconds, start):
    left, right = (checked(r, seconds, start) for r in (old, new))
    # Only full frames within budget enter the quality measurement. Compare
    # the common samples separately, without allowing a faster but biased path.
    common = min(len(left), len(right))
    if left[:common] != right[:common]:
        raise ValueError("A matched pixel changed")

    def metrics(frames, ends):
        image = list(map(fmean, zip(*frames)))
        light, grain = measure(dict(pixels=image))
        return dict(spp=8*len(frames), elapsed=ends[-2], matchedSeconds=ends[common-1],
                    relativeBrightness=light/fmean(target)-1, grain=grain,
                    relativeRMSE=image_error(image, target)["relativeRMSE"])

    return dict(start=start, matchedPixels=common*48*48,
                before=metrics(left, old["ends"]), after=metrics(right, new["ends"]))


def run(before, after, reference, out, seconds):
    if not 0 < seconds <= 600:
        raise ValueError("Choose a positive budget up to 600 seconds per render")
    source = json.loads(reference.read_text())
    holdout = collect(source, "holdout")
    target = list(map(fmean, zip(*(row.pixels for row in holdout.values()))))
    out.mkdir(parents=True, exist_ok=False)
    pairs = []
    env = {k: os.environ[k] for k in ("PATH", "HOME", "TMPDIR") if k in os.environ}
    bundles = {"before": before, "after": after}
    hashes = {k: hashlib.sha256((p/"Contents/MacOS/PolyMetalTests").read_bytes()).hexdigest()
              for k, p in bundles.items()}
    for i, start in enumerate((0, 65536, 131072, 196608)):
        trials = {}
        for key in (list(bundles) if i % 2 == 0 else list(reversed(bundles))):
            path = out/f"{key}-{start}.json"
            with path.with_suffix(".log").open("x") as log:
                subprocess.run(["xcrun", "xctest", "-XCTest",
                                "PolyMetalTests.SkyAimTests/testGlossThroughGlassCPUReference", bundles[key]],
                               env=dict(env, MACPOLY_WINDOW_CPU_CAPTURE=str(path.resolve()),
                                        MACPOLY_WINDOW_SECONDS=str(seconds), MACPOLY_WINDOW_START=str(start)),
                               stdout=log, stderr=subprocess.STDOUT, check=True, timeout=seconds + 120)
            trial = json.loads(path.read_text())
            if 8*len(trial["frames"]) > 65536:
                raise ValueError("Overlapping sample ranges")
            trials[key] = trial
        pair = compare(trials["before"], trials["after"], target, seconds, start)
        pairs.append(pair)
        print(start, pair["before"]["spp"], pair["after"]["spp"], flush=True)
    result = dict(budget=seconds, referenceSamples=24*8192, bundles=hashes, pairs=pairs,
                  blender=source["blender"], build=source["build"],
                  medianSpeedup=median(p["before"]["matchedSeconds"]/p["after"]["matchedSeconds"] for p in pairs))
    for key in bundles:
        result[key] = {field: median(p[key][field] for p in pairs) for field in ("spp", "grain", "relativeRMSE")}
    (out/"report.json").write_text(json.dumps(result, indent=2, allow_nan=False)+"\n")
    print(result["medianSpeedup"], result["before"], result["after"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("before", "after", "reference", "out"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--seconds", type=float, default=12)
    run(**vars(parser.parse_args()))
