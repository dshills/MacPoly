"""Offline Blender half of workflow_hypercar.py. A new process runs each stage."""
import json
from pathlib import Path
import sys

import bpy


def done(status):
    if status != {"FINISHED"}:
        raise RuntimeError(str(status))


def inspect():
    bpy.context.view_layer.update()
    models = {}
    for obj in bpy.context.scene.objects:
        if obj.type != "MESH":
            continue
        # Undo glTF's Y-up conversion on both sides of the transform.
        m = obj.matrix_world
        pose = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3])
                for v in (c.x, c.z, -c.y, c.w)]
        models[obj.name] = dict(matrix=pose, mesh=obj.data.name, triangles=len(obj.data.polygons),
                                slots=[slot.name for slot in obj.material_slots])
    return models


stage, root = sys.argv[-2:]
out = Path(root)
result = dict(version=bpy.app.version_string)
if stage in ("prepare", "macpoly", "blender"):
    done(bpy.ops.wm.read_factory_settings(use_empty=True))
    source = {"prepare": "Original", "macpoly": "Wide", "blender": "Reference"}[stage]
    done(bpy.ops.import_scene.gltf(filepath=str(out / (source + ".glb"))))
    if stage == "prepare":
        done(bpy.ops.wm.save_as_mainfile(filepath=str(out / "Original.blend")))
    result["models"] = inspect()
elif stage in ("edit", "verify", "export"):
    source = "Original.blend" if stage == "edit" else "Reference.blend"
    done(bpy.ops.wm.open_mainfile(filepath=str(out / source), load_ui=False, use_scripts=False))
    if stage == "edit":
        for corner in ("FL", "FR", "RL", "RR"):
            for part in ("Wheel", "Brake"):
                obj = bpy.context.scene.objects[part+"_"+corner]
                dx = .020 if corner.startswith("F") else .030
                obj.location.x += dx if obj.location.x > 0 else -dx
        done(bpy.ops.wm.save_as_mainfile(filepath=str(out / "Reference.blend")))
    elif stage == "verify":
        result["models"] = inspect()
    else:
        done(bpy.ops.export_scene.gltf(filepath=str(out / "Reference.glb"), export_format="GLB",
                                      export_cameras=True, export_animations=False))
else:
    raise ValueError(stage)
(out / (stage+".json")).write_text(json.dumps(result, allow_nan=False))
