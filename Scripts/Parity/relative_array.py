"""Blender oracle for relative spacing, mixed offsets and stacked arrays."""
import json
from pathlib import Path
import sys

import bpy

folder = Path(sys.argv[-1])
if bpy.data.filepath == "":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    for i, (relative, constant) in enumerate([
            ((1.25, 0, 0), None), ((0, -1.25, 0.5), None),
            ((1, 0, 0), (0.25, 0, 0.3)), ((0, 1.2, 0), None)]):
        bpy.ops.mesh.primitive_cube_add(size=2)
        item = bpy.context.object
        item.name = ["Row", "Reverse", "Stairs", "Grid"][i]
        for vertex in item.data.vertices:
            vertex.co.y *= 0.5
            vertex.co.z *= 0.3
        if i == 3:
            first = item.modifiers.new("Columns", "ARRAY")
            first.relative_offset_displace = (1.15, 0, 0)
            first.count = 4
        array = item.modifiers.new("Spacing", "ARRAY")
        array.relative_offset_displace = relative
        if constant is not None:
            array.use_constant_offset = True
            array.constant_offset_displace = constant
        array.count = 5
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Input.blend"), compress=False)
    label = "reference"
else:
    label = Path(bpy.data.filepath).stem

results = {}
for stage in ("original", "resized"):
    if stage == "resized":
        for item in bpy.context.scene.objects:
            for vertex in item.data.vertices:
                vertex.co *= 1.5
            item.data.update()
        bpy.context.view_layer.update()
    deps = bpy.context.evaluated_depsgraph_get()
    results[stage] = {item.name: sorted([round(x, 5) for x in v.co]
                      for v in item.evaluated_get(deps).data.vertices)
                      for item in bpy.context.scene.objects}
(folder / (label + ".json")).write_text(json.dumps(results, indent=1))
