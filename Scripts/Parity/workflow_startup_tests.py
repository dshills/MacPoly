"""Negative controls for paired startup captures. Use small decoded RGBA fixtures."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from workflow_startup import analyze


class Startup(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.reference, *self.runs = [Path(folder.name) / name for name in ("reference", "before", "after")]
        self.scenes = ("CinematicWatchMacro", "Hypercar")
        self.image = bytes(range(8))
        anchors = {}
        for scene in self.scenes:
            anchors[scene] = dict(scene=scene, samples=[dict(action="open")],
                                  rgba=[hashlib.sha256(self.image).hexdigest()])
            for root in [self.reference, *self.runs]:
                dest = root / scene
                dest.mkdir(parents=True)
                (dest / "open.png").write_bytes(self.image)
        (self.reference / "replay.json").write_text(json.dumps(anchors))
        self.populate()

    def populate(self, legacy=()):
        for run in self.runs:
            for name in self.scenes:
                folder = run / name
                data = dict(scene=name, shaderPreparation=True, rasterReadyAtPanel=False,
                            untilPanel=1, draft=0.4, ready=2, largestDraftPollGap=0.02)
                draft = folder / "draft.png"
                if name in legacy:
                    draft.unlink(missing_ok=True)
                else:
                    data.update(editorInit=0.2, packageRead=0.5)
                    draft.write_bytes(self.image)
                (folder / "startup.json").write_text(json.dumps(data))

    def compare(self):
        with patch("workflow_startup.decode", lambda data: data), \
             patch("workflow_startup.decode_draft", lambda path, w, h: path.read_bytes()):
            return analyze(self.reference, self.runs, self.scenes)

    def test_complete_or_legacy_only(self):
        self.assertTrue(self.compare()["exact"])
        self.populate(legacy=self.scenes[:1])
        with self.assertRaisesRegex(ValueError, "Mixed draft coverage"):
            self.compare()
        self.populate(legacy=self.scenes)
        report = self.compare()
        self.assertTrue(report["exact"])
        self.assertFalse(any(p["draftsChecked"] for p in report["projects"].values()))

    def test_distinguish_offscreen_and_legacy_viewport_observations(self):
        self.assertEqual(self.compare()["rasterScope"], "legacyViewport")
        for run in self.runs:
            for scene in self.scenes:
                path = run / scene / "startup.json"
                data = json.loads(path.read_bytes())
                data.update(rasterScope="offscreen", rasterReadyAtPanel=True, firstRasterObservation=0)
                path.write_text(json.dumps(data))
            if run == self.runs[0]:
                with self.assertRaisesRegex(ValueError, "Mixed raster readiness"):
                    self.compare()
        report = self.compare()
        self.assertEqual(report["rasterScope"], "offscreen")
        self.assertEqual(report["rasterReadyAtPanel"], 4)
        data["rasterScope"] = "unknown"
        path.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, "Unknown raster scope"):
            self.compare()

    def test_missing_setup_times(self):
        path = self.runs[1] / self.scenes[0] / "startup.json"
        raw = json.loads(path.read_bytes())
        del raw["editorInit"]
        path.write_text(json.dumps(raw))
        with self.assertRaisesRegex(ValueError, "Invalid setup times"):
            self.compare()
        del raw["packageRead"]
        path.write_text(json.dumps(raw))
        with self.assertRaisesRegex(ValueError, "Mixed setup timing"):
            self.compare()

    def test_frame_and_verification_must_fit_setup(self):
        path = self.runs[0] / self.scenes[0] / "startup.json"
        record = json.loads(path.read_bytes())
        for changes in (dict(frameSelection=0), dict(frameSelection=0.3, verificationHash=0.2)):
            path.write_text(json.dumps(dict(record, **changes)))
            with self.assertRaisesRegex(ValueError, "Invalid frame or hash"):
                self.compare()
        path.write_text(json.dumps(dict(record, frameSelection=0.1, verificationHash=0.1)))
        with self.assertRaisesRegex(ValueError, "Mixed frame timing"):
            self.compare()

    def test_draft_is_independent_of_refinement(self):
        draft = self.runs[1] / self.scenes[0] / "draft.png"
        draft.write_bytes(self.image[::-1])
        self.assertFalse(self.compare()["exact"])
        draft.unlink()
        with self.assertRaises(FileNotFoundError):
            self.compare()


if __name__ == "__main__":
    unittest.main()
