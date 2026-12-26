"""Independently solve a pinned ankle against the same recorded hip path."""
import json
import math
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: F401,E402
import bpy  # noqa: E402
from mathutils import Vector  # noqa: E402

root = Path(sys.argv[-1])
tracks = {key: json.loads((root / (key + ".json")).read_text()) for key in ("before", "after")}
pose = tracks["after"]


def point(joint, frame=0):
    x, y, z = pose[joint][frame]
    return Vector((x, -z, y))


bpy.ops.wm.read_factory_settings(use_empty=True)
bpy.ops.object.armature_add(enter_editmode=True)
rig = bpy.context.object
bones = rig.data.edit_bones
upper = bones[0]
upper.name = "Thigh"
upper.head, upper.tail = point("Thigh.L"), point("Shin.L")
shin = bones.new("Shin")
shin.head, shin.tail = upper.tail, point("Foot.L")
shin.parent = upper
shin.use_connect = True
foot = bones.new("Foot")
foot.head, foot.tail = shin.tail, point("Toes.L")
foot.parent = shin
foot.use_connect = True
foot.use_inherit_rotation = False
bpy.ops.object.mode_set(mode="OBJECT")
goal = bpy.data.objects.new("Ankle", None)
bpy.context.scene.collection.objects.link(goal)
goal.location = point("Foot.L")
constraint = rig.pose.bones["Shin"].constraints.new("IK")
constraint.target = goal
constraint.chain_count = 2
constraint.use_stretch = False
reference = {"Foot.L": [], "Toes.L": []}
for frame in range(len(pose["Thigh.L"])):
    rig.location = point("Thigh.L", frame) - point("Thigh.L")
    bpy.context.view_layer.update()
    evaluated = rig.evaluated_get(bpy.context.evaluated_depsgraph_get())
    bone = evaluated.pose.bones["Foot"]
    for name, where in zip(reference, (bone.head, bone.tail)):
        x, y, z = evaluated.matrix_world @ where
        reference[name].append([x, z, -y])
(root / "blender.json").write_text(json.dumps(reference))
tracks["blender"] = reference
print("Blender", bpy.app.version_string)
for label, data in tracks.items():
    for joint in reference:
        points = data[joint]
        assert len(points) == 49 and all(math.isfinite(v) for p in points for v in p)
        drift = 1000 * max(math.dist(p, points[0]) for p in points)
        print(label, joint, "maximum displacement (mm)", drift)
        if label != "before":
            assert drift < 0.1
    if label != "blender":
        height = [p[1] for p in data["Foot.R"]]
        print(label, "free ankle lift (mm)", 1000 * (max(height) - min(height)))
        assert max(height) - min(height) > 0.1
