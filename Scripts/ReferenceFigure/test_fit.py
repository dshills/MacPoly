"""Offline fitting tests. No generator, hardware acceleration or photo required."""
import unittest
from unittest.mock import Mock, patch
from pathlib import Path

from fit import measure
import alice
from scenes.parts_alice import planted_step


def sample():
    joints = {"nose": [.5,.13,.9], "neck": [.5,.19,.9], "root": [.51,.42,.9],
              "rightWrist": [.26,.20,.9]}
    for side, sign in (("left", 1), ("right", -1)):
        for joint, x, y in [("Eye", .03,.11), ("Shoulder", .1,.19), ("Hip",.08,.42),
                            ("Knee",.13,.63), ("Ankle",.17,.84)]:
            joints[side + joint] = [.5+sign*x, y, .9]
    return dict(joints=joints, width=1024, height=1536, colors={"hair":"#ae663e"})


class Fitting(unittest.TestCase):
    def test_size(self):
        fit, size, sole = measure(sample(), 1.8)
        self.assertGreater(size, .8)
        self.assertLessEqual(sole, 1)
        self.assertEqual(fit["height"], 1.8)
        self.assertLess(fit["head"] + fit["legs"], .78)

    def test_foot_and_hand_controls_follow_picture(self):
        ref = sample()
        first = alice.measurements(ref)
        ref["joints"]["rightWrist"][0] -= .04
        ref["joints"]["leftAnkle"][0] += .02
        second = alice.measurements(ref)
        self.assertGreater(second["feet"][0], first["feet"][0])
        self.assertEqual(second["feet"][1], first["feet"][1])
        self.assertLess(second["grip"][0], first["grip"][0])

    def test_balanced_hips_and_gloved_hammer(self):
        ref = sample()
        ref["joints"]["rightWrist"][1] = .24
        centered = alice.measurements(ref)
        ref["joints"]["root"][0] += .05
        ref["joints"]["rightWrist"][1] -= .018
        shifted = alice.measurements(ref)
        self.assertGreater(shifted["balance"], centered["balance"])
        self.assertLessEqual(shifted["balance"], .045)
        self.assertGreater(shifted["grip"][1], centered["grip"][1])
        for full in (True, False):
            scene = Mock()
            alice.alice.gloves(scene, full=full)
            dress = scene.tool.call_args_list[0]
            self.assertEqual(dress.args[0], "character_dress")
            self.assertEqual(dress.kwargs["sleeves"], int(full))

    def test_confidence_and_orientation(self):
        for key in ("neck", "rightWrist", "leftKnee", "leftEye"):
            ref = sample()
            ref["joints"][key][2] = .1
            with self.assertRaises(ValueError):
                alice.measurements(ref)
        for key, axis, bad in [("leftEye",0,.2), ("rightWrist",1,.5), ("root",1,.86)]:
            ref = sample()
            ref["joints"][key][axis] = bad
            with self.assertRaises(ValueError):
                alice.measurements(ref)

    def test_constant_speed_until_liftoff(self):
        ground = [planted_step(i/16, .208) for i in range(10)]
        self.assertTrue(all(y == pitch == 0 for _, y, pitch in ground))
        for a, b in zip(ground, ground[1:]):
            self.assertAlmostEqual(a[0]-b[0], .416/9)
        self.assertTrue(all(planted_step(i/16, .208)[1] > 0 for i in range(10,16)))

    def test_repose_reuses_the_prop_and_arm_constraints(self):
        fit = alice.measurements(sample())
        original = list(fit["grip"])
        clips = []
        with patch.object(alice.F, "take_mallet") as prop, patch.object(alice.F, "elbows") as poles:
            for lift in (-.04, .04):
                scene = Mock()
                alice.stand(scene, fit, clip="New stance", reuse_rig=True, yaw=29, lift=lift, wind=.7, hem=.5)
                calls = scene.tool.call_args_list
                self.assertEqual([c.args[0] for c in calls], ["rig_animate", "character_hands", "character_hands"])
                self.assertTrue(all(c.kwargs["clip"] == "New stance" for c in calls))
                self.assertEqual(calls[1].kwargs["grip"], "Hammer Alice Mallet")
                self.assertEqual(calls[2].kwargs["side"], "left")
                self.assertGreater(calls[2].kwargs["thumb"], calls[1].kwargs["thumb"])
                self.assertEqual(calls[0].kwargs["loopFrame"], 96)
                clips.append(calls[0].kwargs["keys"][0]["moves"])
            prop.assert_not_called()
            poles.assert_not_called()
        self.assertEqual(fit["grip"], original)
        for bone in ("Foot.L", "Foot.R", "Hand.L", "Hips", "Head", "Train Hem", "Hand.R"):
            a, b = [[m for m in moves if m["bone"] == bone] for moves in clips]
            self.assertTrue(a)
            self.assertEqual(a == b, bone != "Hand.R", bone)

    def test_pose_keeps_the_original_clip(self):
        scene = Mock()
        alice.challenge(scene, clip="New pose", yaw=19)
        calls = scene.tool.call_args_list
        self.assertEqual(calls[0].args[0], "rig_animate")
        self.assertEqual(calls[0].kwargs["skeleton"], "Hammer Alice Rig")
        self.assertTrue(all(call.kwargs["clip"] == "New pose" for call in calls))
        self.assertEqual(calls[1].kwargs["grip"], "Hammer Alice Mallet")

    def test_rig_only_keeps_controls_without_staging(self):
        scene = Mock()
        with patch.object(alice.alice, "materials"), patch.object(alice.alice, "fighter"), \
             patch.object(alice.alice, "stand"), patch.object(alice.alice, "stride"), \
             patch.object(alice, "hammer"), patch.object(alice.garden, "materials") as stage:
            alice.build(scene, Path("input.png"), Path("dest"), sample(), False, rig_only=True)
            stage.assert_not_called()
        calls = scene.tool.call_args_list
        self.assertEqual(calls[-2].kwargs["path"], "dest/Alice Rig.macpoly")
        self.assertEqual(calls[-1].args[0], "scene_validate")
        self.assertFalse(any(call.args[0].startswith("render_") for call in calls))

    def test_incompatible_pose_stops_before_scene_new(self):
        ref = sample()
        del ref["joints"]["leftAnkle"]
        scene = Mock()
        with self.assertRaises(ValueError):
            alice.build(scene, Path("input.png"), Path("out"), ref, False)
        scene.tool.assert_not_called()


if __name__ == "__main__":
    unittest.main()
