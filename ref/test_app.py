"""What the app gives its shaders (app.py) against float64, for every throat the checks here take. No
GPU, some seconds. In the headset a fault in these numbers moves both eyes' picture alike: nothing
looks broken, it is only wrong. test_gpu.py goes on from here, with these same numbers in the shaders.
  the space's uniforms: the reference's (geo.py), to the last digit of float32;
  the sweep table: every texel against the quadrature of what the shader takes it for, at the b and v
    the shader reads it at (geo_G's axes, their size as the app gives it), so a texel, a row or a
    column out of place or short of digits, two axes or two channels changed over, or a size of
    another table all show; and its slopes against the differences of its neighbours;
  gravity: f and f' over the zone and 3 m beyond on either side, and its strength along the floor,
    against DOP853 (gravity.py).
Exit status 1 on any failure.
   python3 ref/test_app.py"""
import math
import sys

import in_box  # noqa: F401 (first: on the Frame, into tools/box.sh's container)
import numpy as np

import app
from geo import Space
from gravity import Gravity
from inputs import APP
from test_gpu import DIRECTION, LIFT, PROFILES, check

# and those of test_gravity.py and godot/tests/geodesic_test.gd that test_gpu.py leaves out
THROATS = PROFILES | {'wide fillet': (3.0, 3.0, 2.5), 'small crease': (3.0, 0.1, 0.2)}
FIELD = 1e-6        # g: half a millimetre in ten seconds of free flight


def node_limit(S, near):
    """How far off a texel of the table may be, in radians: half a pixel (DIRECTION) on the nearest thing
    drawn. Rays from the eye never come closer together than in flat space (docs/geometry.md,
    «Точность»), so an error d of a ray's turn moves what it shows by d r / s at most, r from the
    throat's centre and s from the eye: worst at the zone's edge, next to the eye's near plane. A
    turn takes the table twice at most (a ray's two sweeps, or a piece's two ends)."""
    return DIRECTION * near / (2 * (S.Rout + near))


def node_errors(S, t):
    """Each texel's error [v, b, (radians, metres)], at the b and v the shader reads it at: the square
    root of b's way from r_min to 0 (the columns before the middle) or to Rout, and v, both at
    q = 1 - (1 - t^2)^2 with t uniform."""
    height, width, _ = t['g_tab'].shape
    x = np.arange(width) / t['g_tabx'][2] - 1
    q = lambda t: t * t * (2 - t * t)
    b = np.clip(S.rmin + np.where(x < 0, -S.rmin, S.Rout - S.rmin) * q(np.abs(x))**2, 0, S.Rout)
    exact = S.G_nodes(b, q(np.arange(height) / t['g_tabx'][3]))
    return np.abs(t['g_tab'][..., :2].astype(float) - exact.transpose(1, 0, 2))


def slope_errors(t):
    """The turn's slopes along b and v, per texel, [v, b, 2]: half the difference of the neighbours, none
    along b at its ends and at r_min, nor along v at its ends."""
    G = t['g_tab'][..., 0].astype(float)
    n = int(t['g_tabx'][2])
    want = np.zeros(G.shape + (2,))
    want[:, 1:-1, 0] = (G[:, 2:] - G[:, :-2]) / 2
    want[:, n, 0] = 0
    want[1:-1, :, 1] = (G[2:] - G[:-2]) / 2
    return np.abs(t['g_tab'][..., 2:] - want)


def table_check(name, S, t):
    # an error in length by as much as the turn's moves the ray's end at the zone's edge: it only
    # orders bodies in depth and hazes the floor
    limit = node_limit(S, t['near'])
    e = node_errors(S, t) / (limit, limit * S.Rout)
    j, i, k = np.unravel_index(np.argmax(e), e.shape)
    # the slopes come out of the same samples before these are rounded to float32
    slope = slope_errors(t).max()
    return check(f'{name}: the sweep table', e.max() <= 1 and slope <= 2 * np.spacing(np.float32(np.abs(t['g_tab'][..., 0]).max())),
                 f'{e.shape[1]} x {e.shape[0]} texels, turn off by {e[..., 0].max() * limit:.1e} rad (limit {limit:.1e}), '
                 f'length by {e[..., 1].max() * limit * S.Rout:.1e} m ({limit * S.Rout:.1e}); worst in column {i}, row {j}; slopes by {slope:.1e}')


def uniforms_check(name, S, t):
    n = math.ceil(APP['sweep_steps'] * math.sqrt(S.Rout / S.rmin))
    want = dict(g_prof=(S.rho0, S.R, S.Lc, S.L), g_prof2=(S.Rout, S.u0, S.rmin, S.th0), g_lift=LIFT,
                g_tabx=(2 * S.R / S.rmin, 1 / (0.5 - S.u0), n, n))
    want = {k: np.array(v, 'f4') for k, v in want.items()}
    bad = [f'{k} {t[k]}, not {v}' for k, v in want.items() if not np.all(np.abs(t[k] - v) <= np.spacing(np.abs(v)))]
    height, width, _ = t['g_tab'].shape
    if (width, height) != (2 * n + 1, n + 1):
        bad.append(f'a table of {width} x {height}')
    return check(f'{name}: the uniforms of the space', not bad, '; '.join(bad) or ', '.join(want))


def gravity_check(name, S, G, t):
    l, f, fp = t['gravity'].T
    want, slope = G.f(l)
    along, got = t['floor'][np.hypot(t['floor'][:, 0], LIFT) >= S.Rout].T
    r = np.hypot(along, LIFT)

    def floor(beta):                    # out of the zone: the gradient of z (1 + beta / r^3)
        return np.hypot(3 * beta * LIFT * along / r**5, 1 + beta / r**3 - 3 * beta * LIFT**2 / r**5)
    # f / r is gravity on the throat's side (n_z = 0), f' over and under its centre; on the floor the CPU's
    # number, and what the shader makes of g_beta
    worst = np.max(np.abs([(f - want) / S.r(l), fp - slope]))
    on_floor = np.max(np.abs(np.array([got, floor(float(t['g_beta']))]) - floor(G.beta)))
    return check(f'{name}: gravity', worst <= FIELD and on_floor <= FIELD,
                 f'off by {worst:.1e} g at {len(l)} places, {on_floor:.1e} g on the floor (limit {FIELD:.0e})')


def main():
    fails = 0
    for (name, throat), t in zip(THROATS.items(), app.uploads(THROATS.values())):
        S = Space(*throat)
        G = Gravity(S)
        fails += not uniforms_check(name, S, t)
        fails += not table_check(name, S, t)
        fails += not gravity_check(name, S, G, t)
    print(f'FAILURES: {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main() else 0)
