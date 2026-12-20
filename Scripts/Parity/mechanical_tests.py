"""Analytical and negative controls for the mechanical delivery."""
import math
import unittest

from mechanical import HEIGHT, WIDTH, NAMES, TOL, confirm_markers, delta, dot, errors, expected, measure


class MechanicalTests(unittest.TestCase):
    def test_original_windmill_and_distinct_gauge_axis(self):
        for f,tip in TOL["frameTipXYZ"].items():
            transform = expected(int(f))
            self.assertLess(math.dist(transform["Tip"][12:15],tip),1e-12)
            arm = transform["Follower"]
            pivot = arm[12:15]
            self.assertEqual(pivot,[4.28,3,1.25])
            self.assertAlmostEqual(dot(delta(tip,pivot), arm[4:7]), math.dist(tip,pivot))
            self.assertAlmostEqual(math.dist(transform["Ruby"][12:15],pivot),1.105)

    def test_loop_key_missing_is_failure(self):
        rows = [dict(frame=f,**expected(f)) for f in range(49)]
        self.assertEqual(measure(rows)["samples"],49)
        with self.assertRaises(ValueError):
            measure(rows[:-1])

    def test_frozen_gauge_fails_even_if_rotor_moves(self):
        rows = [dict(frame=f,**expected(f)) for f in range(49)]
        rows[1]["Follower"] = rows[0]["Follower"]
        with self.assertRaises(ValueError):
            measure(rows)

    def test_perturbed_subframe_and_nonfinite_rejected(self):
        rows = [dict(frame=f,**expected(f)) for f in [*range(49),46.84375047683716]]
        rows[-1]["Tip"][12] += 0.000124
        with self.assertRaises(ValueError):
            measure(rows)
        rows[-1]["Tip"][12] = math.nan
        with self.assertRaises(ValueError):
            measure(rows)

    def test_reflection_and_roll(self):
        for name in NAMES:
            target = expected(1)[name]
            m = target.copy()
            m[:3] = [-x for x in m[:3]]
            with self.assertRaises(ValueError):
                errors(m,target)
            m[4:7] = [-x for x in m[4:7]]
            self.assertAlmostEqual(errors(m,target)[1],180,places=5)

    def test_empty_movie_cannot_pass_by_length(self):
        with self.assertRaises(ValueError):
            confirm_markers(5,bytes(WIDTH*HEIGHT*3))
