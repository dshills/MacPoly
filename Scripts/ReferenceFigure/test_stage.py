"""Restaging operates on a copy and never rebuilds the fitted character."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import stage


class Staging(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.source = self.root/"Alice Rig.macpoly"
        self.source.mkdir()
        self.out = self.root/"Garden"
        self.report = self.root/"Measurements.json"

    def test_reopens_existing_rig_without_rebuilding_or_overwriting_it(self):
        scene = Mock()
        self.report.write_text(json.dumps({"fit": {"balance": .032}}))
        with patch.object(stage.alice.garden, "materials"), patch.object(stage.alice.dusk, "stage"), \
             patch.object(stage.alice.dusk, "light"):
            stage.restage(scene, self.source, self.out, True)
        calls = scene.tool.call_args_list
        self.assertEqual(calls[0].args[0], "scene_open")
        self.assertEqual(calls[0].kwargs["path"], str(self.source))
        self.assertFalse(any(c.args[0] in ("scene_new", "character_add", "rig_animate") for c in calls))
        saves = [c.kwargs["path"] for c in calls if c.args[0] == "scene_save"]
        self.assertEqual(saves, [str(self.out/"Alice.macpoly")])
        portrait = next(c for c in calls if c.kwargs.get("name") == "Portrait")
        self.assertAlmostEqual(portrait.kwargs["target"][0], .02)
        frames = [c.kwargs for c in calls if c.args[0] == "render_frame"]
        self.assertEqual([c["camera"] for c in frames], ["Garden", "Portrait", "March", "Duel"])
        self.assertEqual(sum(c.args[0] == "render_movie" for c in calls), 2)

    def test_invalid_inputs_leave_no_output(self):
        scene = Mock()
        with self.assertRaises(ValueError):
            stage.restage(scene, self.source, self.source/"Study", False)
        with self.assertRaises(ValueError):
            stage.restage(scene, self.root, self.out, False)
        self.assertFalse(self.out.exists())
        self.out.mkdir()
        with self.assertRaises(FileExistsError):
            stage.restage(scene, self.source, self.out, False)
        scene.tool.assert_not_called()

    def test_missing_framing_uses_center_and_invalid_framing_fails(self):
        self.assertEqual(stage.frame_shift(self.source), 0)
        for offset in (-1, "0.01", float("nan")):
            self.report.write_text(json.dumps({"fit": {"balance": offset}}))
            with self.assertRaises(ValueError):
                stage.frame_shift(self.source)
