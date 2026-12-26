"""Measure MacPoly Metal albedo and Blender Cycles unlit color on an 8x8 UV mosaic.

Use Python 3 with Pillow and the Xcode SDK that built MacPoly. For example,
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer /usr/bin/python3 Scripts/Parity/live_uv.py --products .build/DerivedData/Build/Products/Debug --output .build/uv-check
Repeat with the same configuration from each revision. The comparison
measures displayed RGB agreement, not a renderer race. Both trace 256² at four
samples, but MacPoly captures albedo alongside beauty while Blender shades an
unlit surface. Backend, filter, and render invocation overhead differ.
"""
import argparse
import json
import os
from pathlib import Path
from statistics import median
import subprocess

from PIL import Image, ImageChops, ImageStat

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def timed(command, path, **options):
    result = subprocess.run(command, check=True, text=True, stdout=subprocess.PIPE, cwd=ROOT, **options)
    path.write_text(result.stdout)
    times = [float(line.split()[1]) for line in result.stdout.splitlines() if line.startswith("ms ")]
    if len(times) != 6:
        raise ValueError(f"Expected six samples in {path}")
    return {"first_ms": times[0], "median_warm_ms": median(times[1:]), "samples_ms": times}


def compare(source, reference):
    with Image.open(source) as a, Image.open(reference) as b:
        if a.size != b.size or a.size != (256, 256):
            raise ValueError("Expected 256x256 output images")
        delta = ImageChops.difference(a.convert("RGB"), b.convert("RGB"))
        return round(sum(ImageStat.Stat(delta).mean) / 3, 5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--blender", default="/Applications/Blender.app/Contents/MacOS/Blender")
    args = parser.parse_args()
    lib, out = args.products.resolve(), args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    profile = out / "profile"
    profile.mkdir()
    probe = out / "native"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-O", "-target", "arm64-apple-macos15.0",
                    "-I", lib, "-L", lib, "-I", "Sources/PolyGeometry/include", "-lPolyJobs",
                    "-lPolyMetal", "-lPolyEvaluation", "-lPolyStorage", "-lPolyCore", "-lPolyGeometry",
                    "-lc++", "-lz", HERE / "live_uv.swift", "-o", probe], cwd=ROOT, check=True)
    reference = out / "blender.png"
    actual = out / "native.png"
    blender = timed([args.blender, "--background", "--factory-startup", "--disable-autoexec",
                     "--python-exit-code", "1", "--python", HERE / "live_uv_blender.py", "--", reference],
                    out / "blender.log", env=dict(os.environ, BLENDER_USER_RESOURCES=str(profile)))
    native = timed([probe, actual], out / "native.log")
    subprocess.run([probe, out / "sphere.png", "--sphere"], cwd=ROOT, check=True)
    result = json.dumps(dict(configuration=lib.name, native=native, blender=blender,
                             mean_absolute_srgb8_error=compare(actual, reference)), indent=2)
    (out / "report.json").write_text(result + "\n")
    print(result)


if __name__ == "__main__":
    main()
