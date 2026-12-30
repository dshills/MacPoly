"""Compare paired neutral controls. Use Blender Python for OpenEXR and NumPy."""
import argparse
import json
from pathlib import Path
from statistics import median
import subprocess

import numpy as np
from production_cycles import command, cycles_timing, mac_timing, save
from studio_compare import read
from verify import file_hash, require

# Triangle count, native semantic fingerprint and reference JSON digest.
SCENES = {
    "Hypercar": (106988, "868317f00ca88268d8a1c33c4a0bd51d228c11042a1327ed0ccee36f6c45e55f",
                 "345b5309d00d39c1c4e7eb3f14c36e797e8aa207822e160c4ba71c6d9ed2de20"),
    "Watch": (119423, "31d98545acfd5e2ef06cee3cf44f323a0becae81440beffd9bc7aa7f9b39c4ec",
              "8db9cbc65b5a3017d08d33e2abbafb678dc8dc2e307e596f39cfea6575a97dbb"),
    "Lounge": (111288, "944dda019f80f0fa6e38818cfec455a82385a7ba658fe3b855f3fb8776db242e",
               "8f00c27f37cbd73e6617b8ad35bcacbd7d6946c061b0565a96825966ab391c45"),
}
TRIALS = {"cycles": (6041, 6042), "macpoly": (0, 8192)}


def render(name, folder, engine, trial, cli, blender, *, spp=256):
    stem = folder / f"{engine}-{spp}-{trial}"
    image = stem.with_suffix(".exr")
    require(not any(folder.glob(stem.name + ".*")), f"Existing trial {stem}")
    args = command(engine, spp, trial, image, cli, blender)
    if engine == "macpoly":
        args[2] = folder / (name + ".macpoly")
        args.extend(["--frame", "0"])
    else:
        args[2:2] = ["--offline-mode", "-t", "2"]
        args.append(folder / (name + ".json"))
    print(stem, flush=True)
    with stem.with_suffix(".log").open("xb") as log:
        if engine == "macpoly":
            with stem.with_suffix(".json").open("xb") as receipt:
                subprocess.run(args, stdout=receipt, stderr=log, check=True, timeout=360)
        else:
            subprocess.run(args, stdout=log, stderr=subprocess.STDOUT, check=True, timeout=360)


def rms(x):
    return float(np.sqrt(np.mean(x*x)))


def compare(name, folder):
    triangles, document, digest = SCENES[name]
    require(file_hash(folder / (name + ".json")) == digest, "Changed reference geometry or settings")
    means, report = {}, {}
    for engine, trials in TRIALS.items():
        frames, times, hashes = [], [], []
        for trial in trials:
            image = folder / f"{engine}-256-{trial}.exr"
            receipt = json.loads(image.with_suffix(".json").read_bytes())
            if engine == "cycles":
                settings = json.loads(image.with_suffix(".settings.json").read_bytes())
                t = cycles_timing(receipt, settings, 256, trial, fixture=name + ".json", triangles=triangles)
                times.append(t["seconds"])
            else:
                require(not receipt["warnings"], "Unexpected warning")
                t = mac_timing(receipt, image, 256, trial, document)
                times.append(t["renderAndEncodeSeconds"])
            rgb, alpha = read(image)
            require(rgb.shape == (560, 800, 3) and np.all(alpha == 1) and
                    np.isfinite(rgb).all() and rgb.mean() > 0 and np.ptp(rgb) > 0, str(image))
            frames.append(rgb.astype(np.float64))
            hashes.append(file_hash(image))
        means[engine] = (frames[0] + frames[1]) / 2
        gap = rms(frames[0] - frames[1])
        require(gap > 0, f"Duplicate samples for {engine}")
        report[engine] = dict(seconds=times, medianSeconds=median(times), exrSHA256=hashes,
                              pairDifferenceRMS=gap, meanRGB=float(means[engine].mean()))
    ref = means["cycles"]
    delta = means["macpoly"] - ref
    report.update(relativeRMS=rms(delta)/rms(ref), relativeMeanBias=float(delta.mean()/ref.mean()))
    for engine in means:
        report[engine]["relativePairDifference"] = report[engine]["pairDifferenceRMS"]/rms(ref)
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("--render", choices=TRIALS, action="append", default=[])
    parser.add_argument("--cli", type=Path, default=Path(".build/DerivedData/Build/Products/Release/macpoly"))
    parser.add_argument("--blender", default="/Applications/Blender.app/Contents/MacOS/Blender")
    options = parser.parse_args()
    result = {}
    for scene in SCENES:
        directory = options.root.resolve() / ("pair-" + scene)
        for key in options.render:
            for seed in TRIALS[key]:
                render(scene, directory, key, seed, options.cli.resolve(), options.blender)
        result[scene] = compare(scene, directory)
        print(scene, result[scene], flush=True)
    save(options.root / "controls.json", result)
