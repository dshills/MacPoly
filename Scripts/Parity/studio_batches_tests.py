"""Exercise reference restart and failure paths without running a renderer."""
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

try:
    import studio_batches as ref
    import studio_report
    import studio_noise
    import studio_partition
    import artist_render
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR", "PyOpenColorIO"}:
        raise
    raise unittest.SkipTest("Run with the Python interpreter bundled with Blender") from error


class BatchTests(unittest.TestCase):
    def test_artist_frame_requires_all_original_masks_and_thresholds(self):
        metrics = dict(relativeRMSE=.03, displaySSIM=.98, alphaMax=0, silhouetteDisagreement=0,
                       regionRMSE=dict(glass=.05, shadow=.05, cap=.05))
        self.assertTrue(all(artist_render.checks(metrics).values()))
        for key, value in (("relativeRMSE", .030001), ("displaySSIM", .97999),
                           ("alphaMax", .001), ("silhouetteDisagreement", 1)):
            self.assertFalse(all(artist_render.checks({**metrics, key: value}).values()))
        metrics["regionRMSE"]["glass"] = .05001
        self.assertFalse(artist_render.checks(metrics)["glass"])
        del metrics["regionRMSE"]["glass"]
        with self.assertRaisesRegex(ValueError, "masks"):
            artist_render.checks(metrics)

    def test_arch_overlap_must_stay_lit(self):
        frame = ref.np.ones(ref.SHAPE, dtype=ref.np.float32)
        self.assertEqual(studio_partition.arch_check(frame)["overlap"], [1., 1., 1.])
        frame[135:190, 585:650] = 0
        with self.assertRaisesRegex(ValueError, "arch overlap"):
            studio_partition.arch_check(frame)
        with self.assertRaisesRegex(ValueError, "128 samples"):
            studio_partition.run(None, None, "metal", 129)

    def test_sample_partition_rejects_wrong_or_invalid_blocks(self):
        first = ref.np.array([[[0., .25, 32.]]], dtype=ref.np.float32)
        second = ref.np.array([[[1., .75, 16.]]], dtype=ref.np.float32)
        whole = ref.np.array([[[.5, .5, 24.]]], dtype=ref.np.float32)
        self.assertEqual(studio_partition.reconstruct(whole, first, second), 0)
        with self.assertRaisesRegex(ValueError, "reconstruct"):
            studio_partition.reconstruct(whole, first, first)
        for invalid in (first[:, :, :1], first * ref.np.nan):
            with self.assertRaisesRegex(ValueError, "Invalid sample"):
                studio_partition.reconstruct(whole, first, invalid)

    def test_noise_is_relative_to_reference_and_isolated_by_region(self):
        ref_rgb = ref.np.ones((1, 2, 3))
        batches = ref.np.ones((8, 1, 2, 3))
        batches[:4, :, 0] += 0.5
        batches[4:, :, 0] -= 0.5
        batches[:, :, 1] = 9
        mask = ref.np.array([[True, False]])
        data = studio_noise.breakdown(ref_rgb, batches, mask)
        self.assertEqual(data["relativeRMSE"], {"256": .5, "512": .5, "1024": .5, "2048": 0})
        self.assertEqual(data["halves"], 1)
        self.assertEqual(data["errorEnergy"], 0)
        with self.assertRaisesRegex(ValueError, "eight matched"):
            studio_noise.breakdown(ref_rgb, batches[:-1], mask)
        with self.assertRaisesRegex(ValueError, "Empty diagnostic"):
            studio_noise.breakdown(ref_rgb, batches, mask & ~mask)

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

    def test_comparison_requires_original_batches_and_recomputed_mean(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            scene = root/"Solstice.json"
            scene.write_text("{}")
            run = dict(blender=ref.REFERENCES[ref.PINNED][1],
                       driver=ref.file_hash(Path(__file__).with_name("studio_reference.py")),
                       studio=ref.file_hash(scene), batch=ref.BATCH, roots=list(ref.ROOTS), seedStep=2)
            ref.frozen_json(root/"reference-inputs.json", run)
            data = ref.np.ones(ref.SHAPE)
            records = []
            for seed in ref.ROOTS:
                stem = root/f"cycles-1024-{seed}"
                report = stem.with_suffix(".json")
                report.write_text("{}")
                entry = dict(inputs=run, seed=seed, image=ref.emit(stem.with_suffix(".exr"), data),
                             report=ref.file_hash(report))
                ref.frozen_json(stem.with_suffix(".receipt"), entry)
                records.append(entry)
            images = {}
            for label in ["A", "B", "mean"]:
                path = root/f"reference-1024-{label}.exr"
                images[path.name] = ref.emit(path, data)
            ref.frozen_json(root/"reference-1024.json", dict(records=records, images=images,
                            relativeRMSE=0, converged=True, sppPerReference=1024))
            self.assertEqual(studio_report.verify_reference(root, 1)[0], path)
            path.write_bytes(b"invalid")
            with self.assertRaisesRegex(ValueError, "Invalid reference"):
                studio_report.verify_reference(root, 1)
            report.write_text("changed")
            with self.assertRaisesRegex(ValueError, "Batch 1422 changed"):
                studio_report.verify_reference(root, 1)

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
