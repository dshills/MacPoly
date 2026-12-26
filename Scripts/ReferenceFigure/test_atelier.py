"""One local illustration becomes an editable rig and its staged copy."""
import json
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase
from unittest.mock import Mock, patch

import atelier


class AtelierTests(TestCase):
    def setUp(self):
        root = TemporaryDirectory()
        self.addCleanup(root.cleanup)
        self.art = Path(root.name) / "Reference.png"
        self.art.write_bytes(b"original")
        self.out = Path(root.name) / "Study"

    def test_output_must_be_new_and_outside_packages(self):
        scene = Mock()
        self.out.mkdir()
        with self.assertRaises(FileExistsError):
            atelier.build(scene, self.art, self.out)
        with self.assertRaises(ValueError):
            atelier.build(scene, self.art, self.out / "File.macpoly" / "Study")
        with self.assertRaises(ValueError):
            atelier.build(scene, self.out / "Missing.png", self.out / "Other")
        scene.tool.assert_not_called()

    def test_uses_the_native_picture_fit_and_saves_the_rig_before_the_garden(self):
        for marked in (False, True):
            scene = Mock()
            with patch.object(atelier.garden, "materials"), \
                 patch.object(atelier.dusk, "stage", side_effect=lambda s, **_: s.tool("scenery")):
                atelier.build(scene, self.art, self.out / str(marked), marks=marked, movie=marked)
            calls = scene.tool.call_args_list
            fit, = [c.kwargs for c in calls if c.args[0] == "character_add"]
            self.assertEqual(fit["picture"], "Atelier")
            self.assertTrue(fit["matchPose"])
            self.assertTrue(fit["mallet"])
            self.assertEqual(fit["facePreset"], "atelier")
            expression, = [c.kwargs for c in calls if c.args[0] == "character_face"]
            self.assertEqual(expression, dict(character="Alice", look="smirk", amount=.32))
            self.assertFalse(any(c.args[0] in ("character_moves", "character_hair") for c in calls))
            self.assertEqual("armMarks" in fit, marked)
            if marked:
                self.assertEqual((fit["head"], fit["legs"]), (.124, .60))
            else:
                self.assertNotIn("head", fit)
                self.assertNotIn("legs", fit)
            self.assertEqual(fit["skirt"], "storybook")
            names = [c.args[0] for c in calls]
            self.assertEqual(names.count("render_movie"), int(marked))
            self.assertEqual([Path(c.kwargs["path"]).name for c in calls if c.args[0] == "scene_save"],
                             ["Carry.macpoly", "Alice.macpoly"])
            self.assertLess(names.index("scene_save"), names.index("scenery"))
            self.assertEqual(names.count("scene_new"), 1)
        self.assertEqual(self.art.read_bytes(), b"original")

    def test_review_checks_grip_in_each_clip_and_each_reopen(self):
        self.out.mkdir()
        for name in ["Stand.png", "Studio.png", "Portrait.png", "Walk.png", "Walk.mp4"]:
            (self.out / name).write_bytes(name.encode())
        checks = [{"semanticHash": str(i), "isValid": True} for i in range(2)]
        replies = []
        for check in checks:
            replies.extend([{}, check, {"ok": True}, dict(preset="atelier", look="smirk", amount=.32)])
            for bone in ["Hand.R", "Hand.R", None, None, None]:
                replies.append({"attached": [{"object": "Alice Mallet", "bone": bone}]})
        with patch.object(atelier, "Scene") as factory, patch.object(atelier.shutil, "rmtree"):
            scene = factory.return_value
            scene._run.return_value = replies
            with self.assertRaises(RuntimeError):
                atelier.review(self.art, self.out, checks[::-1])
            replies[-1]["attached"][0]["bone"] = "Hand.R"
            with self.assertRaises(RuntimeError):
                atelier.review(self.art, self.out, checks)
            self.assertFalse((self.out / "Compare.html").exists())
            replies[-1]["attached"][0]["bone"] = None
            replies[3]["amount"] = 1
            with self.assertRaisesRegex(RuntimeError, "lost the face"):
                atelier.review(self.art, self.out, checks)
            replies[3]["amount"] = .32
            atelier.review(self.art, self.out, checks)
        result = json.loads((self.out / "Resume.json").read_text())
        self.assertEqual(result["Alice"]["mallet"]["Carry Walk"], ["Hand.R"])
        page = (self.out / "Compare.html").read_text()
        self.assertEqual(page.count("<figure>"), 6)
        self.assertIn("Compare Art and 3D", page)
        self.assertNotIn(str(self.art), page)
