"""Exercise reference restart and failure paths without running a renderer."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

try:
    import studio_batches as ref
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR", "PyOpenColorIO"}:
        raise
    raise unittest.SkipTest("Run with the Python interpreter bundled with Blender") from error


class BatchTests(unittest.TestCase):
    def test_seed_sets_do_not_intersect(self):
        ids = [seed for pair in ref.seeds(256) for seed in pair]
        self.assertEqual(len(set(ids)), 512)
        self.assertEqual(ref.seeds(16), ref.seeds(32)[:16])
        for n in (0, 257):
            with self.assertRaises(ValueError):
                ref.seeds(n)

    def test_opaque_linear_mean_remains_hdr(self):
        with tempfile.TemporaryDirectory() as root:
            f = Path(root) / "mean.exr"
            rgb = ref.np.full(ref.SHAPE, 3.125)
            rgb[2, 3] = (-0.1, 1.0, 42.0)
            digest = ref.emit(f, rgb)
            self.assertEqual(digest, ref.emit(f, rgb))
            with self.assertRaisesRegex(ValueError, "Mean image"):
                ref.emit(f, rgb * 2)

    def test_receipt_binds_report_seed_and_exr(self):
        with tempfile.TemporaryDirectory() as directory, patch.object(ref.subprocess, "run") as render:
            root = Path(directory)
            def produce(*args, **kwargs):
                ref.emit(root/"cycles-1024-1421.exr", ref.np.ones(ref.SHAPE))
                ref.frozen_json(root/"cycles-1024-1421.json",
                                dict(version=ref.PINNED, seed=1421, samples=1024, device=["Metal"],
                                     engine="cycles", triangles=24836))
            render.side_effect = produce
            run = dict(studio="test")
            def collect():
                return ref.batch(root, run, "blender", "driver", 1421)
            _, first = collect()
            self.assertEqual(collect()[1], first)
            run["studio"] = "changed"
            with self.assertRaisesRegex(ValueError, "Different input"):
                collect()
            run["studio"] = "test"
            with (root/"cycles-1024-1421.json").open("a") as f:
                f.write(" ")
            with self.assertRaisesRegex(ValueError, "receipt"):
                collect()
            render.assert_called_once()


if __name__ == "__main__":
    unittest.main()
