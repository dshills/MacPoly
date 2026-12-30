"""Tests for the overlay. No Blender or saved factory snapshot required."""
from copy import deepcopy
import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import inventory_delta as inv


class InventoryDeltaTests(unittest.TestCase):
    def setUp(self):
        self.key = "modifier:MIRROR"
        self.other = "modifier:ARRAY"
        self.review = inv.read_review()
        self.cat = {"tests": inv.catalogue.assignments(), "reference": "example", "rows": {
            self.key: {"state": "candidate"}, self.other: {"state": "unreviewed", "test": "Q08"}}}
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

    def testDrawingLocatorStillRequiresTheOriginalPressureTest(self):
        locator = self.review["rows"]["rna:GreasePencilDrawing"][4]
        self.assertEqual(locator, "Tests/PolyMetalTests/DrawingRendererTests.swift#testPressure")
        declaration = "func testPressureOcclusionAndTrackedMatte() throws {"
        self.assertEqual(inv.anchor(locator, "check", {})["text"], declaration)
        with tempfile.TemporaryDirectory() as tmp, patch.object(inv, "ROOT", Path(tmp).resolve()):
            path = inv.ROOT / locator.split("#")[0]
            path.parent.mkdir(parents=True)
            for count in (0, 2):
                path.write_text("func testPressureOther() {}\n" + (declaration + "\n") * count)
                with self.assertRaisesRegex(ValueError, f"found {count}"):
                    inv.anchor(locator, "check", {})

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

    def testConsoleFollowupUsesCurrentFileWithoutRewritingReviewedEvidence(self):
        key = "operator:console.execute"
        followup = inv.read_review(inv.catalogue.FIXTURES / "followup.json")
        fields = inv.overlay(self.review, followup)["rows"][key]
        old = "Sources/PolyCore/PythonConsole.swift"
        current = "Sources/PolyAutomation/PythonConsole.swift"
        cat = {**self.cat, "rows": {key: {"state": "gap"}}}
        ref = {**self.ref, "entries": {key: {}}}
        files = inv.reconcile(ref, cat, {"rows": {key: fields}})
        change = files["delta.json"]["rows"][key]
        source = change["evidence"][0]
        self.assertEqual(followup["rows"][key][3], old + "#public static func prepare(_ source:")
        self.assertEqual(files["inventory.json"]["rows"][key]["evidence"], current)
        self.assertEqual(change["after"]["evidence"], current)
        self.assertEqual(source["path"], current)
        self.assertEqual(source["sha256"], hashlib.sha256((inv.ROOT / current).read_bytes()).hexdigest())
        self.assertIn("public static func prepare(_ source:", source["text"])

    def testModelingOperatorsAreDisjointAndKeepIndividualEvidence(self):
        group = inv.modeling_group()
        followup = inv.read_review(inv.catalogue.FIXTURES / "followup.json")
        rows = {key: {"state": "unreviewed", "test": "Q11"} for key in group["rows"]}
        cat = {**self.cat, "rows": rows}
        prior = inv.overlay(self.review, followup)
        untouched = deepcopy(prior)
        combined = inv.extend_modeling(prior, group, cat)
        self.assertEqual(prior, untouched)
        self.assertEqual(len(combined["rows"]), len(prior["rows"]) + len(rows))
        self.assertEqual(combined, inv.overlay(inv.extend_modeling(self.review, group, cat), followup))
        cache = {}
        for key, fields in group["rows"].items():
            with self.subTest(key=key):
                item, evidence = inv.proposal(key, fields, cat, cache)
                self.assertIn(item["state"], {"candidate", "gap"})
                self.assertEqual([locator["kind"] for locator in evidence], ["implementation", "test"])
        with self.assertRaises(ValueError):
            inv.extend_modeling(combined, group, cat)

    def testEditingReviewValidatesEveryLocatorWithoutCreditingSockets(self):
        group = inv.modeling_group("editing")
        rows = {key: {"state": "unreviewed", "test": fields[0]} for key, fields in group["rows"].items()}
        cat = {**self.cat, "rows": rows}
        prior = inv.modeling_group()
        combined = inv.extend_modeling(prior, group, cat, include_nodes=True)
        self.assertEqual(len(combined["rows"]) - len(prior["rows"]), 30)
        cache = {}
        for key, fields in group["rows"].items():
            with self.subTest(key=key):
                self.assertNotIn(key, self.review["rows"])
                _, evidence = inv.proposal(key, fields, cat, cache)
                self.assertEqual(evidence[1]["kind"], "test")
        with self.assertRaises(ValueError):
            inv.extend_modeling(prior, group, cat)
        with self.assertRaises(ValueError):
            inv.extend_modeling(combined, group, cat, include_nodes=True)
        for key in ("socket:GeometryNodeCurveToPoints.in.Count", "node:ShaderNodeValue"):
            fields = group["rows"]["node:GeometryNodeCurveToPoints"]
            rows[key] = {"state": "unreviewed", "test": fields[0]}
            with self.assertRaises(ValueError):
                inv.extend_modeling(prior, {"rows": {key: fields}}, cat, include_nodes=True)

    def testGeometryNodeCandidatesLeaveSocketsAndQualificationUntouched(self):
        group = inv.modeling_group("editing")
        nodes = {"node:GeometryNode" + suffix for suffix in
                 ("MeshCube", "InputIndex", "ObjectInfo", "JoinGeometry", "Group")}
        sockets = {"socket:GeometryNodeMeshCube.in.Vertices X", "socket:GeometryNodeInputIndex.out.Index",
                   "socket:GeometryNodeObjectInfo.out.Location", "socket:GeometryNodeJoinGeometry.in.Geometry"}
        rows = {key: {"state": "unreviewed", "test": "Q13"} for key in nodes | sockets}
        cat = {**self.cat, "rows": rows}
        ref = {**self.ref, "entries": {key: {"label": key} for key in rows}}
        subset = {"rows": {key: group["rows"][key] for key in nodes}}
        review = inv.extend_modeling({"rows": {}}, subset, cat, include_nodes=True)
        files = inv.reconcile(ref, cat, review)
        self.assertEqual(set(files["delta.json"]["rows"]), nodes)
        self.assertEqual(files["summary.json"]["states"], {"candidate": 5, "unreviewed": 4})
        self.assertEqual(files["summary.json"]["qualified"], 0)
        self.assertEqual(files["summary.json"]["checksRun"], 0)
        for key in sockets:
            self.assertEqual(files["inventory.json"]["rows"][key], rows[key])

    def testModelingCannotChangePriorCasesOrCreditOptions(self):
        mesh = "operator:mesh.select_more"
        option = "option:mesh.select_more.use_face_step"
        fields = inv.modeling_group()["rows"][mesh]
        rows = {k: {"state": "unreviewed", "test": "Q11"} for k in (mesh, option)}
        cat = {**self.cat, "rows": rows}
        ref = {**self.ref, "entries": {k: {"label": k} for k in rows}}
        blank = {"rows": {}}
        review = inv.extend_modeling(blank, {"rows": {mesh: fields}}, cat)
        files = inv.reconcile(ref, cat, review)
        self.assertEqual(files["inventory.json"]["rows"][option], rows[option])
        self.assertEqual(files["summary.json"]["qualified"], 0)
        self.assertEqual(files["summary.json"]["checksRun"], 0)
        self.assertEqual(files["summary.json"]["unreviewedByKind"], {"option": 1})
        self.assertEqual(files["summary.json"]["unreviewedByTest"], {"Q11": 1})
        for key, value in [(option, fields), ("operator:mesh.invalid", fields),
                           (mesh, ["Q10", *fields[1:]]), (mesh, [*fields[:4], "docs/scope.md#Example"])]:
            with self.assertRaises(ValueError):
                inv.extend_modeling(blank, {"rows": {key: value}}, cat)
        rows[mesh]["state"] = "gap"
        with self.assertRaises(ValueError):
            inv.extend_modeling(blank, review, cat)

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

    def testModelingFollowupPreservesOriginalAndRequiresAnchors(self):
        base = inv.modeling_group()
        original = deepcopy(base)
        changes = inv.read_review(inv.catalogue.FIXTURES / "modeling_followup.json")
        merged = inv.overlay(base, changes)
        self.assertEqual(base, original)
        self.assertEqual(set(base["rows"]), set(merged["rows"]))
        cat = {**self.cat, "rows": dict.fromkeys(merged["rows"])}
        cache = {}
        for key, fields in changes["rows"].items():
            self.assertIsNone(base["rows"][key][1])
            item, evidence = inv.proposal(key, fields, cat, cache)
            self.assertEqual(item["state"], "candidate")
            self.assertEqual(evidence[1]["kind"], "test")
        with self.assertRaises(ValueError):
            inv.overlay(merged, changes)

    def testMovedSourcesEmitCurrentEvidenceAndKeepReviewedLocators(self):
        counts = {"CommandRegistry": 16, "AutomationRegistry": 5, "ExtensionManifest": 2, "ExtensionHost": 1}
        rows = self.review["rows"]
        cat = {**self.cat, "rows": dict.fromkeys(rows)}
        cache = {}
        for name, count in counts.items():
            old = f"Sources/PolyCore/{name}.swift"
            current = f"Sources/PolyAutomation/{name}.swift"
            digest = hashlib.sha256((inv.ROOT / current).read_bytes()).hexdigest()
            matches = [(key, fields) for key, fields in rows.items() if fields[3].startswith(old + "#")]
            self.assertEqual(len(matches), count)
            for key, fields in matches:
                with self.subTest(key=key):
                    locator = fields[3]
                    item, evidence = inv.proposal(key, fields, cat, cache)
                    self.assertEqual(fields[3], locator)
                    self.assertEqual(item["evidence"], current)
                    self.assertEqual(evidence[0]["path"], current)
                    self.assertEqual(evidence[0]["sha256"], digest)
                    self.assertEqual(evidence[0], inv.anchor(locator.replace(old, current), "source", cache))

    def testRelocationIsExactAndStillRequiresOneRealAnchor(self):
        with tempfile.TemporaryDirectory() as temp, patch.object(inv, "ROOT", Path(temp).resolve()):
            folder = inv.ROOT / "Sources/PolyAutomation"
            folder.mkdir(parents=True)
            other = folder / "AutomationHair.swift"
            other.write_text("token")
            registry = folder / "CommandRegistry.swift"
            registry.write_text("token")
            for path in ("Sources/PolyCore/AutomationHair.swift", "Sources/PolyCore/./CommandRegistry.swift"):
                with self.subTest(path=path), self.assertRaisesRegex(ValueError, "missing or indirect"):
                    inv.anchor(path + "#token", "source", {})
            locator = "Sources/PolyCore/CommandRegistry.swift#token"
            for text, count in [("other", 0), ("token\ntoken", 2)]:
                registry.write_text(text)
                with self.assertRaisesRegex(ValueError, f"found {count}"):
                    inv.anchor(locator, "source", {})
            registry.unlink()
            registry.symlink_to(other)
            with self.assertRaisesRegex(ValueError, "missing or indirect"):
                inv.anchor(locator, "source", {})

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
