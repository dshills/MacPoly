"""Independent GLB consumer, invoked by challenge_car.py."""
import json
from pathlib import Path
import sys
import time

import bpy

out = Path(sys.argv[-1])
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = 24
start = time.perf_counter()
if bpy.ops.import_scene.gltf(filepath=str(out / "Roll.glb")) != {"FINISHED"}:
    raise RuntimeError("Blender refused the car")
elapsed = time.perf_counter() - start
objects = {o.name: o for o in scene.objects if o.type == "MESH"}
parts = {name: dict(mesh=obj.data.name, slots=[s.name for s in obj.material_slots],
                    triangles=len(obj.data.polygons)) for name, obj in objects.items()}
poses = {}
for frame in range(25):
    scene.frame_set(frame)
    for name, obj in objects.items():
        if name.startswith(("Wheel_", "Brake_")):
            # Blender changes local as well as world axes. Undo (x,y,z) -> (x,-z,y).
            m = obj.matrix_world
            poses[f"{name}/{frame}"] = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3])
                                       for v in (c.x, c.z, -c.y, c.w)]
materials = {}
for mat in bpy.data.materials:
    nodes = mat.node_tree.nodes
    bsdf, = [n for n in nodes if n.type == "BSDF_PRINCIPLED"]
    inputs = bsdf.inputs
    materials[mat.name] = dict(color=list(inputs["Base Color"].default_value),
                               metal=inputs["Metallic"].default_value,
                               rough=inputs["Roughness"].default_value,
                               coat=inputs["Coat Weight"].default_value,
                               nodes=sorted(n.type for n in nodes))
(out / "blender.json").write_text(json.dumps(dict(version=bpy.app.version_string, importSeconds=elapsed,
                                                  objects=parts, materials=materials, poses=poses), allow_nan=False))
