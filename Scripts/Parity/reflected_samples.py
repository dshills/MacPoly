"""Repeat Hypercar or Watch samples with Blender's bundled Python."""
import argparse
import json
import os
from pathlib import Path
import subprocess

import numpy as np
import OpenEXR

from production_frames import ROOT, require, validate
from verify import file_hash


# Full-frame coordinates from the top left, followed by the zero-based sample index.
SAMPLES = ((3189, 1016, 0), (1903, 2108, 0), (2674, 1020, 1), (1631, 1552, 0), (3187, 159, 3), (351, 1551, 1))
WATCH = tuple((x, y, sample) for x, y in ((1967, 1324), (2023, 536)) for sample in range(4))
COMPONENTS = {
    "RGBA": "Combined CryptoObject00 CryptoMaterial00",
    "RGB": "Albedo Direct Indirect Glossy Transmission Emission Volume Shadow Diffuse",
    "XYZ": "Normal Position", "XYZW": "Vector", "Z": "Depth Mist",
    ("ID",): "ObjectID MaterialID",
}
CHANNELS = {f"ViewLayer.{layer}.{c}" for components, layers in COMPONENTS.items()
            for layer in layers.split() for c in components}


def decode(path):
    with OpenEXR.File(str(path), separate_channels=True) as image:
        channels = image.channels()
        require(len(image.parts) == 1 and channels.keys() == CHANNELS,
                f"{path} unexpected EXR parts or channels {sorted(CHANNELS ^ channels.keys())}")
        bits = {}
        for name, channel in channels.items():
            plane = channel.pixels
            dtype = np.uint32 if name.endswith(".ID") else np.float32
            require(plane.shape == (1, 1) and plane.dtype == dtype and np.isfinite(plane).all(),
                    f"{path} invalid {name}")
            # Comparing the decoded words also catches signed zero and one-bit ID changes.
            bits[name] = f"{plane.view(np.uint32).item():08x}"
        require(channels["ViewLayer.Depth.Z"].pixels.item() > 0 and
                channels["ViewLayer.ObjectID.ID"].pixels.item() != 0, f"{path} missing surface")
        return bits


def capture(cli, path, x, y, sample, scene, crossing=False, adjacent=False):
    width, height, tile = (1920, 1080, 96) if crossing or adjacent else (3840, 2160, 256)
    args = [cli, "render-tiles", ROOT / f"Examples/{scene}.macpoly",
            "--engine", "metal", "--frame", "0", "--width", str(width), "--height", str(height),
            "--crop", f"{x},{y},1,1", "--tile-size", str(tile), "--spp", "1", "--sample-start", str(sample),
            "--bounces", "4", "--passes", "--no-denoise", "--output", path, "--json"]
    if crossing:
        args.append("--calibrated")
    env = {k: os.environ[k] for k in ("PATH", "TMPDIR", "HOME") if k in os.environ}
    with path.with_suffix(".json").open("xb") as stream, path.with_suffix(".log").open("xb") as log:
        subprocess.run(args, env=env, stdout=stream, stderr=log, check=True)
    receipt = json.loads(path.with_suffix(".json").read_bytes())
    require(receipt["command"] == "render" and receipt["exitCode"] == 0 and receipt["warnings"] == []
            and len(receipt["outputs"]) == 1 and receipt["outputs"][0]["kind"] == "exr",
            f"{path} unexpected render receipt or warnings")
    validate(receipt, path, (1, 1), tile, False, sample, 1)
    return receipt["documentHash"], decode(path)


