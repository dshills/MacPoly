"""Scheme and preflight checks without building. Run python3 -m unittest Scripts.test_focused_cpu."""
import fcntl
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]
SCHEMES = Path("MacPoly.xcodeproj/xcshareddata/xcschemes")
CORE = "MacPoly-Focused-CoreTests"
FULL = "MacPoly-Focused"
BUNDLES = {"PolyCoreTests", "PolyGeometryTests", "PolyEvaluationTests", "PolyStorageTests", "PolyExchangeTests"}


class FocusedCPUTests(unittest.TestCase):
    def test_shared_schemes(self):
        for name, bundles in [(CORE, {"PolyCoreTests"}), (FULL, BUNDLES)]:
            scheme = ET.parse(ROOT / SCHEMES / f"{name}.xcscheme")
            self.assertEqual(scheme.find("TestAction").get("buildConfiguration"), "Debug")
            tests = scheme.findall("TestAction/Testables/TestableReference[@skipped='NO']/BuildableReference")
            self.assertCountEqual([ref.get("BlueprintName") for ref in tests], bundles)
            if name == CORE:
                targets = scheme.findall("BuildAction/BuildActionEntries/BuildActionEntry/BuildableReference")
                self.assertCountEqual([ref.get("BlueprintName") for ref in targets], ["PolyCore", "PolyGeometry"])

    def test_preflight_routes_and_locks(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "Scripts").mkdir()
            runner = shutil.copy(ROOT / "Scripts/focused_cpu.sh", root / "Scripts")

            def check(selector, status, diagnostic):
                result = subprocess.run([runner, "--jobs", "2", selector], text=True, capture_output=True)
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertIn(diagnostic, result.stderr)

            # A missing scheme must identify the selected path, even for a method selector.
            for bundle in BUNDLES:
                name = CORE if bundle == "PolyCoreTests" else FULL
                for suffix in (".Example", ".Example/testOne"):
                    check(bundle + suffix, 1, f"/{name}.xcscheme")
            check("PolyCoreTests.Example/testOne/extra", 2, "Invalid test selector")
            check("PolyMetalTests.Example", 2, "Unknown or non-CPU test bundle")

            (root / SCHEMES).mkdir(parents=True)
            for name in (CORE, FULL):
                shutil.copy(ROOT / SCHEMES / f"{name}.xcscheme", root / SCHEMES)
            (root / ".build").mkdir()
            with (root / ".build/FocusedDerivedData.lock").open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                for bundle in ("PolyCoreTests", "PolyEvaluationTests"):
                    check(bundle + ".Example", 1, "Another Scripts/focused_cpu.sh run is active")
