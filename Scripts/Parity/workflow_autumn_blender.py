"""Time saved visibility playback on the exported forest. Integer frames only."""
import json
import math
from pathlib import Path
import sys
import time

import bpy

out = Path(sys.argv[-1])
native = json.loads((out / "native.json").read_text())
samples = native["observations"]
project = out / "Growth.blend"
stages = []


def timed(name, operation, **kwargs):
    start = time.perf_counter()
    result = operation(**kwargs)
    stages.append(dict(name=name, seconds=time.perf_counter() - start))
    if result is not None and result != {"FINISHED"}:
        raise RuntimeError(f"{name} failed: {result}")


def inventory():
    trees = {}
    for obj in bpy.context.scene.objects:
        if obj.name.startswith("Placement_") or "macpolyStableID" in obj:
            key = obj["macpolyStableID"]
            if key in trees or obj.name != "Placement_" + key or obj.type != "MESH":
                raise ValueError(f"Invalid tree {obj.name}")
            trees[key] = obj
    if trees.keys() != set(samples[10]["ids"]):
        raise ValueError("GLB placement IDs changed")
    return trees


bpy.ops.wm.read_factory_settings(use_empty=True)
timed("Import frame 10 GLB", bpy.ops.import_scene.gltf, filepath=str(out / "forest-10.glb"))
scene = bpy.context.scene
trees = inventory()
scene.frame_start, scene.frame_end = 0, 10
scene.render.fps, scene.render.fps_base = 24, 1
scene.camera = scene.objects["From the lake"]
bpy.context.preferences.edit.keyframe_new_interpolation_type = "CONSTANT"
start = time.perf_counter()
for before, after in zip(samples[:10], samples[1:11]):
    for key in sorted(set(after["ids"]) - set(before["ids"])):
        obj = trees[key]
        for prop in ("hide_viewport", "hide_render"):
            for frame, value in ((0, True), (after["frame"], False)):
                setattr(obj, prop, value)
                if not obj.keyframe_insert(data_path=prop, frame=frame):
                    raise ValueError(f"Cannot key {key}")
scene.frame_set(0)
stages.append(dict(name="Key arrival visibility and update", seconds=time.perf_counter() - start))
timed("Save", bpy.ops.wm.save_as_mainfile, filepath=str(project), compress=True)
timed("Reopen", bpy.ops.wm.open_mainfile, filepath=str(project), load_ui=False, use_scripts=False)
trees = inventory()
worst = 0
counts = []
for sample in samples:
    frame = sample["frame"]
    timed(f"Seek {frame}", bpy.context.scene.frame_set, frame=frame)
    visible = {key for key, obj in trees.items() if obj.visible_get()}
    counts.append(len(visible))
    if visible != set(sample["ids"]) or visible != {k for k, obj in trees.items() if not obj.hide_render}:
        raise ValueError(f"Visibility mismatch at frame {frame}")
    for key in visible:
        p = trees[key].matrix_world.translation
        error = math.dist((p.x, p.z, -p.y), native["roots"][key])
        if not error < 1e-5:
            raise ValueError(f"Moved root {key}")
        worst = max(worst, error)
report = dict(version=bpy.app.version_string, stages=stages, counts=counts, maxRootError=worst)
(out / "blender.json").write_text(json.dumps(report, allow_nan=False))
