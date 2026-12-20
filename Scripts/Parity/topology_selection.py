"""Run with Blender --background --factory-startup --disable-autoexec --python-exit-code 1 --python ... -- FILE."""
import bpy
import json
import math
from pathlib import Path
import sys

bpy.ops.wm.read_factory_settings(use_empty=True)
# Two perpendicular quads, one isolated triangle and an unused vertex.
points = [(0,0,0),(1,0,0),(1,1,0),(0,1,0),(0,0,1),(1,0,1),(2,0,0),(3,0,0),(2,1,0),(4,4,0)]
faces = [(0,1,2,3),(1,0,4,5),(6,7,8)]
mesh = bpy.data.meshes.new("Bent sheet")
mesh.from_pydata(points, [], faces)
obj = bpy.data.objects.new("Study",mesh)
bpy.context.collection.objects.link(obj)
obj.select_set(True)
bpy.context.view_layer.objects.active = obj

def selected(mode, op, **args):
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type=mode)
    bpy.ops.mesh.select_all(action="DESELECT")
    assert op(**args) == {"FINISHED"}
    bpy.ops.object.mode_set(mode="OBJECT")
    if mode == "EDGE":
        return sorted(sorted(e.vertices[:]) for e in mesh.edges if e.select)
    items = mesh.vertices if mode == "VERT" else mesh.polygons
    return [e.index for e in items if e.select]

results = {}
for mode in ("VERT","EDGE","FACE"):
    results["loose_"+mode] = selected(mode,bpy.ops.mesh.select_loose)
    if mode != "FACE":
        results["non_manifold_"+mode] = selected(mode,bpy.ops.mesh.select_non_manifold)
for n in (0,30,89,90,91,180):
    results["sharp_"+str(n)] = selected("EDGE",bpy.ops.mesh.edges_select_sharp,sharpness=math.radians(n))
for comparison in ("EQUAL","NOTEQUAL","LESS","GREATER"):
    results["sides_"+comparison] = selected("FACE",bpy.ops.mesh.select_face_by_sides,number=4,type=comparison,extend=False)
print(results)
Path(sys.argv[-1]).write_text(json.dumps(results,sort_keys=True,indent=2)+"\n")
