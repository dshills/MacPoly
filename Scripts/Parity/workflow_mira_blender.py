"""Reproduce MacPoly's turn in Blender and independently check both deliveries."""
from contextlib import contextmanager
import json
import math
from pathlib import Path
import sys
import time

import bpy
from mathutils import Matrix


root = Path(sys.argv[sys.argv.index("--") + 1])
reference = json.loads((root / "poses.json").read_text())
report = json.loads((root / "native.json").read_text())
stages = []


def require(ok, message):
    if not ok:
        raise ValueError(message)


@contextmanager
def timed(name):
    start = time.perf_counter()
    yield
    stages.append(dict(name=name, seconds=time.perf_counter() - start))


def activate():
    scene = bpy.context.scene
    rig, = [o for o in scene.objects if o.type == "ARMATURE"]
    require(scene.render.fps == 30 and scene.render.fps_base == 1, "Wrong fps")
    require(len([o for o in scene.objects if o.type == "MESH" and o.find_armature() == rig]) == 3, "Skin count")
    require(len(rig.pose.bones) == 57 and len(bpy.data.actions) == 2, "Rig or clip count")
    for name, end in [("Mira Idle", 72), ("Mira Wave", 80)]:
        action = bpy.data.actions[name]
        require(tuple(action.frame_range) == (0, end), "Duration changed")
    action = bpy.data.actions["Mira Wave"]
    for obj in [*scene.objects, *bpy.data.shape_keys]:
        anim = obj.animation_data
        if anim and anim.action:
            slot = anim.action_slot.identifier
            anim.action = action
            anim.action_slot = next(s for s in action.slots if s.identifier == slot)
    return scene, rig


def load(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.context.scene.render.fps = 30
    require("FINISHED" in bpy.ops.import_scene.gltf(filepath=str(root / path)), "GLB import")
    return activate()


def save(path):
    require(not (root / path).exists(), "Use fresh scratch")
    require("FINISHED" in bpy.ops.wm.save_as_mainfile(filepath=str(root / path)), "Save")


def reopen(path):
    require("FINISHED" in bpy.ops.wm.open_mainfile(filepath=str(root / path), use_scripts=False), "Open")


def compare(scene, rig):
    worst = 0
    for frame, heads in zip(reference["frames"], reference["heads"], strict=True):
        scene.frame_set(frame)
        require(set(heads) == set(rig.pose.bones.keys()), "Joint identity")
        for name, expected in heads.items():
            p = rig.matrix_world @ rig.pose.bones[name].head
            error = 1000 * math.dist(expected, (p.x, p.z, -p.y))
            require(math.isfinite(error), "Nonfinite pose")
            worst = max(error, worst)
    return worst


# Prepare an untouched receiver project. Baseline pose comparison must detect
# the missing edit before the matching world-space wrist turn is applied.
scene, rig = load("Source.glb")
control = compare(scene, rig)
require(control > 1, "Unedited control passed")
save("Source.blend")
bpy.ops.wm.read_factory_settings(use_empty=True)
with timed("Open project"):
    reopen("Source.blend")
scene, rig = activate()
hand = rig.pose.bones["Hand.R"]
require(hand.rotation_mode == "QUATERNION", "Wrong rotation mode")
with timed("Turn wrist over nine Wave keys"):
    for frame in range(36, 45):
        scene.frame_set(frame)
        angle = math.radians(20 - 4 * abs(frame - 40))
        world = rig.matrix_world @ hand.matrix
        pivot = world.translation
        turn = Matrix.Translation(pivot) @ Matrix.Rotation(angle, 4, "Z") @ Matrix.Translation(-pivot)
        hand.matrix = rig.matrix_world.inverted() @ turn @ world
        require(hand.keyframe_insert(data_path="rotation_quaternion", frame=frame), "Key insertion")
with timed("Seek 13 poses with skinning"):
    for frame in reference["frames"]:
        scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        for obj in scene.objects:
            if obj.type == "MESH":
                require(len(obj.evaluated_get(graph).data.vertices) > 0, "Empty evaluated skin")
with timed("Save edited project"):
    save("Edited.blend")
bpy.ops.wm.read_factory_settings(use_empty=True)
with timed("Reopen edited project"):
    reopen("Edited.blend")
scene, rig = activate()
with timed("Deliver GLB"):
    require("FINISHED" in bpy.ops.export_scene.gltf(
        filepath=str(root / "Blender.glb"), export_format="GLB", export_frame_range=False,
        export_animation_mode="ACTIONS", export_optimize_animation_size=False), "Export")
errors = {"reopenedBlend": compare(scene, rig), "macpolyGLB": compare(*load("Edited.glb")),
          "blenderGLB": compare(*load("Blender.glb"))}
require(max(errors.values()) <= 0.1, f"Pose error exceeds 0.1 mm: {errors}")
report["blender"] = dict(version=bpy.app.version_string, stages=stages, maxJointErrorMM=errors,
                         uneditedControlErrorMM=control)
report["limitations"].append(
    "Blender starts from the baked baseline GLB saved as a blend. MacPoly retains live IK. "
    "Blender updates its dependency graph. MacPoly solves and deforms directly. "
    "Only MacPoly delivery includes a native reimport audit. Timings are not equivalent throughput tests.")
(root / "workflow.json").write_text(json.dumps(report, indent=2) + "\n")
print("Mira workflow verified", errors)
