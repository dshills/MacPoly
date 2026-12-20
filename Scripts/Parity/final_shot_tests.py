"""Negative controls for the independent P16 film checks."""
import unittest
try:
    import numpy as np
    import final_shot_verify as shot
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Use Blender's bundled Python for the NumPy and OpenEXR controls") from error


class FinalShotTests(unittest.TestCase):
    def test_stereo_delay_and_missing_channel(self):
        rng = np.random.default_rng(42)
        original = rng.standard_normal((48_000, 2), dtype=np.float32)
        delayed = np.pad(original, ((4, 0), (0, 0)))[:-4]
        self.assertEqual(shot.audio_offsets(original, delayed, 1000)["offsets"], [4, 4])
        with self.assertRaises(AssertionError):
            shot.audio_offsets(original, delayed, 1)
        with self.assertRaises(AssertionError):
            shot.audio_offsets(original, original * [1, 0], 1000)

    def test_frame_order_and_duplicates(self):
        patterns = np.eye(4) * 2
        self.assertEqual(shot.order(patterns, patterns), 1)
        for indices in ([0, 1, 3, 2], [0, 1, 1, 3]):
            with self.assertRaises(AssertionError):
                shot.order(patterns[indices], patterns)

    def test_route_follows_tracked_location(self):
        frame = np.zeros((20, 20, 3), np.uint8)
        exposure = dict(frame=7, strokes=[dict(points=[dict(position=[4, 6, 0]), dict(position=[14, 6, 0])])])
        frame[6, 9] = [109, 215, 243]
        self.assertEqual(shot.overlay_segments(frame, exposure), 1)
        with self.assertRaises(AssertionError):
            shot.overlay_segments(np.roll(frame, 8, axis=0), exposure)

    def test_matte_selects_trim_before_premultiplied_over(self):
        plate = np.array([[[.8, .8, .8, 1.]]])
        beauty = np.array([[[.2, .3, .4, .5]]])
        ink = np.array([[[.25, 0, 0, .25]]])
        for selected, expected in [(False, [.6, .7, .8]), (True, [.59, .655, .74])]:
            printed = shot.compose(beauty, np.array([[selected]]), plate, ink)
            expected_rgb = np.array(expected) * .75 + [.25, 0, 0]
            np.testing.assert_allclose(printed[0, 0], [*expected_rgb, 1])


if __name__ == "__main__":
    unittest.main()
