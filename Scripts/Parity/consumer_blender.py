"""Record world-space transforms through Blender's GLB importer and OpenUSD."""
import json
import math
from pathlib import Path
import sys

import bpy
from pxr import Usd, UsdGeom


def blender(path, frames):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.render.fps_base = 1
    if "FINISHED" not in bpy.ops.import_scene.gltf(filepath=str(path)):
        raise ValueError(f"Could not load {path.name}")
    objects = {name: bpy.data.objects[name] for name in ("Tower", "Tip", "Rotor")}
    results = []
    for f in frames:
        scene.frame_set(math.floor(f), subframe=f % 1)
        sample = []
        for name in ("Tower", "Tip"):
            x, y, z = objects[name].matrix_world.translation
            sample.append([x, z, -y])
        w, x, y, z = objects["Rotor"].matrix_world.to_quaternion()
        sample.append([x, z, -y, w])
        sample.append([s for obj in objects.values() for s in obj.matrix_world.to_scale()])
        results.append(sample)
    return results


def usd(path, frames):
    stage = Usd.Stage.Open(str(path))
    if UsdGeom.GetStageUpAxis(stage) != "Y" or UsdGeom.GetStageMetersPerUnit(stage) != 1:
        raise ValueError(f"Wrong stage basis for {path.name}")
    frozen = path.stem.endswith("-pose")
    if not frozen and (stage.GetTimeCodesPerSecond() != 24 or
                       stage.GetStartTimeCode() != 0 or stage.GetEndTimeCode() != 48):
        raise ValueError(f"Unexpected output timebase or range for {path.name}")
    objects = {p.GetName(): p for p in stage.Traverse() if p.GetName() in ("Tower", "Tip", "Rotor")}
    stage_samples = set()
    for obj in objects.values():
        times = UsdGeom.Xformable(obj).GetTimeSamples()
        stage_samples.update(times)
        for left, right in zip(times, times[1:]):
            stage_samples.update(left + (right-left)*t for t in (1/7, 1/4, 1/2, 5/7, 3/4))
    if frozen and stage_samples:
        raise ValueError("Expected frozen USD with no animated transforms")
    if not frozen and not {0, 48}.issubset(stage_samples):
        raise ValueError("Missing USD terminal sample")
    results = []
    for f in sorted(stage_samples.union(frames)):
        cache = UsdGeom.XformCache(Usd.TimeCode(f))
        sample = [list(cache.GetLocalToWorldTransform(objects[name]).ExtractTranslation())
                  for name in ("Tower", "Tip")]
        q = cache.GetLocalToWorldTransform(objects["Rotor"]).ExtractRotationQuat()
        sample.append([*q.GetImaginary(), q.GetReal()])
        sample.append([row.GetLength() for obj in objects.values()
                       for row in cache.GetLocalToWorldTransform(obj).ExtractRotationMatrix()])
        results.append(sample)
    return results, sorted(stage_samples)


def windmill():
    """Read the actual imported material, mesh corners and texture in glTF coordinates."""
    bpy.context.scene.frame_set(0)
    tower = bpy.data.objects["Tower"]
    tower_points = [tower.matrix_world @ v.co for v in tower.data.vertices]
    blade = bpy.data.objects["Blade_0"].data
    shader, = [n for n in blade.materials[0].node_tree.nodes if n.type == "BSDF_PRINCIPLED"]
    texture, = shader.inputs["Base Color"].links
    image = texture.from_node.image
    width, height = image.size
    pixels = image.pixels[:]
    colors = []
    for x, y in ((48, 48), (464, 48), (48, 464), (464, 464), (256, 80), (256, 432)):
        start = 4 * ((height - 1 - y) * width + x)
        colors.append([round(c*255) for c in pixels[start:start+3]])
    corners = []
    for i, loop in enumerate(blade.loops):
        x, y, z = blade.vertices[loop.vertex_index].co
        a, b, c = blade.corner_normals[i].vector
        u, v = blade.uv_layers.active.data[i].uv
        corners.append([[x, z, -y], [a, c, -b], [u, 1-v]])
    return {"towerBounds": [[fn(values) for values in zip(*[(p.x, p.z, -p.y) for p in tower_points])]
                            for fn in (min, max)],
            "bladeCorners": corners, "imageSize": [width, height], "colors": colors,
            "metallic": shader.inputs["Metallic"].default_value,
            "roughness": shader.inputs["Roughness"].default_value}


inputs, out, *options = sys.argv[sys.argv.index("--")+1:]
inputs, out = Path(inputs), Path(out)
schedule = json.loads((out / "schedule.json").read_text())
for case, frames in schedule.items():
    for engine, extension, reader in (("blender", "glb", blender), ("usd", "usdz", usd)):
        if "--windmill" in options and engine != "blender":
            continue
        result = {"hostBuild": bpy.app.build_hash.decode()}
        if engine == "blender":
            result["samples"] = reader(inputs / f"{case}.{extension}", frames)
            result["version"] = bpy.app.version_string
            if "--windmill" in options:
                result["geometry"] = windmill()
        else:
            result["samples"], result["stageSamples"] = reader(inputs / f"{case}.{extension}", frames)
            result["version"] = list(Usd.GetVersion())
        (out / f"{case}-{engine}.json").write_text(json.dumps(result, allow_nan=False))
