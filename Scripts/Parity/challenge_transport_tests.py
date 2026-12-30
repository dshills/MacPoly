"""Adversarial checks for the production transport replay. Run with Blender Python."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

try:
    import challenge_transport as transport
    import numpy as np
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with Blender Python") from error


class TransportTests(unittest.TestCase):
    def testTrialRangesAreDisjointWithinEachScene(self):
        for name, schedule in transport.TRIALS.items():
            seen = set()
            for spp, starts in [*schedule.items(), *transport.BRACKET[name].items()]:
                self.assertEqual(len(starts), 2)
                for start in starts:
                    ids = range(start, start + spp)
                    self.assertTrue(seen.isdisjoint(ids))
                    seen.update(ids)

    def testDuplicateEvenWithDifferentReceipts(self):
        frames = [(np.ones(3), dict(trial=i, seconds=2)) for i in (1, 2)]
        with patch.object(transport, "load_frame", side_effect=frames):
            with self.assertRaisesRegex(ValueError, "Duplicate trial"):
                transport.score(None, "Watch", np.ones(3))

    def testAveragingWouldHideAMiss(self):
        frames = [(np.full(3, v), dict(seconds=2)) for v in (.94, 1.04, 1.02, .98)]
        with patch.object(transport, "load_frame", side_effect=frames):
            result = transport.score(None, "Hypercar", np.ones(3))
        self.assertEqual(result["firstPass"], dict(spp=1024, medianSeconds=2))
        self.assertAlmostEqual(result["trials"][768][0]["meanBias"], -.06)

    def testChangedReference(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "quality.json").write_text(json.dumps(dict(reference=[dict(sha256="old")]*2)))
            with patch.object(transport, "file_hash", return_value=transport.SCENES["Watch"][2]), \
                    patch.object(transport, "load_frame", return_value=(np.ones(3), dict(sha256="new"))):
                with self.assertRaisesRegex(ValueError, "Reference files changed"):
                    transport.reference("Watch", root)

    def testChangedReplayAndSidecar(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            cli = root / "macpoly"
            cli.write_bytes(b"binary")
            (root / "Watch.macpoly").mkdir()
            (root / "Watch.json").write_text("{}")
            shader = root / "MacPolyPathTracer.metal"
            shader.write_bytes(b"A")
            with patch.object(transport, "reference", return_value=(np.ones(3), ["a", "b"])), \
                    patch.object(transport, "render", side_effect=lambda *a, **kw: shader.write_bytes(b"B")):
                with self.assertRaisesRegex(ValueError, "CLI or shader changed"):
                    transport.run(root, root / "work", "Watch", cli)
                report = root / "work" / "Watch" / "report.json"
                self.assertFalse(report.exists())
                report.write_text(json.dumps(dict(cli="abc", sidecarSHA256=None, trials={})))
                with patch.object(transport, "score", return_value=dict(trials={128: []})):
                    with self.assertRaisesRegex(ValueError, "Changed trial data"):
                        transport.run(root, root / "work", "Watch")


if __name__ == "__main__":
    unittest.main()
