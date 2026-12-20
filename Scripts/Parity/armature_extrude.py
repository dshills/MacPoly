"""Independent edit-bone endpoint and roll samples for the native rig tests."""
import json
import math
from pathlib import Path
import sys

import bpy


def data(bone):
    q = bone.matrix.to_quaternion()
    return {
        "name": bone.name,
        "head": list(bone.head),
        "tail": list(bone.tail),
        "rotation": [q.x, q.y, q.z, q.w],
        "parent": bone.parent.name if bone.parent else None,
        "connected": bone.use_connect,
    }


def sample(source, endpoint, attached, delta, twist=0):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.object.armature_add(enter_editmode=True)
    bones = bpy.context.object.data.edit_bones
    root = bones[0]
    root.name = "Root"
    root.head = (.5, .4, -.8)
    root.tail = (1.25, 1.15, -.55)
    root.roll = .63
    child = bones.new("Child")
    child.head = (1, 2, 1)
    child.tail = (3, 4, 5)
    child.parent = root
    child.use_connect = attached
    child.roll = -1.22
    inputs = [data(root), data(child)]
    bpy.ops.armature.select_all(action="DESELECT")
    selected = bones[source]
    bones.active = selected
    selected.select = False
    selected.select_head = endpoint == "head"
    selected.select_tail = endpoint == "tail"
    assert bpy.ops.armature.extrude() == {"FINISHED"}
    assert bpy.ops.transform.translate(value=delta) == {"FINISHED"}
    created = bones[source + ".001"]
    assert created.select_tail and len(bones) == 3
    if twist:
        created.roll += math.radians(twist)
    return {
        "source": source,
        "endpoint": endpoint,
        "delta": delta,
        "twist": twist,
        "inputs": inputs,
        "result": data(created),
    }


angled = (.4, .3, -.5)
samples = [
    sample("Root", "tail", False, angled),
    sample("Root", "head", False, angled),
    sample("Child", "tail", False, angled),
    sample("Child", "head", False, angled),
    sample("Child", "tail", True, angled),
    sample("Child", "head", True, angled),
    sample("Root", "head", False, (0, 0, 1)),
    sample("Root", "tail", False, (.75, .75, .25)),
    sample("Child", "tail", True, (-.3, .75, .9), 35),
]
output = {
    "blender": bpy.app.version_string,
    "build": bpy.app.build_hash.decode("ascii"),
    "samples": samples,
}
Path(sys.argv[sys.argv.index("--") + 1]).write_text(json.dumps(output, sort_keys=True) + "\n")
