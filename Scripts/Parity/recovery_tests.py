import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import recovery


class RecoveryGateTests(unittest.TestCase):
    def test_floor_is_numeric(self):
        self.assertGreater(recovery.version("1.10.0"), recovery.version("1.9.0"))
        for invalid in ("", "1.1", "1.2.x", "1.1.0-beta"):
            with self.assertRaises(ValueError):
                recovery.version(invalid)

    def test_corpus_digest_tracks_contents_and_rejects_links(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            scene = root / "scene.json"
            scene.write_text("[]")
            before = recovery.tree(root)
            scene.write_text("{}")
            self.assertNotEqual(before, recovery.tree(root))
            (root / "external").symlink_to(scene)
            with self.assertRaises(ValueError):
                recovery.tree(root)

    def test_broken_cli_cannot_count_as_unsupported(self):
        with patch.object(recovery, "run") as mock:
            for status in (-9, 5, 0):
                response = dict(command="validate", exitCode=4, errors=[])
                mock.return_value = subprocess.CompletedProcess([], status, json.dumps(response), "bad")
                with self.assertRaises(ValueError):
                    recovery.validate("cli", "file")

    def test_old_reader_must_refuse_new_feature_by_floor(self):
        with patch.object(recovery, "validate") as mock:
            for code in (0, 4):
                mock.return_value = dict(exit=code, errors={"wrong": 1}, message=None)
                with self.assertRaises(ValueError):
                    recovery.check_matrix("package", {"1.9.0": "old"}, "1.10.0")
            mock.return_value = dict(exit=4, errors={"doc.unsupported_minimum_reader": 1}, message=None)
            answer = recovery.check_matrix("package", {"1.9.0": "old"}, "1.10.0")
            self.assertEqual(answer["1.9.0"]["outcome"], "refused newer reader floor")

    def test_missing_binary_attribution_fails(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            source = recovery.ROOT / "docs/NOTICES.md"
            binary = root / "mock"
            binary.write_bytes(source.read_bytes())
            recovery.check_notices(source, [binary])
            binary.write_bytes(b"MIT License")
            with self.assertRaises(ValueError):
                recovery.check_notices(source, [binary])
