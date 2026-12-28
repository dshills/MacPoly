"""Analytic, independent angular, and checked-out Swift controls for window_energy."""
import math
import unittest

from window_energy import COSINES, ROUGHNESS, cpu_fit, directional, grid_report, hemispherical_average, quadrature
from window_energy_codegen import generated
from window_energy_lut import lookup, make_table, original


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
        lateral = math.sqrt((1 - mu**2) * (1 - v**2))
        for x, weight in quadrature(order):
            # Concentrate azimuthal samples near the mirror direction.
            dot = mu*v - lateral * math.cos(math.pi * x**3)
            weight *= 3 * x*x
            half_cosine_squared = (mu + v)**2 / (2 * (1 + dot))
            d = s / (math.pi * (1 + (s - 1) * half_cosine_squared)**2)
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

    def testReferenceConvergenceAndSwiftCompensation(self):
        report = grid_report()
        self.assertLess(report["maxChange64To128"], 1e-8)
        self.assertEqual(len(report["rows"]), len(ROUGHNESS) * len(COSINES))
        for row in report["rows"]:
            self.assertTrue(0 < row["energy"] <= 1)
            self.assertTrue(0 < row["average"] <= 1)
            # White gain is the reciprocal of the fitted reflectance.
            if row["roughness"] >= .06:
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

    def testSwiftMatchesTableAndPreservesSharpTransition(self):
        table = make_table()
        roughnesses = (.035, .04, .05, .052, .055, .058, .06, .167, .337, .65, .713, .979, 1.)
        cosines = (0., .0001, .01, .129, .5, .893, 1.)
        for (r, mu), (loss, average, _, _) in cpu_fit(roughnesses, cosines).items():
            e0, a0 = original(r, mu)
            e1, a1 = lookup(table, max(.04, r), mu)
            t = min(1., max(0., (r - .05) / .01))
            w = t*t*(3 - 2*t)
            self.assertAlmostEqual(loss, (1 - w)/e0 + w/e1 - 1, delta=1e-6)
            self.assertAlmostEqual(average, (1 - w)*a0 + w*a1, delta=2e-7)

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
