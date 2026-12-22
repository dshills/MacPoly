"""Independent reader and editor of MacPoly's native scene stream."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402
from mathutils import Vector

root = Path(sys.argv[-1])
bpy.ops.wm.open_mainfile(filepath=str(root / "Study.blend"), load_ui=True, use_scripts=False)
scene = bpy.context.scene
assert scene.name == "Copper Study" and len(scene.objects) == 5
assert not bpy.data.texts and not bpy.data.libraries and not bpy.data.images
obj = scene.objects["Left"]
other = scene.objects["Right"]
mesh = obj.data
assert mesh == other.data and mesh.name == "Shared cage"
assert not mesh.validate(verbose=True)
assert (len(mesh.vertices), len(mesh.edges), len(mesh.polygons), len(mesh.loops)) == (8, 12, 6, 24)
assert all(len(p.vertices) == 4 and p.material_index == 0 for p in mesh.polygons)
assert obj.parent.name == "Stand"
assert tuple(obj.scale) == (2, 4, 3)
uv = mesh.uv_layers.active
assert uv.name == "UVMap" and len(uv.data) == 24 and uv.active_render
material = mesh.materials[0]
assert material.name == "Copper"
assert abs(material.roughness - .35) < 1e-6 and abs(material.metallic - .75) < 1e-6
assert abs(material.diffuse_color[0] - .7) < 1e-6
mod = obj.modifiers["Polish"]
assert mod.type == 'SUBSURF' and (mod.levels, mod.render_levels) == (1, 2)
assert not mod.use_limit_surface
assert len(other.modifiers) == 0 and len(other.material_slots) == 1
vertices = len(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data.vertices)
assert vertices == 26
camera = scene.camera
assert camera.name == "Camera" and abs(camera.data.lens - 36) < 1e-6
sun = scene.objects["Key Light"].data
assert sun.type == 'SUN' and sun.energy == 5, (sun.type,sun.energy)
errors = [(obj.matrix_world.translation - Vector((5, -9, 7))).length,
          (obj.matrix_world @ Vector((1, 0, 0)) - Vector((6, -9+3**.5, 7))).length,
          (camera.matrix_world.translation - Vector((4, -6, 3))).length,
          (camera.matrix_world.to_quaternion() @ Vector((0, 0, -1)) + camera.location.normalized()).length]
assert max(errors) < 1e-5, errors
report = dict(blender=bpy.app.version_string, build=bpy.app.build_hash.decode(),
              scene=scene.name, objects=sorted(scene.objects.keys()), cagePolygons=len(mesh.polygons),
              corners=len(mesh.loops), activeUV=uv.name, evaluatedVertices=vertices,
              sharedUsers=mesh.users, lens=camera.data.lens, energy=sun.energy,
              transformErrors=errors, material=list(material.diffuse_color))
# Edit the unscaled twin in mesh mode. The linked copy must see the same change.
original = mesh.vertices[0].co.copy()
bpy.context.view_layer.objects.active = other
other.select_set(True)
bpy.ops.object.mode_set(mode='EDIT')
bpy.ops.mesh.select_all(action='SELECT')
bpy.ops.transform.translate(value=(0, .25, 0))
bpy.ops.object.mode_set(mode='OBJECT')
mesh.uv_layers.active.data[0].uv = (.125, .375)
material.roughness = .5
mod.levels = 2
bpy.ops.wm.save_as_mainfile(filepath=str(root / "Edited.blend"), compress=False)
bpy.ops.wm.open_mainfile(filepath=str(root / "Edited.blend"), load_ui=False, use_scripts=False)
obj = bpy.context.scene.objects["Left"]
assert obj.data == bpy.context.scene.objects["Right"].data
delta = obj.data.vertices[0].co - original
assert (delta - Vector((0, .25, 0))).length < 1e-6, delta
assert tuple(obj.data.uv_layers.active.data[0].uv) == (.125, .375)
assert obj.data.materials[0].roughness == .5 and obj.modifiers["Polish"].levels == 2
report.update(editedDelta=list(delta), editedUV=list(obj.data.uv_layers.active.data[0].uv),
              editedVertices=len(obj.evaluated_get(bpy.context.evaluated_depsgraph_get()).data.vertices))
assert report["editedVertices"] == 98
(root / "reopen.json").write_text(json.dumps(report, indent=2, sort_keys=True))
