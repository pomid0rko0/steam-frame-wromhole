"""Regression checks for rays at the crease and for reporting known GPU errors."""
from contextlib import redirect_stdout
from io import StringIO
import unittest

import in_flake  # noqa: F401
import numpy as np
import crease
from geo import Space, shoot
from test_gpu import CHORD, IMAGE_S, check_samples, l_of, onto


class ReferenceTests(unittest.TestCase):
    def test_box_targets_on_both_sides_of_tangency(self):
        # At theta = pi/4, rho + w is constant on a line along N. Its
        # minimum on the opposite fillet is Rout + R - h - sqrt(2) R.
        space = Space(*crease.PROFILE)
        a = 1 / np.sqrt(2)
        centre = np.array([space.Rout - a, 0, 0, a + space.h - space.R])
        normal = a * np.array([1., 0, 0, -1])
        tangent = a * np.array([1., 0, 0, 1])
        limit = (space.Rout + space.R - space.h - np.sqrt(2) * space.R - centre[0] - centre[3]) * a
        shifts = np.array([limit - 1e-6, limit, limit + 1e-6, 0, 0.2])
        points, hit = onto(space, centre + shifts[:, None] * tangent, normal)
        np.testing.assert_array_equal(hit, [False, True, True, True, True])
        self.assertLess(points[2, 3], 0)
        np.testing.assert_allclose(points[3], centre, rtol=0, atol=1e-13)
        for p in points[hit]:
            l = l_of(space, p)
            self.assertAlmostEqual(space.r(l), p[0], delta=1e-13)
            self.assertAlmostEqual(space.w(l), p[3], delta=1e-13)

    def test_nearest_point_can_be_the_crease(self):
        space = Space(*crease.PROFILE)
        for w in (-0.01, 0.01):
            self.assertEqual(l_of(space, np.array([space.rmin - 0.1, 0, 0, w])), 0)

    def test_grazing_rays(self):
        # The reference must cross for b < r_min, turn for b > r_min.
        # Compare its dense output to quadrature, far below the GPU limits
        # (10 nm in length, 10 nrad in angle).
        space = Space(*crease.PROFILE)
        for eye, *_, rays in crease.RAYS:
            for alpha, s in rays:
                for side in (-1, 1):
                    with self.subTest(eye=side * eye, s=s):
                        self.check_ray(space, side * eye, alpha, s)

    def check_ray(self, space, eye, alpha, s):
        sol = shoot(space, eye, alpha, smax=IMAGE_S, max_step=0.2)
        self.assertTrue(sol.success)
        l, vl, phi = sol.sol(s)
        b = float(space.r(eye)) * np.sin(alpha)
        end_side = -np.sign(eye) if b < space.rmin else np.sign(eye)
        self.assertGreater(end_side * l, 0)
        self.assertGreater(end_side * vl, 0)
        turn, distance = space.sweep(b, abs(eye)) + space.sweep(b, abs(l))
        r = float(space.r(l))
        self.assertAlmostEqual(phi, turn, delta=1e-8)
        self.assertAlmostEqual(s, distance, delta=1e-8)
        self.assertAlmostEqual(abs(vl), np.sqrt(1 - (b / r) ** 2), delta=1e-8)


class CreaseTests(unittest.TestCase):
    # Keep exercising this rule even after the live exception has been retired.
    known = {0: (crease.fingerprint(crease.BALL), 5.76e-5, 0)}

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

    def test_growth_uses_the_change_in_error(self):
        # The same drift must mean the same thing on both sides of a rounding boundary.
        for initial in (57.1e-6, 57.9e-6):
            self.known = {0: (crease.fingerprint(crease.BALL), initial, 0)}
            for change, status in [(0.4e-6, 'XFAIL'), (0.6e-6, 'FAIL')]:
                with self.subTest(initial=initial, change=change):
                    fails, log = self.measure(chord=initial + change)
                    self.assertEqual(bool(fails), status == 'FAIL')
                    self.assertIn(f'\n{status} projection:', log)

    def test_a_fix_and_an_unrelated_error_are_both_visible(self):
        fails, log = self.measure(chord=0, other=CHORD * 2)
        self.assertGreater(fails, 0)
        self.assertIn('FAIL projection: 1/2', log)
        self.assertIn('XPASS projection: 1/2', log)
        self.assertNotIn('XFAIL', log)

    def test_empty_check_cannot_pass(self):
        out = StringIO()
        with redirect_stdout(out):
            fails = check_samples('projection', [('chord m', CHORD)], [], None, {}, 118, str)
        self.assertGreater(fails, 0)
        self.assertIn('FAIL projection: no samples', out.getvalue())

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
