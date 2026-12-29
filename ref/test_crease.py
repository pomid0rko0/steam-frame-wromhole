"""Checks of the reference itself: rays at the crease of a throat with h < R, and rays by pieces."""
import unittest

import in_flake  # noqa: F401
import numpy as np
from geo import Space, shoot
from test_bodies import SHAPES, Way, embed, space as body_space
from test_gpu import IMAGE_S, l_of

PROFILE = (3.0, 0.4, 1.0)
# Rays on both sides of the critical impact: the eye's l, then (launch, distance) pairs. The first
# reproduces #145. The next two used to turn spuriously in the ODE reference.
RAYS = ((0.22087211906909943, ((1.8720258096641518, 3.1754701854636127),)),
        (25.015653610229492, ((3.0274185713995703, 28.668034726829664),)),
        (5.923484802246094, ((2.7779232136625933, 9.596364912456398), (2.7779232136625933, 9.66170125026028))),
        (25.031030654907227, ((3.0274804293544313, 56.43795441652329), (3.027426609535499, 56.1132354200118), (3.027426609535499, 56.55467821859457), (3.027426609535499, 56.43906224753717))))


class ReferenceTests(unittest.TestCase):
    def test_nearest_point_can_be_the_crease(self):
        space = Space(*PROFILE)
        for w in (-0.01, 0.01):
            self.assertEqual(l_of(space, np.array([space.rmin - 0.1, 0, 0, w])), 0)

    def test_ray_by_pieces(self):
        # Way (test_bodies.py) takes the flat worlds and the cylinder in closed form. The whole ray
        # by one integration goes the same way.
        for shape in SHAPES:
            space = body_space(shape)
            rng = np.random.default_rng(1)
            for _ in range(6):
                eye, alpha = float(rng.uniform(-1, 1) * (space.L + 6)), float(rng.uniform(0.02, np.pi - 0.02))
                if abs(float(space.r(abs(eye))) * np.sin(alpha) - space.rmin) < 1e-2 * space.rmin:
                    continue
                pieces, whole = Way(space, eye, alpha, 20.0), shoot(space, eye, alpha, 20.0, max_step=min(0.05, 0.3 * space.R, 0.3 * space.rho0))
                s = np.linspace(0, 20, 200)
                a, b = (embed(space, *way.sol(s)[[0, 2]], np.array([1.0, 0, 0]), np.array([0, 1.0, 0])) for way in (pieces, whole))
                with self.subTest(shape=shape, eye=eye, alpha=alpha):
                    self.assertLess(np.abs(a - b).max(), 1e-5)

    def test_grazing_rays(self):
        # The reference must cross for b < r_min, turn for b > r_min.
        # Compare its dense output to quadrature, far below the GPU limits
        # (10 nm in length, 10 nrad in angle).
        space = Space(*PROFILE)
        for eye, rays in RAYS:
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


if __name__ == '__main__':
    unittest.main()
