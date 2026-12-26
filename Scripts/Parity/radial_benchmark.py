"""Run in background Blender after the native radial probe writes points.json."""
import json
import math
from pathlib import Path
import statistics
import sys
import time

import bpy

root = Path(sys.argv[sys.argv.index("--") + 1]).resolve()
sys.path.insert(0, str(Path(__file__).resolve().parent))
import geometry_bridge_blender as bridge

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.mesh.primitive_cube_add(size=1.)
obj = bpy.context.object
obj.name = "Spiral"
obj.dimensions = (1.6, .18, .075)
bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
values = dict(count=256, radius=.55, sweep=1440., start=0., spread=.006, rise=.013, size=1., facing=True)
controls = {key: dict(name=key.title(), kind=type(value).__name__, value=value, minimum=-36000, maximum=36000)
            for key, value in values.items()}
modifier = bridge.Modifier(obj, dict(kind="radial", graph="study", controls=controls))
bridge.radial(modifier)
slot = json.loads(modifier.tree["mp_interface"])["start"]
times = []
for i in range(35):
    modifier.mod.properties.inputs[slot]["value"] = (i % 2) * 10.
    obj.update_tag()
    start = time.perf_counter()
    bpy.context.view_layer.update()
    graph = bpy.context.evaluated_depsgraph_get()
    points = []
    for item in graph.object_instances:
        if item.is_instance:
            m = item.matrix_world
            points.append(list(m.translation) + list(m.col[0][:3]))
    seconds = time.perf_counter() - start
    assert len(points) == values["count"], len(points)
    if i >= 4:
        times.append(seconds * 1000)

expected = json.loads((root / "points.json").read_text())
assert len(points) == len(expected)
error = max(math.dist(a[:3], b[:3]) for a, b in zip(points, expected))
axis = max(math.dist(a[3:], b[3:]) for a, b in zip(points, expected))
print("RADIAL", bpy.app.version_string, "copies", len(points), "median_ms", statistics.median(times),
      "position_error_m", error, "axis_error", axis)
assert error < .00001 and axis < .00001
