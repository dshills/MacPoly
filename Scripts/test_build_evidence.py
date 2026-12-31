"""Non-Xcode controls for product and acceptance evidence. Run with python3 -m unittest Scripts.test_build_evidence."""
import json
import plistlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from Scripts.build_identity import ROOT, configured_version, product_identity, swift_source, digest
from Scripts.gate_evidence import bundle_summary, record_cases, supplemental_report
from Scripts.reliability import examine, METHOD


class EvidenceTests(unittest.TestCase):
    def test_skips_do_not_hide_the_bundle_failure_or_select_a_smaller_suite(self):
        log = ("Test Suite 'LastClass' passed at 16:28.\n"
               "\t Executed 3 tests, with 0 failures (0 unexpected)\n"
               "Test Suite 'PolyExchangeTests.xctest' failed at 16:28.\n"
               "\t Executed 906 tests, with 6 tests skipped and 1 failure (0 unexpected)\n"
               "Test Suite 'All tests' failed at 16:28.\n"
               "\t Executed 906 tests, with 6 tests skipped and 1 failure (0 unexpected)\n")
        for code in (0, 1):
            self.assertEqual(bundle_summary("PolyExchangeTests", log, code),
                             dict(executed=906, skipped=6, failed=1, status="fail", exitCode=code))

    def test_xctest_counts_with_and_without_skips(self):
        header = "Test Suite 'Core.xctest' passed at 16:28.\n"
        for body, total, skips in (("1 test, with 0 failures", 1, 0),
                                   ("2 tests, with 1 test skipped and 0 failures", 2, 1),
                                   ("1596 tests, with 3 tests skipped and 0 failures", 1596, 3)):
            log = header + "\t Executed " + body + " (0 unexpected)\n"
            self.assertEqual(bundle_summary("Core", log, 0),
                             dict(executed=total, skipped=skips, failed=0, status="pass", exitCode=0))
            self.assertEqual(bundle_summary("Core", log, 1)["status"], "fail")

    def test_incomplete_ambiguous_and_empty_runs_cannot_pass(self):
        header = "Test Suite 'Core.xctest' passed at 16:28.\n"
        log = header + "Executed 1 test, with 0 failures\n"
        for bad in (header, log + log, log.replace("Core", "Other"), log.replace("passed", "failed"),
                    header + "Executed 0 tests, with 0 failures\n",
                    header + "Executed 1 test, with 1 test skipped and 0 failures\n"):
            self.assertEqual(bundle_summary("Core", bad, 0)["status"], "fail")

    def test_reliability_requires_a_real_workload_and_zero_leaks(self):
        run = f"Test Case '-[Tests {METHOD}]' passed\nExecuted 1 test, with 0 failures\n"
        summary = "Process 12: 0 leaks for 0 total leaked bytes.\n"
        examine(run + summary, False)
        examine(run, True)
        for bad in (summary, run, run + summary * 2, run + "Process 12: 1 leak for 16 total leaked bytes."):
            with self.assertRaises(ValueError):
                examine(bad, False)
        with self.assertRaises(ValueError):
            examine(run + "ERROR: AddressSanitizer", True)

    def setUp(self):
        folder = tempfile.TemporaryDirectory(prefix="macpoly-evidence-")
        self.addCleanup(folder.cleanup)
        self.base = Path(folder.name)
        (self.base / "logs").mkdir()

    def test_product_config_matches_generated_swift(self):
        self.assertEqual((ROOT / "Sources/PolyCore/PolyCoreBootstrap.swift").read_text(),
                         swift_source(configured_version()))

    def test_reject_stale_helper_before_launching(self):
        identity = configured_version()
        contents = self.base / "MacPoly.app/Contents"
        (contents / "MacOS").mkdir(parents=True)
        (contents / "Helpers").mkdir()
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleShortVersionString": identity["productVersion"],
            "CFBundleVersion": identity["productBuild"],
        }))
        (contents / "MacOS/MacPoly").write_bytes(b"app")
        (self.base / "macpoly").write_bytes(b"cli")
        (contents / "Helpers/macpoly").write_bytes(b"stale")
        with patch("Scripts.build_identity.check_cli") as launch:
            with self.assertRaisesRegex(ValueError, "Embedded CLI digest"):
                product_identity(self.base)
            launch.assert_not_called()

    def test_worker_required_and_hashed_in_product_identity(self):
        version = configured_version()
        contents = self.base / "MacPoly.app/Contents"
        (contents / "MacOS").mkdir(parents=True)
        (contents / "Helpers").mkdir()
        (contents / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleShortVersionString": version["productVersion"],
            "CFBundleVersion": version["productBuild"],
        }))
        (contents / "MacOS/MacPoly").write_bytes(b"app")
        (self.base / "macpoly").write_bytes(b"cli")
        (contents / "Helpers/macpoly").write_bytes(b"cli")
        worker = contents / "Helpers/macpoly-extension-worker"
        with patch("Scripts.build_identity.check_cli") as launch:
            with self.assertRaisesRegex(ValueError, "Missing or linked extension worker"):
                product_identity(self.base)
            launch.assert_not_called()
            worker.write_bytes(b"worker")
            with patch("Scripts.build_identity.check_worker") as verify:
                hashes = product_identity(self.base)["executableDigestsSHA256"]
                verify.assert_called_once_with(worker)
            self.assertEqual(set(hashes), {"app", "cli", "helper", "worker"})
            self.assertEqual(hashes["worker"], digest(worker))

    def test_skipped_or_missing_test_never_inherits_bundle_pass(self):
        suite = {"gate": "unit", "bundles": [{"bundle": "PolyGeometryTests", "status": "pass"}]}
        log = self.base / "logs/unit-PolyGeometryTests.log"
        for outcome, expected in [("skipped", "unverified"), ("failed", "fail"), ("passed", "pass")]:
            log.write_text(f"Test Case '-[PolyGeometryTests testT06CoreMeshAndValidation]' {outcome}.\n")
            rows = [dict(testID=t, result="pass", notes="") for t in ("T06", "T07", "T04")]
            record_cases(rows, self.base, [suite], {"ui": "pass"})
            self.assertEqual(rows[0]["result"], expected)
            self.assertEqual(rows[1]["result"], "unverified")
            self.assertEqual(rows[2]["supplemental"]["physicalInput"], "unverified")

    def test_reject_changed_supplemental_evidence(self):
        log = self.base / "logs/ui-test.log"
        log.write_text("ui run")
        source = {"inputDigestSHA256": "current"}
        report = self.base / "ui.json"
        report.write_text(json.dumps(dict(source, gate="ui", status="pass", logDigestSHA256=digest(log))))
        self.assertEqual(supplemental_report(report, source)["status"], "pass")
        self.assertEqual(supplemental_report(report, {"inputDigestSHA256": "different"})["status"], "unverified")
        log.write_text("changed")
        self.assertEqual(supplemental_report(report, source)["status"], "unverified")
