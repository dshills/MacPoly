"""A recovered local GPU failure must not qualify a distributed film run."""
from contextlib import redirect_stderr, redirect_stdout
import io
from pathlib import Path
import runpy
import subprocess
import sys
import unittest

checker = runpy.run_path(str(Path(__file__).with_name("check-pool-films.py")))


class ReplayHealth(unittest.TestCase):
    def replay(self, program):
        stderr, stdout = io.StringIO(), io.StringIO()
        with redirect_stderr(stderr), redirect_stdout(stdout):
            pid, resets = checker["replay_film"]([sys.executable, "-c", program], "Slide", 24)
        self.assertIn(f"Slide 24 replay PID {pid}", stdout.getvalue())
        return resets, stderr.getvalue()

    def test_recovered_output_cannot_qualify_even_with_matching_pixels(self):
        warning = "RENDER_GRAPHICS_RESET Repeating lost work.\n"
        resets, log = self.replay(f"import sys; sys.stderr.write({warning!r} * 2)")
        self.assertEqual(log, warning * 2)
        self.assertEqual(resets, 2)
        rows = [dict(numeric_pass=True, replayResets=n) for n in (0, resets)]
        self.assertFalse(checker["qualified"](rows))
        self.assertTrue(rows[1]["numeric_pass"])

    def test_unrelated_diagnostics_and_stdout_do_not_count(self):
        resets, log = self.replay('import sys; print("RENDER_GRAPHICS_RESET x"); print("progress", file=sys.stderr)')
        self.assertEqual((resets, log), (0, "progress\n"))
        self.assertTrue(checker["qualified"]([dict(numeric_pass=True, replayResets=resets)]))
        self.assertFalse(checker["qualified"]([dict(numeric_pass=False, replayResets=resets)]))
        self.assertFalse(checker["qualified"]([]))

    def test_nonzero_exit_is_still_fatal(self):
        with self.assertRaises(subprocess.CalledProcessError) as error:
            self.replay("raise SystemExit(7)")
        self.assertEqual(error.exception.returncode, 7)


if __name__ == "__main__":
    unittest.main()
