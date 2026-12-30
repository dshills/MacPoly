"""CPU-only checks for the Release launch probe, including its actual pipes."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from workflow_launch import digest, observe, phases, run, validate, write_json


START = b"Rendering frame 40 (0/1, 0%)...\n"
END = b"Completed 1/1 frame(s) in 0.10s.\n"


class Launch(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name).resolve()

    def test_outlier_bounds_and_recurrence(self):
        from workflow_mira_repeat import difference
        before = bytes(770 * 4)
        after = bytearray(before)
        after[4] = 19
        after[769 * 4 + 2] = 3
        seen = set()
        self.assertIsNone(difference(before, before, seen))
        self.assertEqual(difference(before, after, seen),
                         dict(pixels=2, bounds=[1, 0, 1, 1], maxChannel=19, recurringPixels=0,
                              examples=[dict(x=1, y=0, rgbaDelta=[19, 0, 0, 0]),
                                        dict(x=1, y=1, rgbaDelta=[0, 0, 3, 0])]))
        after[4] = 0
        self.assertEqual(difference(before, after, seen)["recurringPixels"], 1)
        with self.assertRaises(ValueError):
            difference(before, after[:-4], seen)

    def test_outlier_examples_do_not_truncate_counts_or_peak(self):
        from workflow_mira_repeat import difference
        original = bytes([0, 1, 2, 255]) * 33
        changed = bytes([0, 0, 2, 255]) * 32 + bytes(4)
        seen = set()
        result = difference(original, changed, seen)
        self.assertEqual((result["pixels"], result["maxChannel"], len(seen)), (33, 255, 33))
        self.assertEqual(len(result["examples"]), 32)
        self.assertEqual(result["examples"][-1], dict(x=31, y=0, rgbaDelta=[0, -1, 0, 0]))

    def test_fixed_hashing_is_opt_in(self):
        cmd = [sys.executable, "-B", "-c", "import os; print(os.getenv('SWIFT_DETERMINISTIC_HASHING', '-'))"]
        with patch.dict("os.environ", {"SWIFT_DETERMINISTIC_HASHING": "1"}):
            for fixed, expected in [(True, "1"), (False, "-")]:
                observe(cmd, self.root, deterministic_hashing=fixed)
                self.assertEqual((self.root / "result.json").read_text().strip(), expected)

    def test_pipe_observations(self):
        # The child writes more than a pipe buffer before the final marker.
        cmd = [sys.executable, "-B", "-c", f"""
