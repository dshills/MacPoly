"""Scheme and preflight checks without building. Run python3 -m unittest Scripts.test_focused_cpu."""
import fcntl
import os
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
METAL = "MacPoly-Focused-MetalTests"
BUILD_METAL = "--build-metal-tests"
BUNDLES = {"PolyCoreTests", "PolyGeometryTests", "PolyEvaluationTests", "PolyStorageTests", "PolyExchangeTests"}


class FocusedCPUTests(unittest.TestCase):
    def test_shared_schemes(self):
        for name, bundles in [(CORE, {"PolyCoreTests"}), (FULL, BUNDLES), (METAL, {"PolyMetalTests"})]:
            scheme = ET.parse(ROOT / SCHEMES / f"{name}.xcscheme")
            self.assertEqual(scheme.find("TestAction").get("buildConfiguration"), "Debug")
            tests = scheme.findall("TestAction/Testables/TestableReference[@skipped='NO']/BuildableReference")
            self.assertCountEqual([ref.get("BlueprintName") for ref in tests], bundles)
            if name in (CORE, METAL):
                targets = scheme.findall("BuildAction/BuildActionEntries/BuildActionEntry/BuildableReference")
                expected = ["PolyCore", "PolyGeometry"]
                if name == METAL:
                    expected += ["PolyEvaluation", "PolyMetal"]
                    self.assertEqual(tests[0].get("BuildableName"), "PolyMetalTests.xctest")
                self.assertCountEqual([ref.get("BlueprintName") for ref in targets], expected)

    def test_help_and_cpu_allowlist(self):
        runner = ROOT / "Scripts/focused_cpu.sh"
        help_text = subprocess.check_output([runner, "--help"], text=True)
        self.assertIn(BUILD_METAL, help_text)
        self.assertIn(METAL, help_text)
        self.assertIn("runs no tests or app", help_text)
        bundles = subprocess.check_output([runner, "--list-bundles"], text=True)
        self.assertCountEqual(bundles.splitlines(), BUNDLES)

    def test_preflight_routes_and_locks(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "Scripts").mkdir()
            runner = shutil.copy(ROOT / "Scripts/focused_cpu.sh", root / "Scripts")

            def check(selector, status, diagnostic, *extra):
                result = subprocess.run([runner, "--jobs", "2", selector, *extra], text=True, capture_output=True)
                self.assertEqual(result.returncode, status, result.stderr)
                self.assertIn(diagnostic, result.stderr)

            # A missing scheme must identify the selected path, even for a method selector.
            for bundle in BUNDLES:
                name = CORE if bundle == "PolyCoreTests" else FULL
                for suffix in (".Example", ".Example/testOne"):
                    check(bundle + suffix, 1, f"/{name}.xcscheme")
            check("PolyCoreTests.Example/testOne/extra", 2, "Invalid test selector")
            check("PolyMetalTests.Example", 2, "Unknown or non-CPU test bundle")
            check("PolyMetalTests.Example/testOne", 2, "Unknown or non-CPU test bundle")
            check(BUILD_METAL, 1, f"/{METAL}.xcscheme")
            check(BUILD_METAL, 2, "cannot be combined", "PolyCoreTests.Example")
            check("PolyCoreTests.Example", 2, "cannot be combined", BUILD_METAL)
            check(BUILD_METAL, 2, "cannot be combined", "--", "PolyMetalTests.Example")
            check(BUILD_METAL, 2, "only be specified once", BUILD_METAL)
            check(BUILD_METAL, 2, "positive integer", "--jobs=0")

            (root / SCHEMES).mkdir(parents=True)
            for name in (CORE, FULL, METAL):
                shutil.copy(ROOT / SCHEMES / f"{name}.xcscheme", root / SCHEMES)
            (root / ".build").mkdir()
            with (root / ".build/FocusedDerivedData.lock").open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                for bundle in ("PolyCoreTests", "PolyEvaluationTests"):
                    check(bundle + ".Example", 1, "Another Scripts/focused_cpu.sh run is active")
                check(BUILD_METAL, 1, "Another Scripts/focused_cpu.sh run is active")

    def test_metal_only_builds_under_the_focused_lock(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder).resolve()
            (root / "Scripts").mkdir()
            runner = shutil.copy(ROOT / "Scripts/focused_cpu.sh", root / "Scripts")
            (root / SCHEMES).mkdir(parents=True)
            shutil.copy(ROOT / SCHEMES / f"{METAL}.xcscheme", root / SCHEMES)
            build = root / ".build"
            derived = build / "FocusedDerivedData"
            bundle = derived / "Build/Products/Debug/PolyMetalTests.xctest"
            # Stand-ins record every invocation, including any accidental test launch.
            for tool in ("xcodebuild", "xcrun"):
                stub = root / tool
                stub.write_text(r"""#!/usr/bin/env python3
import fcntl, os, sys
from pathlib import Path
with Path("calls").open("a") as log:
    print(Path(sys.argv[0]).name, *sys.argv[1:], sep="\n", file=log)
with Path(".build/FocusedDerivedData.lock").open() as lock:
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        sys.exit(int(os.environ["BUILD_STATUS"]))
    sys.exit("Build started without the focused lock")
""")
                stub.chmod(0o755)
            expected = ["xcodebuild", "build-for-testing", "-project", str(root / "MacPoly.xcodeproj"),
                        "-scheme", METAL, "-configuration", "Debug", "-derivedDataPath", str(derived),
                        "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "-jobs", "2"]
            for status, exit_code, message in [(0, 1, "Built test bundle not found"),
                                               (65, 65, "build-for-testing failed"), (0, 0, "No tests or app")]:
                if status == 65:
                    bundle.mkdir(parents=True)  # A stale product must not hide a failed build.
                env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"], BUILD_STATUS=str(status))
                result = subprocess.run([runner, BUILD_METAL, "--jobs", "2"], env=env, text=True, capture_output=True)
                self.assertEqual(result.returncode, exit_code, result.stderr)
                self.assertIn(message, result.stdout + result.stderr)
                self.assertEqual((root / "calls").read_text().splitlines(), expected)
                (root / "calls").unlink()
                with (build / "FocusedDerivedData.lock").open() as lock:
                    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            self.assertFalse(list((build / "FocusedLogs").rglob("xctest-*.log")))
