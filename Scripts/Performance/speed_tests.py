import json
import tempfile
import unittest
from pathlib import Path

import speed


def timing(value):
    return {"median": value, "p95": value}


def live(value, quiet=True, similarity=None, scene="Dayroom"):
    pictures = [] if similarity is None else [{"samples": 1, "denoised": False, "milliseconds": 1, "similarity": similarity}]
    return {"scene": scene, "part": "live", "load": {"quiet": quiet}, "pictures": pictures,
            "timings": {"open": timing(400), "turn": timing(value), "changeLight": timing(20), "changeMaterial": timing(30)}}


class SpeedTests(unittest.TestCase):
    def test_change_uses_the_slowest_kind(self):
        self.assertEqual(speed.waits(live(10))["change"], 30)

    def test_verdict_uses_the_median_run_and_marks_busy_runs(self):
        rows = [live(10), live(12, quiet=False), live(90)]
        turn = next(s for s in speed.summarize(rows, "Apple M1 Pro") if s["wait"] == "turn")
        self.assertEqual((turn["milliseconds"], turn["pass"], turn["quiet"], turn["runs"]), (12, True, False, 3))

    def test_heavy_scene_has_its_own_target_on_m1_only(self):
        target = speed.CONFIG["targets"]["turn"]
        self.assertEqual(speed.column("Apple M1", True, target), 33)
        self.assertEqual(speed.column("Apple M4 Pro", True, target), 16.7)

    def test_a_picture_that_never_got_clean_is_a_miss(self):
        row = {"scene": "Hazel", "part": "final", "load": {"quiet": True}, "pictures": [], "timings": {}}
        final = next(s for s in speed.summarize([row], "Apple M1") if s["wait"] == "final1080")
        self.assertIsNone(final["milliseconds"])
        self.assertFalse(final["pass"])

    def test_judging_light_takes_the_first_good_picture(self):
        row = {"part": "traced", "timings": {"tracedFirstPicture": timing(80)}, "pictures": [
            {"samples": 1, "milliseconds": 80, "similarity": 0.7}, {"samples": 4, "milliseconds": 300, "similarity": 0.96},
            {"samples": 8, "milliseconds": 600, "similarity": 0.99}]}
        self.assertEqual(speed.waits(row), {"tracedFirst": 80, "tracedJudge": 300})

    def test_guard_reports_slower_and_changed(self):
        found = speed.compare([live(10, similarity=1.0)] * 3, [live(11, similarity=0.9)] * 3)
        self.assertEqual(len(found), 2)
        self.assertIn("10% slower", found[0])

    def test_guard_ignores_small_noisy_and_faster(self):
        self.assertEqual(speed.compare([live(10)] * 3, [live(10.3)] * 3), [])
        self.assertEqual(speed.compare([live(10), live(10), live(12)], [live(9.9), live(12), live(12)]), [])
        self.assertEqual(speed.compare([live(10)] * 3, [live(5)] * 3), [])

    def test_guard_reports_a_failed_part(self):
        self.assertTrue(speed.compare([live(10)], [{"scene": "Dayroom", "part": "live", "error": "boom"}]))

    def test_neighbours_leave_out_our_children(self):
        self.assertEqual(speed.others_cpu([(1, 0, 5.0), (10, 1, 50.0), (11, 10, 90.0), (12, 11, 90.0)], [10]), 5.0)

    def test_costs_add_up_and_are_sorted(self):
        row = live(40)
        row["timings"].update(turnWithoutEffects=timing(30), turnQuarterPixels=timing(16), turnProcessor=timing(1),
                              changeLight=timing(60), changeLightEvaluate=timing(15))
        found = speed.costs([row])["Dayroom"]
        self.assertEqual(found["turn"][0], ("other work per pixel", 22.0))
        self.assertAlmostEqual(sum(v for _, v in found["turn"]), 40, places=1)
        self.assertEqual(found["change"], [("drawing the view", 40), ("working out the scene again", 15), ("shadows and the rest", 5)])

    def test_only_harmless_settings_reach_the_tool(self):
        self.assertLessEqual(set(speed.environment()), {"HOME", "PATH", "TMPDIR"})

    def test_report_writes_both_files(self):
        with tempfile.TemporaryDirectory() as folder:
            Path(folder, "machine.json").write_text(json.dumps({"chip": "Apple M1", "macOS": "1"}))
            Path(folder, "Dayroom.live.run1.json").write_text(json.dumps(live(10)))
            self.assertFalse(speed.report(folder))
            self.assertIn("Dayroom", Path(folder, "summary.md").read_text())


if __name__ == "__main__":
    unittest.main()
