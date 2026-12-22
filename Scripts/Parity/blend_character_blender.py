"""Measure rigs, skins, shape keys and constraints in Blender.

The output has the same shape as the native probe, in MacPoly coordinates.
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

BASIS = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))
FRAMES = [0.0, 5.0, 8.0, 13.5, 17.0, 24.0]


def numbers(m):
    return [m[r][c] for c in range(4) for r in range(4)]


def unit(m):
    m = m.copy()
    for c in range(3):
        column = Vector(m[r][c] for r in range(3)).normalized()
        for r in range(3):
            m[r][c] = column[r]
    return m


def measure(times):
    scene = bpy.context.scene
    out = {"frames": {}, "weights": {}, "rest": {}, "collections": {}, "actions": sorted(a.name for a in bpy.data.actions)}
    rigs = [o for o in bpy.data.objects if o.type == "ARMATURE"]
    for rig in rigs:
        out["rest"][rig.data.name] = {b.name: numbers(unit(BASIS @ rig.matrix_world @ b.matrix_local)) for b in rig.data.bones}
        out["collections"][rig.data.name] = [[c.name] + sorted(b.name for b in c.bones) for c in rig.data.collections]
    for obj in bpy.data.objects:
        if obj.type == "MESH" and obj.vertex_groups:
            names = [g.name for g in obj.vertex_groups]
            out["weights"][obj.name] = [{names[g.group]: g.weight for g in v.groups} for v in obj.data.vertices]
    for time in times:
        scene.frame_set(int(time), subframe=time - int(time))
        graph = bpy.context.evaluated_depsgraph_get()
        frame = {"objects": {}, "vertices": {}, "bones": {}, "shapes": {}}
        for obj in bpy.data.objects:
            live = obj.evaluated_get(graph)
            if obj.type == "ARMATURE":
                frame["bones"][obj.data.name] = {p.name: numbers(unit(BASIS @ live.matrix_world @ p.matrix)) for p in live.pose.bones}
                continue
            optical = obj.type in {"CAMERA", "LIGHT"}
            frame["objects"][obj.name] = numbers(BASIS @ live.matrix_world @ (Matrix() if optical else BASIS.inverted()))
            if obj.type != "MESH":
                continue
            stack = [m for m in obj.modifiers if m.type != "ARMATURE" and m.show_viewport]
            for m in stack:
                m.show_viewport = False
            graph = bpy.context.evaluated_depsgraph_get()
            graph.update()
            live = obj.evaluated_get(graph)
            mesh = live.to_mesh()
            frame["vertices"][obj.name] = [float(p[i]) for p in (BASIS @ live.matrix_world @ v.co for v in mesh.vertices) for i in range(3)]
            live.to_mesh_clear()
            for m in stack:
                m.show_viewport = True
            keys = obj.data.shape_keys
            if keys:
                evaluated = keys.evaluated_get(graph)
                for key in evaluated.key_blocks[1:]:
                    frame["shapes"][obj.name + "/" + key.name] = key.value
        out["frames"][str(time)] = frame
    return out


def edit_mode_keeps_bones(rig):
    """Entering edit mode rebuilds every bone from head, tail and roll."""
    before = {b.name: b.matrix_local.copy() for b in rig.data.bones}
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.object.mode_set(mode="OBJECT")
    return max((abs(before[b.name][r][c] - b.matrix_local[r][c]) for b in rig.data.bones for r in range(4) for c in range(4)), default=0)


def live_solvers(solvers):
    """Without sampled keys, Blender's solvers have to reach the same joints."""
    scene = bpy.context.scene
    frames = range(scene.frame_start, scene.frame_end + 1, 6)

    def joints(bone):
        assert bone.parent, f"IK on root bone {bone.name}"
        return [bone.head.copy(), bone.parent.head.copy()]

    baked = {}
    for frame in frames:
        scene.frame_set(frame)
        baked[frame] = [joints(bone) for _, bone, _ in solvers]
    scene.frame_set(scene.frame_start)
    for rig, _, constraint in solvers:
        rig.animation_data_clear()
        constraint.mute = False
    worst = {f"{rig.name}/{bone.name}/{c.name}": 0 for rig, bone, c in solvers}
    for frame in frames:
        scene.frame_set(frame)
        for name, (_, bone, _), before in zip(worst, solvers, baked[frame]):
            worst[name] = max([worst[name]] + [(a - b).length for a, b in zip(before, joints(bone))])
    return worst


