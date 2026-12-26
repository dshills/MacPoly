"""Independent 5.3.1 object action author, sampler and editor for Q32."""
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import blender_guard  # noqa: E402,F401
import bpy  # noqa: E402
from mathutils import Matrix, Quaternion

mode, folder = sys.argv[sys.argv.index("--")+1:]
root = Path(folder)
basis = Matrix(((1, 0, 0, 0), (0, 0, 1, 0), (0, -1, 0, 0), (0, 0, 0, 1)))


def curves(obj):
    action = obj.animation_data.action
    return action.layers[0].strips[0].channelbags[0].fcurves


def save(name):
    bpy.ops.wm.save_as_mainfile(filepath=str(root / (name + ".blend")), compress=False)


def sample(name):
    bpy.ops.wm.open_mainfile(filepath=str(root / (name + ".blend")), load_ui=False, use_scripts=False)
    scene = bpy.context.scene
    real = name == "Milestone"
    assert (scene.frame_start, scene.frame_end, scene.render.fps) == ((0, 143, 24) if real else (1, 25, 24))
    items = {key: scene.objects[key] for key in ("Rail", "Pivot", "Rod", "Bob")} if not real else {}
    if real:
        items = {"Bob "+str(i): scene.objects["Bob "+str(i)] for i in range(12)}
        for i in range(12):
            bob = items["Bob "+str(i)]
            assert bob.parent == scene.objects["Hinge "+str(i)]
            assert bob.material_slots[0].material.name == "Lacquer "+str(i)
            assert len(curves(bob.parent)) == 4
    elif name.startswith("Keep") and name.endswith("Returned"):
        assert items["Pivot"].parent.name.startswith("Parent offset")
        assert len(curves(items["Pivot"])) >= 4
    else:
        assert items["Bob"].parent == items["Rod"].parent == items["Pivot"]
        assert items["Pivot"].parent == items["Rail"]
    result = {key: [] for key in items}
    for i in range(287 if real else 193):
        frame = i/2 if real else 1+i/8
        scene.frame_set(int(frame), subframe=frame % 1)
        for key, obj in items.items():
            matrix = basis @ obj.matrix_world @ basis.transposed()
            result[key].append([v for row in matrix for v in row])
    (root / (name + ".world")).write_text(json.dumps(result))
    return items


def author():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.frame_start, scene.frame_end, scene.render.fps = 1, 25, 24

    def add(name, parent=None):
        obj = bpy.data.objects.new(name, None)
        scene.collection.objects.link(obj)
        obj.parent = parent
        return obj

    rail = add("Rail")
    pivot = add("Pivot", rail)
    rod, bob = add("Rod", pivot), add("Bob", pivot)
    pivot.location.z, rod.location.z, bob.location.z = 2, -1, -2
    pivot.rotation_euler.x = 0.18
    bob.rotation_mode = "QUATERNION"
    for frame, angle in [(1, 0.72), (13, -0.72), (25, 0.72)]:
        pivot.rotation_euler.y = angle
        pivot.keyframe_insert(data_path="rotation_euler", index=1, frame=frame)
        rail.location.x = angle / 3
        rail.keyframe_insert(data_path="location", index=0, frame=frame)
        bob.rotation_quaternion = Quaternion((0, 0, 1), angle * 1.6)
        bob.keyframe_insert(data_path="rotation_quaternion", frame=frame)
    for curve in curves(bob):
        for k in curve.keyframe_points:
            k.interpolation = "LINEAR"
    # Non-uniform horizontal handles on the translation.
    for k in curves(rail)[0].keyframe_points:
        k.handle_left_type = k.handle_right_type = "FREE"
        x, y = k.co
        k.handle_left, k.handle_right = (x-1, y), (x+3, y)
    scene.frame_set(1)
    save("Foreign")
    curves(rail)[0].modifiers.new(type="CYCLES")
    save("Cycle")


def author_parents():
    for name, scale in (("KeepWorld", (1.25,)*3), ("KeepAxes", (1.25, 0.8, 1.5))):
        bpy.ops.wm.open_mainfile(filepath=str(root / "Foreign.blend"), load_ui=False, use_scripts=False)
        scene = bpy.context.scene
        rail, pivot, bob = (scene.objects[k] for k in ("Rail", "Pivot", "Bob"))
        rail.scale = scale
        rail.rotation_euler.z = 0.64
        rail.location.y = -0.8
        for frame, angle in ((1, 0.64), (13, -0.38), (25, 0.64)):
            rail.rotation_euler.z = angle
            rail.keyframe_insert(data_path="rotation_euler", index=2, frame=frame)
        scene.frame_set(1)
        pivot.matrix_parent_inverse = rail.matrix_world.inverted()
        # A second offset nested below the first. Bob's local rotation remains keyed.
        bob.matrix_parent_inverse = Matrix.Translation((0.28, 0.0, -0.18))
        scene.frame_set(1)
        save(name)
        sample(name)


