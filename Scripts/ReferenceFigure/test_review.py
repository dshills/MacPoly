"""Offline comparison keeps both rigs and the reference distinct."""
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase

from review import gallery


class ReviewTests(TestCase):
    def test_standard_and_combined_playback(self):
        with TemporaryDirectory() as root:
            out = Path(root)
            starter = out/"Starter"
            (starter/"UI").mkdir(parents=True)
            for name in ["Art.png", "Portrait.png", "Garden.png", "March.png", "Duel.png",
                         "Starter/UI/figure-picture.png", "Walk.mp4", "Starter/Walk.mp4"]:
                (out/name).write_bytes(name.encode())
            regular = gallery(out/"Art.png", out)
            self.assertIn("Challenge · Duel camera", regular)
            self.assertEqual(regular.count("<video "), 1)
            pair = gallery(out/"Art.png", out, starter)
            self.assertEqual(pair.count("<video "), 2)
            self.assertEqual(pair.count("<figure>"), 6)
            self.assertEqual(pair.count("<button "), 6)
            self.assertIn("From Picture", pair)
            self.assertIn("Custom costume", pair)
            self.assertNotIn(root, pair)
            (out/"Expression.mp4").write_bytes(b"eyelids")
            expressive = gallery(out/"Art.png", out)
            self.assertEqual(expressive.count("<video "), 2)
            self.assertIn("Blink", expressive)
            self.assertEqual(gallery(out/"Art.png", out, starter).count("<video "), 3)

    def test_picture_pose_can_show_fingers_before_and_after(self):
        with TemporaryDirectory() as root:
            out = Path(root)
            starter = out/"Fit"
            (starter/"UI").mkdir(parents=True)
            for file in ("Garden.png", "Portrait.png", "Art.png", "Fit/UI/figure-match.png", "Fit/Walk.mp4", "Fit/Picture Pose.png"):
                (out/file).write_bytes(file.encode())
            self.assertNotIn('type="range"', gallery(out/"Art.png", out, starter))
            direct = gallery(out/"Art.png", out, starter, compare_starter=True)
            self.assertIn('data-stand alt="Picture Pose', direct)
            self.assertNotIn('data-stand alt="Custom costume', direct)
            self.assertIn("Original illustration and editable starter", direct)
            with self.assertRaises(ValueError):
                gallery(out/"Art.png", out, compare_starter=True)
            with self.assertRaises(ValueError):
                gallery(out/"Art.png", out, starter, compare_art=True, compare_starter=True)
            (starter/"Adjusted.png").write_bytes(b"arms")
            page = gallery(out/"Art.png", out, starter, compare_art=True)
            self.assertEqual(page.count('type="range"'), 2)
            self.assertIn("Compare Arms and Hands", page)
            for file in ["Classic.png", "Portrait.png", "Base.png"]:
                (starter/file).write_bytes(file.encode())
            dressed = gallery(out/"Art.png", out, starter, compare_art=True)
            self.assertIn("Compare Classic and Edited", dressed)
            self.assertIn("Compare Base and Outfit", dressed)
            self.assertNotIn("Compare Arms and Hands", dressed)
            self.assertEqual(dressed.count('type="range"'), 3)
            self.assertNotIn(root, page)

    def test_sliders_only_for_matching_camera_stills(self):
        with TemporaryDirectory() as root:
            out = Path(root)
            previous = out/"Earlier"
            previous.mkdir()
            for name in ("Garden.png", "Portrait.png", "Duel.png", "March.png"):
                (out/name).write_bytes(b"now")
                (previous/name).write_bytes(b"before")
            (out/"Art.png").write_bytes(b"original")
            (out/"Walk.mp4").write_bytes(b"walk")
            version = gallery(out/"Art.png", out, previous=previous)
            self.assertEqual(version.count('type="range"'), 4)
            self.assertEqual(version.count('class="old"'), 4)
            self.assertEqual(version.count("<video "), 1)
            self.assertNotIn(root, version)
            self.assertNotIn('type="range"', gallery(out/"Art.png", out))

    def test_compare_art_reuses_the_native_still_with_or_without_a_previous_fit(self):
        with TemporaryDirectory() as root:
            out = Path(root)
            previous = out/"Earlier"
            previous.mkdir()
            for name in ("Garden.png", "Portrait.png", "Duel.png", "March.png"):
                (out/name).write_bytes(name.encode())
                (previous/name).write_bytes(b"before")
            (out/"Art.png").write_bytes(b"art")
            for earlier, count in [(None, 1), (previous, 5)]:
                page = gallery(out/"Art.png", out, previous=earlier, compare_art=True)
                self.assertEqual(page.count('type="range"'), count)
                self.assertEqual(page.count('src="data:image/png'), 4 + count)
                self.assertEqual(page.count("<img data-model "), 1)
                self.assertEqual(page.count("<img data-stand "), 1)
                self.assertIn("Compare Art and 3D", page)
                self.assertIn("inset(0 0 0 var(--split))", page)
