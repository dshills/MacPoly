"""CPU-only controls for the paired Solstice benchmark. Use Blender's Python."""
from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

try:
    import production_cycles as bench
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR", "PyOpenColorIO"}:
        raise
    raise unittest.SkipTest("Use Blender's Python") from error


def scores(**changes):
    return dict(dict(relativeRMSE=.03, displaySSIM=.98, silhouetteDisagreement=0, alphaMax=0,
                     regionRMSE=dict(cap=.05, glass=.05, shadow=.05)), **changes)


def metal(image):
    metrics = dict(totalTiles=35, completedTiles=35, resumedTiles=0, retriedTiles=0,
                   elapsedMilliseconds=1000, outputMilliseconds=20, tracingMilliseconds=950,
                   denoiseMilliseconds=0)
    result = dict(engine="metal", width=800, height=560, sampleStart=8192, samplesPerPixel=256,
                  indirectClamp=10, metrics=metrics, encodingMilliseconds=30)
    return dict(command="render", exitCode=0, status="ok", documentHash="doc", errors=[],
                outputs=[dict(kind="exr", path=str(image), frame=0, bytes=image.stat().st_size)],
                result=result)


def cycles():
    receipt = dict(version=bench.PINNED, engine="cycles", fixture="Solstice.json", triangles=24836,
                   device=["Apple"], width=800, height=560, samples=256, seed=9041, seconds=.8)
    settings = dict(engine="CYCLES", device="GPU", devices=[["METAL", "Apple"]], samples=256,
                    seed=9041, adaptive=False, denoise=False, clampIndirect=10, bounces=[8]*4)
    return receipt, settings


