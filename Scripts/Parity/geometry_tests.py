"""Exercise each independent geometry comparison using tiny synthetic observations."""
import copy
import math
import unittest

from geometry import compare


class GeometryOracleTests(unittest.TestCase):
    def setUp(self):
        self.ref = {"vertices": [[0, 0, 0], [1, 0, 0], [0, 1, 0]],
                    "edges": [[0, 1, 3], [1, 2, 0], [2, 0, 0]],
                    "faces": [[0, [0, 0, 1], [[0, 0, 0], [1, 1, 0], [2, 0, 1]]]]}
        self.candidate = copy.deepcopy(self.ref)

    def test_vertex_and_edge_permutation_and_cyclic_rotation(self):
        self.candidate["vertices"].reverse()
        self.candidate["edges"] = [[0, 1, 0], [0, 2, 0], [1, 2, 3]]
        self.candidate["faces"][0][2] = [[1, 1, 0], [0, 0, 1], [2, 0, 0]]
        self.assertEqual(compare(self.ref, self.candidate)["maxPositionMeters"], 0)

    def test_ambiguous_mapping_and_reused_vertex_are_invalid(self):
        self.candidate["vertices"][2] = [0, 0, 0]
        with self.assertRaisesRegex(ValueError, "unique vertex"):
            compare(self.ref, self.candidate)
        with self.assertRaisesRegex(ValueError, "unique vertex"):
            compare(self.candidate, self.candidate)

    def test_reversal_is_not_a_cyclic_rotation(self):
        self.candidate["faces"][0][2].reverse()
        with self.assertRaisesRegex(ValueError, "winding"):
            compare(self.ref, self.candidate)

    def test_attribute_loss_and_tolerance(self):
        for field, value in (("edge", 0), ("slot", 1), ("uv", 0.000011), ("uv", math.nan), ("normal", -1),
                             ("normal", math.nan), ("position", 0.000011)):
            candidate = copy.deepcopy(self.ref)
            if field == "edge":
                candidate["edges"][0][2] = value
            elif field == "slot":
                candidate["faces"][0][0] = value
            elif field == "uv":
                candidate["faces"][0][2][0][1] = value
            elif field == "normal":
                candidate["faces"][0][1][2] = value
            elif field == "position":
                candidate["vertices"][0][0] = value
            with self.subTest(field=field), self.assertRaises(ValueError):
                compare(self.ref, candidate)


if __name__ == "__main__":
    unittest.main()
