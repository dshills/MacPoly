"""Export one static frame or independently read the resulting GLB into an empty scene."""
import json
from pathlib import Path
import sys

import bpy

mode, source, out = sys.argv[-3:]
out = Path(out)
target = out / "Autumn-10.glb"
if mode == "export":
    if bpy.ops.wm.open_mainfile(filepath=source, load_ui=False, use_scripts=False) != {"FINISHED"}:
        raise ValueError("Cannot open the edited crowns")
    bpy.context.scene.frame_set(10)
elif mode == "reimport":
    bpy.ops.wm.read_factory_settings(use_empty=True)
    if bpy.ops.import_scene.gltf(filepath=str(target)) != {"FINISHED"}:
        raise ValueError("GLB import failed")
else:
    raise ValueError(mode)

trees = {}
for obj in bpy.context.scene.objects:
    if not (obj.name.startswith("Placement_") or "macpolyStableID" in obj):
        continue
    key = obj["macpolyStableID"]
    if (key in trees or obj.name != "Placement_" + key or obj.type != "MESH" or
            not obj.visible_get() or obj.hide_render or obj.parent.name != "Autumn Island"):
        raise ValueError(f"Invalid placement {key}")
    if mode == "reimport" and obj.animation_data:
        raise ValueError("Expected a static delivery")
    m = obj.matrix_world
    matrix = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3]) for v in (c.x, c.z, -c.y, c.w)]
    mesh = obj.data
    colors, geometry = [], []
    for i, slot in enumerate(obj.material_slots):
        shader, = [n for n in slot.material.node_tree.nodes if n.type == "BSDF_PRINCIPLED"]
        color = shader.inputs["Base Color"]
        if color.is_linked:
            raise ValueError("Expected constant base colors")
        colors.append(list(color.default_value))
        vertices = []
        for face in mesh.polygons:
            if face.material_index != i:
                continue
            if len(face.vertices) != 3:
                raise ValueError("Expected triangles")
            for index in face.vertices:
                p = mesh.vertices[index].co
                vertices.append((p.x, p.z, -p.y))
        geometry.append(vertices)
    trees[key] = dict(matrix=matrix, mesh=mesh.name, geometry=geometry, colors=colors)

if mode == "export":
    if bpy.ops.export_scene.gltf(filepath=str(target), export_format="GLB", export_extras=True,
                                 export_animations=False, export_current_frame=True,
                                 export_cameras=True) != {"FINISHED"}:
        raise ValueError("GLB export failed")
(out / (mode + ".json")).write_text(json.dumps(trees, allow_nan=False))
(out / (mode + ".version")).write_text(bpy.app.version_string)
