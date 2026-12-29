"""Regression checks for the separation of production observations and release evidence."""
from collections import Counter
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import parity_scorecard as card
from production_delivery import CROP, launch, sha
from production_frames import varied
from qualification import Verdict

BASE = "1" * 40


def campaign():
    check = dict(stream="Modeling", gate="Q11", name="Duct", revision="2"*40, machine="CPU",
                 evidence="GridFillTests", status="passed", detail="</script><script>alert(1)</script>")
    return dict(schema=1, base=BASE, checks=[check], next={s: "Reproduce" for s in card.STREAMS})


class Scorecard(unittest.TestCase):
    def testIsolatedEvidence(self):
        result = card.score(campaign())
        self.assertEqual(len(result["gates"]), 72)
        self.assertEqual({r["verdict"] for r in result["gates"]}, {"unverified"})
        self.assertFalse(result["qualificationSupplied"])
        with TemporaryDirectory() as tmp:
            out = Path(tmp)
            card.write(result, out)
            self.assertEqual(card.load(out / "scorecard.json"), result)
            self.assertNotIn("</script><script>alert", (out / "index.html").read_text())

    def testDuplicates(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp) / "input.json"
            path.write_text('{"status":"failed","status":"passed"}')
            with self.assertRaises(ValueError):
                card.load(path)
        data = campaign()
        data["checks"] *= 2
        with self.assertRaises(ValueError):
            card.score(data)

    def testMixedResults(self):
        verdict = Verdict()
        verdict.identity = dict(commit=BASE)
        verdict.fail("Q11", "bad seam")
        report = verdict.finish()
        actual = card.score(campaign(), qualification=report)
        self.assertEqual(next(r for r in actual["gates"] if r["id"] == "Q11")["verdict"], "failed")
        with self.assertRaises(ValueError):
            card.formal(report, "3"*40)
        report["gates"]["Q11"]["verdict"] = "unverified"
        report.update(summary={"unverified": 72}, verdict="unverified")
        with self.assertRaises(ValueError):
            card.formal(report, BASE)

    def testMinimumEvidence(self):
        verdict = Verdict()
        verdict.identity = dict(commit=BASE, sha256="a"*64, products=dict(app="b"*64, cli="c"*64),
                                references={k: dict(sha256="d"*64) for k in card.REFERENCES})
        verdict.counts.update(candidate=1, review=5, Q21=1)
        with self.assertRaises(ValueError):
            card.formal(verdict.finish(), BASE)
        verdict.counts["Q21"] = Counter(g for g, *_ in card.expected_matrix())["Q21"]
        self.assertEqual(card.formal(verdict.finish(), BASE)["Q21"]["verdict"], "qualified")
        verdict.fail("review", "withheld")
        self.assertEqual(card.formal(verdict.finish(), BASE)["Q21"]["verdict"], "unverified")

    def testInvalidRenderTimings(self):
        for pair in ([1], [1, 0], [True, 1], [1, float("inf")]):
            data = campaign()
            data["checks"][0].update(stream="Rendering", gate="Q21", fullSeconds=pair)
            with self.assertRaises(ValueError):
                card.score(data)

    def testInvisibleRGB(self):
        self.assertFalse(varied(bytes([255, 0, 0, 0, 0, 0, 0, 0])))
        self.assertTrue(varied(bytes([255, 0, 0, 255, 0, 0, 0, 255])))

    def testCancellationRequiresProgress(self):
        with TemporaryDirectory() as tmp, patch("production_delivery.subprocess.Popen") as popen:
            child = popen.return_value.__enter__.return_value
            child.wait.return_value = 130
            def fake(*args, stdout, **kwargs):
                stdout.write(b'{"exitCode":130,"command":"render","warnings":[]}')
                return popen.return_value
            popen.side_effect = fake
            child.stderr = [b"Tiles 1/221, resumed 1\n"]
            with self.assertRaises(ValueError):
                launch([], Path(tmp)/"wrong", True)
            child.send_signal.assert_not_called()
            child.stderr = [b"Tiles 1/221, resumed 0\n"] * 2
            launch([], Path(tmp)/"accepted", True)
            child.send_signal.assert_called_once()


