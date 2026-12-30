"""Controls for the offline, quantized GGX table experiment."""
import math
import unittest

from window_energy_lut import (INTERVALS, average, boundaries, compare, cosine, gain,
                               lookup, make_table, off_grid, original, reference)


class WindowTableTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.table = make_table()

    def testAllNodesRoundTripIncludingEndpoints(self):
        self.assertEqual(len(self.table) * self.table.itemsize, 1300)
        # Half a UNORM16 step plus Float32 arithmetic.
        tolerance = .5 / 65535 + 1e-6
        for i in range(INTERVALS + 1):
            r = .04 + .96*i/INTERVALS
            for j in range(INTERVALS + 1):
                m = cosine(r, j/INTERVALS)
                energy, avg = lookup(self.table, r, m)
                self.assertAlmostEqual(energy, reference(r, m), delta=tolerance)
                self.assertAlmostEqual(avg, average(r), delta=tolerance)

    def testFullyRoughGrazingLimit(self):
        self.assertEqual(reference(1, 0), 1)
        for mu in (1e-5, .0001, .001, .01, 1):
            self.assertAlmostEqual(reference(1, mu), 1 - mu * math.log1p(1/mu), delta=1e-8)

    def testFixedOffGridAndBoundaryControls(self):
        cases = list(off_grid(.05, 1, 3))
        self.assertEqual(cases, list(off_grid(.05, 1, 3)))
        self.assertEqual(len(cases), 3 * 168)
        for r, mu in cases:
            self.assertTrue(.05 < r < 1 and 0 < mu < 1)
            self.assertFalse(((r - .04) * INTERVALS / .96).is_integer())
        for sample in (cases, boundaries()):
            results = compare(self.table, sample)
            self.assertLess(results["candidate"]["peakFurnaceError"], results["original"]["peakFurnaceError"])
            self.assertLess(results["candidate"]["peakGrayGainError"], results["original"]["peakGrayGainError"])
        self.assertAlmostEqual(gain(*original(.65, 1)), 1.141342045, delta=1e-8)
        self.assertAlmostEqual(gain(*lookup(self.table, .65, 1)), 1.125467358, delta=.0003)

    def testRejectsInvalidInputs(self):
        for r, m in ((.039, 1), (1.01, .5), (.4, -1e-5), (.7, math.nan)):
            with self.assertRaises(ValueError):
                lookup(self.table, r, m)
            with self.assertRaises(ValueError):
                reference(r, m)


if __name__ == "__main__":
    unittest.main()
