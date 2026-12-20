"""Independent Blender grid names, components and world transform verification."""
import json
import math
from pathlib import Path
import sys

import bpy

root = Path(sys.argv[sys.argv.index("--") + 1])
results = []
for run in json.loads((root / "fluid-check.json").read_text()):
    directory = root / run["name"]
    doc = json.loads((directory / "fluid.mpvolume").read_text())
    volume = bpy.data.volumes.new(run["name"])
    try:
        volume.filepath = str((directory / "fluid.vdb").resolve())
        volume.grids.load()
        if set(volume.grids.keys()) != set(doc["grids"]):
            raise ValueError("Missing grid in Blender")
        error = 0
        for grid in volume.grids:
            if grid.channels != doc["grids"][grid.name]["components"]:
                raise ValueError(f"Wrong channel count for {grid.name}")
            matrix = grid.matrix_object
            for i in range(4):
                for j in range(4):
                    expected = 0.0
                    if i == j:
                        expected = doc["spacing"] if i < 3 else 1.0
                    elif j == 3:
                        expected = doc["origin"][i]
                    error = max(error, abs(matrix[i][j] - expected))
        if not math.isfinite(error) or error > 1e-6:
            raise ValueError("World-space grid transform mismatch")
        results.append(dict(name=run["name"], grids=sorted(volume.grids.keys()), maximumTransformError=error))
    finally:
        bpy.data.volumes.remove(volume)
(root / "fluid-blender.json").write_text(json.dumps(dict(version=bpy.app.version_string, results=results), indent=2))
