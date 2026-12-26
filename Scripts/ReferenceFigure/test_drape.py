"""Motion and weighting checks for the editable costume."""
import math
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from types import SimpleNamespace
from unittest.mock import Mock

from fit import Scene
import drape
from pose import has_curls


class Drape(unittest.TestCase):
    def test_seam_and_speed(self):
        def sample(t):
            turns = drape.movement(t, seconds, walking)
            return {(m["bone"], tuple(m["axis"])): m["degrees"] for m in turns}

        for seconds, walking in ((4, False), (32/24, True)):
            first, last = sample(0), sample(1)
            self.assertEqual(set(name for name, _ in first), {
                "Plait.L", "Plait.R", "Tassel.L", "Tassel.R", "Petticoat", "Train", "Train Hem"})
            h = .000001
            left, right = sample(1-h), sample(h)
            for axis, angle in first.items():
                self.assertAlmostEqual(angle, last[axis])
                self.assertAlmostEqual((angle-left[axis])/h, (right[axis]-angle)/h, delta=.001)

    def test_each_point_once_and_fixed_seams(self):
        def weights(part):
            fixture = SimpleNamespace(tool=Mock(), shapes={"Alice "+part: (points, None, None)})
            self.assertTrue(drape.bind(fixture, "Alice", part))
            weights = {}
            for group in fixture.tool.call_args.kwargs["weights"]:
                self.assertEqual(sum(group["bones"].values()), 256)
                for i in group["vertexIDs"]:
                    self.assertNotIn(i, weights)
                    weights[i] = group["bones"]
            self.assertEqual(set(weights), set(range(1,len(points)+1)))
            return weights

        points = [(0,y,0) for y in (1.59,1.486,1.40,1.38,1.28,1.19)]
        for side in ("L","R"):
            w = weights("Braid "+side)
            self.assertEqual(w[1], {"Head":256})
            self.assertEqual(w[2], {"Chest":256})
            self.assertEqual(w[4], {"Plait."+side:256})
            self.assertEqual(w[6], {"Tassel."+side:256})
        points = [(0,y,0) for y in (1.12,1.035,.92,.70,.35)]
        skirt = weights("Skirt 1")
        for n in range(2,5):
            self.assertEqual(weights("Skirt "+str(n)), skirt)
        train = weights("Overskirt")
        self.assertEqual(skirt[1], train[1])
        self.assertEqual(skirt[1], {"Hips":256})
        self.assertEqual(skirt[5], {"Petticoat":256})
        self.assertEqual(train[5], {"Train Hem":256})
        self.assertEqual(set(train[4]), {"Train", "Train Hem"})

    def test_only_loose_hair_follows_the_temples(self):
        points = [(0,1.72,0), (-.075,1.53,0), (.135,1.65,0), (-.22,1.59,0), (.22,1.61,0)]
        fixture = SimpleNamespace(tool=Mock(), shapes={"Alice Hair": (points, None, None)})
        self.assertTrue(drape.bind(fixture, "Alice", "Hair"))
        left, right, binding = fixture.tool.call_args_list
        for child, name in [(left, "Curl.L"), (right, "Curl.R")]:
            self.assertEqual(child.kwargs["joint"], "Head")
            self.assertEqual(child.kwargs["name"], name)
        groups = binding.kwargs["weights"]
        self.assertEqual(sorted(i for group in groups for i in group["vertexIDs"]), [1,2,3,4,5])
        by_id = {i: g["bones"] for g in groups for i in g["vertexIDs"]}
        self.assertEqual(by_id[1], {"Head": 256})
        self.assertEqual(by_id[2], {"Head": 256})
        self.assertEqual(set(by_id[3]), {"Head", "Curl.L"})
        self.assertEqual(sum(by_id[3].values()), 256)
        self.assertEqual(by_id[4], {"Curl.R": 256})
        self.assertEqual(by_id[5], {"Curl.L": 256})

    def test_light_hair_stays_periodic_in_crosswind(self):
        for seconds, walking in [(4, False), (32/24, True)]:
            for wind in (-1, 0, 1):
                def sample(t):
                    return [m["degrees"] for m in drape.curls(t, seconds, walking, wind)]
                self.assertEqual(len(sample(0)), 4)
                for a,b in zip(sample(0), sample(1)):
                    self.assertAlmostEqual(a,b)
                for i in range(96):
                    self.assertTrue(all(abs(q) < 12 for q in sample(i/96)))

    def test_pose_detects_both_bones_in_the_same_rig(self):
        with TemporaryDirectory() as root:
            package = Path(root)
            self.assertFalse(has_curls(package))
            rigs = package / "skeletons"
            rigs.mkdir()
            def rig(file, name, bones):
                (rigs/file).write_text(json.dumps(dict(name=name, joints=[dict(name=b) for b in bones])))
            rig("other.json", "Extra", ["Curl.L", "Curl.R"])
            rig("alice.json", "Hammer Alice Rig", ["Head", "Curl.L"])
            self.assertFalse(has_curls(package))
            rig("alice.json", "Hammer Alice Rig", ["Head", "Curl.L", "Curl.R"])
            self.assertTrue(has_curls(package))

    def test_pose_controls(self):
        self.assertEqual(drape.breeze(0), [])  # Works on an older rig too.
        with self.assertRaises(ValueError):
            drape.breeze(float("nan"))
        for amount in (-1, .6):
            moves = drape.breeze(amount)
            self.assertEqual(len({m["bone"] for m in moves}), 6)
            for m in moves:
                if m["axis"] == [0, 0, 1]:
                    self.assertGreater(m["degrees"]*amount, 0)

    def test_weapon_unaffected(self):
        scene = Mock()
        self.assertFalse(drape.bind(scene, "Alice", "Mallet"))
        scene.tool.assert_not_called()

    def test_bound_across_entire_cycle(self):
        for i in range(256):
            moves = drape.movement(i/256, 32/24, True)
            for m in moves:
                self.assertLess(abs(m["degrees"]), 10)
                self.assertTrue(math.isfinite(m["degrees"]))


if __name__ == "__main__":
    unittest.main()