def author_strips():
    # Each object has its own action. Move them onto the same scene clock.
    for name, start, scale in (("Shift", 4, 1.0), ("Fast", 4, 0.75), ("Slow", 1, 1.5), ("Reverse", 1, 1.0)):
        bpy.ops.wm.open_mainfile(filepath=str(root / "Foreign.blend"), load_ui=False, use_scripts=False)
        for item in ("Rail", "Pivot", "Bob"):
            adt = bpy.context.scene.objects[item].animation_data
            action = adt.action
            adt.action = None
            track = adt.nla_tracks.new()
            strip = track.strips.new(item, start, action)
            strip.scale = scale
            strip.extrapolation = 'HOLD'
            strip.use_reverse = name == 'Reverse'
        save(name)
        sample(name)
    for name, repeat, scale, reverse in (
            ("Loop", 2, 0.5, False), ("ReverseLoop", 3, 0.25, True),
            ("PartialLoop", 1.5, 0.5, False), ("ShortLoop", 0.375, 1.0, False),
            ("TailLoop", 1.375, 0.5, False), ("BackLoop", 1.625, 0.5, True),
            ("JumpLoop", 2, 0.5, False)):
        bpy.ops.wm.open_mainfile(filepath=str(root / "Foreign.blend"), load_ui=False, use_scripts=False)
        if name == "JumpLoop":
            rail = curves(bpy.context.scene.objects["Rail"])[0]
            rail.keyframe_points[-1].co.y += 0.5
            rail.update()
        for item in ("Rail", "Pivot", "Bob"):
            adt = bpy.context.scene.objects[item].animation_data
            action = adt.action
            adt.action = None
            strip = adt.nla_tracks.new().strips.new(item, 1, action)
            strip.scale, strip.repeat = scale, repeat
            strip.extrapolation = 'HOLD'
            strip.use_reverse = reverse
        save(name)
        sample(name)
    for name, target, attribute, value in (
            ("MuteTrack", "track", "mute", True),
            ("AnimatedTime", "strip", "use_animated_time", True),
            ("NoNLA", "animation", "use_nla", False)):
        bpy.ops.wm.open_mainfile(filepath=str(root / "Fast.blend"), load_ui=False, use_scripts=False)
        animation = bpy.context.scene.objects["Pivot"].animation_data
        track = animation.nla_tracks[0]
        setattr({"strip": track.strips[0], "track": track, "animation": animation}[target], attribute, value)
        save(name)


def author_orders():
    for order in ("XYZ", "XZY", "YXZ", "YZX", "ZXY", "ZYX", "AXIS_ANGLE"):
        bpy.ops.wm.read_factory_settings(use_empty=True)
        scene = bpy.context.scene
        scene.frame_start, scene.frame_end, scene.render.fps = 1, 25, 24
        rail, pivot, rod, bob = [bpy.data.objects.new(name, None) for name in ("Rail", "Pivot", "Rod", "Bob")]
        for obj in (rail, pivot, rod, bob):
            scene.collection.objects.link(obj)
            obj.rotation_mode = order
        pivot.parent = rail
        rod.parent = bob.parent = pivot
        pivot.location.z, rod.location.z, bob.location.z = 2, -1, -2
        if order == "AXIS_ANGLE":
            rail.rotation_axis_angle = (0.24, 0, 0.6, 0.8)
            pivot.rotation_axis_angle = (0.0, 0.8, 0.6, 0)
        else:
            rail.rotation_euler = (0.15, -0.17, 0.21)
            pivot.rotation_euler = (0.27, -0.24, 0.44)
        for frame, value in ((1, -0.3), (13, 1.5), (25, -0.6)):
            if order == "AXIS_ANGLE":
                pivot.rotation_axis_angle[0] = value
                pivot.keyframe_insert(data_path="rotation_axis_angle", index=0, frame=frame)
            else:
                pivot.rotation_euler.y = value
                pivot.keyframe_insert(data_path="rotation_euler", index=1, frame=frame)
        scene.frame_set(1)
        save(order)
        sample(order)
    for order in ("XYZ", "XZY", "YXZ", "YZX", "ZXY", "ZYX"):
        bpy.ops.wm.open_mainfile(filepath=str(root / (order + ".blend")), load_ui=False, use_scripts=False)
        pivot = bpy.context.scene.objects["Pivot"]
        for index, keys in [(0, [(3, -0.48), (8, 0.26), (19, -0.18)]),
                            (2, [(1, 0.23), (10, -0.45), (16, 0.57), (25, 0.17)])]:
            for frame, value in keys:
                pivot.rotation_euler[index] = value
                pivot.keyframe_insert(data_path="rotation_euler", index=index, frame=frame)
        for curve in curves(pivot):
            if curve.array_index == 2:
                for key in curve.keyframe_points:
                    key.interpolation = 'LINEAR'
        name = "Stagger" + order
        save(name)
        sample(name)


if mode == "fractional":
    author()
    author_strips()
elif mode == "fractional-return":
    for key in ("PartialLoop", "ShortLoop", "TailLoop", "BackLoop"):
        sample(key + "Returned")
elif mode == "parents":
    author()
    author_parents()
elif mode == "parents-return":
    for key in ("KeepWorld", "KeepAxes"):
        sample(key + "Returned")
elif mode == "orders":
    author_orders()
elif mode == "first":
    sample("Milestone")
    items = sample("Pendulum")
    assert {c.data_path for c in curves(items["Pivot"])} == {"rotation_quaternion"}
    assert len(curves(items["Pivot"])) == 4
    assert curves(items["Bob"])[0].keyframe_points[0].interpolation == "CONSTANT"
    assert curves(items["Rail"])[0].keyframe_points[0].interpolation == "BEZIER"
    rail = curves(items["Rail"])[0]
    for k in rail.keyframe_points:
        k.co.y += 0.125
        k.handle_left.y += 0.125
        k.handle_right.y += 0.125
    rail.update()
    save("Edited")
    sample("Edited")
    author()
    sample("Foreign")
    author_strips()
elif mode == "return":
    sample("Returned")
    (root / "build").write_text(bpy.app.version_string + " " + bpy.app.build_hash.decode())
