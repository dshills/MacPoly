import copy
import math
import unittest

from quality_curve import curve, first, passing, score

# Nonconstant square-symmetric target with a known energy scale.
TARGET = [.006 + ((x-23.5)**2 + (y-23.5)**2)*1e-6 for y in range(48) for x in range(48)]


class QualityCurveTests(unittest.TestCase):
    def test_independent_constraints(self):
        exact = score(TARGET, TARGET)
        self.assertTrue(passing([exact]*4, .02))
        biased = score([x*1.03 for x in TARGET], TARGET)
        self.assertLess(biased["error"], .05)
        self.assertFalse(passing([biased]*4, .05))
        stripes = score([x*(1.1 if i % 2 else .9) for i, x in enumerate(TARGET)], TARGET)
        self.assertAlmostEqual(stripes["bias"], 0)
        self.assertGreater(stripes["symmetry"], .05)
        self.assertFalse(passing([stripes]*4, .05))

    def test_four_or_none_at_each_count(self):
        rows = [dict(seconds=t, bias=-.02, symmetry=.02, error=.02) for t in (4, 3, 1, 7)]
        bad = [*rows[:3], dict(rows[3], error=.020001)]
        self.assertIsNone(first({64: bad, 128: rows[:3]}, .02))
        result = first({256: rows, 64: bad, 128: rows}, .02)
        self.assertEqual(result["spp"], 128)
        self.assertEqual(result["medianSeconds"], 3.5)
        self.assertEqual(result["rangeSeconds"], [1, 7])

    def test_native_capture_and_interval_guards(self):
        report = dict(device="GPU", engine="metal", batch=16, side=48, glassPane=True, budget=0,
                      rows=[dict(samples=64, start=262144 + 8192*i, elapsed=1, preparation=.01,
                                 next=1, rgb=[x + i*1e-7 for x in TARGET for _ in range(3)])
                            for i in range(4)])
        def read(data):
            return curve(data, "metal", (64,), TARGET, set())
        self.assertTrue(passing(read(report)[64], .02))
        for change in (dict(start=262144), dict(rgb=report["rows"][0]["rgb"]),
                       dict(samples=128), dict(elapsed=math.inf), dict(next=2)):
            invalid = copy.deepcopy(report)
            invalid["rows"][1].update(change)
            with self.assertRaises(ValueError):
                read(invalid)

    def test_cycles_device_seed_and_scanline_guards(self):
        from window_gloss_compare import measure
        target = [x+i*1e-6 for i, x in enumerate(TARGET)]
        report = dict(backend="METAL", device="GPU", filter="BLACKMAN_HARRIS", width=1.5,
                      sky=204/512, maxBounces=4, denoise=False, adaptive=False, persistent=True,
                      side=48, selected="Test GPU", warmup=dict(seed=90, spp=64), rows=[])
        for i in range(4):
            row = dict(spp=64, seed=40+i, glossy=0, seconds=1, side=48,
                       pixels=[v+i*1e-7 for y in reversed(range(48)) for v in target[y*48:(y+1)*48]])
            row["mean"], row["grain"] = measure(row)
            report["rows"].append(row)
        def read(data):
            return curve(data, "METAL", (64,), target, set())
        self.assertEqual(read(report)[64][0]["error"], 0)
        with self.assertRaises(ValueError):
            read(dict(report, device="CPU"))
        report["rows"][1]["seed"] = 40
        with self.assertRaises(ValueError):
            read(report)


if __name__ == "__main__":
    unittest.main()
