"""Reopen the native writer's still life, check all transforms, and save a fresh Blender copy."""
import bpy
import json
from mathutils import Matrix, Quaternion, Vector
from pathlib import Path
import sys

folder = Path(sys.argv[-1]).resolve()
scene = bpy.context.scene
authored = json.loads((folder / "Iris.macpoly" / "scene.json").read_text())
assert scene.camera.name == "Portrait" and abs(scene.camera.data.lens - 56) < 1e-4
assert (scene.render.resolution_x,scene.render.resolution_y) == (1600,1120)
assert len(scene.objects) == len(authored["objects"]) == 396
assert len(bpy.data.meshes) == 52
basis = Matrix(((1,0,0,0),(0,0,-1,0),(0,1,0,0),(0,0,0,1)))
worst = 0
for row in authored["objects"]:
    item = scene.objects[row["name"]]
    pose = row["transform"]
    x,y,z,w = pose["rotation"]
    expected = basis @ Matrix.LocRotScale(Vector(pose["translation"]), Quaternion((w,x,y,z)), Vector(pose["scale"]))
    if item.type == "MESH":
        expected = expected @ basis.transposed()
        assert len(item.data.polygons) and item.data.materials[0]
    elif item.type == "LIGHT":
        assert item.data.type == "AREA" and abs(item.data.energy - row["light"]["intensity"]) < 1e-4
    worst = max(worst,max(abs(a-b) for r,s in zip(expected,item.matrix_world) for a,b in zip(r,s)))
print("Maximum transform discrepancy", worst)
assert worst < 1e-5
bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Returned.blend"),compress=True)
