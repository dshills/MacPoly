"""Capture the two operator workflows on an independent Blender installation."""
import json
from pathlib import Path
import sys

import bpy

bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.mesh.primitive_plane_add()
emitter = bpy.context.object
assert bpy.ops.object.curves_empty_hair_add() == {"FINISHED"}
hair = bpy.context.object
assert hair.type == "CURVES" and hair.data.surface == emitter
initial_guides = len(hair.data.curves)
hair.data.add_curves([5, 5])
guides = len(hair.data.curves)
assert (initial_guides, guides) == (0, 2)

bpy.ops.object.select_all(action="DESELECT")
emitter.select_set(True)
bpy.context.view_layer.objects.active = emitter
mod = emitter.modifiers.new("Detail", "MULTIRES")


def evaluated():
    bpy.context.view_layer.update()
    deps = bpy.context.evaluated_depsgraph_get()
    return bpy.data.meshes.new_from_object(emitter.evaluated_get(deps))


def sample():
    mesh = evaluated()
    return {
        "levels": mod.total_levels,
        "active": mod.levels,
        "vertices": len(mesh.vertices),
        "quads": len(mesh.polygons),
        "peak": max(v.co.z for v in mesh.vertices),
    }


for _ in range(2):
    assert bpy.ops.object.multires_subdivide(modifier=mod.name) == {"FINISHED"}
mesh = evaluated()
for vertex in mesh.vertices:
    p = vertex.co
    p.z += .125 * max(0, 1 - (p.x * p.x + p.y * p.y))
source = bpy.data.objects.new("Relief", mesh)
bpy.context.scene.collection.objects.link(source)
source.select_set(True)
bpy.context.view_layer.update()
assert bpy.ops.object.multires_reshape(modifier=mod.name) == {"FINISHED"}
source.select_set(False)
before = sample()
mod.levels = 0
assert bpy.ops.object.multires_subdivide(modifier=mod.name) == {"FINISHED"}
after = sample()
assert before["peak"] > 0 and after["peak"] > 0
assert after["levels"] == after["active"] == before["levels"] + 1
report = {
    "blender": bpy.app.version_string,
    "build": bpy.app.build_hash.decode("ascii"),
    "initialGuides": initial_guides,
    "guides": guides,
    "before": before,
    "after": after,
}
Path(sys.argv[sys.argv.index("--") + 1]).write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")
