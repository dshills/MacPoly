"""Small synthetic checks on W01 measurement rejection logic."""
from collections import defaultdict
import csv
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from w01 import OPERATIONS, PROFILES, TRIALS, check_pair, samples


class ReadbackTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name) / "records.csv"
        self.rows = []
        for op in OPERATIONS:
            copies = {"MIRROR": 2, "ARRAY": 4, "SUBSURF": 1, "STACK": 2}[op]
            size = 64 if op in ("SUBSURF", "STACK") else 32
            nv, nf = (size + 1)**2 * copies, size**2 * copies
            for profile in PROFILES:
                for trial in range(-2, TRIALS):
                    edit = trial + 3 if profile == "dirty" else 0
                    hit = int(profile == "resident" and trial != -2)
                    self.rows.append([32, op, profile, trial, 100, 10, nv, nf, 4*nf, 2*nf,
                                      (3.5 + edit/128)*nv, edit/2048*(2 if op == "MIRROR" else 4),
                                      0, 1, 2, 3, 4, hit, hit, 1-hit, 1-hit])

    def read(self):
        with self.path.open("w", newline="") as stream:
            csv.writer(stream).writerows(self.rows)
        return samples(self.path, "macpoly", [32])

    def test_pose_detects_a_stale_stack(self):
        self.rows = [r for r in self.rows if r[2] == "dirty"]
        for r in self.rows:
            r[2] = "pose"
            r[11] = (r[3] + 3) * {"MIRROR": 2, "ARRAY": 4, "SUBSURF": 4, "STACK": 8}[r[1]] / 1024
        with patch("w01.PROFILES", ("pose",)):
            self.read()
            self.rows[-1][11] = self.rows[-2][11]
            with self.assertRaisesRegex(ValueError, "stale pose"):
                self.read()

    def test_reject_missing_or_cached_trial(self):
        self.rows[0][-4:] = [1, 1, 0, 0]
        with self.assertRaisesRegex(ValueError, "cache state"):
            self.read()
        self.rows.pop(0)
        with self.assertRaisesRegex(ValueError, "trial set"):
            self.read()

    def test_reject_stale_operand_and_parameter(self):
        for op, index in (("MIRROR", 11), ("STACK", 10)):
            row = next(row for row in self.rows if row[1:4] == [op, "dirty", 3])
            saved = row[index]
            row[index] = 0
            with self.assertRaisesRegex(ValueError, "stale edit"):
                self.read()
            row[index] = saved

    def test_total_includes_reads_and_detects_uv_drift(self):
        native, durations = self.read(), defaultdict(list)
        check_pair(dict(macpoly=native, blender=native), durations)
        self.assertEqual(durations["32-STACK-dirty", "total_ns"], [(110, 110)])
        self.rows[-1][14] = 100
        with self.assertRaisesRegex(ValueError, "sum_u mismatch"):
            check_pair(dict(macpoly=native, blender=self.read()), durations)


if __name__ == "__main__":
    unittest.main()
