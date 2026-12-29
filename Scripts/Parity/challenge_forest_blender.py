"""Inspect actual imported objects, vertices and Principled colors in offline Blender."""
import json
from pathlib import Path
import sys
import time

import bpy

out = Path(sys.argv[-1])
for frame in (0, 10):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    start = time.perf_counter()
    if bpy.ops.import_scene.gltf(filepath=str(out / f"forest-{frame}.glb")) != {"FINISHED"}:
        raise RuntimeError("Blender refused the forest")
    elapsed = time.perf_counter() - start
    scene = bpy.context.scene
    trees = {}
    for obj in scene.objects:
        if not (obj.name.startswith("Placement_") or "macpolyStableID" in obj or
                (obj.parent and obj.parent.name == "Autumn Island" and obj.type == "MESH")):
            continue
        key = obj["macpolyStableID"]
        if key in trees or obj.type != "MESH" or obj.parent.name != "Autumn Island":
            raise ValueError(f"Invalid tree {obj.name}")
        # Convert Blender (x, -z, y) back to native axes in both spaces.
        m = obj.matrix_world
        matrix = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3]) for v in (c.x, c.z, -c.y, c.w)]
        vertices = [m @ v.co for v in obj.data.vertices]
        bounds = [v for f in (min, max) for v in (
            f(p.x for p in vertices), f(p.z for p in vertices), f(-p.y for p in vertices))]
        materials = {}
        for index, slot in enumerate(obj.material_slots):
            faces = [p for p in obj.data.polygons if p.material_index == index]
            if not faces or any(len(p.vertices) != 3 for p in faces):
                raise ValueError(f"Expected triangles for {obj.name}")
            # Identify the bark by its contact with the ground in local space.
            base = min(obj.data.vertices[j].co.z for p in faces for j in p.vertices)
            role = "bark" if abs(base) < 1e-6 else "crown"
            bsdf, = [n for n in slot.material.node_tree.nodes if n.type == "BSDF_PRINCIPLED"]
            color = bsdf.inputs["Base Color"]
            if role in materials or color.is_linked:
                raise ValueError(f"Unexpected material setup for {obj.name}")
            materials[role] = dict(triangles=len(faces), color=list(color.default_value))
        trees[key] = dict(mesh=obj.data.name, matrix=matrix, bounds=bounds, materials=materials)
    result = dict(version=bpy.app.version_string, seconds=elapsed, trees=trees)
    (out / f"blender-{frame}.json").write_text(json.dumps(result, allow_nan=False))
