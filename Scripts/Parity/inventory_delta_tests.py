"""Tests for the overlay. No Blender or saved factory snapshot required."""
from copy import deepcopy
from pathlib import Path
import tempfile
import unittest

import inventory_delta as inv


class InventoryDeltaTests(unittest.TestCase):
    def setUp(self):
        self.key = "modifier:MIRROR"
        self.other = "modifier:ARRAY"
        self.review = inv.read_review()
        self.cat = {"tests": inv.catalogue.assignments(), "reference": "example", "rows": {
            self.key: {"state": "candidate"}, self.other: {"state": "unreviewed"}}}
        self.ref = {"entries": {self.key: {"label": "Mirror"}, self.other: {"label": "Array"}},
                    "version": "test", "build": "fixture"}

    def small(self):
        return inv.reconcile(self.ref, self.cat, {"rows": {self.key: self.review["rows"][self.key]}})

    def testEveryLocatorAndReferenceSubset(self):
        rows = self.review["rows"]
        cat = {**self.cat, "rows": dict.fromkeys(rows)}
        cache = {}
        self.assertEqual(inv.catalogue.digest(self.review), (inv.FIXTURE / "review.sha256").read_text().strip())
        for key, fields in rows.items():
            with self.subTest(key=key):
                item, evidence = inv.proposal(key, fields, cat, cache)
                self.assertIn(item["state"], {"candidate", "gap"})
                self.assertEqual(evidence[0]["kind"], "implementation")
                self.assertIn(evidence[1]["kind"], {"test", "probe", "scope"})
        p00 = inv.catalogue.load(inv.catalogue.FIXTURES / "review.json")
        old = set(p00["cases"]) | set(p00["commands"])
        old.update("editor:" + e for e in p00["editors"])
        old.update("operator:" + op for op in p00["fileMenu"])
        self.assertFalse(old - set(rows))
        self.assertFalse({f"Q{n:02}" for n in range(3, 33)} - {v[0] for v in rows.values()})

    def testFollowupOnlyRevisitsIndividualGapsAndResolvesTests(self):
        before = deepcopy(self.review)
        followup = inv.read_review(inv.catalogue.FIXTURES / "followup.json")
        combined = inv.overlay(self.review, followup)
        rows = combined["rows"]
        self.assertEqual(self.review, before)
        self.assertEqual(set(rows), set(before["rows"]))
        self.assertEqual({k for k in rows if rows[k] != before["rows"][k]}, set(followup["rows"]))
        cat = {**self.cat, "rows": dict.fromkeys(rows)}
        cache = {}
        for key, fields in followup["rows"].items():
            item, evidence = inv.proposal(key, fields, cat, cache)
            self.assertEqual(item["state"], "candidate")
            self.assertEqual(evidence[1]["kind"], "test")
            self.assertIsNone(before["rows"][key][1])
        with self.assertRaises(ValueError):
            inv.overlay(combined, followup)
        with self.assertRaises(ValueError):
            inv.overlay(self.review, {"rows": {"unknown": next(iter(followup["rows"].values()))}})

    def testDoesNotAwardNearbyCasesOrMutateOriginal(self):
        before = deepcopy(self.cat)
        files = self.small()
        self.assertEqual(self.cat, before)
        summary = files["summary.json"]
        self.assertEqual(summary["qualified"], 0)
        self.assertEqual(summary["checksRun"], 0)
        self.assertEqual(summary["reviewed"], 1)
        self.assertEqual(summary["untouched"], 1)
        self.assertEqual(files["inventory.json"]["rows"][self.other], before["rows"][self.other])
        delta = files["delta.json"]["rows"]
        self.assertEqual(set(delta), {self.key})
        self.assertEqual(delta[self.key]["reference"], self.ref["entries"][self.key])
        self.assertEqual(delta[self.key]["before"], before["rows"][self.key])
        self.assertEqual(delta[self.key]["after"]["state"], "candidate")

    def testPreviouslyReviewedRowsCannotDisappear(self):
        with self.assertRaisesRegex(ValueError, "previously reviewed"):
            inv.reconcile(self.ref, self.cat, {"rows": {}})

    def testMissingAndAmbiguousEvidence(self):
        for target in ["Sources/*#Mirror", "Sources/../Scripts/Parity/catalogue.py#ROOT",
                       "Sources/PolyCore/DocumentModel.swift#public",
                       "Tests/PolyCoreTests/PolyCoreTests.swift#testKeymapDuplicate",
                       "Sources/PolyCore/DocumentModel.swift#DefinitelyRemovedTokenForDeltaTest"]:
            with self.subTest(target=target), self.assertRaises(ValueError):
                inv.anchor(target, "source", {})

    def testChangesNeedExactIdsTestsAndLimits(self):
        valid = self.review["rows"][self.key]
        for key, fields in [("modifier:*", valid), ("missing", valid), (self.key, valid + ["pass"]),
                            (self.key, ["Q99", *valid[1:]]), (self.key, [valid[0], "", *valid[2:]]),
                            (self.key, [*valid[:2], "", *valid[3:]])]:
            with self.subTest(key=key), self.assertRaises(ValueError):
                inv.proposal(key, fields, self.cat, {})

    def testNeighboringCapabilitiesRemainGaps(self):
        rows = self.review["rows"]
        for supported, unresolved in [
            ("operator:wm.ply_import", "operator:wm.spz_import"),
            ("operator:wm.alembic_import", "operator:wm.grease_pencil_import_svg"),
            ("operator:wm.open_mainfile", "operator:wm.save_as_mainfile"),
            ("node:GeometryNodeRealizeInstances", "socket:GeometryNodeRealizeInstances.in.Depth"),
        ]:
            self.assertTrue(rows[supported][1])
            self.assertIsNone(rows[unresolved][1])

    def testFreshOutputAndTamperDetection(self):
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp) / "evidence"
            files = self.small()
            inv.publish(files, directory)
            inv.verify(self.small(), directory)
            with self.assertRaises(FileExistsError):
                inv.publish(files, directory)
            (directory / "delta.json").write_text('{"rows":{}}')
            with self.assertRaises(ValueError):
                inv.verify(files, directory)
            (directory / "dup.json").write_text('{"rows":{}, "rows":{}}')
            with self.assertRaises(ValueError):
                inv.read_review(directory / "dup.json")


if __name__ == "__main__":
    unittest.main()
