"""Exercise both comparison modes with disposable inputs and stand-in builds."""
from contextlib import redirect_stderr, redirect_stdout
import copy
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import example_compare as compare


class EvaluationTests(unittest.TestCase):
    def setUp(self):
        self.joint = "skeleton a joint b"
        self.before = [{"frame": 8, "matrices": {"object a": [1.0] * 16, self.joint: [0.0] * 16},
                        "diagnostics": [], "milliseconds": 1.0}]
        self.after = copy.deepcopy(self.before)

    def differences(self):
        return list(compare.compare_frames(self.before, self.after, 1e-8))

    def test_time_and_roundoff_do_not_change_results(self):
        self.after[0]["milliseconds"] = 100
        self.after[0]["matrices"][self.joint][4] += 1e-9
        self.assertEqual(self.differences(), [])

    def test_reports_joint_component_and_id_changes(self):
        matrices = self.after[0]["matrices"]
        matrices[self.joint][13] = 1e-4
        matrices["object c"] = matrices.pop("object a")
        self.after[0]["diagnostics"] = ["warning badPose"]
        differences = self.differences()
        self.assertEqual(len(differences), 4)
        self.assertIn("frame 8 removed object a", differences)
        self.assertIn("frame 8 added object c", differences)
        self.assertIn("frame 8 skeleton a joint b column 3 row 1", differences[-1])
        self.assertIn("badPose", differences[0])

    def test_missing_frames_fail(self):
        with patch.object(compare, "run", return_value=json.dumps(self.before)):
            with self.assertRaisesRegex(ValueError, "incomplete"):
                compare.evaluate("probe", "example")


class SaveTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.package = self.root / "Input File.macpoly"
        self.package.mkdir()
        self.scene = self.package / "scene.json"
        self.original = json.dumps({"objects": [{"id": "123", "name": "Original"}]})
        self.scene.write_text(self.original)

    def test_reports_both_file_sets_and_changed_bytes(self):
        for side in ("before", "after"):
            folder = self.root / side / "resources"
            folder.mkdir(parents=True)
            (folder / side).write_text("one")
            (folder / "same").write_text("two")
            (folder / "texture").write_text("abc" if side == "before" else "xyz")
        self.assertEqual(list(compare.compare_packages(self.root / "before", self.root / "after")),
                         ["added resources/after", "removed resources/before", "changed resources/texture"])

    def test_save_checks_rename_and_cleans_up(self):
        def save(command, input):
            self.assertEqual(command[2], self.package.resolve())
            edit = json.loads(input)["commands"][0]
            self.assertEqual(edit["id"], "123")
            dest = Path(command[-1])
            dest.mkdir()
            scene = json.loads(self.original)
            scene["objects"][0]["name"] = edit["name"]
            (dest / "scene.json").write_text(json.dumps(scene))

        argv = ["example_compare.py", "save", "old", "new", str(self.package)]
        with patch.object(compare, "BUILD", self.root), patch("sys.argv", argv), \
                patch.object(compare, "run", side_effect=save) as runner, redirect_stdout(io.StringIO()):
            self.assertEqual(compare.main(), 0)
            self.assertEqual(runner.call_count, 2)
        self.assertEqual(self.scene.read_text(), self.original)
        self.assertEqual(list(self.root.iterdir()), [self.package])

    def test_missing_package_cannot_pass_as_empty(self):
        with self.assertRaises(FileNotFoundError):
            list(compare.compare_packages(self.root / "missing", self.root / "missing"))

    def test_no_op_and_missing_input_are_failures(self):
        def no_op(command, **kwargs):
            dest = Path(command[-1])
            dest.mkdir()
            (dest / "scene.json").write_text(self.original)

        argv = ["example_compare.py", "save", "old", "new", str(self.package), str(self.root / "missing")]
        with patch.object(compare, "BUILD", self.root), patch("sys.argv", argv), \
                patch.object(compare, "run", side_effect=no_op), redirect_stdout(io.StringIO()), \
                redirect_stderr(io.StringIO()) as errors:
            self.assertEqual(compare.main(), 1)
        self.assertIn("did not persist", errors.getvalue())
        self.assertIn("missing", errors.getvalue())
        self.assertEqual(list(self.root.iterdir()), [self.package])


if __name__ == "__main__":
    unittest.main()
