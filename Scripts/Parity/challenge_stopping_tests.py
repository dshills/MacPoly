"""Run with Blender Python to check the CPU stopping study."""
import itertools
import math
import statistics
import unittest

try:
    import challenge_stopping as study
except ModuleNotFoundError as error:
    if error.name != "numpy":
        raise
    raise unittest.SkipTest("Run with Blender Python") from error


class StoppingTests(unittest.TestCase):
    def test_exact_against_all_paths(self):
        # Explicitly enumerate six tosses, including every continuation after a stop.
        base, spike, p = .0017, .0015, .2
        exact = study.exact(base, p, spike, minimum=2, limit=6)
        for key, (factor, guard) in study.RULES.items():
            expected = samples = 0.
            for path in itertools.product((0, 1), repeat=6):
                weight = p**sum(path) * (1-p)**(6-sum(path))
                for n in range(2, 7):
                    prefix = [base+spike*k for k in path[:n]]
                    mean = statistics.mean(prefix)
                    error = statistics.stdev(prefix)/math.sqrt(n)
                    if guard and error == 0 and mean < .01:
                        continue
                    if error/max(.08, mean) < .0075 and (not factor or error < .0075*factor*mean):
                        break
                samples += weight*n
                expected += weight*mean
            self.assertAlmostEqual(exact[key]["samples"], samples, places=12)
            self.assertAlmostEqual(exact[key]["mean"], expected, places=12)

    def test_constant_prefix_guard(self):
        base, _, p, spike = study.CASES["constantPrefix"]
        exact = study.exact(base, p, spike)
        truth = base+p*spike
        for key in ("1x", "2x", "4x", "8x"):
            self.assertLess(exact[key]["mean"]/truth, .94)
        for key in ("2xGuard", "4xGuard"):
            self.assertAlmostEqual(exact[key]["mean"], truth, places=12)
            self.assertAlmostEqual(exact[key]["samples"], 1024)

    def test_guard_boundary(self):
        self.assertFalse(study.stopped(.00999, 0., 4, True))
        self.assertTrue(study.stopped(.01, 0., 4, True))
        self.assertTrue(study.stopped(.00999, 1e-8, 4, True))

    def test_no_signal_or_constant(self):
        for key in ("zero", "constant"):
            rules = study.simulate(*study.CASES[key], 64, 563)["rules"]
            for name, result in rules.items():
                self.assertAlmostEqual(result["rmse"], 0)
                if key == "zero":
                    self.assertIsNone(result["relativeBias"])
                full = name == "fixed" or name.endswith("Guard") or (key == "zero" and name != "existing")
                self.assertEqual(result["samples"], 1024 if full else 256)

    def test_bright_control(self):
        rules = study.simulate(*study.CASES["bright"], 256, 563)["rules"]
        for name in study.RULES:
            self.assertEqual(rules[name], rules["existing"])

    def test_dark_paired_shift(self):
        for case in ("dark", "nearConstant"):
            rules = study.simulate(*study.CASES[case], 2048, 563)["rules"]
            for key in ("existing", "8x", "4xGuard"):
                self.assertLess(rules[key]["shiftVsFixed"], -4*rules[key]["shiftStdError"])
            if case == "dark":
                self.assertEqual(rules["2xGuard"], rules["fixed"])
            else:
                self.assertEqual(rules["2xGuard"], rules["2x"])
                self.assertLess(rules["2xGuard"]["relativeBias"], -.04)

    def test_invalid_input(self):
        for args in ((1., 2., .1, .01, 20), (0., 0., 1.1, 1., 20), (1., 0., 0., 0., 1)):
            with self.assertRaises(ValueError):
                study.simulate(*args, seed=563)


if __name__ == "__main__":
    unittest.main()
