"""Independent readback against the evaluated native placements."""
import json
from pathlib import Path
import sys

import bpy
from pxr import Usd, UsdGeom, UsdShade

base = Path(sys.argv[-1]).resolve()
reference = json.loads((base / "reference.json").read_text())
stage = Usd.Stage.Open(str(base / "forest.usda"))
instances = [prim for prim in stage.Traverse() if prim.IsInstance()]
if len(instances) != 8 or len(stage.GetPrototypes()) != 1:
    raise ValueError("Expected eight instances sharing exactly one USD prototype.")
bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.context.scene.render.fps = 24
if "FINISHED" not in bpy.ops.import_scene.gltf(filepath=str(base / "forest.glb")):
    raise ValueError("Blender did not load the GLB.")
errors = {"positionMetres": 0.0, "colorLinear": 0.0}
for frame in (0, 12, 24):
    cache = UsdGeom.XformCache(Usd.TimeCode(frame))
    bpy.context.scene.frame_set(frame)
    for prim in instances:
        expected = reference[str(frame)][prim.GetName()]
        mesh = prim.GetChild("Mesh")
        if not mesh or not mesh.IsInstanceProxy():
            raise ValueError(f"Not an instance proxy: {prim.GetPath()}")
        mat, binding = UsdShade.MaterialBindingAPI(mesh).ComputeBoundMaterial()
        if not mat or not binding:
            raise ValueError(f"Missing inherited binding on {mesh.GetPath()}")
        surface = mat.GetPrim().GetChild("PreviewSurface")
        rgb = surface.GetAttribute("inputs:diffuseColor").Get()
        obj = bpy.data.objects[prim.GetName()]
        glb_color = obj.data.materials[0].diffuse_color
        x, y, z = obj.matrix_world.translation
        xyz = cache.GetLocalToWorldTransform(prim).ExtractTranslation()
        for position, color in (((x, z, -y), glb_color), (xyz, rgb)):
            for i in range(3):
                dp = abs(position[i] - expected[i])
                dc = abs(color[i] - expected[i + 3])
                if not (dp <= 1e-4 and dc <= 1e-5):
                    raise ValueError(f"Frame {frame}, {prim.GetName()}, channel {i}: {dp}, {dc}")
                errors["positionMetres"] = max(dp, errors["positionMetres"])
                errors["colorLinear"] = max(dc, errors["colorLinear"])
print(json.dumps({"blender": bpy.app.version_string, "frames": 3, "placements": len(instances),
                  "maximumError": errors}, sort_keys=True))
