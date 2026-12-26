"""Motion and weighting checks for the editable costume."""
import math
import unittest
from types import SimpleNamespace
from unittest.mock import Mock

from fit import Scene
import drape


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
