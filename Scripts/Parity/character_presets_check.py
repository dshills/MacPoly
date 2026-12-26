"""Exercise the live local MCP catalog and save presets to disposable projects."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

script = Path(__file__).resolve().parents[1] / "character_presets.py"


class PresetChecks(unittest.TestCase):
    def run_script(self, *args, ok=True):
        result = subprocess.run([sys.executable, str(script), *args], text=True,
                                capture_output=True, timeout=300)
        self.assertEqual(result.returncode == 0, ok, result.stderr[-500:])
        return result.stdout

    def test_walk(self):
        self.assertIn("make a tall figure walk", self.run_script())
        steps = json.loads(self.run_script("tall figure"))
        self.assertEqual(steps[0][1]["style"], "natural")
        self.assertEqual(steps[0][1]["build"], "tall")
        self.assertEqual(steps[0][1]["moves"], ["walk"])

    def test_face(self):
        steps = json.loads(self.run_script("give Alex a gentle face"))
        self.assertEqual(steps[0][1]["faceStyle"], "anime")
        self.assertEqual(steps[1], ["character_face", {"character": "Alex", "preset": "gentle"}])

    def test_no_accidental_save(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "Check.macpoly"
            self.run_script("walk", "--save", path, ok=False)
            self.assertFalse(path.exists())
            path.write_text("keep me")
            self.run_script("tall", "--save", path, ok=False)
            self.assertEqual(path.read_text(), "keep me")

    def test_motion(self):
        with tempfile.TemporaryDirectory() as temp:
            for phrase in ["tall", "gentle", "horse"]:
                with self.subTest(phrase=phrase):
                    path = Path(temp) / (phrase + ".macpoly")
                    reply = self.run_script(phrase, "--save", path)
                    self.assertIn('"ok": true', reply)
                    self.assertTrue((path / "manifest.json").is_file())


if __name__ == "__main__":
    unittest.main()
