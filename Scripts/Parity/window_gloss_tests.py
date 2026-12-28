"""Window comparison controls. No Blender, Metal or saved captures required."""
import unittest

from window_gloss_compare import compare


class WindowComparisonTests(unittest.TestCase):
    def setUp(self):
        def pixels(level, noise, trial):
            noise += trial * 1e-9
            return [level - noise, level + noise] * (48 * 24)

        common = dict(sky=204 / 512, side=48, maxBounces=4)
        self.reference = dict(**common, blender="test", build="fixture", device="CPU",
                              filter="BLACKMAN_HARRIS", width=1.5, denoise=False, adaptive=False,
                              rows=[dict(glossy=g, seed=seed, spp=spp, side=48,
                                         pixels=pixels(.0052 if g else .0066, .001, spp + seed))
                                    for g in (1, 0) for seed in range(3) for spp in (64, 768)])
        self.candidate = dict(**common, device="fixture", block=16,
                              rows=[dict(aimed=aimed, start=(0 if spp == 64 else 192) + i * spp, spp=spp,
                                         pixels=pixels(.0066, .0002 if aimed else .001, spp + i))
                                    for aimed, spp in ((False, 64), (True, 64), (True, 768)) for i in range(3)])

    def testPaired(self):
        result = compare(self.reference, self.candidate)
        self.assertEqual(result["failures"], [])
        self.assertAlmostEqual(result["matchedRelativeError"], 0)
        self.assertGreater(result["filteredRelativeError"], .25)

    def testRejectsWrongFilterRepeatedTrialsAndBadPixels(self):
        for change in (dict(filter="BOX"), dict(width=1), dict(sky=.4), dict(adaptive=True),
                       dict(rows=self.reference["rows"][:-1]), dict(rows=self.reference["rows"] * 2)):
            with self.assertRaises(ValueError):
                compare({**self.reference, **change}, self.candidate)
        self.candidate["rows"][1]["pixels"] = list(self.candidate["rows"][0]["pixels"])
        with self.assertRaises(ValueError):
            compare(self.reference, self.candidate)
        self.candidate["rows"][0]["pixels"][0] = float("nan")
        with self.assertRaises(ValueError):
            compare(self.reference, self.candidate)

    def testSingleTrialFailuresDoNotDisappearInMedians(self):
        self.candidate["rows"][3]["pixels"] = self.candidate["rows"][0]["pixels"][::-1]
        self.candidate["rows"][-1]["pixels"] = self.reference["rows"][0]["pixels"]
        failures = compare(self.reference, self.candidate)["failures"]
        self.assertTrue(any("grain" in message for message in failures))
        self.assertTrue(any("unfiltered" in message for message in failures))
        self.assertTrue(any("control" in message for message in failures))


if __name__ == "__main__":
    unittest.main()