def author():
    """A character with Blender's own defaults: eased keys, mixed rotation
    modes, a scaled armature object and one action shared by mesh and shapes."""
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end = 0, 24
    data = bpy.data.armatures.new("Puppet")
    rig = bpy.data.objects.new("Puppet Object", data)
    scene.collection.objects.link(rig)
    rig.location, rig.rotation_euler, rig.scale = (0.3, -0.2, 0.1), (0, 0, 0.6), (0.5, 0.5, 0.5)
    bpy.context.view_layer.objects.active = rig
    bpy.ops.object.mode_set(mode="EDIT")
    parent = None
    for i, (head, tail, roll) in enumerate([((0, 0, 0), (0, 0.1, 1), 0.3), ((0, 0.1, 1), (0.3, 0, 2), -0.4),
                                            ((0.3, 0, 2), (0.9, 0.2, 2.4), 1.1), ((1, 0.2, 2.5), (1.3, 0.2, 3), 0)]):
        bone = data.edit_bones.new(f"Bone {i}")
        bone.head, bone.tail, bone.roll, bone.parent = head, tail, roll, parent
        bone.use_connect = i in (1, 2)
        parent = bone
    bpy.ops.object.mode_set(mode="OBJECT")
    data.collections.new("Limb").assign(data.bones["Bone 1"])
    pose = rig.pose.bones
    modes = ["XYZ", "QUATERNION", "ZYX", "AXIS_ANGLE"]
    paths = ["rotation_euler", "rotation_quaternion", "rotation_euler", "rotation_axis_angle"]
    values = [[(0.2, 0.1, 0), (-0.4, 0.8, 0.3)], [(1, 0, 0, 0), (0.8, 0.5, -0.2, 0.26)],
              [(0, 0.3, 0.1), (0.9, -0.2, 0.7)], [(0.1, 0, 1, 0), (1.4, 0, 1, 0)]]
    for i, bone in enumerate(pose):
        bone.rotation_mode = modes[i]
        for frame, value in zip((0, 24), values[i]):
            setattr(bone, paths[i], value)
            bone.keyframe_insert(paths[i], frame=frame)
            bone.location = (0.1 * i, frame * 0.01, 0) if i in (0, 3) else (0, 0, 0)
            bone.keyframe_insert("location", frame=frame)
            bone.keyframe_insert("scale", frame=frame)
    bpy.ops.mesh.primitive_uv_sphere_add(segments=12, ring_count=8, radius=0.9, location=(0.3, -0.2, 0.6))
    skin = bpy.context.object
    skin.name = skin.data.name = "Doll"
    skin.scale = (0.7, 0.7, 1.1)
    for i in range(4):
        group = skin.vertex_groups.new(name=f"Bone {i}")
        for v in skin.data.vertices:
            weight = max(0, 1 - abs((v.co.z + 0.9) / 1.8 * 3 - i))
            if weight > 0:
                group.add([v.index], weight, "REPLACE")
    skin.modifiers.new("Rig", "ARMATURE").object = rig
    skin.shape_key_add(name="Basis")
    for name, axis in (("Wide", 0), ("Tall", 2)):
        key = skin.shape_key_add(name=name)
        for point in key.data:
            point.co[axis] *= 1.4
    key.value = 0.35
    keys = skin.data.shape_keys
    wide = keys.key_blocks["Wide"]
    for frame, value in ((0, 0), (10, 0.9), (24, 0.2)):
        wide.value = value
        wide.keyframe_insert("value", frame=frame)
        skin.location.x = 0.3 + frame * 0.01
        skin.keyframe_insert("location", frame=frame)
    # One action with a slot for the object and a slot for its keys.
    shared = skin.animation_data.action
    if keys.animation_data.action != shared:
        old = keys.animation_data.action
        slot = shared.slots.new("KEY", "Doll keys")
        bag = shared.layers[0].strips[0].channelbags.new(slot)
        for curve in old.layers[0].strips[0].channelbags[0].fcurves:
            copy = bag.fcurves.new(curve.data_path, index=curve.array_index)
            copy.keyframe_points.add(len(curve.keyframe_points))
            for a, b in zip(copy.keyframe_points, curve.keyframe_points):
                a.co, a.interpolation = b.co, b.interpolation
                a.handle_left_type, a.handle_right_type = "FREE", "FREE"
                a.handle_left, a.handle_right = b.handle_left, b.handle_right
        keys.animation_data.action = shared
        keys.animation_data.action_slot = slot
        bpy.data.actions.remove(old)


def main():
    folder, name = Path(sys.argv[-2]), sys.argv[-1]
    if name == "Artist":
        author()
        bpy.ops.wm.save_as_mainfile(filepath=str(folder / "Artist.blend"), compress=False)
        (folder / "Artist.measured.json").write_text(json.dumps(measure(FRAMES)))
        print("CHECK OK")
        return
    bpy.ops.wm.open_mainfile(filepath=str(folder / f"{name}.blend"))
    result = measure(FRAMES)
    result["users"] = {o.name: [(c.name, not c.mute, c.type, round(c.influence, 5)) for c in o.constraints] for o in bpy.data.objects if o.constraints}
    result["invalid"] = [f"{o.name}/{c.name}" for o in bpy.data.objects for c in o.constraints if not c.is_valid]
    solvers = []
    for rig in [o for o in bpy.data.objects if o.type == "ARMATURE"]:
        for bone in rig.pose.bones:
            for c in bone.constraints:
                if not c.is_valid:
                    result["invalid"].append(f"{rig.name}/{bone.name}/{c.name}")
                if c.type != "IK":
                    continue
                solvers.append((rig, bone, c))
    bpy.ops.wm.save_as_mainfile(filepath=str(folder / f"{name}-resaved.blend"), copy=True, compress=False)
    result["editMode"] = {o.name: edit_mode_keeps_bones(o) for o in bpy.data.objects if o.type == "ARMATURE"}
    result["ik"] = live_solvers(solvers)
    (folder / f"{name}.measured.json").write_text(json.dumps(result))
    print("CHECK OK")


main()
