#!/usr/bin/env python3
"""Run Q30 reflected static mesh, vector and sparse volume checks."""
import argparse
import json
import os
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory


def volume(mode, root):
    import numpy as np
    import openvdb as vdb

    origin = 1.5, 2.5, 3.5
    factor = 11 if mode == "produce" else 13
    data = ((np.arange(512) * factor + 1) % 256).reshape(8, 8, 8).transpose(2, 1, 0)
    if mode == "produce":
        grid = vdb.FloatGrid()
        grid.name = "density"
        transform = vdb.createLinearTransform(voxelSize=0.125)
        transform.postTranslate(origin)
        grid.transform = transform
        grid.copyFromArray(np.ascontiguousarray(data, dtype=np.float32)/255)
        vdb.write(str(root / 'foreign.vdb'), grids=[grid])
        return
    grids, meta = vdb.readAll(str(root / 'native.vdb'))
    grid, = grids
    assert meta["macpoly:lengthUnit"] == "m"
    assert grid.name == "density" and grid.gridClass == vdb.GridClass.FOG_VOLUME
    assert grid.transform.voxelSize() == (0.125,) * 3
    assert grid.transform.indexToWorld((0, 0, 0)) == origin
    assert grid.activeVoxelCount() == np.count_nonzero(data)
    out = np.zeros(data.shape, np.float32)
    grid.copyToArray(out)
    error = float(np.max(np.abs(out - data/255)))
    assert error < 1e-7
    (root / "openvdb.json").write_text(json.dumps(
        dict(maxDensityError=error, samples=int(data.size), active=grid.activeVoxelCount(),
             spacingMeters=0.125, originMeters=origin, name=grid.name)))


def main():
    script = Path(__file__).resolve()
    repo = script.parents[2]
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", type=Path,
                        default=repo / ".build/DerivedData/Build/Products/Release")
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--python", type=Path,
                        default=Path("/Applications/Blender.app/Contents/Resources/5.3/python/bin/python3.13"))
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    products = args.products.resolve()
    args.output.parent.mkdir(parents=True, exist_ok=True)

    def run(*command, **options):
        subprocess.run(command, check=True, timeout=150, **options)

    with TemporaryDirectory(prefix="q30-", dir=args.output.parent) as folder:
        root = Path(folder).resolve()
        executable = root / "additional-formats"
        run("xcrun", "swiftc", "-parse-as-library", "-swift-version", "6",
            "-target", "arm64-apple-macos15.0", "-module-cache-path", root / "cache",
            "-I", products, "-I", repo / "Sources/PolyGeometry/include", "-L", products,
            "-lPolyExchange", "-lPolyEvaluation", "-lPolyCore", "-lPolyGeometry",
            "-lc++", "-lz", script.with_suffix(".swift"), "-o", executable)
        for mode in ["produce", "consume"]:
            run(args.blender, "-b", "--factory-startup", "--disable-autoexec", "-t", "1",
                "--python-exit-code", "1", "--python", script.with_name("additional_formats_blender.py"),
                "--", mode, root)
            run(args.python, "-I", script, "--volume", mode, root)
            if mode == "produce":
                run(executable, root, env=dict(os.environ, MACPOLY_OPENVDB_PYTHON=str(args.python.resolve())))
        result = {name: json.loads((root / (name + ".json")).read_text())
                  for name in ["native", "blender", "openvdb"]}
        result["dispositions"] = [
            "Blender's ARCH_CACHE_LINE_SIZE warning occurs before import and has no effect on measured fields.",
            "Apple Model I/O ignores Alembic visibility. This static profile bakes visible meshes only.",
            "Blender skips Apple's empty Alembic /materials object. No materials are promised.",
            "Blender recentres imported SVG curves. Verify vector coordinates in the XML and extents in Blender."
        ]
        args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--volume"]:
        volume(sys.argv[2], Path(sys.argv[3]))
    else:
        main()
