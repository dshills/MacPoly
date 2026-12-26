"""The fitted portrait uses editable head shapes in the native mesh's point order."""
from unittest import TestCase
from unittest.mock import Mock
import math
import shutil

from fit import Scene
from alice import F, alice, style
from portrait import controls, expression


class PortraitTests(TestCase):
    @classmethod
    def setUpClass(cls):
        m = F.head("defiant", alice=True, determined=True)
        style("Head", m, 1.12)
        F.set_head("Head", m)
        F.fitted("Head", m)
        cls.positions = m.points[:]
        cls.keys = m.morphs
        cls.features = m.features
        scene = Scene("Head study")
        try:
            F.piece(scene, "Head", m, sure=True)
            cls.serialized = {args["name"]: args["vertexDeltas"] for tool, args in scene.calls
                              if tool == "shape_key_add"}
            cls.mesh = scene.shapes["Head"][0]
        finally:
            shutil.rmtree(scene._temp, ignore_errors=True)

    def test_shapes_follow_the_reordered_vertices(self):
        self.assertEqual(set(self.serialized), {"Blink L", "Blink R", "Arch L", "Arch R", "Smirk"})
        for name, delta in self.keys.items():
            original = {(self.positions[i], tuple(d)) for i, d in delta.items()}
            emitted = self.serialized[name]
            self.assertGreater(len(emitted), 80)
            for vid, offset in emitted.items():
                self.assertIn((self.mesh[int(vid)-1], tuple(offset)), original)
                self.assertTrue(0 < math.hypot(*offset) < .03)

    def test_each_eye_closes_independently(self):
        for side, label in [(-1, "R"), (1, "L")]:
            blink = self.keys["Blink "+label]
            groups = self.features[side]
            self.assertEqual(set(self.keys["Arch "+label]), set(groups["brow"]))
            self.assertTrue(set(blink).isdisjoint(groups["brow"]))
            self.assertTrue(all(side*self.positions[i][0] > 0 for i in blink))
            self.assertLess(min(blink[i][1] for i in groups["upper"]), -.007)
            self.assertGreater(max(blink[i][1] for i in groups["lower"]), .001)
        self.assertTrue(set(self.keys["Blink L"]).isdisjoint(self.keys["Blink R"]))

    def test_hair_dye_includes_flyaways_and_keeps_the_ribbons(self):
        palette = tuple(map(F.rgb, alice.HAIR_COLORS["midnight"]))
        m = F.braid(1, alice.inward(F.BEHIND), relaxed=True)
        before = m.colors.copy()
        F.tint_hair(m, palette)
        ribbon = {i for face, slot in zip(m.faces, m.slots) if slot == F.CLOTH for i in face}
        self.assertTrue(ribbon)
        self.assertTrue(all(before[i] == m.colors[i] for i in ribbon))
        sample = F.Paint(F.BLOND)
        style("Hair", sample, 1.12, "midnight")
        self.assertGreater(len(sample.points), 3500)
        self.assertTrue(all(color[2] > color[0] for color in sample.colors))
        self.assertGreater(len(set(sample.colors)), 20)

    def test_authoring_is_optional_on_older_rigs(self):
        scene = Mock()
        expression(scene, "Variation")
        scene.tool.assert_not_called()
        for key, value in [("smirk", 1.01), ("arch", -1.01), ("arch", math.nan)]:
            with self.assertRaises(ValueError):
                expression(scene, "Variation", **{key: value})
        controls(scene, "Hammer Alice Head")
        expression(scene, "Variation", frame=6, smirk=.8, arch=-.3, wink="left")
        calls = [call.kwargs for call in scene.tool.call_args_list]
        self.assertEqual([c["action"] for c in calls], ["add","blink","move","move","move"])
        self.assertEqual(calls[-1]["x"], 1)
        self.assertTrue(all(c["clip"] == "Variation" and c["frame"] == 6 for c in calls[2:]))
