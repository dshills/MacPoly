"""Check pose targets and the geometry of the three cardsharp costumes without a GPU."""
import math
from pathlib import Path
import shutil
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "examples"))
from core import Scene
from scenes import parts_trickster as trick, parts_fighter as fighter, parts_alice as alice


class DraperyTests(unittest.TestCase):
    def scene(self):
        scene = Scene("Dress rehearsal")
        self.addCleanup(shutil.rmtree, scene._temp)
        return scene

    def test_alice_settles_over_fixed_feet(self):
        s = self.scene()
        alice.stand(s)
        animation = next(a for name, a in s.calls if name == "rig_animate")
        self.assertEqual(animation["loopFrame"], 96)
        def targets(bone):
            return {tuple(move["offset"]) for key in animation["keys"] for move in key["moves"]
                    if move["bone"] == bone and "offset" in move}
        self.assertEqual(len(targets("Foot.L")), 1)
        self.assertEqual(len(targets("Foot.R")), 1)
        self.assertGreater(len(targets("Hips")), 1)
        self.assertGreater(len(targets("Hand.L")), 1)

    def test_buckles_reach_the_curved_leather(self):
        m = trick.leggings(1, True)
        for height, radius in ((.750, .088), (.826, .094)):
            brass = {v for face, slot in zip(m.faces, m.slots) if slot == fighter.GOLD for v in face}
            offsets = [z - .003 - 1.04 * math.sqrt(radius**2 - (x - .075)**2)
                       for x, y, z in (m.points[i] for i in brass) if abs(y - height) < .021]
            self.assertLess(min(offsets), 0)
            self.assertLess(max(offsets), .0065)

    def test_seams_close(self):
        for layer in fighter.TIERS:
            for depth in (.15, .5, .85, 1):
                self.assertLess(math.dist(layer(math.pi, depth), layer(-math.pi, depth)), 1e-8)

    def test_coat_and_ruffles_follow_pose(self):
        def hem(mesh):
            self.assertTrue(all(math.isfinite(v) for p in mesh.points for v in p))
            self.assertEqual(len(mesh.points), len(mesh.colors))
            return min(y for x, y, z in mesh.points)
        self.assertGreater(hem(trick.train("leap")), hem(trick.train()) + .1)
        self.assertGreater(hem(trick.skirts("seated")), hem(trick.skirts()))
        self.assertEqual(trick.train("seated").faces, trick.train().faces)

    def test_seated_and_jump_have_independent_targets(self):
        for pose in ("seated", "leap"):
            with self.subTest(pose=pose):
                s = self.scene()
                trick.action(s, pose)
                animation = next(a for name, a in s.calls if name == "rig_animate")
                self.assertEqual(animation["clip"], trick.CLIPS[pose])
                self.assertEqual(len(animation["keys"]), 1)
                targets = {m["bone"]: m["offset"] for m in animation["keys"][0]["moves"] if "offset" in m}
                self.assertEqual(set(targets), {"Hand.L", "Hand.R", "Foot.L", "Foot.R", "Hips"})
                self.assertGreater(targets["Foot.L"][1], targets["Foot.R"][1] + .3)
                self.assertEqual(targets["Hips"][1] > 0, pose == "leap")
                gestures = {a["side"]: a["pose"] for t, a in s.calls if t == "character_hands"}
                self.assertEqual(gestures, {"left": "point", "right": "open" if pose == "leap" else "relaxed"})


if __name__ == "__main__":
    unittest.main()
