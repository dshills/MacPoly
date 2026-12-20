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


inputs, out = map(Path, sys.argv[sys.argv.index("--")+1:])
schedule = json.loads((out / "schedule.json").read_text())
for case, frames in schedule.items():
    for engine, extension, reader in (("blender", "glb", blender), ("usd", "usdz", usd)):
        result = {"hostBuild": bpy.app.build_hash.decode()}
        if engine == "blender":
            result["samples"] = reader(inputs / f"{case}.{extension}", frames)
            result["version"] = bpy.app.version_string
        else:
            result["samples"], result["stageSamples"] = reader(inputs / f"{case}.{extension}", frames)
            result["version"] = list(Usd.GetVersion())
        (out / f"{case}-{engine}.json").write_text(json.dumps(result, allow_nan=False))