class Delivery(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.path = root / "report.json"
        self.frames, self.images = {}, {}
        self.report = dict(schema=1, width=3840, height=2160, machine="M4", macOS="test",
                           checkout=BASE, scene="CinematicWatchMacro", cliSHA256="c"*64,
                           documentHash=card.SCENES["CinematicWatchMacro"], stage="complete", status="passed", renders=self.frames)
        common = dict(documentHash=card.SCENES["CinematicWatchMacro"], command="render", warnings=[])
        self.frames["interrupt"] = dict(exitCode=130, published=False)
        (root / "interrupt.log").write_text("Tiles 1/221, resumed 0\n")
        (root / "interrupt.json").write_text(json.dumps(dict(
            common, status="cancelled", exitCode=130, result=None, outputs=[], errors=[dict(code="cli.tiles")])))
        for label in ("full", "repeat", "odd", "resume", "cached"):
            resumed = label in ("resume", "cached")
            crop = [1407, 697, 1027, 769] if resumed else list(CROP) if label == "odd" else None
            w, h = crop[2:] if crop else (3840, 2160)
            tile = 64 if resumed else 256
            n = ((w+tile-1)//tile)*((h+tile-1)//tile)
            m = dict(completedTiles=n, totalTiles=n, retriedTiles=0, denoiseMilliseconds=0,
                     resumedTiles=n if label == "cached" else int(resumed), elapsedMilliseconds=20,
                     tracingMilliseconds=0 if label == "cached" else 10)
            png = root / (label+".png")
            png.write_bytes(b"image")
            receipt = dict(common, status="ok", errors=[], exitCode=0,
                           outputs=[dict(frame=0, path=str(png), bytes=5, kind="png")],
                           result=dict(engine="metal", width=w, height=h, metrics=m,
                                       samplesPerPixel=4, sampleStart=0))
            png.with_suffix(".json").write_text(json.dumps(receipt))
            pixels = b"\x00\x00\x00\xff" * (w*h)
            if not crop:
                pixels = b"\xff"+pixels[1:]
            self.images[label] = pixels
            self.frames[label] = dict(wallSeconds=0.1, metrics=m, tileSize=tile, crop=crop,
                                      pngSHA256=sha(b"image"), rgbaSHA256=sha(pixels))

    def check(self):
        self.path.write_text(json.dumps(self.report))
        with patch.object(card, "decode", side_effect=lambda p, w, h: self.images[p.stem]):
            return card.delivery(self.path, BASE)

    def testReplay(self):
        self.assertEqual(self.check()["status"], "passed")
        self.images["odd"] = b"\xff"+self.images["odd"][1:]
        self.frames["odd"]["rgbaSHA256"] = sha(self.images["odd"])
        with self.assertRaisesRegex(ValueError, "mismatches"):
            self.check()

    def testMissingProgressAndStaleBuild(self):
        with self.assertRaisesRegex(ValueError, "Unexpected delivery input"):
            self.path.write_text(json.dumps(self.report))
            card.delivery(self.path, "f"*40)
        self.path.with_name("interrupt.log").write_text("Tiles 1/221, resumed 1")
        with self.assertRaisesRegex(ValueError, "Missing interruption progress"):
            self.check()

    def testRelabeledScene(self):
        self.report["scene"] = "HypercarStudioReveal"
        with self.assertRaisesRegex(ValueError, "Wrong fixture"):
            self.check()

    def testRestart(self):
        self.frames["resume"]["metrics"]["resumedTiles"] = 221
        with self.assertRaises(ValueError):
            self.check()
        self.report.update(status="failed", stage="resume", error="incomplete")
        self.assertEqual(self.check()["status"], "failed")
        self.report.update(status="passed", stage="complete")
        with self.assertRaisesRegex(ValueError, "Incomplete delivery"):
            self.check()


if __name__ == "__main__":
    unittest.main()