import os, sys
os.write(2, {START!r})
sys.stdout.buffer.write(b'X' * 262144)
sys.stdout.flush()
os.write(2, {END!r})
"""]
        observed = observe(cmd, self.root, timeout=10)
        ms = phases(*observed, 40, 0.001)
        self.assertEqual((self.root / "result.json").stat().st_size, 262144)
        self.assertEqual((self.root / "stderr.log").read_bytes(), START + END)
        self.assertAlmostEqual(ms["wall"], ms["spawn"] + ms["spawnToProgress"] +
                               ms["progressToCompletion"] + ms["completionToExit"])

    def test_split_and_combined_markers(self):
        ms = phases(0.1, 1.0, [(0.2, START[:-2]), (0.3, START[-2:]), (0.5, END)], 0.6, 40, 0.1)
        self.assertEqual(ms["toFirstProgress"], 300)
        self.assertAlmostEqual(ms["progressToCompletion"], 200)
        self.assertEqual(ms["completionToExit"], 500)
        self.assertEqual(ms["stdoutToExit"], 400)
        self.assertEqual(ms["render"], 100)
        self.assertEqual(ms["outsideRender"], 900)
        ms = phases(0.1, 1.0, [(0.6, START+END)], 0.6, 40, 0.1)
        self.assertEqual(ms["progressToCompletion"], 0)
        self.assertEqual(ms["render"], 100)

    def test_invalid_progress_and_clocks(self):
        for markers in [b"", START, END, END+START, START+START+END, START+END+END,
                        START.replace(b"40", b"41")+END]:
            with self.assertRaises(ValueError):
                phases(0.1, 1.0, [(0.5, markers)], 0.6, 40, 0.1)
        for value in [True, -1, 0, float("nan"), float("inf"), 1.1]:
            with self.assertRaises(ValueError):
                phases(0.1, 1.0, [(0.5, START+END)], 0.6, 40, value)

    @patch("workflow_launch.decode", return_value=bytes(range(256)))
    def test_receipt_and_output(self, _):
        target = self.root / "open.png"
        target.write_bytes(b"fixture")
        info = dict(frame=40, kind="png", path=str(target), bytes=7, sha256=digest(target))
        result = dict(kind="render", mode="single", cameraID="camera", clipID="clip", clipName="Mira Wave",
                      width=768, height=432, samples=1, framesRendered=1, framesReused=0, framesFailed=0,
                      elapsedSeconds=0.1)
        receipt = dict(command="render", status="ok", exitCode=0, warnings=[], errors=[],
                       documentHash="doc", outputs=[info], result=result)

        def check():
            write_json(self.root / "result.json", receipt)
            return validate(self.root, 40, "Mira Wave")

        self.assertEqual(check()[0]["document"], "doc")
        for obj, key, value in [(receipt, "warnings", ["warning"]), (info, "frame", 0),
                                (result, "framesReused", 1), (result, "samples", 4),
                                (result, "clipName", "wrong"), (info, "sha256", "wrong")]:
            original = obj[key]
            obj[key] = value
            with self.assertRaises(ValueError):
                check()
            obj[key] = original
        target.write_bytes(b"changed")
        with self.assertRaises(ValueError):
            check()

    @patch("workflow_launch.validate")
    @patch("workflow_launch.observe")
    def test_alternation_and_untrimmed_first_launch(self, observe_cli, validated):
        cli = self.root / "cli"
        cli.touch()
        order = []

        def sample(cmd, home):
            order.append(home.name)
            frame = cmd[cmd.index("--frame")+1].encode()
            stamp = 3.0 if len(order) == 1 else 0.3
            return 0.01, stamp+0.2, [(stamp, START.replace(b"40", frame)+END)], stamp+0.1

        observe_cli.side_effect = sample
        anchor = dict(document="doc", camera="camera", clip="clip", rgba="baseline")
        validated.return_value = (anchor, 0.1)
        with patch("builtins.print"):
            run(cli, self.root / "out", self.root, self.root, 3)
        report = json.loads((self.root / "out/launch.json").read_text())
        self.assertEqual(len(set(order)), 5)
        self.assertEqual(order[:5], order[5:10][::-1])
        self.assertEqual(order[:5], order[10:])
        self.assertEqual(report["samplesMS"]["Watch"][0]["toFirstProgress"], 3000)
        self.assertEqual(report["medianMS"]["Watch"]["toFirstProgress"], 300)
        self.assertEqual(report["medianMS"]["Watch"]["render"], 100)
        changed = (dict(anchor, rgba="changed"), 0.1)
        validated.side_effect = [validated.return_value]*5 + [changed] + [validated.return_value]*3 + [changed]
        with patch("builtins.print"), self.assertRaisesRegex(ValueError, "RGBA changed"):
            run(cli, self.root / "mismatch", self.root, self.root, 1)
        failed = self.root / "mismatch"
        self.assertFalse((failed / "launch.json").exists())
        report = json.loads((failed / "mismatches.json").read_text())
        self.assertEqual([r["scene"] for r in report["mismatches"]], ["Watch", "Hypercar"])
        self.assertTrue((failed / "1/Watch/mismatch.json").exists())
        self.assertTrue((failed / "1/Hypercar/timings.json").exists())
        validated.side_effect = [validated.return_value]*5 + [(dict(anchor, camera="other"), 0.1)]
        with self.assertRaisesRegex(ValueError, "camera"):
            run(cli, self.root / "wrong-shot", self.root, self.root, 1)
        self.assertFalse((self.root / "wrong-shot/1/Lounge").exists())


if __name__ == "__main__":
    unittest.main()
