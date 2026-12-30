"""Check the book seam or repeat a 17 × 17 Lounge crop at a specified sample. Run with Blender Python."""
import argparse
import json
from pathlib import Path

import numpy as np
import OpenEXR

from challenge_repeat import PINS
from production_delivery import launch
from production_frames import ROOT, require, validate
from reflected_samples import CHANNELS
from verify import file_hash


def decode(path):
    with OpenEXR.File(str(path), separate_channels=True) as exr:
        channels = exr.channels()
        require(len(exr.parts) == 1 and channels.keys() == CHANNELS, "Expected all transport channels")
        planes = {}
        for name, channel in channels.items():
            pixels = channel.pixels
            dtype = np.uint32 if name.endswith(".ID") else np.float32
            require(pixels.shape == (17, 17) and pixels.dtype == dtype and np.isfinite(pixels).all(),
                    f"Invalid {name}")
            planes[name] = pixels.copy()
    return planes


def nearer(planes):
    # See the double-precision solve in reflections.swift. Both surfaces
    # have the same material and object ID. The spine normal distinguishes them.
    def center(name):
        return planes["ViewLayer." + name][8, 8]
    normal = [center("Normal." + key) for key in "XYZ"]
    return (center("ObjectID.ID") == 33 and center("MaterialID.ID") == 16 and
            abs(float(center("Depth.Z")) - 7.05315226891) < 1e-6 and
            np.linalg.norm(np.array(normal) - [-.378301, 0, .925683]) < .001)


def changes(a, b):
    return {name: int(np.count_nonzero(a[name].view(np.uint32) != b[name].view(np.uint32)))
            for name in a if not np.array_equal(a[name].view(np.uint32), b[name].view(np.uint32))}


def changed_pixels(a, b, x, y):
    # Include the first and last rows, not just the center. A denoised
    # discrepancy can originate on a neighboring camera path.
    mask = np.zeros((17, 17), dtype=bool)
    for name in a:
        mask |= a[name].view(np.uint32) != b[name].view(np.uint32)
    return [[x + int(col) - 8, y + int(row) - 8] for row, col in np.argwhere(mask)]


def run(cli, out, launches, probe=None):
    require(launches >= 2, "Use at least two launches")
    x, y, sample, bounces = probe if probe is not None else (706, 493, 5, 1)
    require(8 <= x < 1592 and 8 <= y < 892 and sample >= 0 and bounces > 0, "Invalid crop or sample settings")
    out.mkdir(parents=True, exist_ok=False)
    identity = file_hash(cli)
    records = []
    for i in range(launches):
        stem = out / (f"probe-{i}" if probe else f"book-{i}")
        path = stem.with_suffix(".exr")
        args = [cli, "render-tiles", ROOT / "Examples/MidCenturyLounge.macpoly", "--engine", "metal",
                "--width", "1600", "--height", "900", "--tile-size", "256", "--frame", "0",
                "--crop", f"{x-8},{y-8},17,17", "--spp", "1", "--sample-start", str(sample),
                "--bounces", str(bounces),
                "--no-denoise", "--passes", "--output", path, "--json"]
        receipt, _ = launch(args, stem, False)
        require(receipt["documentHash"] == PINS["MidCenturyLounge"] and len(receipt["outputs"]) == 1
                and receipt["outputs"][0]["kind"] == "exr", "Wrong input or output")
        validate(receipt, path, (17, 17), 256, False, sample, 1)
        planes = decode(path)
        if i == 0:
            baseline = planes
        require(planes["ViewLayer.Depth.Z"][8, 8] > 0 and planes["ViewLayer.ObjectID.ID"][8, 8] != 0,
                "Expected a center surface")
        record = dict(name=path.name, sha256=file_hash(path), differences=changes(baseline, planes),
                      changedPixels=changed_pixels(baseline, planes, x, y))
        if probe is None:
            record["nearer"] = bool(nearer(planes))
        records.append(record)
    require(file_hash(cli) == identity, "CLI changed")
    report = dict(cli=identity, center=[x, y], sample=sample, bounces=bounces, records=records)
    (out / "report.json").write_text(json.dumps(report, indent=2) + "\n")
    if probe is None:
        require(all(r["nearer"] for r in records), "Wrong book surface")
    require(not any(r["differences"] for r in records), "Unstable channels")
    print(f"Passed {launches} launches, {len(CHANNELS)} channels, all 289 pixels")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--launches", type=int, default=16)
    parser.add_argument("--probe", type=int, nargs=4, metavar=("X", "Y", "SAMPLE", "BOUNCES"),
                        help="Compare repeats only, without the book-specific surface check")
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve(), args.launches, args.probe)
