"""Regression checks for the distinction between an accurate and a known-bad sample."""
from contextlib import redirect_stdout
from io import StringIO
import unittest

import in_box  # noqa: F401
import crease
from test_gpu import CHORD, check_samples


class CreaseTests(unittest.TestCase):
    # Keep exercising this rule even after the live exception has been retired.
    known = {0: (crease.fingerprint(crease.BALL), 5.8e-5, 0)}

    def measure(self, chord=5.76e-5, surface=0, other=0, first=crease.BALL):
        out = StringIO()
        with redirect_stdout(out):
            fails = check_samples('projection', [('chord m', CHORD), ('surface m', CHORD)],
                                  [(chord, surface), (other, 0)], lambda i: first if i == 0 else (),
                                  self.known, 118, lambda i: f'ball {i}')
        return fails, out.getvalue()

    def test_only_the_recorded_metric_is_expected(self):
        fails, log = self.measure(other=CHORD)
        self.assertEqual(fails, 0)
        self.assertIn('PASS projection: 1/2', log)
        self.assertIn('XFAIL projection: 1/2', log)
        self.assertIn('5.76e-05', log)
        self.assertIn('/issues/118', log)
        for fault in [dict(other=5.76e-5), dict(surface=5.76e-5), dict(chord=6e-5),
                      dict(chord=float('nan')), dict(chord=float('inf')), dict(first=crease.BALL[::-1])]:
            with self.subTest(fault=fault):
                fails, log = self.measure(**fault)
                self.assertGreater(fails, 0)
                self.assertIn('\nFAIL ', '\n' + log)

    def test_missing_example(self):
        out = StringIO()
        with redirect_stdout(out):
            fails = check_samples('projection', [('chord m', CHORD), ('surface m', CHORD)],
                                  [(0, 0)], lambda i: (), {1: self.known[0]}, 118, str)
        self.assertGreater(fails, 0)
        self.assertIn('sample 1 missing', out.getvalue())

    def test_original_example_now_accurate(self):
        fails, log = self.measure(chord=CHORD)
        self.assertGreater(fails, 0)
        self.assertIn('XPASS projection: 1/2', log)
        self.assertNotIn('XFAIL', log)
        self.assertIn('/issues/118', log)


if __name__ == '__main__':
    unittest.main()
