"""Execute only the repository's fixed, original example in a clean Blender process."""
import bpy
import json
from pathlib import Path
import runpy
import sys

if not bpy.data.filepath:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    runpy.run_path(str(Path(__file__).resolve().parents[2]/"docs/milestones/Pendulum.py"))
bpy.context.view_layer.update()
objects = {}
for obj in bpy.data.objects:
    points = [(v.x,v.z,-v.y) for v in (obj.matrix_world @ point.co for point in obj.data.vertices)]
    objects[obj.name] = [*map(min,zip(*points)), *map(max,zip(*points))]
assert len(objects) == 21
if bpy.data.filepath:
    expected = json.loads(Path(sys.argv[-2]).read_text())
    assert expected.keys() == objects.keys()
    error = max(abs(a-b) for k,row in objects.items() for a,b in zip(row,expected[k]))
    print("Saved geometry maximum bounds error", error)
    assert error < 1e-6
Path(sys.argv[-1]).write_text(json.dumps(objects, sort_keys=True, indent=2)+"\n")
