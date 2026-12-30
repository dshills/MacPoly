"""Run with Blender Python. No GPU needed."""
import json
import tempfile
import unittest
from pathlib import Path

try:
    import numpy as np
    import challenge_sampling as audit
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with Blender Python") from error


class SamplingTests(unittest.TestCase):
    def test_exact_addresses(self):
        seen = set()
        for start in audit.STARTS:
            (count, first), *blocks = audit.schedule(start)
            self.assertEqual((count, first), (1024, start))
            self.assertEqual([n for n, _ in blocks], [256]*4)
            samples = [i for n, seed in blocks for i in range(seed, seed+n)]
            self.assertEqual(samples, list(range(first, first+count)))
            self.assertTrue(seen.isdisjoint(samples))
            seen.update(samples)

    def test_rgb_on_mask_only(self):
        def frame(value):
            return {"combined": np.array([[[value]*3, [42.]*3]]),
                    "indirect": np.zeros((1, 2, 3))}
        blocks = [frame(n) for n in (1, 1, 5, 9)]
        mask = np.array([[True, False]])
        row = audit.measure(frame(3), blocks, mask)
        self.assertEqual(row["combined"], dict(fixedMean=4., shift=-1., relativeShift=-.25, rms=1.))
        self.assertIsNone(row["indirect"]["relativeShift"])
        with self.assertRaisesRegex(ValueError, "Incomplete"):
            audit.measure(frame(3), blocks[:-1], mask)
        with self.assertRaisesRegex(ValueError, "Empty"):
            audit.measure(frame(3), [frame(0)]*4, mask)

    def test_changed_command(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            (out / "corner").mkdir()
            (out / "corner/macpoly-256-196608.command.json").write_text('["wrong crop"]')
            with self.assertRaisesRegex(ValueError, "Wrong sample command"):
                audit.read_trial(out, out, out / "macpoly", "corner", 256, 196608, False)

    def test_replay_rejects_changed_shader(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            cli = out / "macpoly"
            cli.write_bytes(b"fixed")
            (out / "report.json").write_text(json.dumps({"renderer": audit.identity(cli)}))
            cli.with_name("MacPolyPathTracer.metal").write_text("different")
            with self.assertRaisesRegex(ValueError, "Changed renderer"):
                audit.run(out, out, cli, False)


if __name__ == "__main__":
    unittest.main()