class PairedRenderTests(unittest.TestCase):
    def testNeutralControlRequiresExplicitSceneAndTriangleCount(self):
        receipt, settings = cycles()
        receipt.update(fixture="Watch.json", triangles=119423)
        with self.assertRaises(ValueError):
            bench.cycles_timing(receipt, settings, 256, 9041)
        for scene, count in (("Watch.json", 119422), ("Lounge.json", 119423)):
            with self.assertRaises(ValueError):
                bench.cycles_timing(receipt, settings, 256, 9041, fixture=scene, triangles=count)
        for t in (float("inf"), -1, True):
            with self.assertRaises(ValueError):
                bench.cycles_timing(dict(receipt, seconds=t), settings, 256, 9041,
                                    fixture="Watch.json", triangles=119423)
        self.assertEqual(bench.cycles_timing(receipt, settings, 256, 9041,
                                            fixture="Watch.json", triangles=119423), dict(seconds=.8))

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.report = self.root / "report.json"

    def read(self):
        return json.loads(self.report.read_bytes())

    def testBothTrialsRequiredAtSameLevelAndEnginesStopSeparately(self):
        calls = []

        def candidate(engine, spp, trial):
            calls.append((engine, spp, trial))
            return dict(sha256=str(len(calls)), metrics=trial, wallSeconds=len(calls),
                        timing=dict(seconds=len(calls) - .5))

        with patch.object(bench.artist_render, "checks", side_effect=lambda trial: {
                "quality": len(calls) > 4 or trial not in (8192, 9041),
                "alpha": not (len(calls) == 7)}) as checks, redirect_stdout(StringIO()):
            self.assertTrue(bench.benchmark({}, self.report, candidate))
        self.assertEqual(calls, [
            ("macpoly", 256, 0), ("macpoly", 256, 8192), ("cycles", 256, 9041), ("cycles", 256, 9042),
            ("macpoly", 512, 0), ("macpoly", 512, 8192), ("cycles", 512, 9041), ("cycles", 512, 9042),
            ("cycles", 1024, 9041), ("cycles", 1024, 9042)])
        self.assertEqual(checks.call_count, 10)
        report = self.read()
        self.assertTrue(report["complete"] and report["passed"])
        self.assertEqual(report["engines"]["macpoly"]["firstPassingSPP"], 512)
        self.assertEqual(report["engines"]["cycles"]["firstPassingSPP"], 1024)
        self.assertEqual(report["engines"]["cycles"]["levels"][-1]["medianWallSeconds"], 9.5)
        self.assertEqual(report["engines"]["cycles"]["levels"][-1]["medianTiming"]["seconds"], 9)

    def testMissingQualityAtEveryLevelDoesNotPass(self):
        def candidate(engine, spp, trial):
            values = scores()
            if trial == 9042:
                values["regionRMSE"]["shadow"] = .05001
            if trial == 0:
                values["alphaMax"] = 1e-7
            return dict(sha256=str(trial), metrics=values, wallSeconds=1, timing=dict(seconds=.8))
        with redirect_stdout(StringIO()):
            self.assertFalse(bench.benchmark({}, self.report, candidate))
        report = self.read()
        self.assertTrue(report["complete"])
        self.assertFalse(report["passed"])
        for engine in report["engines"].values():
            self.assertIsNone(engine["firstPassingSPP"])
            self.assertEqual([row["spp"] for row in engine["levels"]], [256, 512, 1024, 2048, 4096])
            self.assertTrue(all(len(row["trials"]) == 2 for row in engine["levels"]))

    def testInterruptedPairCannotQualify(self):
        def candidate(engine, spp, trial):
            if trial:
                raise KeyboardInterrupt
            return dict(sha256="first", metrics=scores(), wallSeconds=1, timing=dict(seconds=.8))
        with self.assertRaises(KeyboardInterrupt), redirect_stdout(StringIO()):
            bench.benchmark({}, self.report, candidate)
        report = self.read()
        self.assertFalse(report["complete"] or report["passed"])
        rows = report["engines"]["macpoly"]["levels"]
        self.assertEqual(len(rows[0]["trials"]), 1)
        self.assertFalse(rows[0]["passed"])

    def testRepeatedImageCannotCountAsTwoTrials(self):
        with self.assertRaisesRegex(ValueError, "Identical"), redirect_stdout(StringIO()):
            bench.benchmark({}, self.report, lambda *args: dict(sha256="copy", metrics=scores(),
                                                               wallSeconds=1, timing=dict(seconds=.8)))
        self.assertFalse(self.read()["passed"])

    def testRejectObsoleteCalibrationFixture(self):
        old = "a63e0210d7c2cd8dce93dc6e5934c5cad3a3d91c1e7d9586a065cbc4999cc4c5"
        with patch.object(bench, "file_hash", return_value=old), \
                patch.object(bench.subprocess, "run") as process, self.assertRaisesRegex(ValueError, "fixture"):
            bench.run(self.root, self.root / "new", Path("cli"), Path("blender"))
        process.assert_not_called()

    def testReferencePinAndDocumentBeforeMeasuring(self):
        fixture = self.root / "Solstice.json"
        fixture.write_bytes(b"current studio")
        cli = self.root / "cli"
        cli.write_bytes(b"executable")
        blender = self.root / "Blender"
        blender.write_bytes(b"pinned blender")
        reference = self.root / "mean.exr"
        identity = dict(inputs=dict(studio=bench.file_hash(fixture), driver=bench.file_hash(bench.DRIVER),
                                    blender=bench.file_hash(blender)), images={reference.name: "mean"})
        document = json.loads(bench.artist_render.STUDIO.with_name("Calibrated.json").read_bytes())["documentHash"]
        valid = dict(status="ok", documentHash=document, result=dict(valid=True))
        output = self.root / "new"
        with patch.object(bench, "STUDIO_SHA", bench.file_hash(fixture)), \
                patch.dict(bench.REFERENCES, {bench.PINNED: ("build", bench.file_hash(blender))}), \
                patch.object(bench.studio_report, "verify_reference", return_value=(reference, identity)) as verify, \
                patch.object(bench.subprocess, "check_output") as check, \
                patch.object(bench, "measure", side_effect=KeyboardInterrupt) as measure:
            check.return_value = json.dumps(dict(valid, documentHash="other"))
            with self.assertRaisesRegex(ValueError, "document"):
                bench.run(self.root, output, cli, blender)
            verify.assert_not_called()
            check.return_value = json.dumps(valid)
            with patch.dict(identity["inputs"], driver="obsolete"), self.assertRaisesRegex(ValueError, "inputs"):
                bench.run(self.root, output, cli, blender)
            measure.assert_not_called()
            with self.assertRaises(KeyboardInterrupt):
                bench.run(self.root, output, cli, blender)
            verify.assert_called_with(self.root, 32)
            audit = self.root / "replay-audit.json"
            audit.write_text(json.dumps(dict(images={}, inputs=identity["inputs"])))
            with self.assertRaisesRegex(ValueError, "Replay audit"):
                bench.run(self.root, self.root / "mismatched", cli, blender)
            self.assertEqual((output / fixture.name).read_bytes(), fixture.read_bytes())
            with self.assertRaisesRegex(ValueError, "new output"):
                bench.run(self.root, output, cli, blender)

    def testMacReceiptRejectsWrongInputsAndCountsOverlapOnce(self):
        image = self.root / "frame.exr"
        image.write_bytes(b"test")
        def timing(receipt):
            return bench.mac_timing(receipt, image, 256, 8192, "doc")
        timing_row = timing(metal(image))
        self.assertEqual(timing_row["elapsedSeconds"], 1)
        self.assertEqual(timing_row["encodingSeconds"], .03)
        self.assertEqual(timing_row["renderAndEncodeSeconds"], 1.01)
        for key, value in (("documentHash", "other"), ("sampleStart", 0), ("samplesPerPixel", 512),
                           ("indirectClamp", 0), ("engine", "cpu"), ("totalTiles", 12),
                           ("retriedTiles", 1), ("resumedTiles", 2), ("denoiseMilliseconds", .1),
                           ("outputMilliseconds", 40), ("encodingMilliseconds", float("nan"))):
            row = metal(image)
            target = next(d for d in (row, row["result"], row["result"]["metrics"]) if key in d)
            target[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                timing(row)

    def testCyclesRequiresSameSeedAndMetalSettings(self):
        self.assertEqual(bench.cycles_timing(*cycles(), 256, 9041), dict(seconds=.8))
        for key, value in (("seed", 9042), ("samples", 512), ("version", "other"),
                           ("device", []), ("seconds", -1), ("width", 801), ("triangles", 1),
                           ("devices", [["CPU", "Apple"]]), ("bounces", [8, 4, 8, 8]),
                           ("denoise", True), ("adaptive", True), ("clampIndirect", 0)):
            receipt, settings = cycles()
            (receipt if key in receipt else settings)[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                bench.cycles_timing(receipt, settings, 256, 9041)

    def testTimingSurvivesInterruptedComparison(self):
        def render(args, *, stdout, stderr, check):
            image = args[args.index("--output") + 1]
            image.write_bytes(b"image")
            stdout.write(json.dumps(metal(image)).encode())
            stderr.write(b"tiles complete")

        with patch.object(bench.subprocess, "run", side_effect=render), \
                patch.object(bench.subprocess, "check_output", side_effect=KeyboardInterrupt), \
                patch.object(bench.time, "perf_counter", side_effect=[7., 8.5]), \
                redirect_stdout(StringIO()), self.assertRaises(KeyboardInterrupt):
            bench.measure("macpoly", 256, 8192, self.root, "cli", "blender", self.root / "mean", {}, "doc")
        candidate = json.loads((self.root / "macpoly-256-8192.candidate.json").read_bytes())
        self.assertEqual(candidate["wallSeconds"], 1.5)
        self.assertEqual(candidate["timing"]["renderAndEncodeSeconds"], 1.01)
        self.assertNotIn("passed", candidate)
        self.assertEqual((self.root / "macpoly-256-8192.log").read_bytes(), b"tiles complete")

    def testRenderCommands(self):
        image = self.root / "trial.exr"
        cli = bench.command("macpoly", 4096, 8192, image, "cli", "blender")
        self.assertNotIn("--passes", cli)
        self.assertIn("--no-denoise", cli)
        for key, expected in (("--spp", "4096"), ("--sample-start", "8192"), ("--engine", "metal"),
                              ("--tile-size", "128"), ("--bounces", "8"), ("--clamp-indirect", "10")):
            self.assertEqual(cli[cli.index(key)+1], expected)
        args = bench.command("cycles", 1024, 9042, image, "cli", "blender")
        self.assertEqual(args[-5:], ["--", self.root, "cycles", "1024", "9042"])
        self.assertEqual(args[args.index("--python")+1], bench.DRIVER)


if __name__ == "__main__":
    unittest.main()
