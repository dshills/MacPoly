"""Validation checks for warm full-frame Release measurements."""
import unittest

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
