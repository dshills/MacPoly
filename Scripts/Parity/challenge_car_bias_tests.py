"""Analytic and rejection cases. Run with Blender's bundled Python."""
import unittest

try:
    import challenge_car_bias as probe
except ModuleNotFoundError as error:
    if error.name not in {"numpy", "OpenEXR"}:
        raise
    raise unittest.SkipTest("Run with Blender Python") from error

np = probe.np


class Shadow:
    def __init__(self, blocked=False):
        self.blocked = blocked

    def ray_cast(self, origin, direction, distance):
        return (origin if self.blocked else None,)


class BiasTests(unittest.TestCase):
    def setUp(self):
        normal = np.array([[0., 0., 1.]])
        self.hit = np.zeros_like(normal), normal, normal
        self.lamp = dict(at=[0, 0, 3], forward=[0, 0, -1], up=[0, 1, 0],
                         width=1, height=1, watts=9, color=[1.0, 0.5, 0.25])

    def test_on_axis_panel_cell(self):
        # At normal incidence Smith is one and the GGX density is 1/(pi*roughness^4).
        sample = probe.illuminate(Shadow(), self.hit, self.lamp, 1, 0.45, 0.45)
        expected = 0.45 / (4*np.pi**2 * 0.45**4) * np.array(self.lamp["color"])
        np.testing.assert_allclose(sample[0], expected, rtol=1e-12)

    def test_back_facing_and_occluded_emit_nothing(self):
        back = dict(self.lamp, forward=[0, 0, 1])
        for lamp, tree in ((back, Shadow()), (self.lamp, Shadow(True))):
            np.testing.assert_array_equal(probe.illuminate(tree, self.hit, lamp, 4, 0.45, 0.45), 0)

    def test_invalid_window_rejected(self):
        for origin in ((-1, 42), (769, 0), (0, 529)):
            with self.assertRaisesRegex(ValueError, "Out of frame"):
                probe.window(origin, 32)

    def test_unit_roughness_limit(self):
        # Unit Fresnel and alpha=1 at normal incidence integrate to 1-log(2).
        correction = probe.gain(np.array([1.0]), 1.0, 1.0)
        self.assertAlmostEqual(float(correction[0]), 1/(1-np.log(2)), places=4)


if __name__ == "__main__":
    unittest.main()
