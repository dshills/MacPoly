"""CPU checks for bounce matching, filter attribution and replay guards."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

try:
    import numpy as np
    import challenge_bounces as probe
    import challenge_bounce_regions as regions
    from challenge_gloss_filter import compare
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR", "PyOpenColorIO"}:
        raise
    raise unittest.SkipTest("Use Blender's Python") from error


class BounceTests(unittest.TestCase):
    def testDepthZeroCountsFirstSurfaceOnce(self):
        for depth in probe.DEPTHS:
            for engine in probe.SEEDS:
                args = probe.arguments(engine, depth, 1, Path("patch.exr"), "cli", "blender", Path("."), "front")
                if engine == "cycles":
                    self.assertEqual(args[-4:], ["Hypercar.json", "274", "390", str(depth)])
                else:
                    self.assertEqual(args[args.index("--bounces")+1], str(depth+1))
                    self.assertEqual(args[args.index("--crop")+1], "274,390,32,32")
                    self.assertIn("--passes", args)
                    self.assertIn("--no-denoise", args)

    def testRequestedDepthAndFlippedCropGuard(self):
        with tempfile.TemporaryDirectory() as root:
            path = Path(root) / "patch.exr"
            path.with_suffix(".json").write_text("{}")
            path.with_suffix(".settings.json").write_text("{}")
            path.with_suffix(".crop.json").write_text("[274,306,390,422]")
            with patch.object(probe, "cycles_timing") as timing:
                with self.assertRaisesRegex(ValueError, "Wrong crop"):
                    probe.inspect(path, "cycles", 1, 7511, "front")
                self.assertEqual(timing.call_args.kwargs["bounces"], 1)

    def testChangedBlockCommand(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            path = folder / f"macpoly-{regions.BLOCK}-{probe.SEEDS['macpoly'][0]}.command.json"
            path.write_text(json.dumps(["wrong", "seed"]))
            with self.assertRaisesRegex(ValueError, "Block command changed"):
                list(regions.fixed_pair(folder, folder, "cli", False))

    def testChangedInputFrame(self):
        with tempfile.TemporaryDirectory() as root:
            folder = Path(root)
            trial = folder / "ring-1"
            trial.mkdir()
            report = {"patches": {"ring": {"1": {"cycles": [{"sha256": "old"}]*2}}}}
            (folder / "report.json").write_text(json.dumps(report))
            for seed in probe.SEEDS["cycles"]:
                (trial / f"cycles-{probe.SPP}-{seed}.exr").write_bytes(b"changed")
            with self.assertRaisesRegex(ValueError, "Changed input EXR"):
                regions.read_pair(folder, "ring", 1, "cycles")

    def testSignedResidualRetainsNegativeNoiseEstimate(self):
        trials = [np.full(3, x) for x in (.8, 1.2)]
        refs = [np.full(3, x) for x in (.99, 1.01)]
        result = compare(trials, refs)
        self.assertAlmostEqual(result["signedRepeatMSE"], -.0401)
        self.assertAlmostEqual(result["bias"][0], -.2)
        self.assertAlmostEqual(result["referenceNoise"], .01)

    def testDuplicateAndNoisyPairs(self):
        a, b, c = [np.full(3, x) for x in (.99, 1.01, 3)]
        for trials, refs in [([a, a], [a, b]), ([a, b], [b, b]), ([a, b], [a, c])]:
            with self.assertRaises(ValueError):
                compare(trials, refs)


if __name__ == "__main__":
    unittest.main()
