"""Sample both irises in mesh UV space. Run with the same NumPy as waterline.py."""
from pathlib import Path
import unittest

import numpy as np
from waterline import fibers


def atlas(palette):
    seed = np.frombuffer(palette.astype('<f4').tobytes(), '<u4')
    rng = np.random.default_rng(seed)
    return np.hstack([fibers(palette, rng) for _ in range(2)])


class IrisTest(unittest.TestCase):
    def test_visible_pigment_and_limbal_ring(self):
        # UVs on the iris discs, independent of the generator's coordinates.
        # The two eyes share a rectangular atlas. The outer longitudes sit
        # at u = .01 and .49 on the first tile and .51 and .99 on the second.
        v, u = (np.indices((512, 1024)) + .5) / np.array([512, 1024])[:, None, None]
        for line in Path(__file__).with_name("palettes.txt").read_text().splitlines():
            name, *values = line.split()
            palette = np.array(list(map(float.fromhex, values)))
            image = atlas(palette)
            np.testing.assert_array_equal(image, atlas(palette))
            self.assertTrue(np.all(image[..., 3] == 255))
            self.assertFalse(np.array_equal(image[:, :512], image[:, 512:]))
            for center in (.25, .75):
                with self.subTest(actor=name, center=center):
                    radius = np.hypot((u-center)/.24, (v-.5)/.48)
                    rim = image[(radius > .96) & (radius < .99), :3]
                    middle = image[(radius > .62) & (radius < .76), :3]
                    self.assertLess(rim.mean(), .75 * middle.mean())
                    self.assertLess((middle == 255).mean(), .01)
                    self.assertGreater(middle.mean(axis=1).std(), 6)


if __name__ == "__main__":
    unittest.main()
