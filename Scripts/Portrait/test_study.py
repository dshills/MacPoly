"""Offline checks of the authoring tool. Run after 'bash Scripts/Portrait/study.sh build'."""
from pathlib import Path
import json
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


def study(*args, failure=False):
    run = subprocess.run(["bash", "Scripts/Portrait/study.sh", *args], cwd=ROOT,
                         text=True, capture_output=True)
    if (run.returncode != 0) != failure:
        raise AssertionError(f"{args} {run.stdout} {run.stderr}")
    return run.stderr


class PortraitTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(dir=ROOT / ".build")
        self.addCleanup(self.temp.cleanup)
        self.out = Path(self.temp.name) / "Study"

    def test_reopen_and_refuse_overwrite(self):
        study("synthetic", self.out)
        study("verify", self.out)
        package = self.out / "Clay.macpoly"
        scene = json.loads((package / "scene.json").read_text())
        objects = {o["name"]: o for o in scene["objects"]}
        self.assertEqual(scene["activeCameraID"], objects["ThreeQuarter"]["id"])
        self.assertEqual({k for k, v in objects.items() if v["kind"] == "camera"},
                         {"Front", "ThreeQuarter", "Profile"})
        self.assertEqual({k for k, v in objects.items() if v["kind"] == "light"}, {"Key", "Fill", "Rim"})
        self.assertEqual(scene["environment"]["exposureStops"], -0.85)
        settings = json.loads((package / "render.json").read_text())
        self.assertEqual((settings["width"], settings["height"]), (800, 1000))
        self.assertFalse(settings["realistic"]["denoise"])
        self.assertEqual(settings["realistic"]["fStop"], 0)
        before = (package / "manifest.json").read_bytes()
        study("synthetic", self.out, failure=True)
        self.assertEqual(before, (package / "manifest.json").read_bytes())

    def test_missing_embedded_map(self):
        study("synthetic", self.out)
        image, = (self.out / "Checker.macpoly" / "images").iterdir()
        image.rename(self.out / "removed.png")
        study("verify", self.out, failure=True)

    def test_wrong_archive_does_not_create_output(self):
        message = study("scan", self.out, Path(__file__).resolve(), failure=True)
        self.assertIn("Unexpected scan archive", message)
        self.assertFalse(self.out.exists())


if __name__ == "__main__":
    unittest.main()
