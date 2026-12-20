"""Offline tests for explicit stable-diff assignments and fail-closed review."""
from collections import Counter
from pathlib import Path
import tempfile
import unittest

import catalogue
import stable_review as stable


class StableReview(unittest.TestCase):
    def setUp(self):
        self.fixture = catalogue.load(stable.FIXTURE)
        self.items = self.fixture["rows"]

        def capture(side):
            return dict(version=side, build=side, entries={
                key: row[side] for key, row in self.items.items() if row[side] is not None})

        self.old, self.new = capture("before"), capture("after")
        self.diff = catalogue.delta(self.old, self.new)

    def reconcile(self):
        return stable.reconcile(self.old, self.new, self.fixture, self.diff)

    def test_owners_and_all_pending(self):
        rows = self.reconcile()
        self.assertEqual(Counter(r["change"] for r in rows.values()), dict(added=1, removed=1, changed=19))
        for key, row in rows.items():
            primary, related = (("P07", "P10") if key.startswith("socket:") else
                                ("P14", "P13") if "otio_import" in key else ("P05", "P16"))
            self.assertEqual((row["phase"], row["related"]["phase"]), (primary, related))
            self.assertEqual(row["state"], "unverified")
            self.assertEqual(set(row["review"].values()), {"pending"})
            self.assertEqual(len(row["review"]), 6)

    def test_options_and_keymap(self):
        old, new = self.old["entries"], self.new["entries"]
        self.assertIs(old["option:outliner.collection_new.nested"]["default"], False)
        self.assertIs(new["option:outliner.collection_new.nested"]["default"], True)
        self.assertIs(new["option:outliner.collection_new.rename"]["default"], True)
        self.assertIs(old["option:wm.otio_import.relative_path"]["default"], True)
        key = "gesture:Outliner/outliner.collection_new"
        for ref, expected in ((old, [(0, {}), (1, {"nested": True})]), (new, [(0, {"rename": False})])):
            self.assertEqual([(v["shift"], v["parameters"]) for v in ref[key]["variants"]], expected)

    def test_exact_socket_rotation(self):
        for node, size in {"LightAccumulation": 8, "LightEvaluation": 4, "ShadowRaycast": 3,
                           "VectorTransform": 2}.items():
            rows = [r for r in self.items.values() if r["workflow"] == node]
            self.assertEqual(sorted(r["before"]["order"] for r in rows), list(range(size)))
            for row in rows:
                old = row["before"]
                self.assertEqual(old["label"] == "LightIndex", old["order"] == 0)
                self.assertEqual(row["after"], dict(old, order=(old["order"] - 1) % size))

    def test_omission_promotion_or_type_drift_fails(self):
        with self.assertRaises(ValueError):
            self.fixture["state"] = "pass"
            self.reconcile()
        self.fixture["state"] = "unverified"
        with self.assertRaises(ValueError):
            self.items["option:outliner.collection_new.nested"]["before"] = dict(
                self.old["entries"]["option:outliner.collection_new.nested"], default=0)
            self.reconcile()
        self.items.pop("option:outliner.collection_new.nested")
        with self.assertRaises(ValueError):
            self.reconcile()

    def test_duplicate_file_disagreement_and_unpinned_captures(self):
        with tempfile.TemporaryDirectory() as directory:
            a, b = Path(directory) / "a", Path(directory) / "b"
            a.write_bytes(catalogue.canonical(self.old))
            b.write_bytes(catalogue.canonical(self.new))
            for other in (a, b):
                with self.assertRaisesRegex(ValueError, "clean captures"):
                    stable.generate(a, a, other)
            b.write_bytes(a.read_bytes())
            with self.assertRaisesRegex(ValueError, "identity"):
                stable.generate(a, a, b)


if __name__ == "__main__":
    unittest.main()
