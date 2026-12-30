"""Build or inspect a discrete forest handoff. Invoked by challenge_forest_motion.py."""
import json
import math
from pathlib import Path
import sys

import bpy

mode, source, out = sys.argv[-3:]
source, out = Path(source), Path(out)
project = out / "Autumn-hold.blend"
initial, final = [json.loads((source / f"native-{frame}.json").read_text()) for frame in (0, 10)]


def require(condition, message):
    if not condition:
        raise ValueError(message)


def placements(scene):
    trees = {}
    for obj in scene.objects:
        if "macpolyStableID" in obj or obj.name.startswith("Placement_"):
            key = obj["macpolyStableID"]
            require(key not in trees and obj.type == "MESH" and obj.parent.name == "Autumn Island",
                    f"Unexpected placement {obj.name}")
            trees[key] = obj
    require(trees.keys() == final.keys(), "Unexpected tree inventory")
    return trees


def make():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    require(bpy.ops.import_scene.gltf(filepath=str(source / "forest-10.glb")) == {"FINISHED"}, "GLB import")
    scene = bpy.context.scene
    trees = placements(scene)
    scene.frame_start, scene.frame_end = 0, 10
    scene.timeline_markers.new("Snapshot 0 (hold)", frame=0)
    scene.timeline_markers.new("Snapshot 10", frame=10)
    scene.camera = scene.objects["From the lake"]
    scene.render.resolution_x, scene.render.resolution_y, scene.render.resolution_percentage = 1600, 1000, 100
    bpy.context.preferences.edit.keyframe_new_interpolation_type = "CONSTANT"
    for key in sorted(final.keys() - initial.keys()):
        obj = trees[key]
        for frame, hidden in [(0, True), (10, False)]:
            for prop in ("hide_viewport", "hide_render"):
                setattr(obj, prop, hidden)
                require(obj.keyframe_insert(data_path=prop, frame=frame), f"Missing key {obj.name}")
    scene.frame_set(0)
    require(bpy.ops.wm.save_as_mainfile(filepath=str(project), compress=True) == {"FINISHED"}, "Save")


def visible(trees, expected):
    viewport = {key for key, obj in trees.items() if obj.visible_get()}
    enabled = {key for key, obj in trees.items() if not obj.hide_render}
    require(viewport == expected.keys(), "Viewport visibility mismatch")
    require(enabled == expected.keys(), "Render visibility mismatch")


def transforms(trees, expected):
    worst = 0
    for key, target in expected.items():
        m = trees[key].matrix_world
        values = [v for c in (m.col[0], m.col[2], -m.col[1], m.col[3]) for v in (c.x, c.z, -c.y, c.w)]
        error = math.dist(target["matrix"], values)
        require(error < 1e-5, f"Moved placement {key}")
        worst = max(worst, error)
    return worst


def materials(trees):
    worst, by_tint = 0, {}
    for key, obj in trees.items():
        tint = tuple(final[key]["tint"])
        require(by_tint.setdefault(tint, obj.data) == obj.data, "Tint split across meshes")
        require(len(obj.material_slots) == 2, "Missing tree material")
        for index, slot in enumerate(obj.material_slots):
            faces = [face for face in obj.data.polygons if face.material_index == index]
            low = min(obj.data.vertices[v].co.z for face in faces for v in face.vertices)
            bark = abs(low) < 1e-6
            require(len(faces) == (28 if bark else 24), "Wrong triangle count")
            factor = [0.4, 0.14, 0.05, 1] if bark else [0.93, 0.92, 0.93, 1]
            bsdf, = [node for node in slot.material.node_tree.nodes if node.type == "BSDF_PRINCIPLED"]
            color = bsdf.inputs["Base Color"]
            error = math.dist(color.default_value, [a*b for a, b in zip(tint, factor)])
            require(not color.is_linked and error < 1e-5, f"Wrong tint {key}")
            worst = max(worst, error)
    require(len(by_tint) == len(set(by_tint.values())) == 633, "Changed tint sharing")
    return worst


def check():
    require(bpy.ops.wm.open_mainfile(filepath=str(project), load_ui=False, use_scripts=False) == {"FINISHED"},
            "Reopen")
    scene = bpy.context.scene
    require((scene.frame_start, scene.frame_end, scene.camera.name) == (0, 10, "From the lake"), "Timeline")
    trees = placements(scene)
    animated = {key for key, obj in trees.items() if obj.animation_data is not None}
    require(animated == final.keys() - initial.keys(), "Unexpected animated placements")
    for key in animated:
        action = trees[key].animation_data.action
        curves = [curve for layer in action.layers for strip in layer.strips
                  for bag in strip.channelbags for curve in bag.fcurves]
        require(sorted(curve.data_path for curve in curves) == ["hide_render", "hide_viewport"],
                f"Unexpected tracks on {key}")
        for curve in curves:
            keys = [(point.co.x, point.co.y, point.interpolation) for point in curve.keyframe_points]
            require(keys == [(0, 1, "CONSTANT"), (10, 0, "CONSTANT")], f"Unexpected keys on {key}")
    rows = []
    for frame in [*range(10), 9.999, 10, 0, 10]:
        scene.frame_set(int(frame), subframe=frame-int(frame))
        expected = initial if frame < 10 else final
        visible(trees, expected)
        rows.append(dict(frame=frame, visible=len(expected), maxMatrixError=transforms(trees, expected)))
    report = dict(version=bpy.app.version_string, animated=len(animated), checks=rows, maxColorError=materials(trees))

    # Mutate only this process after reloading. Neither change is saved.
    newcomer = trees[min(animated)]
    newcomer.hide_render = True
    try:
        visible(trees, final)
    except ValueError as exc:
        require(str(exc) == "Render visibility mismatch", str(exc))
        report["hiddenNewTreeRejected"] = True
    else:
        raise ValueError("Missing newcomer went undetected")
    newcomer.hide_render = False
    survivor = min(initial)
    trees[survivor].location.x += 0.01
    bpy.context.view_layer.update()
    try:
        transforms(trees, final)
    except ValueError as exc:
        require(str(exc) == f"Moved placement {survivor}", str(exc))
        report["movedSurvivorRejected"] = True
    else:
        raise ValueError("Moved survivor went undetected")
    (out / "verified.json").write_text(json.dumps(report, allow_nan=False))


if mode == "make":
    make()
elif mode == "check":
    check()
else:
    raise ValueError(mode)
