"""Run with python3 -m unittest discover -s Scripts/Parity -p fixtures_test.py."""
import json
import math
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

import fixtures


class FixtureTests(unittest.TestCase):
    def test_analytic_motion(self):
        ref = fixtures.references()["motion"]
        for f, xyz in ref["frameTipXYZ"].items():
            for orbit in (True, False):
                sample = fixtures.motion(int(f), orbit)
                self.assertLess(math.dist(sample["Tip"], xyz), 1e-9)
                expected = ref["frameOrbitXYZ"][f] if orbit else ref["staticTowerXYZ"]
                self.assertLess(math.dist(sample["Tower"], expected), 1e-9)
                self.assertAlmostEqual(math.hypot(*sample["RotorXYZW"]), 1)

    def test_reproducible_packages(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "a"
            self.assertEqual(fixtures.generate(out), fixtures.generate(Path(tmp) / "b"))
            with self.assertRaises(ValueError):
                fixtures.generate(out)
            for name in ["Windmill", "Orbit"]:
                package = out / (name + ".macpoly")
                doc = json.loads((package / "manifest.json").read_text())
                for entry in doc["inventory"]:
                    target = package / entry["path"]
                    self.assertEqual(fixtures.digest(target), entry["sha256"])
                    self.assertEqual(target.stat().st_size, entry["bytes"])
                scene = json.loads((package / "scene.json").read_text())
                tower, = [o for o in scene["objects"] if o["name"] == "Tower"]
                if name == "Orbit":
                    self.assertEqual(tower["constraints"], [fixtures.recipes()["cases"]["orbit"]["constraint"]])
                else:
                    self.assertFalse(tower.get("constraints"))
            self.assertEqual(fixtures.digest(out / "references.json"),
                             fixtures.digest(fixtures.RECIPES / "reference-v1.json"))

    @unittest.skipUnless(os.getenv("MACPOLY_FIXTURE_CLI"), "set MACPOLY_FIXTURE_CLI to validate both packages")
    def test_package_reader(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            fixtures.generate(out)
            for name in ["Windmill", "Orbit"]:
                command = [os.environ["MACPOLY_FIXTURE_CLI"], "validate", out / (name + ".macpoly"), "--json"]
                report = json.loads(subprocess.check_output(command))
                self.assertTrue(report["result"]["valid"])
                self.assertTrue(report["result"]["evaluationPassed"])


if __name__ == "__main__":
    unittest.main()
