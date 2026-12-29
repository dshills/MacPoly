"""Run with Blender Python to validate the two-stage CPU estimator."""
import unittest

try:
    import challenge_pilot as pilot
    import challenge_stopping as stopping
except ModuleNotFoundError as error:
    if error.name != "numpy":
        raise
    raise unittest.SkipTest("Run with Blender Python") from error

np = pilot.np


class PilotTests(unittest.TestCase):
    def test_published_matches_previous_recursion(self):
        base, spike, p = pilot.CASES["rare"]
        published = pilot.published(base, spike, p)
        previous = stopping.exact(base, p, spike)["existing"]
        self.assertAlmostEqual(published["samples"], previous["samples"])
        self.assertAlmostEqual(published["bias"], previous["mean"]-(base+p*spike))
        self.assertLess(published["bias"]/(base+p*spike), -.08)

    def test_unbiased_and_equal_count_bound(self):
        for case in pilot.CASES.values():
            report = pilot.study(*case)
            for key in pilot.RAMPS:
                row = report[key]
                self.assertAlmostEqual(row["bias"], 0., places=13)
                if row["variance"]:
                    self.assertGreaterEqual(row["varianceVsSameCounts"], 1.)
                    self.assertLessEqual(row["varianceVsSameCounts"], 13/12+1e-12)
                    self.assertGreaterEqual(row["varianceVsMeanWork"]+1e-12, row["varianceVsSameCounts"])
                else:
                    self.assertIsNone(row["varianceVsMeanWork"])

    def test_independent_draws_and_correlated_failure(self):
        # Direct simulation with IID Bernoulli hits, including a replayed block.
        rng = np.random.default_rng(6102)
        count = 250000
        base, spike, p = pilot.CASES["edge"]
        report = pilot.study(base, spike, p)
        truth, row = report["expected"], report["D"]
        k = rng.binomial(64, p, size=count)
        first = base+spike*k/64
        n = pilot.budget(first, spike*np.sqrt(k*(64-k)/(64*63)), pilot.RAMPS["D"])
        tail = rng.binomial(n-128, p)
        fresh = base+spike*(tail+rng.binomial(64, p, size=count))/(n-64)
        replay = base+spike*(tail+k)/(n-64)
        independent = pilot.estimate(first, fresh)
        self.assertAlmostEqual(n.mean(), row["samples"], delta=4.)
        self.assertAlmostEqual(independent.mean(), truth, delta=5*np.sqrt(row["variance"]/count))
        self.assertAlmostEqual(independent.var()/row["variance"], 1., delta=.02)
        self.assertGreater(row["varianceVsMeanWork"], 1.5)
        for biased, expected in ((pilot.estimate(first, replay), row["replayBias"]),
                                 ((first*64+fresh*(n-64))/n, row["pooledBias"])):
            self.assertGreater(expected/truth, .015)
            self.assertAlmostEqual(biased.mean()-truth, expected, delta=5*biased.std()/np.sqrt(count))

    def test_invalid_distribution(self):
        for case in ((0., 1., -1.), (0., -1., .5), (np.nan, 0., .2)):
            with self.assertRaises(ValueError):
                pilot.study(*case)


if __name__ == "__main__":
    unittest.main()
