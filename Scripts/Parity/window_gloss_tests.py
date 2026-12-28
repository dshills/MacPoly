"""Window comparison controls. No Blender, Metal or saved captures required."""
import unittest

from window_gloss_compare import asymmetry_mse, compare, split_error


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

        self.cpu = dict(**common, device="MacPoly CPU", calibrated=True, adaptive=False, denoise=False,
                        rows=[dict(aimed=False, start=(0 if spp == 64 else 192) + i * spp, spp=spp,
                                   pixels=pixels(.0066, .001, spp + i))
                              for spp in (64, 768) for i in range(3)])

        self.holdout = {**self.reference, "rows": [
            dict(glossy=0, seed=i, spp=8192, side=48,
                 pixels=pixels(.0066 + (i - 111.5) * 1e-6, .0001, i))
            for i in range(100, 124)]}

    def testWindowProposalMustAgreeWithEveryCPUTrial(self):
        self.cpu["windowProposal"] = True
        with self.assertRaises(ValueError):
            compare(self.reference, self.candidate, self.cpu)
        for row in self.cpu["rows"]:
            row["aimed"] = True
        result = compare(self.reference, self.candidate, self.cpu, self.holdout)
        self.assertTrue(result["cpuWindowProposal"])
        self.assertIn("cpu768", result["holdout"])
        self.cpu["rows"][2]["aimed"] = False
        with self.assertRaises(ValueError):
            compare(self.reference, self.candidate, self.cpu)

    def testSplitSeparatesOffsetAndShapeAndRetainsNegativeEstimates(self):
        first = [1, 3, 1, 3]
        same = split_error(first, first)
        self.assertEqual(same["offsetProduct"], 4)
        self.assertEqual(same["centeredCrossMSE"], 1)
        self.assertEqual(same["halfDifferenceMSE"], 0)
        opposite = split_error(first, [-x for x in first])
        self.assertEqual(opposite["crossMSE"], -5)
        self.assertEqual(opposite["centeredCrossMSE"], -1)
        self.assertEqual(opposite["pairMeanMSE"], opposite["crossMSE"] + opposite["halfDifferenceMSE"])

    def testSquareSymmetryDoesNotDependOnCycles(self):
        values = [(x - 23.5)**2 + (y - 23.5)**2 for y in range(48) for x in range(48)]
        self.assertEqual(asymmetry_mse(values), 0)
        # A corner has four equivalents, a generic off-diagonal point has eight.
        for i, count in ((0, 4), (1, 8)):
            shifted = values.copy()
            shifted[i] += 1
            self.assertAlmostEqual(asymmetry_mse(shifted), (1 - 1 / count) / len(values))

    def testHoldoutUsesWholeSeedsAndPreservesOriginalControls(self):
        baseline = compare(self.reference, self.candidate, self.cpu)
        result = compare(self.reference, self.candidate, self.cpu, self.holdout)
        high = result.pop("holdout")
        self.assertEqual(baseline, result)
        self.assertEqual(high["samplesPerPixel"], 24 * 8192)
        self.assertAlmostEqual(high["mean"], .0066)
        # Arithmetic progression of step 1e-6, all pixels in a frame move together.
        self.assertAlmostEqual(high["meanSE"], (25 / 12)**.5 * 1e-6, places=14)
        self.assertAlmostEqual(high["pixelRMSSE"], (25 / 12 * (1e-12 + 1e-18))**.5, places=14)
        self.assertAlmostEqual(high["metal768"]["relativeMeanDifference"], 0)
        # Even and odd seed means differ by 1e-6. Reusing all seeds in both halves
        # would erase the resulting negative product.
        self.assertAlmostEqual(high["metal768"]["split"]["offsetProduct"], -0.25e-12, places=20)
        self.assertIn("cpu768", high)
        self.assertIn("cycles768", high)
        order = {**self.holdout, "rows": self.holdout["rows"][::-1]}
        self.assertEqual(high, compare(self.reference, self.candidate, self.cpu, order)["holdout"])

    def testMiddleNativeBlockIsExcludedFromTheCrossProduct(self):
        baseline = compare(self.reference, self.candidate, self.cpu, self.holdout)["holdout"]["cpu768"]
        middle = self.cpu["rows"][4]
        middle["pixels"] = [x + .0001 for x in middle["pixels"]]
        shifted = compare(self.reference, self.candidate, self.cpu, self.holdout)["holdout"]["cpu768"]
        self.assertEqual(baseline["split"], shifted["split"])
        self.assertAlmostEqual(shifted["mean"] - baseline["mean"], .0001 / 3)

    def testRejectsReusedOrMismatchedHoldout(self):
        rows = self.holdout["rows"]
        for change in (dict(build="different"), dict(rows=rows[:-1]),
                       dict(rows=[dict(rows[0], seed=1)] + rows[1:]),
                       dict(rows=[dict(rows[0], glossy=1)] + rows[1:]),
                       dict(rows=[dict(rows[0], pixels=self.reference["rows"][0]["pixels"])] + rows[1:])):
            with self.assertRaises(ValueError):
                compare(self.reference, self.candidate, holdout={**self.holdout, **change})

    def testCPUFramesMatchBothCameras(self):
        # An asymmetric top and bottom reveals a row flip even in an otherwise gray room.
        for report, sign in ((self.cpu, 1), (self.reference, -1), (self.candidate, 1)):
            for row in report["rows"]:
                row["pixels"] = [p + sign * (.001 if i < 48 * 24 else -.001)
                                 for i, p in enumerate(row["pixels"])]
        result = compare(self.reference, self.candidate, self.cpu)
        self.assertEqual(result["failures"], [])
        errors = result["meanFrameErrors"]
        self.assertAlmostEqual(errors["cpu768"]["cyclesGlossy0_768"]["rmse"], 0)
        self.assertAlmostEqual(errors["cpu64"]["cyclesGlossy1_64"]["rmse"], .0014)
        self.assertAlmostEqual(errors["unassisted64"]["cpu64"]["relativeRMSE"], 0)
        self.assertAlmostEqual(errors["metal768"]["cpu768"]["rmse"], .0008)
        expected = (.0066 ** 2 + .001 ** 2 + (.001 + 769e-9) ** 2) ** .5
        self.assertAlmostEqual(errors["metal768"]["cpu768"]["relativeRMSE"], .0008 / expected)
        self.assertAlmostEqual(result["trialScatterRMS"]["cpu768"], (2/3)**.5 * 1e-9, places=14)

    def testEqualEnergyAndGrainCannotHideMisplacedLight(self):
        # Make the CPU frame match filtered spatial detail but retain unfiltered energy.
        for report in (self.cpu, self.reference):
            for row in report["rows"]:
                direction = -1 if row.get("glossy") else 1
                row["pixels"] = [p + direction * (.001 if i < 48 * 24 else -.001)
                                 for i, p in enumerate(row["pixels"])]
        result = compare(self.reference, self.candidate, self.cpu)
        stats = result["medians"]
        for field in ("mean", "grain"):
            self.assertAlmostEqual(stats["cpu768"][field], stats["cyclesGlossy0_768"][field])
        self.assertIn("cpu768 mean frame is not closer to unfiltered Cycles", result["failures"])

    def testCPUControlsAndSampleRanges(self):
        for change in (dict(calibrated=False), dict(denoise=True), dict(rows=self.cpu["rows"][:-1])):
            with self.assertRaises(ValueError):
                compare(self.reference, self.candidate, {**self.cpu, **change})
        self.cpu["rows"][0]["pixels"] = self.reference["rows"][0]["pixels"]
        errors = compare(self.reference, self.candidate, self.cpu)["failures"]
        self.assertTrue(any("CPU 64/0 energy" in message for message in errors))
        self.cpu["rows"][0]["start"] = 1
        with self.assertRaises(ValueError):
            compare(self.reference, self.candidate, self.cpu)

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
