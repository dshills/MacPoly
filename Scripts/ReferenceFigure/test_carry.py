"""The carry study uses the existing native figure and preserves its project."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import Mock, patch

import carry


class CarryTests(TestCase):
    def setUp(self):
        root = TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.source = Path(root.name) / "Starter.macpoly"
        self.source.mkdir()
        self.out = Path(root.name) / "Carry"

    def test_existing_packages_and_outputs_are_protected(self):
        scene = Mock()
        self.out.mkdir()
        with self.assertRaises(FileExistsError):
            carry.build(scene, self.source, self.out)
        with self.assertRaises(ValueError):
            carry.build(scene, self.source, self.source / "Carry")
        with self.assertRaises(ValueError):
            carry.build(scene, self.out, self.out / "Carry")
        scene.tool.assert_not_called()

    def test_both_clips_take_the_same_mallet_and_only_one_gets_the_hip_pose(self):
        scene = Mock()
        with patch.object(carry.F, "anime_materials"), patch.object(carry.F, "piece"), patch.object(carry, "hammer"):
            carry.build(scene, self.source, self.out, hip=True)
        calls = scene.tool.call_args_list
        self.assertEqual(calls[0].kwargs["path"], str(self.source))
        self.assertEqual([c.kwargs["path"] for c in calls if c.args[0] == "scene_save"],
                         [str(self.out / "Carry.macpoly")])
        moves = [c.kwargs for c in calls if c.args[0] == "character_moves"]
        self.assertEqual(moves, [dict(skeleton="Alice Rig", moves=["shoulderCarry", "carryWalk"],
                                     carryObject="Alice Mallet")])
        hands = [c.kwargs for c in calls if c.args[0] == "character_hands"]
        self.assertEqual(hands, [dict(character="Alice", side="left", pose="hip", clip="Alice Shoulder Carry")])

    def test_review_only_publishes_a_matching_reopen(self):
        self.out.mkdir()
        art = self.out / "Art.png"
        for file in ("Art.png", "Stand.png", "Portrait.png", "Original.png", "Stand.mp4", "Walk.mp4"):
            (self.out / file).write_bytes(file.encode())
        with patch.object(carry, "Scene") as factory, patch.object(carry.shutil, "rmtree"):
            scene = factory.return_value
            scene._run.return_value = [{}, {"semanticHash": "same", "isValid": True}, {"ok": True}]
            with self.assertRaises(RuntimeError):
                carry.review(self.out, art, "other")
            self.assertFalse((self.out / "Compare.html").exists())
            carry.review(self.out, art, "same")
            self.assertFalse(any(c.args[0] == "scene_save" for c in scene.tool.call_args_list))
        page = (self.out / "Compare.html").read_text()
        self.assertEqual(page.count("<button "), 6)
        self.assertEqual(page.count("<video "), 2)
        self.assertEqual(page.count("<img data-stand "), 1)
        self.assertIn("Compare Art and 3D", page)
        self.assertNotIn(str(self.out), page)
