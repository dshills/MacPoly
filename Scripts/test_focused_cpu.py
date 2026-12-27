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
BASE = {"PolyGeometry", "PolyCore", "PolyAutomation"}
LIBRARIES = {
    "PolyGeometryTests": {"PolyGeometry", "PolyCore"},
    "PolyCoreTests": BASE,
    "PolyStorageTests": BASE | {"PolyStorage"},
    "PolyEvaluationTests": BASE | {"PolyStorage", "PolyEvaluation"},
    "PolyExchangeTests": BASE | {"PolyStorage", "PolyEvaluation", "PolyExchange"},
}
BUNDLES = set(LIBRARIES)
NARROW = {bundle: "MacPoly-Focused-" + bundle.removeprefix("Poly") for bundle in BUNDLES}


class FocusedCPUTests(unittest.TestCase):
    def test_shared_schemes(self):
        schemes = [(FULL, BUNDLES, LIBRARIES["PolyExchangeTests"]),
                   (METAL, {"PolyMetalTests"}, BASE | {"PolyEvaluation", "PolyMetal"})]
        schemes.extend((NARROW[bundle], {bundle}, libs) for bundle, libs in LIBRARIES.items())
        for name, bundles, libraries in schemes:
            with self.subTest(scheme=name):
                scheme = ET.parse(ROOT / SCHEMES / f"{name}.xcscheme")
                self.assertEqual(scheme.find("TestAction").get("buildConfiguration"), "Debug")
                tests = scheme.findall("TestAction/Testables/TestableReference")
                self.assertTrue(all(test.get("skipped") == "NO" for test in tests))
                refs = [test.find("BuildableReference") for test in tests]
                self.assertCountEqual([ref.get("BlueprintName") for ref in refs], bundles)
                self.assertCountEqual([ref.get("BuildableName") for ref in refs], [b + ".xctest" for b in bundles])
                targets = scheme.findall("BuildAction/BuildActionEntries/BuildActionEntry/BuildableReference")
                self.assertCountEqual([ref.get("BlueprintName") for ref in targets], libraries)

    def test_help_and_cpu_allowlist(self):
        runner = ROOT / "Scripts/focused_cpu.sh"
        help_text = subprocess.check_output([runner, "--help"], text=True)
        self.assertIn("--narrow", help_text)
        self.assertIn("may be stale", help_text)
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
                    check("--narrow", 1, f"/{NARROW[bundle]}.xcscheme", bundle + suffix)
            check("--narrow", 2, "Missing required selector")
            check("--narrow", 2, "only be specified once", "--narrow", "PolyStorageTests.Example")
            check("--narrow", 2, "Unknown or non-CPU test bundle", "PolyMetalTests.Example")
            check("--narrow", 2, "cannot be combined", BUILD_METAL)
            check(BUILD_METAL, 2, "cannot be combined", "--narrow")
            check("--narrow", 2, "Invalid test selector", "PolyExchangeTests.Example/testOne/extra")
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
            for name in (FULL, METAL, *NARROW.values()):
                shutil.copy(ROOT / SCHEMES / f"{name}.xcscheme", root / SCHEMES)
            (root / ".build").mkdir()
            with (root / ".build/FocusedDerivedData.lock").open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX)
                for bundle in ("PolyCoreTests", "PolyEvaluationTests"):
                    check(bundle + ".Example", 1, "Another Scripts/focused_cpu.sh run is active")
                for bundle in BUNDLES:
                    check("--narrow", 1, "Another Scripts/focused_cpu.sh run is active", bundle + ".Example")
                check(BUILD_METAL, 1, "Another Scripts/focused_cpu.sh run is active")

    def runner_with_stubs(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name).resolve()
        (root / "Scripts").mkdir()
        runner = shutil.copy(ROOT / "Scripts/focused_cpu.sh", root / "Scripts")
        (root / SCHEMES).mkdir(parents=True)
        for name in (FULL, METAL, *NARROW.values()):
            shutil.copy(ROOT / SCHEMES / f"{name}.xcscheme", root / SCHEMES)
        build = root / ".build"
        derived = build / "FocusedDerivedData"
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
        pass
    else:
        sys.exit("Command started without the focused lock")
if Path(sys.argv[0]).name == "xcodebuild":
    sys.exit(int(os.environ["BUILD_STATUS"]))
print("Test Case 'Example.testOne' passed")
print("Executed 1 test, with 0 failures")
""")
            stub.chmod(0o755)

        def invoke(scheme, args, status=0, test_args=()):
            env = dict(os.environ, PATH=str(root) + os.pathsep + os.environ["PATH"], BUILD_STATUS=str(status))
            result = subprocess.run([runner, *args, "--jobs", "2"], env=env, text=True, capture_output=True)
            expected = ["xcodebuild", "build-for-testing", "-project", str(root / "MacPoly.xcodeproj"),
                        "-scheme", scheme, "-configuration", "Debug", "-derivedDataPath", str(derived),
                        "ARCHS=arm64", "ONLY_ACTIVE_ARCH=YES", "-jobs", "2", *test_args]
            self.assertEqual((root / "calls").read_text().splitlines(), expected)
            (root / "calls").unlink()
            with (build / "FocusedDerivedData.lock").open() as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            return result

        return build, derived / "Build/Products/Debug", invoke

    def test_narrow_rebuilds_before_running_and_switches_back(self):
        _, products, invoke = self.runner_with_stubs()
        bundle = products / "PolyStorageTests.xctest"
        selector = "PolyStorageTests.Example/testOne"
        args = ["--narrow", selector]
        missing = invoke(NARROW["PolyStorageTests"], args)
        self.assertEqual(missing.returncode, 1)
        self.assertIn("Built test bundle not found", missing.stderr)
        bundle.mkdir(parents=True)
        failed = invoke(NARROW["PolyStorageTests"], args, status=65)
        self.assertEqual(failed.returncode, 65)  # Never run a stale bundle after a failed build.
        for options, scheme in [(args, NARROW["PolyStorageTests"]), ([selector], FULL)]:
            result = invoke(scheme, options, test_args=["xcrun", "xctest", "-XCTest", selector, str(bundle)])
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual("may be stale" in result.stdout, scheme != FULL)

    def test_metal_only_builds_under_the_focused_lock(self):
        build, products, invoke = self.runner_with_stubs()
        bundle = products / "PolyMetalTests.xctest"
        for status, exit_code, message in [(0, 1, "Built test bundle not found"),
                                           (65, 65, "build-for-testing failed"), (0, 0, "No tests or app")]:
            if status == 65:
                bundle.mkdir(parents=True)  # A stale product must not hide a failed build.
            result = invoke(METAL, [BUILD_METAL], status)
            self.assertEqual(result.returncode, exit_code, result.stderr)
            self.assertIn(message, result.stdout + result.stderr)
        self.assertFalse(list((build / "FocusedLogs").rglob("xctest-*.log")))
