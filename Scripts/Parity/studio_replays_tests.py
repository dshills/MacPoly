"""Exercise the real receipt, EXR and publication paths with tiny synthetic frames."""
import json
from pathlib import Path
from shutil import copyfile
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

try:
    import numpy as np
    import OpenEXR
    import studio_replays as replay
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR", "PyOpenColorIO"}:
        raise
    raise unittest.SkipTest("Run with Blender's bundled Python") from error


class ReplayTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))
        self.original, self.a, self.b, self.out = (self.root/k for k in ("studio", "A", "B", "output"))
        for folder in (self.original, self.a, self.b):
            folder.mkdir()
            (folder/"Solstice.json").write_text("{}")
        self.blender = self.root/"blender"
        self.blender.write_text("test binary")
        self.inputs = dict(blender=replay.file_hash(self.blender), studio=replay.file_hash(self.a/"Solstice.json"),
                           driver=replay.file_hash(replay.DRIVER), roots=[1421, 1422], seedStep=2, batch=1024)
        self.enterContext(patch.object(replay.ref, "SHAPE", (2, 3, 3)))
        self.enterContext(patch.dict(replay.ref.REFERENCES, {replay.ref.PINNED: ("test", self.inputs["blender"])}))
        replay.ref.frozen_json(self.original/"reference-inputs.json", self.inputs)
        for seed in range(1421, 1485):
            self.capture(self.original, seed, {1454: 108, 1455: 140}.get(seed, 100))
        for seed in (1453, 1454, 1455):
            self.capture(self.a, seed)
            if seed != 1453:
                self.capture(self.b, seed)

    def capture(self, folder, seed, value=100, alpha=1, **changes):
        stem = folder/f"cycles-1024-{seed}"
        exr, report, receipt = (stem.with_suffix(ext) for ext in (".exr", ".json", ".receipt"))
        header = {"Software": f"Blender {replay.ref.PINNED}", "cycles.ViewLayer.samples": "1024",
                  "capture": f"{folder.name}-{seed}"}
        rgba = np.full((2, 3, 4), value, dtype=np.float32)
        rgba[..., 3] = alpha
        OpenEXR.File(header, {"RGBA": rgba}).write(str(exr))
        info = dict(fixture="Solstice.json", engine="cycles", version=replay.ref.PINNED, triangles=24836,
                    device=["Metal"], seed=seed, samples=1024, width=3, height=2, seconds=1)
        report.write_text(json.dumps(info | changes))
        receipt.write_text(json.dumps(dict(inputs=self.inputs, seed=seed, image=replay.file_hash(exr),
                                           report=replay.file_hash(report))))

    def audit(self):
        return replay.audit(self.original, self.a, self.b, self.out, self.blender)

    def rejected(self, reason):
        with self.assertRaisesRegex(ValueError, reason):
            self.audit()
        self.assertFalse(self.out.exists())

    def test_publishes_whole_replay_a_and_preserves_originals(self):
        self.capture(self.b, 1454, 100.0005)
        self.capture(self.original, 1484, 103)  # Exactly 3% must stay original.
        before = {p: replay.file_hash(p) for p in self.original.iterdir()}
        result = self.audit()
        self.assertAlmostEqual(result["originalRelativeRMSE"], 29/3240)
        self.assertAlmostEqual(result["correctedRelativeRMSE"], 3/3200)
        self.assertEqual([e["seed"] for e in result["decisions"] if e["flagged"]], [1454, 1455])
        self.assertEqual(result, json.loads((self.out/"replay-audit.json").read_bytes()))
        for seed in range(1421, 1485):
            origin = self.a if seed in (1454, 1455) else self.original
            for ext in ("exr", "json", "receipt"):
                name = f"cycles-1024-{seed}.{ext}"
                self.assertEqual((self.out/name).read_bytes(), (origin/name).read_bytes())
        self.assertEqual(before, {p: replay.file_hash(p) for p in self.original.iterdir()})
        replay.verify_reference(self.out, 32)
        with self.assertRaisesRegex(ValueError, "fresh"):
            self.audit()

    def test_no_selection_if_control_or_agreement_fails(self):
        self.capture(self.a, 1453, 100.01)
        self.rejected("Control")
        self.capture(self.a, 1453)
        self.capture(self.b, 1454, 100.01)
        self.rejected("Replay rule")
        self.capture(self.a, 1454, 108)
        self.capture(self.b, 1454, 108)
        self.rejected("Replay rule")

    def test_incomplete_changed_or_copied_data(self):
        (self.original/"cycles-1024-1484.receipt").unlink()
        self.rejected("Incomplete")
        self.capture(self.original, 1484)
        (self.a/"cycles-1024-1454.json").write_text("{}")
        self.rejected("Receipt")
        self.capture(self.a, 1454)
        for ext in ("exr", "json", "receipt"):
            name = f"cycles-1024-1454.{ext}"
            copyfile(self.a/name, self.b/name)
        self.rejected("Repeated capture")

    def test_report_and_image_still_checked_with_matching_receipt(self):
        self.capture(self.original, 1422, width=4)
        self.rejected("Invalid batch report")
        self.capture(self.original, 1422, alpha=0)
        self.rejected("Invalid studio frame")
        (self.b/"Solstice.json").write_text("changed")
        self.rejected("Changed Solstice")

    def test_reject_wrong_blender_or_stale_driver(self):
        self.blender.write_text("changed")
        self.rejected("Unpinned")
        self.blender.write_text("test binary")
        with patch.object(replay, "DRIVER", self.blender):
            self.rejected("Unpinned")

    def test_reject_unconverged_correction(self):
        for seed in range(1460, 1485, 2):
            self.capture(self.original, seed, 102)
        self.rejected("did not converge")


if __name__ == "__main__":
    unittest.main()
