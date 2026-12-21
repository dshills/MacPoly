"""Non-Xcode controls for product and acceptance evidence. Run with python3 -m unittest Scripts.test_build_evidence."""
import json
import plistlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from Scripts.build_identity import ROOT, configured_version, product_identity, swift_source, digest
from Scripts.gate_evidence import record_cases, supplemental_report
from Scripts.reliability import examine, METHOD


class EvidenceTests(unittest.TestCase):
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
