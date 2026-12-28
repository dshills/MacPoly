"""Checks for the fixed-time CPU window comparison."""
import unittest

from window_budget import checked, compare


def trial(*ends):
    frames = [[.02 + .001 * i] + [.01] * 2303 for i in range(len(ends))]
    return dict(seconds=2, start=0, batch=8, side=48, frames=frames, ends=list(ends))


class BudgetTests(unittest.TestCase):
    def testIncludesExactDeadlineButNotNextBlock(self):
        old, new = trial(1.4, 2.1), trial(.8, 2, 3.1)
        old["frames"][-1][0] = 100
        result = compare(old, new, old["frames"][0], 2, 0)
        self.assertEqual(result["matchedPixels"], 2304)
        self.assertEqual(result["before"]["relativeRMSE"], 0)
        self.assertEqual(result["before"]["spp"], 8)
        self.assertEqual(result["after"]["spp"], 16)
        self.assertEqual(result["after"]["matchedSeconds"], .8)
        self.assertEqual(result["after"]["elapsed"], 2)

    def testRejectsChangedSamplesAndReorderedBlocks(self):
        old = trial(.9, 1.9, 2.9)
        altered, reordered = trial(.8, 1.7, 2.4), trial(.7, 1.5, 2.1)
        altered["frames"][1][42] += .000001
        reordered["frames"][:2] = reversed(reordered["frames"][:2])
        for new in (altered, reordered):
            with self.assertRaisesRegex(ValueError, "matched pixel"):
                compare(old, new, old["frames"][0], 2, 0)

    def testRejectsMissingOrInconsistentCaptures(self):
        valid = trial(1, 2, 3)
        for broken in (trial(1, 2), trial(2.1, 3), trial(1, 3, 4), trial(1, 1, 3),
                       trial(1, float("inf")), dict(valid, start=1), dict(valid, batch=4),
                       dict(valid, frames=valid["frames"][:2]),
                       dict(valid, frames=3 * valid["frames"][:1])):
            with self.assertRaises(ValueError):
                checked(broken, 2, 0)


if __name__ == "__main__":
    unittest.main()
