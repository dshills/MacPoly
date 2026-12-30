"""Fault injection for the independent cube checks. No Blender process required."""
import copy
import unittest

from cube_join import BOX_PAIR, LOOSE, check, steps


class CubeTests(unittest.TestCase):
    def setUp(self):
        self.box = dict(size=2, x=0)
        self.row = dict(edges=12, vertices=[[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1],
                                            [-1, -1, 1], [1, -1, 1], [1, 1, 1], [-1, 1, 1]],
                        faces=[[0, 3, 2, 1], [4, 5, 6, 7], [0, 1, 5, 4], [1, 2, 6, 5],
                               [2, 3, 7, 6], [3, 0, 4, 7]])

    def testTranslatedAndReordered(self):
        for vertex in self.row["vertices"]:
            vertex[0] += 15
        self.row["faces"].reverse()
        self.assertEqual(check([dict(size=2, x=15)], self.row),
                         dict(vertices=8, edges=12, faces=6, area=24, volume=8))

    def testSeparateDimensionsAndWrongAxes(self):
        for point in self.row["vertices"]:
            point[1] *= 2
            point[2] *= 4
        result = check([dict(size=[2, 4, 8], x=0)], self.row)
        self.assertEqual((result["area"], result["volume"]), (112, 64))
        with self.assertRaises(ValueError):
            check([dict(size=[2, 8, 4], x=0)], self.row)

    def testBadFace(self):
        for face in ([0, 1, 2, 3], [0, 2, 3, 1], [0, 3, 3, 1], [0, 3, 2, -1], [4, 5, 6, 7]):
            with self.subTest(face=face), self.assertRaises(ValueError):
                self.row["faces"][0] = face
                check([self.box], self.row)

    def testLostOrCorruptedVertex(self):
        for replacement in ([], [[-1, -1, -1]], [[-1, 1, float("nan")]]):
            row = copy.deepcopy(self.row)
            row["vertices"][-1:] = replacement
            with self.assertRaises(ValueError):
                check([self.box], row)

    def testWrongSurvivor(self):
        with self.assertRaises(ValueError):
            check([dict(size=2, x=4)], self.row)

    def testSharedCopyJoinWiresBFirstAndRealizesBeforeCut(self):
        edits = steps(BOX_PAIR, True, copies=True)
        self.assertEqual([(e["from"], e["toSocket"]) for e in edits if e.get("to") == "Join"],
                         [("Copy 1", "GeometryB"), ("Copy 0", "GeometryA")])
        self.assertEqual([(e["from"], e["to"]) for e in edits if e.get("to") in ("Realize", "Cut")],
                         [("Join", "Realize"), ("Realize", "Cut")])

    def testLooseVerticesKeepComponentOrderAndStayUnconnected(self):
        row = copy.deepcopy(self.row)
        row["vertices"] += LOOSE
        # Input A is a copy, so the direct box on B comes first.
        self.assertEqual(check([self.box], row, loose=0, copyLoose=True)["vertices"], 11)
        with self.assertRaises(ValueError):
            check([self.box], row, loose=0)
        for vertices in [LOOSE[:-1], LOOSE[::-1], LOOSE[:2] + [[0, 0, 0]]]:
            bad = dict(row, vertices=self.row["vertices"] + vertices)
            with self.assertRaises(ValueError):
                check([self.box], bad, loose=1)
        with self.assertRaises(ValueError):
            check([self.box], dict(row, edges=13), loose=1)

    def testLooseGeometryOnlyInstancesTheSelectedBranch(self):
        edits = steps([self.box], False, loose=0, copyLoose=True)
        self.assertEqual([e["from"] for e in edits if e.get("toSocket") == "Instance"], ["Group Input"])
        self.assertEqual([e["from"] for e in edits if e.get("to") == "Join"], ["Box 0", "Copy 0"])

    def testLinkOrder(self):
        boxes = [self.box, dict(size=1, x=4)]
        for pair in (boxes, boxes[::-1]):
            edits = steps(pair, True)
            self.assertEqual([e["settings"]["size"] for e in edits if e.get("kind") == "primitiveCube"],
                             [b["size"] for b in pair])
            self.assertEqual([(e["from"], e["toSocket"]) for e in edits if e.get("to") == "Join"],
                             [("Move 0" if pair[0]["x"] else "Box 0", "GeometryA"),
                              ("Move 1" if pair[1]["x"] else "Box 1", "GeometryB")])


if __name__ == "__main__":
    unittest.main()
