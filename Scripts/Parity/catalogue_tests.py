"""Run with python3 Scripts/Parity/catalogue_tests.py. No Blender installation required."""
import copy
import json
import unittest

import catalogue as c


class CatalogueTests(unittest.TestCase):
    def setUp(self):
        # Small fixture including all curated keys and one novel feature.
        self.review = c.load(c.FIXTURES / "review.json")
        self.entries = {"editor:" + name: {} for name in self.review["editors"]}
        self.entries.update({"operator:" + name: {} for name in self.review["fileMenu"]})
        for direction in ("import", "export"):
            self.entries["menu:TOPBAR_MT_file_" + direction] = {
                "factoryLayout": [["operator", op, None] for op in self.review["fileMenu"]
                                  if direction in op]}
        self.entries.update({key: {} for key in self.review["commands"]})
        self.entries.update({key: {} for key in self.review["cases"]})
        self.entries["option:mesh.bevel.new"] = dict(default=1, choices=[1, 2])
        self.ref = dict(version="1", build="a", platform="darwin", entries=self.entries)
        self.cat = c.catalogue(self.ref, self.review)
        self.lock = c.manifest(self.ref, self.cat)

    def test_complete_with_explicit_open_work(self):
        c.verify(self.ref, self.cat, self.lock, self.review)
        self.assertCountEqual(self.cat["queue"], self.entries)
        row = self.cat["rows"]["option:mesh.bevel.new"]
        self.assertEqual((row["state"], row["test"], row["phase"]), ("unreviewed", "Q11", "P05"))
        self.assertEqual(self.cat["rows"]["operator:mesh.bevel"]["state"], "candidate")
        self.assertEqual(self.cat["rows"]["editor:NLA_EDITOR"]["state"], "gap")
        for row in self.cat["rows"].values():
            self.assertTrue(row["dataOwner"] and row["testOwner"] and row["constraints"])
            self.assertTrue(self.cat["tests"][row["test"]]["oracle"])

    def test_missing_mapping_blocks_even_if_summary_recomputed(self):
        del self.cat["rows"]["operator:mesh.bevel"]
        with self.assertRaises(ValueError):
            c.verify(self.ref, self.cat, self.lock, self.review)
        with self.assertRaises(ValueError):
            c.verify(self.ref, self.cat, c.manifest(self.ref, self.cat), self.review)

    def test_missing_curated_action_cannot_fall_back_silently(self):
        del self.review["commands"]["operator:mesh.bevel"]
        with self.assertRaises(ValueError):
            c.verify(self.ref, self.cat, self.lock, self.review)

    def test_new_editor_and_new_file_menu_require_review(self):
        self.entries["editor:NEW"] = {}
        with self.assertRaisesRegex(ValueError, "editors"):
            c.catalogue(self.ref, self.review)
        del self.entries["editor:NEW"]
        self.entries["menu:TOPBAR_MT_file_import"]["factoryLayout"].append(["operator", "wm.new", None])
        with self.assertRaisesRegex(ValueError, "fileMenu"):
            c.catalogue(self.ref, self.review)

    def test_diff_two_versions_and_changed_default(self):
        newer = copy.deepcopy(self.ref)
        newer.update(version="2", build="b")
        del newer["entries"]["operator:mesh.bevel"]
        newer["entries"]["node:New"] = {}
        newer["entries"]["option:mesh.bevel.new"]["default"] = 2
        self.assertEqual(c.delta(self.ref, newer), dict(before=["1", "a"], after=["2", "b"],
                         added=["node:New"], removed=["operator:mesh.bevel"],
                         changed=["option:mesh.bevel.new"], referenceChanged=True))
        with self.assertRaises(ValueError):
            c.verify(newer, self.cat, self.lock, self.review)

    def test_metadata_drift_with_no_count_change(self):
        self.entries["option:mesh.bevel.new"]["choices"].append(3)
        with self.assertRaises(ValueError):
            c.verify(self.ref, self.cat, self.lock, self.review)
        new_cat = c.catalogue(self.ref, self.review)
        with self.assertRaises(ValueError):
            c.verify(self.ref, new_cat, self.lock, self.review)

    def test_duplicate_key(self):
        with self.assertRaises(ValueError):
            json.loads('{"a":1,"a":2}', object_pairs_hook=c.no_duplicates)

    def test_frozen_registry_evidence_reads_current_commands(self):
        historical = "Sources/PolyCore/CommandRegistry.swift"
        self.assertEqual(c.REGISTRY, historical)
        registry = (c.ROOT / "Sources/PolyAutomation/CommandRegistry.swift").read_text()
        for key, (_, action, _) in self.review["commands"].items():
            with self.subTest(key=key):
                self.assertEqual(self.cat["rows"][key]["evidence"], historical)
                self.assertIn(f'id: "{action}"', registry)

    def test_declared_command_must_exist(self):
        self.review["commands"]["operator:mesh.bevel"][1] = "missing.command"
        with self.assertRaisesRegex(ValueError, "missing command"):
            c.catalogue(self.ref, self.review)


if __name__ == "__main__":
    unittest.main()
