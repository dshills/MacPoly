"""Negative controls for the delivery and filter comparisons."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from production_frames import run, validate, verify_crop, verify_repeat
from window_filter import compare


class ProductionFrames(unittest.TestCase):
    def testDenoiseAndStrictPixelComparisons(self):
        from challenge_repeat import difference
        from production_frames import validate_metrics
        m = dict(completedTiles=1, totalTiles=1, retriedTiles=0, resumedTiles=0,
                 elapsedMilliseconds=250, tracingMilliseconds=210, denoiseMilliseconds=20)
        validate_metrics(m, 1, False, False, denoised=True)
        with self.assertRaises(ValueError):
            validate_metrics(m, 1, False, False)
        for bad in (0, -1, float("nan"), True):
            with self.assertRaises(ValueError):
                validate_metrics(dict(m, denoiseMilliseconds=bad), 1, False, False, denoised=True)
        self.assertEqual(difference(bytes(8), bytes(8)), dict(changed=0, peak=0))
        self.assertEqual(difference(bytes(8), bytes([1,2,0,0,0,0,0,3])), dict(changed=2, peak=3))
        with self.assertRaises(ValueError):
            difference(bytes(4), bytes(8))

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

    def testNormalDriverKeepsBothSizesAndCheckpointCrops(self):
        commands = []

        def render(args, *, stdout, **kwargs):
            path = args[args.index("--output")+1]
            self.assertEqual(args[args.index("--spp")+1], "4")
            self.assertNotIn("--sample-start", args)
            self.assertEqual("--checkpoint-dir" in args, "--crop" in args)
            commands.append(path.stem)
            stdout.write(b'{"documentHash":"doc","warnings":[]}')

        with tempfile.TemporaryDirectory() as folder, patch("production_frames.subprocess.run", side_effect=render), \
             patch("production_frames.validate", return_value=dict(elapsedMilliseconds=10)), \
             patch("production_frames.decode", return_value=bytes(range(64))), \
             patch("production_frames.verify_crop") as check_crop, patch("production_frames.print"):
            run(Path(__file__), "HypercarStudioReveal", Path(folder)/"new", 3)
            self.assertEqual(check_crop.call_count, 4)
        self.assertEqual(commands, ["1920-full", "1920-crop", "1920-resume", "3840-full", "3840-crop",
                                    "3840-resume", "1920-repeat-0", "3840-repeat-0", "3840-repeat-1",
                                    "1920-repeat-1", "1920-repeat-2", "3840-repeat-2"])

    def testResumeRequiresEveryTile(self):
        metrics = dict(totalTiles=4, completedTiles=4, resumedTiles=4, retriedTiles=0,
                       denoiseMilliseconds=0, elapsedMilliseconds=12, tracingMilliseconds=0)
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "test.png"
            path.write_bytes(b"test")
            receipt = dict(status="ok", errors=[], documentHash="doc",
                           outputs=[dict(frame=0, path=str(path), bytes=4)],
                           result=dict(width=97, height=89, engine="metal", sampleStart=0,
                                       samplesPerPixel=4, metrics=metrics))
            validate(receipt, path, (97, 89), 64, True)
            with self.assertRaises(ValueError):
                validate(receipt, path, (97, 89), 64, True, engine="cpu")
            for count in (0, 1, 3, 4, 5, -1, 1.5, True):
                candidate = dict(receipt, result=dict(receipt["result"], metrics={**metrics, "resumedTiles": count, "tracingMilliseconds": 5}))
                if type(count) is int and 0 < count < 4:
                    validate(candidate, path, (97, 89), 64, True, partial=True)
                else:
                    with self.assertRaises(ValueError):
                        validate(candidate, path, (97, 89), 64, True, partial=True)
                with self.assertRaises(ValueError):
                    validate(candidate, path, (97, 89), 64, False, partial=True)
            for field, changed in (("resumedTiles", 3), ("completedTiles", 3), ("retriedTiles", 1),
                                   ("denoiseMilliseconds", 1), ("tracingMilliseconds", 2), ("elapsedMilliseconds", float("nan"))):
                with self.assertRaises(ValueError):
                    validate(dict(receipt, result=dict(receipt["result"], metrics={**metrics, field: changed})),
                             path, (97, 89), 64, True)


class HypercarEdge(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.out = Path(folder.name) / "frames"
        self.cli = Path(folder.name) / "mock-cli"
        self.cli.write_bytes(b"mock")
        self.rgba = bytes(range(256))*1024
        self.invalid = {}
        self.calls = []
        for target, effect in (("subprocess.run", self.render), ("decode", self.decode), ("print", None)):
            mock = patch("production_frames." + target, side_effect=effect)
            mock.start()
            self.addCleanup(mock.stop)

    def render(self, args, *, env, check, stdout, stderr):
        self.assertTrue(check)
        path = args[args.index("--output")+1]
        self.assertEqual(args[:2], [self.cli, "render-tiles"])
        self.assertEqual(args[2].name, "HypercarStudioReveal.macpoly")
        self.assertEqual(args[3:], ["--engine", "metal", "--frame", "0", "--width", "1920", "--height", "1080",
                                   "--spp", "1", "--bounces", "4", "--tile-size", "256", "--no-denoise",
                                   "--json", "--output", path, "--crop", "1024,256,256,256", "--sample-start", "2"])
        path.write_bytes(b"test")
        self.calls.append(path.name)
        metrics = dict(totalTiles=1, completedTiles=1, resumedTiles=0, retriedTiles=0,
                       elapsedMilliseconds=10, denoiseMilliseconds=0, tracingMilliseconds=8)
        result = dict(engine="metal", width=256, height=256, sampleStart=2, samplesPerPixel=1, metrics=metrics)
        if len(self.calls) > 1:
            for key, value in self.invalid.items():
                (metrics if key in metrics else result)[key] = value
        receipt = dict(status="ok", errors=[], warnings=[], documentHash="doc", result=result,
                       outputs=[dict(frame=0, path=str(path), bytes=4)])
        stdout.write(json.dumps(receipt).encode())

    def decode(self, path, width, height):
        self.assertEqual((width, height), (256, 256))
        return self.rgba

    def testFreshLaunches(self):
        run(self.cli, "HypercarStudioReveal", self.out, 11, edge=True)
        self.assertEqual(self.calls, ["1920-edge-full.png"] + [f"1920-edge-repeat-{i}.png" for i in range(11)])
        report = json.loads((self.out / "report.json").read_bytes())
        self.assertEqual(report["hypercarEdge"]["target"], [1212, 295])
        self.assertEqual(len(report["renders"]), 12)
        for row in report["renders"].values():
            self.assertEqual(row["targetRGBA"], [240, 241, 242, 243])
            self.assertEqual(row["crop"], [1024, 256, 256, 256])

    def testOneLevelChangeReportsAbsolutePosition(self):
        changed = bytearray(self.rgba)
        changed[(39*256+188)*4+1] -= 1
        with patch("production_frames.decode", side_effect=[self.rgba, changed, self.rgba]):
            with self.assertRaisesRegex(ValueError, "Nonrepeatable pixels"):
                run(self.cli, "HypercarStudioReveal", self.out, 3, edge=True)
        self.assertEqual(len(self.calls), 2)
        detail = json.loads((self.out / "1920-edge-repeat-0-diff.json").read_bytes())
        self.assertEqual(detail["firstChanges"], [dict(x=1212, y=295, fullRGBA=[240, 241, 242, 243],
                                                      repeatRGBA=[240, 240, 242, 243])])
        self.assertEqual(detail["target"], detail["firstChanges"][0])
        self.assertEqual(detail["boundsInclusive"], dict(left=1212, top=295, right=1212, bottom=295))
        self.assertFalse((self.out / "report.json").exists())

    def testRejectWrongRepeatReceipt(self):
        for key, value in (("sampleStart", 0), ("samplesPerPixel", 4), ("resumedTiles", 1),
                           ("retriedTiles", 1), ("denoiseMilliseconds", 1), ("tracingMilliseconds", 0), ("width", 1920)):
            with self.subTest(key=key):
                self.calls.clear()
                self.invalid = {key: value}
                with self.assertRaises(ValueError):
                    run(self.cli, "HypercarStudioReveal", self.out / key, 1, edge=True)
                self.assertEqual(len(self.calls), 2)

    def testRejectWrongSceneOrRepeatCount(self):
        for scene, count, edge in (("P10-Solstice", 3, True), ("HypercarStudioReveal", 0, True),
                                   ("HypercarStudioReveal", 11, False)):
            with self.assertRaises(ValueError):
                run(self.cli, scene, self.out, count, edge)
        self.assertFalse(self.out.exists())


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
