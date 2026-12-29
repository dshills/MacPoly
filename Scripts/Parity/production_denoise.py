"""Compare raw and filtered linear RGB against two disjoint sample blocks using Blender's Python."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np
import OpenEXR

from production_delivery import SCENES
from production_frames import ROOT, require

CAR = "HypercarStudioReveal"
WATCH = "CinematicWatchMacro"
ORIGINAL = "b11332d3c3558d1f7d520a56756459d91d95ce1d61487248ba5d918554e5f5f3"


def compare(cli, output, package, fingerprint, x, y):
    def capture(samples, start, clean=False):
        path = output / f"{samples}-{start}-{'clean' if clean else 'raw'}.exr"
        command = [cli, "render-tiles", package, "--frame", "0", "--engine", "metal",
                   "--width", "1600", "--height", "900", "--crop", f"{x},{y},192,144",
                   "--spp", str(samples), "--sample-start", str(start), "--bounces", "6",
                   "--tile-size", "256", "--output", path, "--json"]
        if not clean:
            command.append("--no-denoise")
        with path.with_suffix(".json").open("xb") as receipt, path.with_suffix(".log").open("xb") as log:
            subprocess.run(command, stdout=receipt, stderr=log, timeout=300, check=True)
        data = json.loads(path.with_suffix(".json").read_bytes())
        r = data["result"]
        m = r["metrics"]
        require(data["documentHash"] == fingerprint and data["exitCode"] == 0 and
                not data["warnings"] and not data["errors"] and r["engine"] == "metal" and
                (r["samplesPerPixel"], r["sampleStart"]) == (samples, start) and
                m["totalTiles"] == m["completedTiles"] == 1 and m["retriedTiles"] == m["resumedTiles"] == 0 and
                (m["denoiseMilliseconds"] > 0) == clean, f"Unexpected receipt for {path}")
        with OpenEXR.File(str(path)) as image:
            rgba = image.channels()["ViewLayer.Combined"].pixels
            require(rgba.shape == (144, 192, 4) and np.isfinite(rgba).all(), f"Invalid film in {path}")
            return rgba[:, :, :3].astype(np.float64)

    reference = (capture(1024, 8192) + capture(1024, 16384)) / 2
    require(reference.std() > 0, "Uniform reference")
    results = []
    for samples, start in [(32, 0), (192, 0), (192, 4096)]:
        stats = {"samples": samples, "start": start}
        for key in ("raw", "clean"):
            rgb = capture(samples, start, key == "clean")
            stats[key] = dict(peak=float(rgb.max()), rmse=float(np.sqrt(np.mean((rgb-reference)**2))),
                              meanBias=float((rgb-reference).mean()))
        results.append(stats)
        print(package.name, stats, flush=True)
    (output / "report.json").write_text(json.dumps(results, indent=2, allow_nan=False) + "\n")
    for stats in results:
        require(stats["clean"]["rmse"] < stats["raw"]["rmse"], f"{package} did not improve at {stats}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--original", type=Path, help="Also check the original Hypercar package at ff247d773")
    args = parser.parse_args()
    cases = [(CAR, ROOT / "Examples" / (CAR + ".macpoly"), SCENES[CAR], 686, 514),
             (WATCH, ROOT / "Examples" / (WATCH + ".macpoly"), SCENES[WATCH], 486, 180)]
    if args.original:
        cases.append(("original", args.original.resolve(), ORIGINAL, 686, 514))
    args.out.mkdir(parents=True, exist_ok=False)
    for name, package, digest, x, y in cases:
        folder = (args.out / name).resolve()
        folder.mkdir()
        compare(args.cli.resolve(), folder, package, digest, x, y)
