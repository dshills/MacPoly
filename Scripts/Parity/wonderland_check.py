"""Check the character recipes without opening MacPoly or using a graphics device."""
from pathlib import Path
import math
import json
import shutil
import sys
import unittest

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root / "Scripts/examples"))
from core import Scene
from scenes import CheshireCat, QueenGarden, parts_trickster, HammerWindUp, parts_fighter


class WonderlandTests(unittest.TestCase):
    def build(self, recipe, **options):
        scene = Scene("Test")
        self.addCleanup(shutil.rmtree, scene._temp)
        recipe.build(scene, **options)
        meshes = [json.loads(args["request"])["label"] for t, args in scene.calls if t == "automation_run"]
        self.assertEqual(len(set(meshes)), len(meshes))
        self.assertEqual(scene.calls[0], ("scene_new", {"template": "empty"}))
        self.assertEqual(scene.calls[-1][0], "animation_clip")
        self.assertTrue(scene.calls[-1][1]["activate"])
        self.assertIn(scene.camera, [args["name"] for t, args in scene.calls if t == "object_add_camera"])
        if recipe in (QueenGarden, HammerWindUp):
            body = next(args for tool, args in scene.calls if tool == "character_add")
            self.assertTrue(body["bareLegs"])
            assignments = {args["slot"]: args["material"] for tool, args in scene.calls
                           if tool == "material_assign" and args["object"] == "Hammer Alice"}
            self.assertEqual(assignments[parts_fighter.PARTS.index("bottom")], "Anime Body skin")
            self.assertEqual(assignments[parts_fighter.PARTS.index("shoes")], "Anime Body shoes")
            self.assertFalse(any("Bloomers" in name for name in meshes))
            self.assertTrue(all(f"Hammer Alice Skirt {tier}" in meshes for tier in range(1, 5)))
        return scene, meshes

    def test_painted_features_follow_the_cheeks(self):
        # Recover both sides of the same surface, including the nose and jaw.
        for y in (1.409, 1.4296, 1.453, 1.477, 1.50):
            for angle in (-1.46, -.92, -.1, 0, .27, .83, 1.46):
                p = parts_fighter.face_raw(angle, y)
                self.assertLess(math.dist(p, parts_fighter.face_at(p[0], y)), 1e-10)

    def test_expressions_fit_the_same_head(self):
        # Keep a common topology for the face and both eyes across poses.
        original = parts_fighter.head("calm")
        for expression in ("defiant", "focused", "playful"):
            other = parts_fighter.head(expression)
            self.assertEqual(other.faces, original.faces)
            self.assertEqual(other.slots, original.slots)
            self.assertTrue(all(math.isfinite(v) for p in other.points for v in p))
            self.assertTrue(any(a != b for a, b in zip(original.points, other.points)))
            self.assertTrue(all(a == b for a, b in zip(original.points, other.points) if a[1] < 1.39))

    def test_alice_uses_a_continuous_warm_wash_under_the_jaw(self):
        # Both poses use the painted face material on the neck, without
        # changing the shared head topology or recoloring the trickster.
        for expression in ("calm", "defiant", "focused"):
            head = parts_fighter.head(expression, alice=True)
            neck = {i for face, slot in zip(head.faces, head.slots)
                    if max(head.points[i][1] for i in face) < 1.39
                    for i in face if slot == parts_fighter.FACE_}
            self.assertTrue(neck)
            lips = parts_fighter.Paint()
            parts_fighter.mouth(lips, expression, red=True)
            reds = [c for c in lips.colors if c[0] > .2 and c[1] < .05 and c[2] < .08]
            self.assertGreaterEqual(len(reds), 200)
            central = min(range(len(head.points)), key=lambda i:
                          math.dist(head.points[i], parts_fighter.face_at(-.014, 1.436)))
            r, g, b = head.colors[central]
            self.assertGreater(r - g, .34)
            self.assertGreater(g, b)
            self.assertTrue(all(head.colors[i][1] < g for i in neck))
        other = parts_fighter.head("playful")
        self.assertFalse(any(slot == parts_fighter.FACE_ and max(other.points[i][1] for i in face) < 1.39
                             for face, slot in zip(other.faces, other.slots)))

    def test_alice_narrows_both_eyes_for_the_swing(self):
        for side in (-1, 1):
            heights = []
            for expression in ("calm", "defiant", "focused"):
                eye = parts_fighter.Paint()
                parts_fighter.eye(eye, side, expression)
                # Sample the white at the center of the opening, before the iris.
                white = {i for face in eye.faces[:48 * 16] for i in face}
                center = [eye.points[i][1] for i in white
                          if abs(eye.points[i][0] - side * parts_fighter.EYE_X) < .0005]
                heights.append(max(center) - min(center))
            calm, guard, swing = heights
            self.assertGreater(calm, guard)
            self.assertGreater(guard, swing)
            self.assertGreater(swing, .5 * calm)

    def test_iris_chords_follow_the_lids_without_collapsing(self):
        for expression in ("calm", "defiant", "focused", "playful"):
            for side in (-1, 1):
                mesh = parts_fighter.Paint()
                parts_fighter.eye(mesh, side, expression)
                # The white and iris grids come first. None of their quads may
                # fold back, which would leave holes or dots in the rendered eye.
                for face in mesh.faces[:48 * (16 + 32)]:
                    a = mesh.points[face[0]]
                    for i in range(1, len(face) - 1):
                        p, q = mesh.points[face[i]], mesh.points[face[i+1]]
                        self.assertGreater((p[0]-a[0])*(q[1]-a[1]) - (p[1]-a[1])*(q[0]-a[0]), 0)

    def test_swept_hair_has_closed_locks_and_an_open_cap(self):
        from collections import Counter
        mesh = parts_fighter.hair()
        self.assertEqual(len(mesh.points), len(mesh.colors))
        self.assertTrue(all(math.isfinite(v) for p in mesh.points for v in p))
        self.assertTrue(all(0 <= v <= 1 for c in mesh.colors for v in c))
        edges = Counter(tuple(sorted((a, b))) for face in mesh.faces
                        for a, b in zip(face, face[1:] + face[:1]))
        self.assertEqual(max(edges.values()), 2)
        self.assertEqual(sum(count == 1 for count in edges.values()), 64)
        self.assertGreater(min(math.dist(mesh.points[a], mesh.points[b]) for a, b in edges), 1e-7)

    def test_boot_cuff_ends_below_the_calf(self):
        for side in (-1, 1):
            shaft = parts_fighter.boots(side, "shaft", ankle=True)
            parts_fighter.fitted("Boot", shaft)
            top = max(y for _, y, _ in shaft.points)
            self.assertGreater(top, .24)
            self.assertLess(top, .31)
            self.assertLess(min(y for _, y, _ in shaft.points), .10)

    def test_high_guard_has_both_hands_on_the_same_grip(self):
        scene, meshes = self.build(HammerWindUp, quick=True)
        self.assertIn("Checker Court", meshes)
        self.assertIn("Hammer Alice Mallet", meshes)
        self.assertEqual(scene.calls[-1][1]["clip"], "Hammer Wind Up")
        grips = [args["side"] for tool, args in scene.calls if tool == "character_hands"
                 and args.get("grip") == "Hammer Alice Mallet" and args.get("clip") == "Hammer Wind Up"]
        self.assertCountEqual(grips, ["left", "right"])

    def test_cat_loop(self):
        scene, meshes = self.build(CheshireCat)
        self.assertIn("Cheshire Cat Collar", meshes)
        self.assertIn("Question mark", meshes)
        for part in ["Question mark", "Cheshire Cat Head"]:
            keys = [a for t, a in scene.calls if t == "keyframe_insert" and a["object"] == part]
            self.assertEqual([k["frame"] for k in keys], list(range(0, 73, 9)))
            for first, last in zip(keys[0]["value"], keys[-1]["value"]):
                self.assertAlmostEqual(first, last)
            self.assertNotEqual(keys[0]["value"], keys[1]["value"])

    def test_alice_shares_one_mallet_and_one_rig(self):
        scene, meshes = self.build(QueenGarden, pose="walk", hair="copper", quick=True)
        self.assertIn("Hammer Alice Mallet", meshes)
        self.assertEqual([t for t, _ in scene.calls].count("character_add"), 1)
        self.assertEqual([t for t, _ in scene.calls].count("rig_add_ik"), 2)
        self.assertEqual(scene.calls[-1][1]["clip"], "Hammer Walk")
        for clip in ["Hammer Stand", "Hammer Walk"]:
            holds = [a for t, a in scene.calls if t == "character_hands" and a.get("clip") == clip]
            self.assertEqual({h["side"] for h in holds}, {"left", "right"})
            self.assertTrue(any(h.get("grip") == "Hammer Alice Mallet" for h in holds))
        self.assertIn("Hammer Alice Sole L", meshes)
        self.assertIn("Hammer Alice Skirt 4", meshes)
        self.assertTrue({"Palace", "Stair to the Palace", "Rose Urns", "Gilt Rosettes"}.issubset(meshes))
        cameras = {a["camera"]: a for t, a in scene.calls if t == "camera_edit"}
        self.assertTrue(cameras["Mirror"]["blur"])
        self.assertLess(cameras["Mirror"]["focusDistance"], cameras["Porch"]["focusDistance"])
        wash = [a["materials"] for t, a in scene.calls if t == "material_anime" and a.get("illustrated")]
        self.assertEqual(len(wash), 1)
        self.assertIn("Anime Face", wash[0])
        self.assertIn("Anime Hair", wash[0])
        self.assertNotIn("Anime Glint", wash[0])


    def test_sable_has_rigged_costume_and_editable_cards(self):
        scene, meshes = self.build(parts_trickster, quick=True)
        attached = {a["object"]: a["bone"] for t, a in scene.calls if t == "object_attach_to_bone"}
        for label, bone in [("Bob", "Head"), ("Ears", "Head"), ("Coattails", "Hips"),
                            ("Velvet tail", "Hips"), ("Cuff L", "Forearm.L"), ("Heel R", "Foot.R")]:
            self.assertIn("Sable " + label, meshes)
            self.assertEqual(attached["Sable " + label], bone)
        self.assertEqual(scene.calls[-1][1]["clip"], "A Royal Flush")
        hands = {a["side"]: a["pose"] for t, a in scene.calls
                 if t == "character_hands" and a.get("clip") == "A Royal Flush"}
        self.assertEqual(hands, {"left": "point", "right": "hip"})
        self.assertTrue({"The Joker", "The Knave", "Sleight of hand"}.issubset(meshes))
        self.assertEqual(3 * scene.width, 2 * scene.height)

if __name__ == "__main__":
    unittest.main()
