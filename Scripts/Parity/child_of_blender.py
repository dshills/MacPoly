"""Capture true depsgraph matrices via Blender's Child Of operators."""
import json
import math
import pathlib
import sys

import bpy


def empty(name, location, rotation, scale):
    obj = bpy.data.objects.new(name, None)
    bpy.context.scene.collection.objects.link(obj)
    obj.location = location
    obj.rotation_euler = tuple(map(math.radians, rotation))
    obj.scale = scale
    return obj


def columns(matrix):
    return [matrix[row][col] for col in range(4) for row in range(4)]


owner = empty("Owner", (1, 3, 2), (10, 20, 30), (1, 1.5, .7))
owner.parent = empty("Parent", (1, 2, 3), (0, -25, 0), (1, 1, 1))
target = empty("Aim", (2, -2, 1), (34, 25, 86), (2, 1, .5))
other = empty("Other", (0, 0, -1), (0, 0, 15), (1, 1, 1))
bpy.context.view_layer.objects.active = owner
owner.select_set(True)
bpy.context.view_layer.update()
constraint = owner.constraints.new("CHILD_OF")
constraint.target = target
samples = {}


def record(name):
    bpy.context.view_layer.update()
    deps = bpy.context.evaluated_depsgraph_get()
    samples[name] = columns(owner.evaluated_get(deps).matrix_world)


def inverse(operation):
    result = operation(constraint=constraint.name, owner="OBJECT")
    assert result == {"FINISHED"}, result


record("auto")
initial_inverse = columns(constraint.inverse_matrix)
target.location = (-2, 1, 1)
target.scale = (1.9, 1.1, .6)
record("moved")
constraint.influence = .35
record("partial")
constraint.target = other
record("retarget")
inverse(bpy.ops.constraint.childof_set_inverse)
record("set")
inverse(bpy.ops.constraint.childof_clear_inverse)
record("clear")
constraint.target = target
record("shear")
target.scale = (-1.5, -1.5, -1.5)
record("reflection")
constraint.influence = 0
record("zero")
constraint.influence = 1
constraint.mute = True
record("muted")
report = {
    "blender": bpy.app.version_string,
    "build": bpy.app.build_hash.decode("ascii"),
    "initialInverse": initial_inverse,
    "samples": samples,
}
pathlib.Path(sys.argv[sys.argv.index("--") + 1]).write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")
