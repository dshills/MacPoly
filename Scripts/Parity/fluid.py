#!/usr/bin/env python3
"""Q26. Run with the Python installed beside Blender's resources."""
import argparse
import json
from pathlib import Path
import subprocess

import numpy as np
import OpenEXR
import openvdb

from volume import convert

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def build(products, target):
    subprocess.run(["xcrun", "swiftc", "-O", "-parse-as-library", "-target", "arm64-apple-macos15.0",
                    "-module-cache-path", str(target.parent / "modules"), "-I", str(products),
                    "-I", str(ROOT / "Sources/PolyGeometry/include"), "-L", str(products),
                    str(HERE / "fluid_probe.swift"), "-lPolyMetal", "-lPolyEvaluation", "-lPolyCore",
                    "-lPolyGeometry", "-lc++", "-lz", "-o", str(target)], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--products", type=Path, default=ROOT/".build/DerivedData/Build/Products/Release")
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--probe", type=Path)
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    probe = args.probe.resolve() if args.probe else out / "fluid-probe"
    if not args.probe:
        build(args.products.resolve(), probe)
    subprocess.run([probe, "write", out], check=True)
    for report in json.loads((out/"fluid-check.json").read_text()):
        directory = out / report["name"]
        source, target = directory/"fluid.mpvolume", directory/"fluid.vdb"
        convert(source, target)
        convert(target, directory/"reopened.mpvolume")
        grids, meta = openvdb.readAll(str(target))
        if meta["macpoly:lengthUnit"] != "m" or meta["macpoly:frame"] != report["frames"]:
            raise ValueError("Lost time or world units")
        voxels = next(grid.activeVoxelCount() for grid in grids if grid.name == "density")
        if voxels != report["activeVoxels"]:
            raise ValueError("Lost active density values")
        with OpenEXR.File(str(directory/"preview.exr"), separate_channels=True) as film:
            planes = film.channels()
            if not all(np.isfinite(p.pixels).all() for p in planes.values()):
                raise ValueError("Non-finite radiance")
            if np.max(planes["ViewLayer.Combined.A"].pixels) <= 0:
                raise ValueError("Invisible volume")
    subprocess.run([probe, "verify", out], check=True)
    subprocess.run([args.blender, "--background", "--factory-startup", "--python-exit-code", "1",
                    "--python", HERE/"fluid_blender.py", "--", out], check=True)
    print((out/"fluid-blender.json").read_text())


if __name__ == "__main__":
    main()
