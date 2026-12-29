"""Check Solstice sample indexing and linear transport without a reference renderer."""
import argparse
import json
import os
from pathlib import Path
import subprocess

import numpy as np
import OpenEXR

from artist_render import ROOT, STUDIO
from studio_batches import check_image
from verify import file_hash, require


def reconstruct(full, first, second):
    require(full.shape == first.shape == second.shape and
            all(np.isfinite(a).all() for a in (full, first, second)), "Invalid sample blocks")
    expected = (first.astype(np.float64) + second) / 2
    difference = abs(expected - full)
    require(np.allclose(full, expected, atol=1e-5, rtol=1e-5),
            f"Sample ranges do not reconstruct the full render (max {difference.max()})")
    return float(difference.max())


def arch_check(rgb):
    # Same turquoise finish and outward normal. The lower patch is covered by
    # two exactly coincident fronts, the upper only by Vault. Neither is occluded.
    upper = rgb[72:107, 585:650].mean(axis=(0, 1), dtype=np.float64)
    lower = rgb[135:190, 585:650].mean(axis=(0, 1), dtype=np.float64)
    require(np.all(upper > 0) and np.all(lower > upper * .5), "Dark Solstice arch overlap")
    return dict(upper=upper.tolist(), overlap=lower.tolist())


def read_layers(path):
    layers = {}
    channels = OpenEXR.File(str(path), separate_channels=True).channels()
    for name in ("Combined", "Direct", "Indirect", "Emission", "Volume"):
        prefix = f"ViewLayer.{name}."
        require(all(prefix + c in channels and channels[prefix + c].pixels.dtype == np.float32
                    for c in "RGB"), f"Missing float32 {name} pass in {path}")
        layers[name] = np.stack([channels[prefix + c].pixels for c in "RGB"], axis=-1)
    # Also check opaque alpha and additive closure before averaging any passes.
    check_image(path)
    return layers


def run(cli, directory, engine, half):
    # Metal can adaptively stop after 256 local samples. Partition only fixed budgets.
    require(1 <= half <= 128, "Choose 1 to 128 samples per block")
    directory.mkdir(parents=True, exist_ok=False)
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR", "HOME") if k in os.environ}
    digest = file_hash(cli)
    document = json.loads((ROOT / "docs/milestones/Calibrated.json").read_bytes())["documentHash"]
    records, frames = {}, []
    for label, start, count in (("first", 0, half), ("second", half, half), ("whole", 0, 2 * half)):
        image = directory / f"{label}.exr"
        args = [cli, "render-tiles", STUDIO, "--engine", engine, "--width", "800", "--height", "560",
                "--tile-size", "128", "--spp", str(count), "--sample-start", str(start), "--bounces", "8",
                "--clamp-indirect", "10", "--no-denoise", "--passes", "--output", image, "--json"]
        with image.with_suffix(".json").open("xb") as stream:
            subprocess.run(args, env=env, stdout=stream, check=True)
        receipt = json.loads(image.with_suffix(".json").read_bytes())
        r = receipt["result"]
        info, = receipt["outputs"]
        m = r["metrics"]
        require(receipt["status"] == "ok" and not receipt["errors"] and receipt["documentHash"] == document
                and file_hash(cli) == digest and Path(info["path"]).resolve() == image.resolve()
                and info["bytes"] == image.stat().st_size and info["frame"] == 0
                and (r["engine"], r["width"], r["height"], r["samplesPerPixel"], r["sampleStart"],
                     r["indirectClamp"]) == (engine, 800, 560, count, start, 10)
                and m["denoiseMilliseconds"] == m["resumedTiles"] == 0
                and m["completedTiles"] == m["totalTiles"] == 35, "Unexpected frame or settings")
        require(m["retriedTiles"] == 0, f"Retried tiles in {label}, keep this attempt separate")
        records[label] = dict(start=start, samples=count, sha256=file_hash(image),
                              milliseconds=m["elapsedMilliseconds"])
        frames.append(read_layers(image))
        print(label, records[label], flush=True)
    a, b, full = frames
    require(a.keys() == b.keys() == full.keys(), "Inconsistent transport passes")
    require(not np.array_equal(a["Combined"], b["Combined"]), "Repeated sample block")
    errors = {key: reconstruct(full[key], a[key], b[key]) for key in full}
    report = dict(engine=engine, cliSHA256=digest, documentHash=document, blocks=records,
                  maxAbsoluteError=errors, arch=arch_check(full["Combined"]))
    (directory / "partition.json").write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print(errors)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--engine", choices=["metal", "cpu"], default="metal")
    parser.add_argument("--half", type=int, default=128)
    args = parser.parse_args()
    run(args.cli.resolve(), args.output, args.engine, args.half)
