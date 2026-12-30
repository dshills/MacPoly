"""Negative controls for equal-depth book layers. Use Blender Python."""
import unittest

try:
    import challenge_lounge_seam as seam
    import numpy as np
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with Blender Python") from error


class BookLayers(unittest.TestCase):
    def setUp(self):
        self.frame = {"ViewLayer." + name: np.full((17, 17), value, dtype=np.float32)
                      for name, value in (("ObjectID.ID", 33), ("MaterialID.ID", 16), ("Depth.Z", 7.05315256),
                                          ("Normal.X", -.378174), ("Normal.Y", 0), ("Normal.Z", .925293))}

    def testRepeatableCoverFails(self):
        self.assertTrue(seam.nearer(self.frame))
        self.frame["ViewLayer.Normal.X"][8, 8] = 0
        self.frame["ViewLayer.Normal.Z"][8, 8] = 1
        self.assertFalse(seam.changes(self.frame, self.frame))
        self.assertFalse(seam.nearer(self.frame))

    def testChangedNeighborOrSignedZeroFails(self):
        altered = {name: values.copy() for name, values in self.frame.items()}
        altered["ViewLayer.Normal.Y"][0, 1] = -0.0
        altered["ViewLayer.Depth.Z"][16, 16] += 1e-5
        self.assertEqual(seam.changed_pixels(self.frame, altered, 850, 660), [[843, 652], [858, 668]])
        self.assertEqual(seam.changes(self.frame, altered), {"ViewLayer.Normal.Y": 1, "ViewLayer.Depth.Z": 1})

    def testSinglePathWithMultipleChangedChannels(self):
        altered = {name: values.copy() for name, values in self.frame.items()}
        for name in ("Combined.R", "Indirect.B", "Glossy.G"):
            self.frame["ViewLayer." + name] = np.zeros((17, 17), np.float32)
            altered["ViewLayer." + name] = self.frame["ViewLayer." + name].copy()
            altered["ViewLayer." + name][8, 8] = 1
        self.assertEqual(len(seam.changes(self.frame, altered)), 3)
        self.assertEqual(seam.changed_pixels(self.frame, altered, 850, 660), [[850, 660]])


if __name__ == "__main__":
    unittest.main()
