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
