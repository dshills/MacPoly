"""Measurement logic. No display required for these negative controls."""
import unittest

from presentation import LIMITS, summarize, failures


def trace():
    samples = []
    for name in ["open", *LIMITS]:
        for step in ([0] if name == "open" else range(-3, 4)):
            i = len(samples) + 1
            t = i / 60
            samples.append(dict(workload=name, current=True, step=step, frame=i, packet=str(i), input=i,
                                camera=str(i), revision=i, inputTime=t-0.012, drawTime=t-0.005,
                                presentedTime=t, latencyMs=12, intervalMs=1000/60,
                                openToPresentMs=120, meshUpload=102400, meshBlit=10800000))
    return dict(samples=samples, clock="CAMetalDrawable.presentedTime", seed=421, width=1920, height=1080,
                retries=0, stale=2, peakBytes=800000000)


class PresentationTests(unittest.TestCase):
    def testVerifiedScaleAndFootprint(self):
        d = trace()
        with self.assertRaises(ValueError):
            summarize(d, 4, False, True)
        d.update(width=3840, height=2160, points=[1920, 1080], requested2x=True, scale=1, simulated2x=True)
        summarize(d, 4, False, True)
        d["simulated2x"] = False
        with self.assertRaises(ValueError):
            summarize(d, 4, False, True)
        d["scale"] = 2
        summarize(d, 4, False, True)
        d["peakBytes"] = 0
        with self.assertRaises(ValueError):
            summarize(d, 4, False, True)

    def testMissingTimingsCannotPass(self):
        d = trace()
        d["cancelMs"] = float("nan")
        with self.assertRaises(ValueError):
            summarize(d, 4, True)
        d["cancelMs"] = 10
        d["samples"][0]["openToPresentMs"] = 0
        with self.assertRaises(ValueError):
            summarize(d, 4, True)

    def testRegressionLimitsAndHardware(self):
        baseline = dict(double=False, display="LCD", device="GPU", scale=1, maxHz=60, points=[1920,1080],
                        count=60, contended=False, worst_p95_ms={name: 16 for name in LIMITS},
                        runs=[dict(cancel_ms=None)], open_median_ms=120, peak_bytes=1024**3)
        self.assertEqual(failures(baseline, baseline), [])
        slower = dict(baseline, worst_p95_ms=dict(baseline["worst_p95_ms"], solid=25))
        self.assertEqual(len(failures(slower, baseline)), 2)
        self.assertEqual(len(failures(dict(baseline, peak_bytes=5 << 30))), 1)
        with self.assertRaises(ValueError):
            failures(dict(baseline, scale=2), baseline)

    def testCountsOnlyCorrectMeasuredFrames(self):
        summary = summarize(trace(), 4, False)
        self.assertEqual(summary["cases"]["edit"]["mesh_upload_bytes"], 409600)
        self.assertEqual(summary["cases"]["edit"]["gpu_blit_bytes"], 43200000)
        self.assertAlmostEqual(summary["cases"]["material"]["p95_ms"], 1000/60)
        self.assertEqual(summary["cases"]["pick"]["p95_ms"], 12)

    def testRefusesStaleRepeatedOrDroppedInputs(self):
        for field in ("input", "frame", "packet", "camera", "presentedTime"):
            with self.subTest(field=field):
                d = trace()
                d["samples"][6][field] = d["samples"][5][field]
                with self.assertRaises(ValueError):
                    summarize(d, 4, False)
        d = trace()
        d["samples"].pop()
        with self.assertRaises(ValueError):
            summarize(d, 4, False)

    def testOnlyStreamingOrbitCanOverlap(self):
        d = trace()
        d["samples"][5]["current"] = False
        summarize(d, 4, False)
        for index in (0, 7, -1):
            with self.assertRaises(ValueError):
                d["samples"][index]["current"] = False
                summarize(d, 4, False)
            d["samples"][index]["current"] = True

    def testRejectsOffscreenTimeAndMissingCancellation(self):
        with self.assertRaises(ValueError):
            summarize(trace(), 4, True)
        for field in ("intervalMs", "latencyMs"):
            d = trace()
            d["samples"][-1][field] = 0
            with self.assertRaises(ValueError):
                summarize(d, 4, False)
        d = trace()
        d["clock"] = "commandBuffer.completed"
        with self.assertRaises(ValueError):
            summarize(d, 4, False)
