"""Negative and analytic controls for the neutral Hypercar study. Use Blender Python."""
import unittest

try:
    import challenge_car_convergence as car
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with Blender Python") from error

np = car.np


class ConvergenceTests(unittest.TestCase):
    def test_single_and_pair_power(self):
        # Two estimates with mean difference 5 and pair half-differences 2 and 1.
        values = car.fields(*(np.full((2, 2, 3), value, dtype=float) for value in [17, 13, 11, 9]))
        expected = dict(single=29, gap=25, mac=4, cycles=1, repeat=20)
        for key, value in expected.items():
            np.testing.assert_array_equal(values[key], value)
        result = car.report(values, ["body"], np.zeros((2, 2)), np.ones((2, 2), bool), [])
        self.assertAlmostEqual(result["pairMeans"]["macNoise"], 4/25)
        self.assertAlmostEqual(result["singleVsMean"]["macNoise"], 8/29)

    def test_negative_repeat_preserved(self):
        values = car.fields(*(np.full((2, 2, 3), value, dtype=float) for value in [13, 7, 11, 9]))
        np.testing.assert_array_equal(values["repeat"], -10)
        with self.assertRaisesRegex(ValueError, "No positive"):
            car.peaks(values["repeat"], 1)

    def test_duplicate_pixels_rejected(self):
        seen = set()
        sample = np.arange(12).reshape(2, 2, 3)
        car.check_unique(sample, seen)
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            car.check_unique(sample.copy(), seen)

    def test_depth_flip_rejected(self):
        z = np.arange(12).reshape(3, 4)
        with self.assertRaisesRegex(ValueError, "interior"):
            car.validate_depth(z, z[::-1], np.ones_like(z, dtype=bool))

    def test_crops_are_disjoint_and_top_left(self):
        field = np.zeros((7, 10, 3))
        field[1:4, 7:10] = 3
        field[4:7, 0:3] = 1
        self.assertEqual(car.peaks(field, 3), [(7, 1, 3), (0, 4, 3)])


if __name__ == "__main__":
    unittest.main()
