"""Validation checks for warm full-frame Release measurements."""
from pathlib import Path
from types import SimpleNamespace
import tempfile
import unittest
from unittest.mock import patch

import window_release as probe

from window_release import compare_fixed, validate


def frame(first):
    return dict(start=first, samples=64, elapsed=.2, preparation=.01, next=.2,
                rgb=[.006, .0065, .007, .006, .007, .007] * 1152)


def capture():
    return dict(engine="cpu", device="CPU", side=48, batch=16, budget=0,
                rows=[frame(s) for s in (0, 64, 128)])


class ReleaseChecks(unittest.TestCase):
    def testEngineAndWork(self):
        report = capture()
        self.assertEqual(len(validate(report, "cpu", 0, 0)), 3)
        for change in (dict(device="Apple M1"), dict(batch=64), dict(side=256),
                       dict(engine="metal"), dict(rows=[frame(0)]), dict(rows=[frame(0)]*3)):
            with self.assertRaises(ValueError):
                validate(dict(report, **change), "cpu", 0, 0)

    def testMetalPairChecksDeviceWorkOrderAndIdentity(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            new, old, ref = (root / name for name in ("new", "old", "reference"))
            ref.write_text('{"blender":"test","build":"test"}')
            new.write_bytes(b"current")
            old.write_bytes(b"previous")
            calls = []

            def capture_pair(exe, engine, side, start, budget, path):
                self.assertEqual((engine, side), ("metal", 48))
                calls.append(exe)
                rows = [frame(start + i * 64) for i in range(1 if budget else 3)]
                for row in rows:
                    row["rgb"][0] += row["start"] * 1e-10
                return "GPU", rows

            with patch.object(probe, "collect", return_value={0: SimpleNamespace(
                    pixels=probe.gray(frame(0)["rgb"]))}), patch.object(probe, "render", side_effect=capture_pair) as render:
                probe.run(new, ref, root / "paired", previous_metal=old)
                self.assertEqual(calls, ([old, new] * 2 + [new, old] * 2) * 2)
                render.side_effect = [("GPU", [frame(0)]), ("Other", [frame(0)])]
                with self.assertRaisesRegex(ValueError, "Different GPUs"):
                    probe.run(new, ref, root / "mixed", previous_metal=old)
                old.write_bytes(new.read_bytes())
                with self.assertRaisesRegex(ValueError, "Identical"):
                    probe.run(new, ref, root / "same", previous_metal=old)

    def testDeadline(self):
        row = dict(frame(0), samples=48, next=.31)
        report = dict(capture(), engine="metal", device="Apple M1", budget=.2, rows=[row])
        self.assertEqual(validate(report, "metal", 0, .2), [row])
        for change in (dict(elapsed=.201), dict(elapsed=0), dict(preparation=.3), dict(next=.2),
                       dict(next=float("inf")), dict(samples=0), dict(samples=43), dict(samples=65552)):
            with self.assertRaises(ValueError):
                validate(dict(report, rows=[dict(row, **change)]), "metal", 0, .2)

    def testCorruptPixelsAndLight(self):
        for invalid in ([float("nan")], [-1], [float("inf")], [True], []):
            report = capture()
            report["rows"][0]["rgb"][:1] = invalid
            with self.assertRaises(ValueError):
                validate(report, "cpu", 0, 0)
        report = capture()
        report["rows"][0]["rgb"] = [v * 1.2 for v in report["rows"][0]["rgb"]]
        with self.assertRaisesRegex(ValueError, "energy"):
            validate(report, "cpu", 0, 0)

    def testFixedComparisonRejectsColorSwapWithSameMean(self):
        old, new = capture()["rows"], capture()["rows"]
        new[0]["elapsed"] = new[1]["elapsed"] = .1
        self.assertEqual(compare_fixed(old, new), 2)
        new[1]["rgb"][:3] = reversed(new[1]["rgb"][:3])
        with self.assertRaisesRegex(ValueError, "RGB"):
            compare_fixed(old, new)


if __name__ == "__main__":
    unittest.main()
