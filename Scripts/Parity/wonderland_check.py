"""Check the character recipes without opening MacPoly or using a graphics device."""
from pathlib import Path
import json
import shutil
import sys
import unittest

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "Scripts/examples"))
from core import Scene
from scenes import CheshireCat, QueenGarden


class WonderlandTests(unittest.TestCase):
    def build(self, recipe, **options):
        scene = Scene("Test")
        self.addCleanup(shutil.rmtree, scene._temp)
        recipe.build(scene, **options)
        meshes = [json.loads(args["request"])["label"] for t, args in scene.calls if t == "automation_run"]
        self.assertEqual(len(set(meshes)), len(meshes))
        self.assertEqual(scene.calls[0], ("scene_new", {"template": "empty"}))
        self.assertEqual(scene.calls[-1][0], "animation_clip")
        self.assertTrue(scene.calls[-1][1]["activate"])
        self.assertIn(scene.camera, [args["name"] for t, args in scene.calls if t == "object_add_camera"])
        return scene, meshes

    def test_cat_loop(self):
        scene, meshes = self.build(CheshireCat)
        self.assertIn("Cheshire Cat Collar", meshes)
        self.assertIn("Question mark", meshes)
        for part in ["Question mark", "Cheshire Cat Head"]:
            keys = [a for t, a in scene.calls if t == "keyframe_insert" and a["object"] == part]
            self.assertEqual([k["frame"] for k in keys], list(range(0, 73, 9)))
            for first, last in zip(keys[0]["value"], keys[-1]["value"]):
                self.assertAlmostEqual(first, last)
            self.assertNotEqual(keys[0]["value"], keys[1]["value"])

    def test_alice_shares_one_mallet_and_one_rig(self):
        scene, meshes = self.build(QueenGarden, pose="walk", hair="copper", quick=True)
        self.assertIn("Hammer Alice Mallet", meshes)
        self.assertEqual([t for t, _ in scene.calls].count("character_add"), 1)
        self.assertEqual([t for t, _ in scene.calls].count("rig_add_ik"), 2)
        self.assertEqual(scene.calls[-1][1]["clip"], "Hammer Walk")
        for clip in ["Hammer Stand", "Hammer Walk"]:
            holds = [a for t, a in scene.calls if t == "character_hands" and a.get("clip") == clip]
            self.assertEqual({h["side"] for h in holds}, {"left", "right"})
            self.assertTrue(any(h.get("grip") == "Hammer Alice Mallet" for h in holds))
        self.assertIn("Hammer Alice Sole L", meshes)
        self.assertIn("Hammer Alice Skirt 4", meshes)


if __name__ == "__main__":
    unittest.main()
