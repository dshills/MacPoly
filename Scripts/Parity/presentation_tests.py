"""Measurement logic. No display required for these negative controls."""
import unittest

from presentation import LIMITS, summarize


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
