"""What the app gives its shaders (app.py) against float64, for every throat the checks here take. No
GPU, some seconds. In the headset a fault in these numbers moves both eyes' picture alike: nothing
looks broken, it is only wrong. test_gpu.py goes on from here, with these same numbers in the shaders.
  the space's uniforms: the reference's (geo.py), to the last digit of float32;
  gravity: f and f' over the zone and 3 m beyond on either side, and its strength along the floor,
    against DOP853 (gravity.py).
Exit status 1 on any failure.
   python3 ref/test_app.py"""
import sys

import in_box  # noqa: F401 (first: on the Frame, into tools/box.sh's container)
import numpy as np

import app
from geo import Space
from gravity import Gravity
from test_gpu import LIFT, PROFILES, check

# and those of test_gravity.py and godot/tests/geodesic_test.gd that test_gpu.py leaves out
THROATS = PROFILES | {'wide fillet': (3.0, 3.0, 2.5), 'small crease': (3.0, 0.1, 0.2),
                      'narrow, wide bend': (0.1, 10.5, 10.0), 'narrow and long': (0.3, 20.0, 0.05), 'wide': (50.0, 32.0, 30.0)}
FIELD = 1e-6        # g: half a millimetre in ten seconds of free flight


def uniforms_check(name, S, t):
    want = dict(g_prof=(S.rho0, S.R, S.Lc, S.L), g_prof2=(S.Rout, S.u0, S.rmin, S.th0), g_lift=LIFT,
                g_tabx=(2 * S.R / S.rmin, 1 / (0.5 - S.u0), 0, 0))
    want = {k: np.array(v, 'f4') for k, v in want.items()}
    bad = [f'{k} {t[k]}, not {v}' for k, v in want.items() if not np.all(np.abs(t[k] - v) <= np.spacing(np.abs(v)))]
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
    on_floor = np.max(np.abs(np.array([got, floor(float(t['g_beta']))]) - floor(G.beta)), initial=0)
    return check(f'{name}: gravity', worst <= FIELD and on_floor <= FIELD,
                 f'off by {worst:.1e} g at {len(l)} places, {on_floor:.1e} g on the floor (limit {FIELD:.0e})')


def main():
    fails = 0
    for (name, throat), t in zip(THROATS.items(), app.uploads(THROATS.values())):
        S = Space(*throat)
        G = Gravity(S)
        fails += not uniforms_check(name, S, t)
        fails += not gravity_check(name, S, G, t)
    print(f'FAILURES: {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main() else 0)
