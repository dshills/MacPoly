"""Pattern, articulation and panel checks without a renderer or image."""
import math
import unittest
from collections import Counter
from types import SimpleNamespace

import fit  # Sets up the example scene imports used by the fitter.
from scenes import parts_alice, parts_fighter as F
import costume
import drape


class CostumeTests(unittest.TestCase):
    def test_fixed_yoke_and_asymmetric_train(self):
        waist = [costume.panel(i/320, 0) for i in range(321)]
        self.assertTrue(all(p[1] == .964 for p in waist))
        self.assertLessEqual(max(math.hypot(x, z) for x, y, z in waist), .133)
        self.assertLess(waist[0][0], 0)
        self.assertGreater(waist[-1][0], 0)
        hem = [costume.panel(i/320, 1) for i in range(321)]
        x, low, z = min(hem, key=lambda p:p[1])
        self.assertGreater(low, .20)
        self.assertLess(x, -.20)
        self.assertLess(z, -.20)
        self.assertLess(low+.16, min(p[1] for p in hem if p[0] > 0))

    def test_forward_thigh_has_extra_length_and_room(self):
        # Use the same curved pattern and fitting pass as the four actual
        # layers. Sample the lowest tier over her leading leg.
        rim = [F.TIERS[0](i/100, 1) for i in range(25, 73)]
        piece = SimpleNamespace(points=[F.TIERS[0](0, 0)] + rim)
        parts_alice.longer(piece, 0)
        gathered = [costume.dress(*point) for point in piece.points[1:]]
        # The cut rises above the leg strap but stays below the hip.
        # At the front (before the gather) the lace hangs further down.
        self.assertLess(max(y for x,y,z in gathered), .74)
        self.assertLess(max(y for x,y,z in gathered if x < .04), .68)
        self.assertGreater(min(z for x,y,z in gathered), .22)
        self.assertEqual(costume.dress(0, .955, .1)[1], .955)

    def test_satin_and_velvet_are_connected(self):
        m = costume.train()
        self.assertEqual(len(m.colors), len(m.points))
        self.assertTrue(all(math.isfinite(c) for p in m.points for c in p))
        edges = Counter()
        for face in m.faces:
            self.assertEqual(len(set(face)), len(face))
            edges.update(zip(face, face[1:] + face[:1]))
        # Front and back meet all the way round the edges. Piping has
        # closed ends and no open borders of its own.
        self.assertTrue(all(n == edges[b,a] == 1 for (a,b), n in edges.items()))

    def test_hem_control_and_older_rigs(self):
        self.assertFalse(any(m["bone"] == "Train Hem" for m in drape.breeze(.8)))
        self.assertEqual(drape.breeze(0, 1), [
            {"bone": "Train Hem", "axis": [0,0,1], "degrees": -18}])
        for value in (float("nan"), -1.01, 1.01):
            with self.assertRaises(ValueError):
                drape.breeze(.15, value)

    def test_moving_hem_follows_the_train_with_a_delay(self):
        def angles(name):
            return [next((m["degrees"] for m in drape.movement(k/32, 32/24, True)
                          if m["bone"] == name and m["axis"] == [0,0,1]), 0) for k in range(32)]
        train, hem = angles("Train"), angles("Train Hem")
        self.assertGreater(max(hem)-min(hem), 5)
        self.assertNotEqual(train.index(max(train)), hem.index(max(hem)))
