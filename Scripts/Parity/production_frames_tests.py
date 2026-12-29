"""Negative controls for the delivery and filter comparisons."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from production_frames import validate, verify_crop, verify_repeat
from window_filter import compare


class ProductionFrames(unittest.TestCase):
    def testOffsetAndAllChannels(self):
        rgba = bytes(range(80))
        region = rgba[28:36] + rgba[48:56]
        verify_crop(rgba, 5, 2, 1, 2, 2, region)
        for wrong in (region[:-1], region[:-1] + b"\x00", rgba[0:8] + rgba[20:28]):
            with self.assertRaises(ValueError):
                verify_crop(rgba, 5, 2, 1, 2, 2, wrong)

    def testMatchingRepeatSkipsDecodeAndDiagnostic(self):
        with tempfile.TemporaryDirectory() as folder, patch("production_frames.decode") as decode:
            verify_repeat(Path(folder), 1, 1, 0, bytes(4), "same", "same")
            decode.assert_not_called()
            self.assertEqual(list(Path(folder).iterdir()), [])

    def testChangedBaselineCannotProduceMisleadingDiagnostic(self):
        with tempfile.TemporaryDirectory() as folder, patch("production_frames.decode", return_value=bytes(4)):
            with self.assertRaisesRegex(ValueError, "Baseline changed"):
                verify_repeat(Path(folder), 1, 1, 0, bytes(4), "original", "different")
            self.assertEqual(list(Path(folder).iterdir()), [])

    def failedRepeat(self, full, repeat, width):
        with tempfile.TemporaryDirectory() as folder, patch("production_frames.decode", return_value=full) as decode:
            out = Path(folder)
            height = len(full) // (width*4)
            with self.assertRaisesRegex(ValueError, "Nonrepeatable pixels.*repeat-2-diff.json"):
                verify_repeat(out, width, height, 2, repeat, hashlib.sha256(full).hexdigest(),
                              hashlib.sha256(repeat).hexdigest())
            decode.assert_called_once_with(out / f"{width}-full.png", width, height)
            return json.loads((out / f"{width}-repeat-2-diff.json").read_bytes())

    def testOneLevelAlphaChangeFailsAndPersists(self):
        full = bytes(range(60))
        result = self.failedRepeat(full, full[:-1] + bytes([58]), 5)
        self.assertEqual(result["changedPixels"], 1)
        self.assertEqual(result["maxChannelDelta"], 1)
        self.assertEqual(result["boundsInclusive"], dict(left=4, top=2, right=4, bottom=2))
        self.assertEqual(result["firstChanges"], [
            dict(x=4, y=2, fullRGBA=[56, 57, 58, 59], repeatRGBA=[56, 57, 58, 58])])

    def testMultipleChannelsCountOnceAndBoundsIncludeUnlistedPixels(self):
        full = bytes(7*5*4)
        repeat = bytearray(full)
        for index in range(9, 17):
            repeat[index*4:index*4+4] = bytes([1, 2, 3, 4])
        repeat[29*4] = 255
        result = self.failedRepeat(full, repeat, 7)
        self.assertEqual(result["changedPixels"], 9)
        self.assertEqual(result["maxChannelDelta"], 255)
        self.assertEqual(result["boundsInclusive"], dict(left=0, top=1, right=6, bottom=4))
        self.assertEqual([(p["x"], p["y"]) for p in result["firstChanges"]],
                         [(2, 1), (3, 1), (4, 1), (5, 1), (6, 1), (0, 2), (1, 2), (2, 2)])

    def testResumeRequiresEveryTile(self):
        metrics = dict(totalTiles=4, completedTiles=4, resumedTiles=4, retriedTiles=0,
                       denoiseMilliseconds=0, elapsedMilliseconds=12)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "test.png"
            path.write_bytes(b"test")
            receipt = dict(status="ok", errors=[], documentHash="doc",
                           outputs=[dict(frame=0, path=str(path), bytes=4)],
                           result=dict(width=97, height=89, engine="metal", sampleStart=0,
                                       samplesPerPixel=4, metrics=metrics))
            validate(receipt, path, (97, 89), 64, True)
            for field, changed in (("resumedTiles", 3), ("completedTiles", 3), ("retriedTiles", 1),
                                   ("denoiseMilliseconds", 1), ("elapsedMilliseconds", float("nan"))):
                with self.assertRaises(ValueError):
                    validate(dict(receipt, result=dict(receipt["result"], metrics={**metrics, field: changed})),
                             path, (97, 89), 64, True)


class GlassControl(unittest.TestCase):
    def setUp(self):
        self.ref = dict(blender="fixture", build="test", device="CPU", sky=204/512, glossyDefault=1,
                        filter="BLACKMAN_HARRIS", filterWidth=1.5, maxBounces=4, adaptive=False, denoise=False,
                        rows=[dict(glossy=g, glass=p, seed=s, side=48, spp=2048,
                                   mean=.00665 - g*.0014 if p else .00718)
                              for g in (0, .5, 1) for p in (False, True) for s in range(200, 204)])
        self.trials = {}
        for eng in ("cpu", "metal"):
            for mode, light in (("glass", .00665), ("open", .00718)):
                rows = [dict(start=262144+i*2048, samples=2048,
                             rgb=[light+i*.000001, light, light-.000001]*2304) for i in range(4)]
                self.trials[eng+"-"+mode] = dict(device="CPU" if eng == "cpu" else "GPU", engine=eng,
                    batch=16, side=48, budget=0, glassPane=mode=="glass", rows=rows)

    def testPairAndDuplicate(self):
        compare(self.ref, self.trials)
        rows = self.trials["metal-glass"]["rows"]
        rows[0]["rgb"] = rows[1]["rgb"]
        with self.assertRaisesRegex(ValueError, "repeated"):
            compare(self.ref, self.trials)

    def testOpenControlAtHalfStrength(self):
        self.ref["rows"][8]["mean"] *= .95
        with self.assertRaisesRegex(ValueError, "Open control"):
            compare(self.ref, self.trials)

    def testMismatchedDevice(self):
        self.trials["metal-open"]["device"] = "Second GPU"
        with self.assertRaisesRegex(ValueError, "Device"):
            compare(self.ref, self.trials)


if __name__ == "__main__":
    unittest.main()
