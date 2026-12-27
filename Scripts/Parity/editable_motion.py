"""Exercise layered animation and a branching rig with live IK in Blender."""
import argparse
import json
from math import dist
import os
from pathlib import Path
import subprocess
import sys


def animate(root):
    import bpy

    bpy.ops.wm.open_mainfile(filepath=str(root / "Rig.blend"), load_ui=False, use_scripts=False)
    scene = bpy.context.scene
    arm, goal = scene.objects["ArmRig"], scene.objects["Goal"]
    constraint = arm.pose.bones["End"].constraints[0]
    assert constraint.type == "IK" and not constraint.mute and constraint.influence == 1
    assert constraint.chain_count == 2 and constraint.target == goal and constraint.pole_target.name == "Pole"
    tracks = goal.animation_data.nla_tracks
    assert [len(track.strips) for track in tracks] == [1, 2]
    first, second = tracks[1].strips
    assert first.action == second.action and second.use_reverse

    def sample(filename):
        rows = []
        for frame in range(49):
            scene.frame_set(frame)
            target = goal.matrix_world.translation
            tip = arm.matrix_world @ arm.pose.bones["End"].head
            rows.append([target.x, target.z, -target.y, tip.x, tip.z, -tip.y])
        (root / filename).write_text(json.dumps(rows))

    sample("native-in-blender.json")
    first.scale = 0.6
    bag = first.action.layers[0].strips[0].channelbags[0]
    x = next(curve for curve in bag.fcurves if curve.data_path == "location" and curve.array_index == 0)
    x.keyframe_points[0].co.y -= 0.25
    x.update()
    sample("edited-in-blender.json")
    bpy.ops.wm.save_as_mainfile(filepath=str(root / "Edited.blend"), compress=False)


def check_walk(root):
    import bpy

    bpy.ops.wm.open_mainfile(filepath=str(root / "Walk.blend"), load_ui=False, use_scripts=False)
    scene = bpy.context.scene
    hero = scene.objects["Hero"]
    rig = hero.find_armature()
    assert rig.pose.bones.keys() == rig.data.bones.keys()
    assert set(hero.vertex_groups.keys()) == set(rig.data.bones.keys())
    goals = {b.name: c.target for b in rig.pose.bones for c in b.constraints
             if c.type == "IK" and c.is_valid and not c.mute and c.influence == 1}
    assert set(goals) == {"Hand.L", "Hand.R", "Foot.L", "Foot.R"}
    for owner in [rig, *goals.values()]:
        curves = owner.animation_data.action.layers[0].strips[0].channelbags[0].fcurves
        assert curves and all(c.is_valid and not c.mute and not c.lock and c.keyframe_points and not c.sampled_points
                              for c in curves), owner.name
        assert not any("Thigh." in c.data_path or "Shin." in c.data_path for c in curves)

    # Check evaluated matrices as well as heads. With the wrong channel order
    # the right tips had static matrices and zero heads despite moving goals.
    errors = dict.fromkeys(goals, 0.0)
    positions = {name: set() for name in goals}
    for frame in range(scene.frame_start, scene.frame_end + 2):  # Include the closing key.
        scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        live = rig.evaluated_get(graph)
        for name, goal in goals.items():
            tip = live.pose.bones[name]
            assert (tip.head - tip.matrix.translation).length < 1e-6, (frame, name)
            target = goal.evaluated_get(graph).matrix_world.translation
            positions[name].add(tuple(target))
            error = (live.matrix_world @ tip.head - target).length
            assert error < 0.0001, (frame, name, error)
            errors[name] = max(errors[name], error)
    assert all(len(points) > 2 for points in positions.values())
    (root / "walk-errors.json").write_text(json.dumps(errors))


def check_edited_walk(args, root, env):
    """Run the optional native comparison using the same libraries that exported Walk.blend."""
    import shutil

    scripts = Path(__file__).resolve().parent
    products = args.products.resolve()
    run = root / "edited-walk"
    run.mkdir()
    shutil.copyfile(root / "Walk.blend", run / "Walk.blend")
    executable = run / "compare"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "6", "-parse-as-library",
                    "-target", "arm64-apple-macos15.0", "-module-cache-path", run / "cache",
                    "-I", products, "-L", products, "-I", scripts.parents[1] / "Sources/PolyGeometry/include",
                    "-lPolyExchange", "-lPolyStorage", "-lPolyEvaluation", "-lPolyAutomation",
                    "-lPolyCore", "-lPolyGeometry", "-lc++", "-lz",
                    scripts / "edited_walk.swift", "-o", executable], env=env, check=True, timeout=180)
    subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec",
                    "--offline-mode", "--threads", "1", "--python-exit-code", "1",
                    "--python", scripts / "blender_guard.py", "--python", scripts / "edited_walk.py",
                    "--", run], env=env, check=True, timeout=120)
    subprocess.run([executable, run], env=env, check=True, timeout=120)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    parser.add_argument("--edit-walk", action="store_true",
                        help="Edit the walking character in Blender 5.3 and verify both reopened packages")
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    env = dict(os.environ, MACPOLY_EDITABLE_MOTION=str(root), TMPDIR=str(root), HOME=str(root))
    def probe(test):
        subprocess.run(["xcrun", "xctest", "-XCTest", f"PolyExchangeTests.BlendCharacterTests/{test}",
                        args.products.resolve() / "PolyExchangeTests.xctest"], env=env, check=True, timeout=120)

    probe("testLiveIKWithEditableLayeredAction")
    probe("testLiveIKChannelsFollowBranchingArmature")
    subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec", "--threads", "1", "--python-exit-code", "1",
                    "--python", Path(__file__).resolve(), "--", root], env=env, check=True, timeout=120)
    probe("testLiveIKWithEditableLayeredAction")

    def rows(name):
        result = json.loads((root / name).read_text())
        assert len(result) == 49 and all(len(row) == 6 for row in result)
        return result

    def error(a, b, offset):
        return max(dist(x[offset:offset+3], y[offset:offset+3]) for x, y in zip(rows(a), rows(b)))

    summary = {"frames": 49, "max_hand_edit_m": error("before.json", "after.json", 3)}
    summary["walk_max_goal_error_m"] = json.loads((root / "walk-errors.json").read_text())
    assert summary["max_hand_edit_m"] > 0.1
    for a, b in (("before.json", "native-in-blender.json"), ("after.json", "edited-in-blender.json")):
        target, hand = error(a, b, 0), error(a, b, 3)
        assert target < 1e-6 and hand < 0.0005, (a, target, hand)
        summary[a] = {"max_target_error_m": target, "max_hand_error_m": hand}
    (root / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(summary)
    if args.edit_walk:
        check_edited_walk(args, root, env)


if __name__ == "__main__":
    if "--" in sys.argv:
        animate(Path(sys.argv[-1]))
        check_walk(Path(sys.argv[-1]))
    else:
        main()
