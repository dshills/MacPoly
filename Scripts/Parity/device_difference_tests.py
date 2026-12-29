import math
from pathlib import Path
import unittest

from device_difference import compare, verified


class DeviceDifferenceTests(unittest.TestCase):
    def test_signed_delta_alpha_and_threshold_boundaries(self):
        before = bytes([255, 0, 0, 255] * 4)
        after = bytes([0, 0, 0, 255, 254, 1, 0, 255, 255, 4, 0, 255, 255, 0, 0, 0])
        report, pixels = compare(before, after, 2, 2)
        self.assertEqual(pixels, bytes([255, 1, 4, 0]))
        self.assertEqual(report["alphaChanged"], 1)
        self.assertEqual(report["rgbChanged"], 3)
        self.assertEqual(report["above"]["1"], 2)
        self.assertEqual(report["above"]["4"], 1)
        self.assertEqual(report["signedMean"], [-64, 1.25, 0])
        self.assertAlmostEqual(report["rgbRMSE"], math.sqrt((255**2 + 18)/12))
        self.assertEqual([(x["x"], x["y"]) for x in report["largest"]], [(0, 0), (0, 1), (1, 0)])

    def test_ties_and_partial_tile(self):
        x = bytes(257*4)
        self.assertEqual(compare(x, x, 257, 1)[0]["largest"], [])
        report, _ = compare(x, bytes([9]*256*4 + [8]*4), 257, 1)
        self.assertEqual(report["tileMax256"], [[9, 8]])
        self.assertEqual([p["x"] for p in report["largest"]], [0, 1, 2])

    def test_reject_truncation_and_changed_source(self):
        with self.assertRaises(ValueError):
            compare(bytes(3), bytes(4), 1, 1)
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            verified(Path(__file__), "0"*64)


if __name__ == "__main__":
    unittest.main()