def run(cli, out, repeats, watch=False, crossing=False, adjacent=False):
    require(repeats >= 1, "At least one repeat is required")
    out.mkdir(parents=True, exist_ok=False)
    scene = "CinematicWatchMacro" if watch or crossing or adjacent else "HypercarStudioReveal"
    samples = ((393, 453, 38),) if crossing else WATCH if watch else SAMPLES
    if adjacent:
        samples = ((814, 328, 1),)
    report = dict(scene=scene, cliSHA256=file_hash(cli), repeats=repeats, channels=len(CHANNELS), samples=[])
    surfaces = {}
    for x, y, sample in samples:
        changes = {}
        for index in range(repeats + 1):
            path = out / f"{x}-{y}-s{sample}-{index}.exr"
            document, bits = capture(cli, path, x, y, sample, scene, crossing, adjacent)
            require(report.setdefault("documentHash", document) == document, f"{path} document changed")
            if index == 0:
                baseline = bits
                surfaces.setdefault((x, y), set()).add((bits["ViewLayer.ObjectID.ID"], bits["ViewLayer.Depth.Z"]))
                continue
            diff = {name: word for name, word in bits.items() if word != baseline[name]}
            if diff:
                changes[path.name] = diff
        passes = sorted({name.split(".")[1] for diff in changes.values() for name in diff})
        report["samples"].append(dict(x=x, y=y, sampleStart=sample, baselineBits=baseline,
                                      changedBits=changes, changedPasses=passes))
        print(f"({x},{y}) sample {sample}, {len(changes)}/{repeats} repeats changed", *passes, flush=True)
    # Subpixel samples can repeat a primary hit at one location. Detect
    # duplicate crops across different locations even in that case.
    require(len(set().union(*surfaces.values())) == sum(map(len, surfaces.values())),
            "Expected distinct primary hits across coordinates")
    require(file_hash(cli) == report["cliSHA256"], "CLI changed")
    (out / "report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    require(not any(row["changedBits"] for row in report["samples"]),
            f"Nonrepeatable passes, see {out / 'report.json'}")

    if scene == "HypercarStudioReveal":
        # Object and material are the same on both faces. The independently
        # identified entry face has a different half-float normal from the exit.
        fold = next(row["baselineBits"] for row in report["samples"]
                    if (row["x"], row["y"], row["sampleStart"]) == (351, 1551, 1))
        require((fold["ViewLayer.ObjectID.ID"], fold["ViewLayer.MaterialID.ID"], fold["ViewLayer.Normal.X"]) ==
                ("00000011", "00000006", "3c99c000"), "Expected the entry face at the Hypercar fold")

    if crossing or adjacent:
        # A consistently wrong winner also passes a repeat-only test.
        require(report["documentHash"] == "85b09fc990b2be8ad37394d34977ccb05d839dd35b2800979d6dc46bd4b511c1",
                "Watch fixture changed. Recheck the two planes before updating the expected hit.")
        if adjacent:
            # The stored hardware depth can be one step lower on M1.
            require((baseline["ViewLayer.ObjectID.ID"], baseline["ViewLayer.MaterialID.ID"]) ==
                    ("00000037", "0000000c") and baseline["ViewLayer.Depth.Z"] in ("40a1a6d0", "40a1a6d1"),
                    "Expected the nearer Watch material at the adjacent-depth crossing")
            return
        require((baseline["ViewLayer.ObjectID.ID"], baseline["ViewLayer.MaterialID.ID"], baseline["ViewLayer.Depth.Z"])
                == ("0000000f", "00000009", "409cd2da"), "Expected the nearer Watch material at the crossing")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cli", type=Path)
    parser.add_argument("out", type=Path)
    parser.add_argument("--repeats", type=int, default=7, help="Fresh launches after each initial sample")
    scene = parser.add_mutually_exclusive_group()
    scene.add_argument("--watch-crossing", action="store_true", help="Check the calibrated 1080p Watch material tie")
    scene.add_argument("--watch", action="store_true", help="Check all four samples of both variable Watch pixels")
    scene.add_argument("--watch-adjacent", action="store_true", help="Check the standard 1080p Watch material order")
    args = parser.parse_args()
    run(args.cli.resolve(), args.out.resolve(), args.repeats, args.watch, args.watch_crossing, args.watch_adjacent)
