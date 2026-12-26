"""Exercise a live hand control and two layers of editable animation in Blender."""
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


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--products", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--blender", type=Path, default=Path("/Applications/Blender.app/Contents/MacOS/Blender"))
    args = parser.parse_args()
    root = args.output.resolve()
    root.mkdir(parents=True, exist_ok=False)
    env = dict(os.environ, MACPOLY_EDITABLE_MOTION=str(root), TMPDIR=str(root), HOME=str(root))
    probe = ["xcrun", "xctest", "-XCTest", "PolyExchangeTests.BlendCharacterTests/testLiveIKWithEditableLayeredAction",
             args.products.resolve() / "PolyExchangeTests.xctest"]
    subprocess.run(probe, env=env, check=True, timeout=120)
    subprocess.run([args.blender, "--background", "--factory-startup", "--disable-autoexec", "--python-exit-code", "1",
                    "--python", Path(__file__).resolve(), "--", root], env=env, check=True, timeout=120)
    subprocess.run(probe, env=env, check=True, timeout=120)

    def rows(name):
        result = json.loads((root / name).read_text())
        assert len(result) == 49 and all(len(row) == 6 for row in result)
        return result

    def error(a, b, offset):
        return max(dist(x[offset:offset+3], y[offset:offset+3]) for x, y in zip(rows(a), rows(b)))

    summary = {"frames": 49, "max_hand_edit_m": error("before.json", "after.json", 3)}
    assert summary["max_hand_edit_m"] > 0.1
    for a, b in (("before.json", "native-in-blender.json"), ("after.json", "edited-in-blender.json")):
        target, hand = error(a, b, 0), error(a, b, 3)
        assert target < 1e-6 and hand < 0.0005, (a, target, hand)
        summary[a] = {"max_target_error_m": target, "max_hand_error_m": hand}
    (root / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    print(summary)


if __name__ == "__main__":
    if "--" in sys.argv:
        animate(Path(sys.argv[-1]))
    else:
        main()
