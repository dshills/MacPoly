"""Author and verify the measured Autumn Island visibility changes, in separate processes."""
import json
import math
from pathlib import Path
import sys

import bpy

mode, source, out = sys.argv[-3:]
source, out = Path(source), Path(out)
project = out / "Autumn-growth.blend"
samples = json.loads((out / "samples.json").read_text())
final = json.loads((out / "final.json").read_text())
timing = json.loads((out / "births.json").read_text())
step, arrivals = timing["ticksPerFrame"], timing["arrivals"]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def inventory():
    trees = {}
    for obj in bpy.context.scene.objects:
        if obj.name.startswith("Placement_") or "macpolyStableID" in obj:
            key = obj["macpolyStableID"]
            require(key not in trees and obj.type == "MESH" and obj.parent.name == "Autumn Island",
                    f"Invalid placement {key}")
            trees[key] = obj
    require(trees.keys() == final.keys(), "Tree inventory changed")
    return trees


def curves(obj):
    return [curve for layer in obj.animation_data.action.layers for strip in layer.strips
            for bag in strip.channelbags for curve in bag.fcurves]


def place_key(curve, tick):
    # Blender snaps evaluations just before a key to the key's value.
    # Find the latest stored time that still shows this tree at the measured
    # native tick. Refuse if the preceding tick also shows it.
    at, before = tick / step, (tick-1) / step
    low, high = at, at + 0.0005
    for _ in range(20):
        mid = (low + high)/2
        curve.keyframe_points[-1].co.x = mid
        curve.update()
        if curve.evaluate(at) == 0:
            low = mid
        else:
            high = mid
    curve.keyframe_points[-1].co.x = low
    curve.update()
    require(curve.evaluate(before) == 1 and curve.evaluate(at) == 0, "Cannot represent the measured transition")


def make():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    require(bpy.ops.import_scene.gltf(filepath=str(source / "forest-10.glb")) == {"FINISHED"}, "GLB import")
    scene, trees = bpy.context.scene, inventory()
    scene.frame_start, scene.frame_end = 0, 10
    scene.camera = scene.objects["From the lake"]
    scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = 1600, 1000, 100
    scene.render.fps, scene.render.fps_base = 24, 1
    bpy.context.preferences.edit.keyframe_new_interpolation_type = "CONSTANT"
    for key, tick in arrivals.items():
        obj = trees[key]
        for frame, hidden in [(0, True), (tick / step, False)]:
            for prop in ("hide_viewport", "hide_render"):
                setattr(obj, prop, hidden)
                require(obj.keyframe_insert(data_path=prop, frame=frame), f"Missing key on {key}")
        for curve in curves(obj):
            place_key(curve, tick)
    scene.frame_set(0)
    require(bpy.ops.wm.save_as_mainfile(filepath=str(project), compress=True) == {"FINISHED"}, "Save")


def check_frame(trees, sample):
    tick = sample["tick"]
    whole, fraction = divmod(tick, step)
    bpy.context.scene.frame_set(whole, subframe=fraction / step)
    expected = set(sample["ids"])
    require({k for k, obj in trees.items() if obj.visible_get()} == expected, f"Wrong viewport set at {tick}")
    require({k for k, obj in trees.items() if not obj.hide_render} == expected, f"Wrong render set at {tick}")
    worst = 0
    for key in expected:
        m = trees[key].matrix_world
        values = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3]) for v in (c.x, c.z, -c.y, c.w)]
        error = math.dist(final[key]["matrix"], values)
        require(error < 1e-5, f"Moved tree {key} at {tick}")
        worst = max(worst, error)
    return worst


def check():
    require(bpy.ops.wm.open_mainfile(filepath=str(project), load_ui=False, use_scripts=False) == {"FINISHED"},
            "Reopen")
    scene, trees = bpy.context.scene, inventory()
    require((scene.frame_start, scene.frame_end, scene.render.fps, scene.render.fps_base) == (0, 10, 24, 1),
            "Unexpected timeline")
    require({k for k, obj in trees.items() if obj.animation_data} == arrivals.keys(), "Unexpected animation")
    shifts = []
    for key, tick in arrivals.items():
        tracks = curves(trees[key])
        require(sorted(c.data_path for c in tracks) == ["hide_render", "hide_viewport"], "Unexpected tracks")
        for curve in tracks:
            a, b = curve.keyframe_points
            require(a.interpolation == b.interpolation == "CONSTANT" and
                    (a.co.x, a.co.y, b.co.y) == (0, 1, 0), "Invalid visibility keys")
            shifts.append(b.co.x - tick / step)
    worst = max(check_frame(trees, sample) for sample in samples + samples[::-1])
    # Make one new arrival late in memory. The original endpoints remain valid.
    key = min(arrivals, key=arrivals.get)
    sample = next(row for row in samples if row["tick"] == arrivals[key])
    for curve in curves(trees[key]):
        curve.keyframe_points[-1].co.x += 0.01
        curve.update()
    check_frame(trees, samples[-1])
    try:
        check_frame(trees, sample)
    except ValueError as exc:
        require(str(exc) == f"Wrong viewport set at {sample['tick']}", str(exc))
    else:
        raise ValueError("Missed a late arrival")
    report = dict(version=bpy.app.version_string, seeks=2*len(samples), maxMatrixError=worst,
                  keyOffsetFrames=[min(shifts), max(shifts)], lateArrivalRejected=True)
    (out / "verified.json").write_text(json.dumps(report, allow_nan=False))


if mode == "make":
    make()
elif mode == "check":
    check()
else:
    raise ValueError(mode)
