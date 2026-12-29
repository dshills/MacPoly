"""Decision and sample independence checks. Run with Blender Python."""
import unittest
from pathlib import Path
from unittest.mock import patch

try:
    import challenge_quality as quality
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with Blender Python") from error


class QualityTests(unittest.TestCase):
    def testBothFramesMustPass(self):
        rows = {256: [dict(relativeRMS=.049, seconds=2), dict(relativeRMS=.051, seconds=3)]}
        self.assertIsNone(quality.first_passing(rows, .05))
        rows[512] = [dict(relativeRMS=.05, seconds=6), dict(relativeRMS=.041, seconds=4)]
        self.assertEqual(quality.first_passing(rows, .05), dict(spp=512, medianSeconds=5))
        self.assertEqual(quality.first_passing(rows, .08), dict(spp=256, medianSeconds=2.5))

    def testSingleTrialIsNotAPair(self):
        with self.assertRaises(ValueError):
            quality.first_passing({64: [dict(relativeRMS=0, seconds=2)]}, .05)

    def testReferenceAndTrialReuseRejected(self):
        a = quality.np.ones((2, 2, 3))
        b = a * 1.02
        c = a * 0.99
        with patch.object(quality, "file_hash", return_value=quality.SCENES["Watch"][2]):
            for frames, error in [([a, a], "noisy reference"), ([a, b, a], "Reference reused"),
                                  ([a, b, c, c], "Duplicate frame")]:
                with patch.object(quality, "load_frame", side_effect=[(f, {}) for f in frames]):
                    with self.assertRaisesRegex(ValueError, error):
                        quality.compare("Watch", Path("."), Path("."))

    def testNoSamplesReusedWithinControl(self):
        seeds = list(quality.REFERENCE)
        for item in quality.LEVELS.values():
            seeds.extend(item["cycles"])
        self.assertEqual(len(seeds), len(set(seeds)))
        for name in quality.SCENES:
            schedule = {n: row["macpoly"] for n, row in quality.LEVELS.items()}
            schedule.update(quality.EXTRA.get(name, {}))
            used = set()
            for n, starts in schedule.items():
                for start in starts:
                    samples = range(start, start + n)
                    self.assertTrue(used.isdisjoint(samples))
                    used.update(samples)


if __name__ == "__main__":
    unittest.main()
