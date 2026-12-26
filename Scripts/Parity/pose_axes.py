"""Read the Swift probe and compare against actual Blender armature constraints."""
import json
import math
import statistics
import sys
import time
from pathlib import Path

import bpy
from mathutils import Quaternion, Vector


def armature(name, rolls, lengths):
    data = bpy.data.armatures.new(name)
    obj = bpy.data.objects.new(name, data)
    bpy.context.collection.objects.link(obj)
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.mode_set(mode="EDIT")
    previous = None
    for i, roll in enumerate(rolls):
        bone = data.edit_bones.new(["Upper", "Lower", "End"][i])
        bone.head = (0, sum(lengths[:i]), 0)
        bone.tail = (0, sum(lengths[:i+1]), 0)
        bone.roll = math.radians(roll)
        if previous:
            bone.parent = previous
            bone.use_connect = True
        previous = bone
    bpy.ops.object.mode_set(mode="OBJECT")
    return obj


def compare(path):
    frames = json.loads(path.read_text())
    assert len(frames) == 121
    src = armature("Source", [0, 0, 0], [1, 1, .25])
    dst = armature("Target", [45, -55, 15], [1.25, .75, .25])
    for bone in dst.pose.bones:
        constraint = bone.constraints.new('COPY_ROTATION')
        constraint.target = src
        constraint.subtarget = bone.name
        constraint.target_space = 'LOCAL_OWNER_ORIENT'
        constraint.owner_space = 'LOCAL'
    errors = {"before": [], "matched": []}
    elapsed = []
    for frame in frames:
        assert len(frame["angles"]) == 3
        for bone, angle in zip(src.pose.bones, frame["angles"]):
            bone.rotation_mode = 'QUATERNION'
            bone.rotation_quaternion = Quaternion((0, 0, 1), math.radians(angle))
        start = time.perf_counter()
        bpy.context.view_layer.update()
        solved = dst.evaluated_get(bpy.context.evaluated_depsgraph_get())
        points = [bone.tail.copy() for bone in solved.pose.bones]
        elapsed.append(1000 * (time.perf_counter() - start))
        for key in errors:
            assert len(frame[key]) == len(points) == 3
            for expected, actual in zip(points, frame[key]):
                error = 1000 * math.dist(expected, actual)
                assert math.isfinite(error)
                errors[key].append(error)
    print("Blender", bpy.app.version_string, "median depsgraph + FK ms", statistics.median(elapsed[1:]))
    for name, values in errors.items():
        print(name, len(values), "endpoints • max mm", max(values), "rms mm", statistics.mean(x*x for x in values)**.5)
    assert max(errors["before"]) > 100, "Fixture no longer exercises different bone rolls"
    assert max(errors["matched"]) < .01, "Transfer exceeds 0.01 mm"


if __name__ == "__main__":
    compare(Path(sys.argv[sys.argv.index("--") + 1]))
