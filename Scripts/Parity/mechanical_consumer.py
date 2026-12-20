"""Independent Blender and OpenUSD readers. Only exchange files and sample times cross this boundary."""
import json
import math
from pathlib import Path
import sys

import bpy
from pxr import Usd, UsdGeom


NAMES = ("Rotor", "Tip", "Follower", "Ruby", "ShotCamera")


def read_glb(path, frames):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.render.fps = 24
    scene.render.fps_base = 1.0
    scene.render.resolution_x = 1920
    scene.render.resolution_y = 1080
    scene.render.pixel_aspect_x = scene.render.pixel_aspect_y = 1.0
    if "FINISHED" not in bpy.ops.import_scene.gltf(filepath=str(path)):
        raise ValueError("Blender glTF importer refused the animation")
    objects = {name: bpy.data.objects[name] for name in NAMES}
    camera = objects["ShotCamera"]
    if camera.type != "CAMERA" or objects["Ruby"].parent != objects["Follower"]:
        raise ValueError("Missing optical or assembly hierarchy")
    if objects["Tip"].parent != objects["Rotor"]:
        raise ValueError("Lost rotor hierarchy")

    def matrix(obj):
        # Blender world (x,-z,y) to glTF (x,y,z), column-major. Camera nodes keep
        # their local -Z optical axis and Y up, other local bases convert too.
        columns = obj.matrix_world.col
        basis = columns[:3] if obj == camera else [columns[0], columns[2], -columns[1]]
        return [v for x,y,z,w in [*basis, columns[3]] for v in (x,z,-y,w)]

    result = []
    for frame in frames:
        scene.frame_set(math.floor(frame), subframe=frame % 1)
        result.append(dict(frame=frame, **{key:matrix(obj) for key,obj in objects.items()}))
    # glTF specifies the vertical field. Blender's angle_x uses the sensor's
    # native 3:2 ratio even if the camera is fitted vertically to a 16:9 shot.
    corner = camera.data.view_frame(scene=scene)[0]
    horizontal = 2*math.atan(abs(corner.x/corner.z))
    return dict(samples=result, version=bpy.app.version_string, build=bpy.app.build_hash.decode(),
                cameraFOV=horizontal, lights=sum(obj.type == "LIGHT" for obj in scene.objects))


def read_usd(path, frames, pose_only):
    stage = Usd.Stage.Open(str(path))
    if UsdGeom.GetStageUpAxis(stage) != "Y" or UsdGeom.GetStageMetersPerUnit(stage) != 1:
        raise ValueError("Unexpected stage coordinates")
    if not pose_only and (stage.GetStartTimeCode(),stage.GetEndTimeCode(),stage.GetTimeCodesPerSecond()) != (0,48,24):
        raise ValueError("Unexpected stage timing")
    objects = {obj.GetName(): obj for obj in stage.Traverse() if obj.GetName() in NAMES}
    camera = UsdGeom.Camera(objects["ShotCamera"].GetChild("Camera"))
    if objects["Ruby"].GetParent() != objects["Follower"] or objects["Tip"].GetParent() != objects["Rotor"]:
        raise ValueError("USD hierarchy changed")
    channels = {}
    sample_times = set(frames)
    for name, obj in objects.items():
        for op in UsdGeom.Xformable(obj).GetOrderedXformOps():
            times = op.GetAttr().GetTimeSamples()
            if not times:
                continue
            if pose_only or times[0] != 0 or times[-1] != 48:
                raise ValueError("Unexpected time samples")
            channels[name+"."+op.GetOpName()] = len(times)
            sample_times.update(times)
            for left,right in zip(times,times[1:]):
                sample_times.update(left+(right-left)*t for t in (1/7, 1/4, 1/2, 5/7, 3/4))
    result = []
    for frame in sorted(sample_times):
        cache = UsdGeom.XformCache(Usd.TimeCode(frame))
        # OpenUSD applies row vectors. Its rows become the output columns.
        result.append(dict(frame=frame, **{key:[v for row in cache.GetLocalToWorldTransform(obj) for v in row]
                                           for key,obj in objects.items()}))
    ratio = camera.GetHorizontalApertureAttr().Get()/camera.GetFocalLengthAttr().Get()
    lights = [prim.GetName() for prim in stage.Traverse() if prim.GetTypeName().endswith("Light")]
    return dict(samples=result, version=list(Usd.GetVersion()),channels=channels, cameraFOV=2*math.atan(ratio/2),
                lights=len(lights))


out = Path(sys.argv[sys.argv.index("--")+1])
for name, frames in json.loads((out/"schedule.json").read_text()).items():
    for engine, data in [("blender",read_glb(out/(name+".glb"), frames)),
                         ("usd",read_usd(out/(name+".usdz"), frames, name.endswith("-pose")))]:
        (out/f"{name}-{engine}.json").write_text(json.dumps(data, allow_nan=False))
