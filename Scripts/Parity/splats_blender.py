"""Probe Blender's native SPZ operator independently of MacPoly's decoder."""
import bpy
import json
import math
from pathlib import Path
import sys

inputs = sys.argv[sys.argv.index("--") + 1:]
run = Path(inputs[0])
results = {}
for arg in inputs[1:]:
    file = Path(arg)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if bpy.ops.wm.spz_import(filepath=str(file)) != {"FINISHED"}:
        raise RuntimeError("Blender could not import " + file.name)
    cloud = bpy.context.object
    info = json.loads((run / (file.stem + ".json")).read_bytes())
    if cloud.type != "POINTCLOUD" or len(cloud.data.points) != info["count"]:
        raise RuntimeError("Point count mismatch")
    attrs = cloud.data.attributes
    maximum = 0
    raw_rotation = 0
    for row in info["rows"]:
        i = int(row[0])
        reference = [*attrs["position"].data[i].vector, *attrs["scale"].data[i].vector,
                     *attrs["radiance:base"].data[i].vector, *attrs["rotation"].data[i].value]
        if info["degree"]:
            for j in range(3):
                reference.extend(attrs[f"radiance:sh_{j}"].data[i].vector)
        trial = row[1:]
        if len(reference) != len(trial) or not all(map(math.isfinite, reference + trial)):
            raise RuntimeError("Invalid attribute row")
        if sum(a*b for a, b in zip(reference[10:14], trial[10:14])) < 0:
            trial[10:14] = [-v for v in trial[10:14]]
        # A v2 packed float triplet just outside the unit sphere reconstructs
        # w=0. Blender exposes the non-unit tuple. Record that discrepancy
        # separately, then compare orientations using unit quaternions.
        raw_rotation = max(raw_rotation, math.dist(reference[10:14], trial[10:14]))
        for values in [reference, trial]:
            norm = math.hypot(*values[10:14])
            if abs(norm - 1) > 0.008:
                raise RuntimeError("Quaternion outside the v2 quantization bound")
            values[10:14] = [v/norm for v in values[10:14]]
        error = max(abs(a-b) for a, b in zip(reference, trial))
        if error > 0.0001:
            raise RuntimeError(f"{file.name} row {i} differs by {error}: {trial}, {reference}")
        maximum = max(maximum, error)
    results[file.name] = {"count": info["count"], "checked": len(info["rows"]), "maxAbs": maximum,
                          "version": info["version"], "shDegree": info["degree"],
                          "maxRawQuaternionL2": raw_rotation}
output = {"blender": bpy.app.version_string, "build": bpy.app.build_hash.decode(), "files": results}
(run / "comparison.json").write_text(json.dumps(output, indent=2) + "\n")
print(output)
