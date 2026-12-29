"""Synthetic EXR and receipt controls. No GPU or renderer required."""
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

try:
    import reflected_samples as probe
    import numpy as np
    import OpenEXR
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with the Python interpreter bundled with Blender") from error


class ReflectedSamples(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.out = Path(folder.name) / "renders"
        self.cli = Path(folder.name) / "macpoly"
        self.cli.write_bytes(b"test")
        self.calls = []
        self.extra_metrics = {}
        self.fold_normal = 0x3C99C000

    def render(self, args, *, stdout, check, **kwargs):
        self.assertTrue(check)
        self.assertTrue({"--passes", "--no-denoise", "--json"} <= set(args))
        self.assertNotIn("--checkpoint-dir", args)
        crossing = "--calibrated" in args
        adjacent = getattr(self, "adjacent", False)
        if adjacent:
            self.assertFalse(crossing)
        width, height, tile = ("1920", "1080", "96") if crossing or adjacent else ("3840", "2160", "256")
        for key, expected in (("width", width), ("height", height), ("bounces", "4"), ("tile-size", tile),
                              ("frame", "0"), ("engine", "metal"), ("spp", "1")):
            self.assertEqual(args[args.index("--" + key) + 1], expected)
        crop, sample = args[args.index("--crop") + 1], int(args[args.index("--sample-start") + 1])
        self.calls.append((crop, sample))
        path = args[args.index("--output") + 1]
        channels = self.planes()
        channels["ViewLayer.Depth.Z"][:] = int(crop.split(",")[0])
        if crop == "351,1551,1,1":
            channels["ViewLayer.ObjectID.ID"][:] = 17
            channels["ViewLayer.MaterialID.ID"][:] = 6
            channels["ViewLayer.Normal.X"].view(np.uint32)[:] = self.fold_normal
        if crossing:
            channels["ViewLayer.ObjectID.ID"][:] = 15
            channels["ViewLayer.MaterialID.ID"][:] = self.material
            channels["ViewLayer.Depth.Z"].view(np.uint32)[:] = 0x409cd2da
        if adjacent:
            channels["ViewLayer.ObjectID.ID"][:] = 55
            channels["ViewLayer.MaterialID.ID"][:] = self.material
            channels["ViewLayer.Depth.Z"].view(np.uint32)[:] = self.depth
        OpenEXR.File({}, channels).write(str(path))
        metrics = dict(completedTiles=1, totalTiles=1, resumedTiles=0, retriedTiles=0,
                       elapsedMilliseconds=2, tracingMilliseconds=1, denoiseMilliseconds=0)
        metrics.update(self.extra_metrics)
        result = dict(engine="metal", width=1, height=1, sampleStart=sample, samplesPerPixel=1, metrics=metrics)
        receipt = dict(status="ok", command="render", exitCode=0, warnings=[], errors=[], documentHash="scene",
                       outputs=[dict(frame=0, kind="exr", path=str(path), bytes=path.stat().st_size)], result=result)
        if crossing or adjacent:
            receipt["documentHash"] = "85b09fc990b2be8ad37394d34977ccb05d839dd35b2800979d6dc46bd4b511c1"
        stdout.write(json.dumps(receipt).encode())

    def planes(self):
        return {name: np.ones((1, 1), np.uint32 if name.endswith(".ID") else np.float32)
                for name in probe.CHANNELS}

    def testFreshLaunchesForEveryCoordinateAndSample(self):
        with patch.object(probe.subprocess, "run", side_effect=self.render):
            probe.run(self.cli, self.out, 2)
        self.assertEqual(self.calls, [(crop, sample) for crop, sample in (
            ("3189,1016,1,1", 0), ("1903,2108,1,1", 0), ("2674,1020,1,1", 1),
            ("1631,1552,1,1", 0), ("3187,159,1,1", 3), ("351,1551,1,1", 1)) for _ in range(3)])
        self.assertEqual(json.loads((self.out / "report.json").read_bytes())["channels"], 53)

    def testRepeatableWrongFoldFaceFails(self):
        self.fold_normal = 0x3C99E000
        with patch.object(probe.subprocess, "run", side_effect=self.render):
            with self.assertRaisesRegex(ValueError, "entry face"):
                probe.run(self.cli, self.out, 1)

    def testWatchChecksEverySampleAndBothCoordinates(self):
        with patch.object(probe.subprocess, "run", side_effect=self.render) as launch:
            probe.run(self.cli, self.out, 1, watch=True)
        self.assertEqual(self.calls, [(crop, sample) for crop in ("1967,1324,1,1", "2023,536,1,1")
                                     for sample in range(4) for _ in range(2)])
        for call in launch.call_args_list:
            self.assertEqual(call.args[0][2].name, "CinematicWatchMacro.macpoly")
        report = json.loads((self.out / "report.json").read_bytes())
        self.assertEqual(report["scene"], "CinematicWatchMacro")
        self.assertEqual(len(report["samples"]), 8)

    def testWatchCrossingRejectsRepeatableFarMaterial(self):
        with patch.object(probe.subprocess, "run", side_effect=self.render):
            self.material = 12
            with self.assertRaisesRegex(ValueError, "nearer Watch material"):
                probe.run(self.cli, self.out, 2, crossing=True)
            self.material = 9
            probe.run(self.cli, self.out.parent / "near", 2, crossing=True)
        self.assertEqual(self.calls, [("393,453,1,1", 38)] * 6)

    def testAdjacentCrossingChecksWinnerAndBothKnownDepths(self):
        self.adjacent = True
        with patch.object(probe.subprocess, "run", side_effect=self.render):
            for self.depth in (0x40a1a6d0, 0x40a1a6d1):
                self.material = 9
                with self.assertRaisesRegex(ValueError, "adjacent-depth"):
                    probe.run(self.cli, self.out.parent / str(self.depth), 1, adjacent=True)
                self.material = 12
                probe.run(self.cli, self.out.parent / f"near-{self.depth}", 1, adjacent=True)
        self.assertEqual(self.calls, [("814,328,1,1", 1)] * 8)

    def testAnyChangedWordFailsAndIdentifiesItsPass(self):
        original = self.planes

        def changed():
            planes = original()
            planes["ViewLayer.Glossy.G"][:] = -0.0 if len(self.calls) == 2 else 0.0
            if len(self.calls) == 2:
                planes["ViewLayer.Indirect.B"].view(np.uint32)[:] += 1
                planes["ViewLayer.MaterialID.ID"][:] = 7
            return planes

        with patch.object(self, "planes", changed), patch.object(probe.subprocess, "run", side_effect=self.render):
            with self.assertRaisesRegex(ValueError, "Nonrepeatable"):
                probe.run(self.cli, self.out, 1)
        sample = json.loads((self.out / "report.json").read_bytes())["samples"][0]
        self.assertEqual(sample["changedPasses"], ["Glossy", "Indirect", "MaterialID"])
        self.assertEqual(sample["changedBits"]["3189-1016-s0-1.exr"]["ViewLayer.Glossy.G"], "80000000")

    def testMissingExtraWrongTypeNonfiniteAndEmptyHitsFailEvenOnFirstCapture(self):
        path = self.out.with_suffix(".exr")
        for name, plane in [("Indirect.R", None), ("Extra.G", np.ones((1, 1), np.float32)),
                            ("Direct.R", np.ones((1, 1), np.float16)),
                            ("Position.Y", np.full((1, 1), np.nan, np.float32)),
                            ("ObjectID.ID", np.zeros((1, 1), np.uint32))]:
            with self.subTest(name=name):
                channels = self.planes()
                if plane is None:
                    del channels["ViewLayer." + name]
                else:
                    channels["ViewLayer." + name] = plane
                OpenEXR.File({}, channels).write(str(path))
                with self.assertRaises(ValueError):
                    probe.decode(path)

    def testRetriedAndResumedTilesCannotPass(self):
        for key in ("retriedTiles", "resumedTiles"):
            self.extra_metrics = {key: 1}
            with patch.object(probe.subprocess, "run", side_effect=self.render):
                with self.assertRaisesRegex(ValueError, "tile counts"):
                    probe.run(self.cli, self.out / key, 1)

    def testChangingInputsFailEvenForMatchingPixels(self):
        bits = {"ViewLayer.ObjectID.ID": "00000001", "ViewLayer.Depth.Z": "3f800000"}
        with patch.object(probe, "capture", side_effect=[("before", bits), ("after", bits)]):
            with self.assertRaisesRegex(ValueError, "document changed"):
                probe.run(self.cli, self.out / "scene", 1)
        with patch.object(probe.subprocess, "run", side_effect=self.render), \
                patch.object(probe, "file_hash", side_effect=["before", "after"]):
            with self.assertRaisesRegex(ValueError, "CLI changed"):
                probe.run(self.cli, self.out / "cli", 1)

    def testZeroRepeatsStaleFolderAndDuplicateCapturesFail(self):
        with self.assertRaisesRegex(ValueError, "At least one"):
            probe.run(self.cli, self.out, 0)
        with self.assertRaises(FileExistsError):
            probe.run(self.cli, self.out.parent, 1)
        bits = {"ViewLayer.ObjectID.ID": "00000001", "ViewLayer.Depth.Z": "3f800000"}
        with patch.object(probe, "capture", return_value=("scene", bits)):
            with self.assertRaisesRegex(ValueError, "distinct"):
                probe.run(self.cli, self.out, 1)


if __name__ == "__main__":
    unittest.main()
