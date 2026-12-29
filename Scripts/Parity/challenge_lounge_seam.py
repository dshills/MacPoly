"""Check the 17 × 17 book crop at the first unstable sample. Run with Blender Python."""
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


def run(cli, out, launches):
    require(launches >= 2, "Use at least two launches")
    out.mkdir(parents=True, exist_ok=False)
    identity = file_hash(cli)
    records = []
    for i in range(launches):
        stem = out / f"book-{i}"
        path = stem.with_suffix(".exr")
        args = [cli, "render-tiles", ROOT / "Examples/MidCenturyLounge.macpoly", "--engine", "metal",
                "--width", "1600", "--height", "900", "--tile-size", "256", "--frame", "0",
                "--crop", "698,485,17,17", "--spp", "1", "--sample-start", "5", "--bounces", "1",
                "--no-denoise", "--passes", "--output", path, "--json"]
        receipt, _ = launch(args, stem, False)
        require(receipt["documentHash"] == PINS["MidCenturyLounge"] and len(receipt["outputs"]) == 1
                and receipt["outputs"][0]["kind"] == "exr", "Wrong input or output")
        validate(receipt, path, (17, 17), 256, False, 5, 1)
        planes = decode(path)
        if i == 0:
            baseline = planes
        records.append(dict(name=path.name, sha256=file_hash(path), nearer=bool(nearer(planes)),
                            differences=changes(baseline, planes)))
    require(file_hash(cli) == identity, "CLI changed")
    (out / "report.json").write_text(json.dumps(dict(cli=identity, records=records), indent=2) + "\n")
    require(all(r["nearer"] and not r["differences"] for r in records), "Wrong hit or unstable channels")
    print(f"Passed {launches} launches, {len(CHANNELS)} channels, all 289 pixels")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--launches", type=int, default=16)
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve(), args.launches)
