"""Independent Blender consumer for the fixed Q31 console submission."""
import bpy
import json
from pathlib import Path
import sys
from mathutils import Vector

if not bpy.app.background:
    raise RuntimeError("Run this check in a new background Blender process only.")
bpy.ops.wm.read_factory_settings(use_empty=True)

# BEGIN CONSOLE
import bpy
step = 1 + 3 * 0.5
for i in range(3):
    bpy.ops.mesh.primitive_cube_add(
        location=(i * step, -1, 2),
    )
    block = bpy.context.object
    block.scale = (1, 0.5, 0.1)
    block.name = 'Panel ' + str(i)
    block.location.y += i

first = bpy.data.objects['Panel 0']
first.scale[1] *= 2
bpy.ops.mesh.primitive_plane_add(location=(0, 0, -1))
bpy.ops.mesh.primitive_uv_sphere_add(location=(-2, 1, 0))
bpy.ops.mesh.primitive_cylinder_add(location=(3, 4, 5))
bpy.ops.mesh.primitive_cone_add(location=(4, 1, 3))
bpy.ops.mesh.primitive_torus_add(location=(2, 1, -1))
for selected in bpy.context.selected_objects:
    selected.location.z += 1
print(first.name, len(bpy.data.objects))
print(bpy.context.active_object.name, len(bpy.context.selected_objects))
# END CONSOLE

bpy.context.view_layer.update()
objects = {}
for obj in bpy.context.scene.objects:
    corners = [obj.matrix_world @ Vector(point) for point in obj.bound_box]
    points = [(x, z, -y) for x, y, z in corners]
    x, y, z = obj.location
    sx, sy, sz = obj.scale
    objects[obj.name] = [x, z, -y, sx, sz, sy, *map(min, zip(*points)), *map(max, zip(*points))]
record = dict(version=bpy.app.version_string, objects=objects, active=bpy.context.active_object.name,
              selection=sorted(o.name for o in bpy.context.selected_objects))
Path(sys.argv[-1]).write_text(json.dumps(record, indent=2, sort_keys=True))
