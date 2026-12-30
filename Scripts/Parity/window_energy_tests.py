"""Analytic, independent angular, and checked-out Swift controls for window_energy."""
import math
import unittest

from window_energy import COSINES, ROUGHNESS, cpu_fit, directional, grid_report, hemispherical_average, quadrature
from window_energy_codegen import generated
from window_energy_lut import lookup, make_table, original, reference


def explicit_azimuth(roughness, mu, order):
    """Integrate D G2 / (4 mu) directly over outgoing solid angle."""
    s = roughness**4

    def smith(cosine):
        return (math.sqrt(1 + s * (1 / cosine**2 - 1)) - 1) / 2

    total = 0.
    for v, w in quadrature(order):
        if mu == 1:
            # Resolve specular peaks near the pole.
            v, w = 1 - v**4, w * 4 * v**3
        g2 = 1 / (1 + smith(v) + smith(mu))
        view = math.sqrt(1 - mu**2)
        outgoing = math.sqrt(1 - v**2)
        for x, weight in quadrature(order):
            # Concentrate azimuthal samples near the mirror direction.
            # Form the squared half-vector components without subtracting
            # nearly antiparallel directions at grazing incidence.
            planar = (view - outgoing)**2 + 4 * view * outgoing * math.sin(math.pi * x**3 / 2)**2
            vertical = (mu + v)**2
            weight *= 3 * x*x
            d = s / math.pi * ((planar + vertical) / (planar + s * vertical))**2
            total += w * weight * 2 * math.pi * d * g2 / (4 * mu)
    return total


class WindowEnergyTests(unittest.TestCase):
    def testFullyRoughClosedForm(self):
        # At alpha=1, D=1/pi and the directional integral reduces to
        # integral from zero to one of v/(mu+v). Its cosine average is exact too.
        for mu in COSINES:
            self.assertAlmostEqual(directional(1, mu, 64), 1 - mu * math.log1p(1 / mu), delta=1e-10)
        self.assertAlmostEqual(hemispherical_average(1, 64), 4 * (1 - math.log(2)) / 3, delta=1e-10)

    def testAngularReductionAgainstFullAzimuth(self):
        for roughness, mu in ((.05, 1.), (.14, .01), (.25, .9), (.4, .05), (.65, .5), (.65, 1.), (.8, .15)):
            with self.subTest(roughness=roughness, mu=mu):
                direct = explicit_azimuth(roughness, mu, 192 if roughness == .14 else 128)
                self.assertAlmostEqual(directional(roughness, mu, 64), direct, delta=1e-9)

    def testSharpLobesAgainstFullAzimuth(self):
        for r, mu in ((.04, .01), (.045, .002), (.05, .00075), (.05, .001),
                      (.05, .005), (.05, .01), (.055, .01)):
            with self.subTest(roughness=r, mu=mu):
                self.assertAlmostEqual(reference(r, mu), explicit_azimuth(r, mu, 512), delta=1e-9)

    def testSharpSwiftFurnace(self):
        # Include both sampler boundaries, the old transition and grazing.
        roughnesses = tuple(.04 + i / 800 for i in range(17))
        cosines = (0.,) + tuple(10**(-5 * j / 128) for j in range(129))
        for (r, mu), (_, _, white, _) in cpu_fit(roughnesses, cosines).items():
            with self.subTest(roughness=r, mu=mu):
                self.assertAlmostEqual(white * reference(r, mu), 1, delta=.002)

    def testReferenceConvergenceAndSwiftCompensation(self):
        report = grid_report()
        self.assertLess(report["maxChange64To128"], 1e-8)
        self.assertEqual(len(report["rows"]), len(ROUGHNESS) * len(COSINES))
        for row in report["rows"]:
            self.assertTrue(0 < row["energy"] <= 1)
            self.assertTrue(0 < row["average"] <= 1)
            # White gain is the reciprocal of the fitted reflectance.
            self.assertAlmostEqual(row["furnace"], 1, delta=.0025)
            self.assertAlmostEqual(row["furnace"], row["energy"] / row["fitEnergy"], delta=5e-7)
            # Independent geometric sum of repeated returns for the .45 wall.
            for gain, energy, average in (("gain", "energy", "average"), ("fitGain", "fitEnergy", "fitAverage")):
                tint = .45 + .55 / 21
                series = sum((tint * (1 - row[average]))**i for i in range(64))
                expected = 1 + (1 / row[energy] - 1) * tint * row[average] * series
                self.assertAlmostEqual(row[gain], expected, delta=5e-7)
        self.assertAlmostEqual(report["window"]["energy"], .76461258646, delta=1e-9)
        self.assertAlmostEqual(report["window"]["average"], .75672048002, delta=1e-9)

    def testGeneratedTablesAndShaderCopies(self):
        for path, expected in generated().items():
            self.assertTrue(path.read_text() == expected, f"Stale generated source in {path}")

    def testSwiftMatchesTableAndPreservesDeltaFit(self):
        table = make_table()
        roughnesses = (.035, .039999, .04, .045, .05, .052, .055, .058, .06, .167, .337, .65, .713, .979, 1.)
        cosines = (0., .0001, .01, .129, .5, .893, 1.)
        for (r, mu), (loss, average, _, _) in cpu_fit(roughnesses, cosines).items():
            energy, expected_avg = original(r, mu) if r < .04 else lookup(table, r, mu)
            self.assertAlmostEqual(loss, 1 / energy - 1, delta=1e-6)
            self.assertAlmostEqual(average, expected_avg, delta=2e-7)

    def testRejectsInvalidReferenceParameters(self):
        for r, mu in ((0., 1.), (1.1, .5), (.65, 0.), (.65, math.nan)):
            with self.assertRaises(ValueError):
                directional(r, mu, 64)
        with self.assertRaises(ValueError):
            hemispherical_average(0, 64)
        with self.assertRaises(ValueError):
            quadrature(1)


if __name__ == "__main__":
    unittest.main()
