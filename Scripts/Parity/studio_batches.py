"""Render two independent, restartable Cycles references for the opaque W07 studio.

Use Blender's bundled Python with OpenEXR, NumPy and PyOpenColorIO. Preserve
each completed batch as evidence. Reference construction is never timed as
a candidate render.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys

import numpy as np
import OpenEXR

from studio_compare import read
from verify import REFERENCES, PINNED, file_hash, require

BATCH = 1024
ROOTS = (1421, 1422)
SHAPE = (560, 800, 3)


def seeds(pairs):
    require(1 <= pairs <= 256, "Use 1–256 independent batch pairs")
    return [(ROOTS[0]+2*i, ROOTS[1]+2*i) for i in range(pairs)]


def frozen_json(file, obj):
    if file.exists():
        require(json.loads(file.read_bytes()) == obj, f"Different input or receipt at {file}")
    else:
        with file.open("x") as f:
            json.dump(obj, f, indent=2, allow_nan=False)


def check_image(path):
    rgb, alpha = read(path)
    require(rgb.shape == SHAPE and np.all(alpha == 1), "Require the opaque 800 × 560 studio")
    return rgb


def batch(out, run, blender, driver, seed):
    stem = out/f"cycles-{BATCH}-{seed}"
    exr, report, receipt = (stem.with_suffix(x) for x in [".exr", ".json", ".receipt"])
    if not receipt.exists():
        # Interruption may leave partial output. Retain all previous attempts.
        attempt = 0
        while stem.with_suffix(f".{attempt}.log").exists():
            attempt += 1
        for ext in [".exr", ".png", ".json"]:
            f = stem.with_suffix(ext)
            if f.exists():
                f.rename(stem.with_suffix(f".partial-{attempt}{ext}"))
        with stem.with_suffix(f".{attempt}.log").open("xb") as log:
            subprocess.run([blender, "-b", "--factory-startup", "--disable-autoexec",
                            "--python-exit-code", "1", "--python", driver, "--", out,
                            "cycles", str(BATCH), str(seed)], stdout=log, stderr=subprocess.STDOUT, check=True)
    data = json.loads(report.read_bytes())
    require(data["version"] == PINNED and data["seed"] == seed and data["samples"] == BATCH and
            data["engine"] == "cycles" and data["triangles"] == 24836 and data["device"],
            "Unexpected renderer, sample schedule or fixture")
    rgb = check_image(exr)
    record = dict(inputs=run, image=file_hash(exr), report=file_hash(report), seed=seed)
    frozen_json(receipt, record)
    return rgb, record


def emit(path, linear):
    # Opaque, equally weighted samples. Do not apply tone mapping or denoising.
    channels = {c: np.ascontiguousarray(linear[...,i], dtype=np.float32) for i,c in enumerate("RGB")}
    channels["A"] = np.ones(linear.shape[:2], np.float32)
    if not path.exists():
        tmp = path.with_suffix(".part.exr")
        OpenEXR.File({}, channels).write(str(tmp))
        tmp.replace(path)
    require(np.array_equal(check_image(path), linear.astype(np.float32)), "Mean image mismatch")
    return file_hash(path)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("output", type=Path, help="Folder with Solstice.json from solstice.sh")
    p.add_argument("--pairs", type=int, default=32)
    p.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = p.parse_args()
    out = args.output.resolve()
    driver = Path(__file__).resolve().with_name("studio_reference.py")
    executable = file_hash(args.blender)
    require(executable == REFERENCES[PINNED][1], "Expected pinned Blender")
    run = dict(blender=executable, driver=file_hash(driver), studio=file_hash(out/"Solstice.json"),
               batch=BATCH, roots=list(ROOTS), seedStep=2)
    frozen_json(out/"reference-inputs.json", run)
    means = np.zeros((2,*SHAPE), dtype=np.float64)
    records = []
    for i, pair in enumerate(seeds(args.pairs), 1):
        for side, seed in enumerate(pair):
            require(file_hash(driver) == run["driver"] and file_hash(out/"Solstice.json") == run["studio"],
                    "Changed studio while rendering")
            rgb, record = batch(out, run, args.blender, driver, seed)
            means[side] += rgb
            records.append(record)
        err = float(np.sqrt(np.sum((means[0]-means[1])**2)/np.sum(means[0]**2)))
        print(i*BATCH, "samples per reference, relative RMS", err, flush=True)
        if (out/"PAUSE").exists():
            return 3
    require(file_hash(args.blender) == executable, "Blender changed during reference run")
    means /= args.pairs
    total = BATCH*args.pairs
    images = {}
    for name, image in zip(("A", "B", "mean"), (*means, means.mean(axis=0))):
        path = out/f"reference-{total}-{name}.exr"
        images[path.name] = emit(path, image)
    frozen_json(out/f"reference-{total}.json",
                dict(sppPerReference=total, relativeRMSE=err, converged=err <= .005,
                     images=images, records=records))
    return 0 if err <= .005 else 3


if __name__ == "__main__":
    sys.exit(main())
