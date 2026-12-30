"""Gravity as the app shows it, from ref/gravity.py's own solution of the field: how strong it is somewhere, its colour (view.py) and which way it goes
(lines.py follows the field lines by it)."""
import os
import sys

import numpy as np

import curved as rays
sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../ref'))
import geo
import gravity

# docs/gravity.md, «Показ»: nought, half of 1 g, just under it, 1 g; then the middle of the way to 10 g, 10 g
PALETTE = np.array([[0.03, 0.03, 0.10], [0.45, 0.08, 0.50], [0.95, 0.40, 0.12], [0.95, 0.80, 0.18], [0.95, 0.12, 0.05], [1.0, 1.0, 1.0]])


def solution():
    """ref/gravity.py's f for this throat: the potential is f(l) n_z."""
    key = 'gravity', rays.rho0, rays.h, rays.R
    if key not in rays.TRACED:
        rays.TRACED[key] = gravity.Gravity(geo.Space(rays.rho0, rays.h, rays.R))
    return rays.TRACED[key]


def level(l, n):
    """Gravity at the places (l, n) as the contours' coordinate: 10 g / g0 up to 1 g, then ten for each
    tenfold."""
    f, slope = solution().f(l)
    # how long the gradient of f(l) n_z is
    g = np.hypot(slope * n[:, 2], f / rays.r_of(l) * np.sqrt(np.maximum(1 - n[:, 2]**2, 0)))
    return np.where(g < 1, 10 * g, 10 + 10 * np.log10(np.maximum(g, 1e-9)))


def along(l):
    """How the contours' coordinate changes a metre of l along the floor at l, and how many metres of l away 1 g is by how the field changes there
    (docs/gravity.md, «Линии уровня»): both by differences of the reference's field."""
    G, step = solution(), 1e-4 * rays.r_of(l)

    def off(l):         # what the field's square is off 1 g, times r^3: that far a dipole falls off
        f, slope = G.f(l)
        r = rays.r_of(l)
        q = (rays.lift / r) ** 2
        return r**3 * (q * (slope - 1) * (slope + 1) + (1 - q) * (f / r - 1) * (f / r + 1))
    # (the floor itself ends where r is the centre's height)
    ends = [np.where(rays.r_of(x) >= abs(rays.lift), x, np.abs(l)) for x in (np.abs(l) - step, np.abs(l) + step)]
    with np.errstate(divide='ignore', invalid='ignore'):
        rate, change = ((of(ends[1]) - of(ends[0])) / (ends[1] - ends[0]) for of in (lambda x: G.floor_level(x, rays.lift), off))
        return np.abs(rate), np.abs(off(l) / change)


def palette(t):
    low, high = np.clip(t / 10, 0, 1)[:, None], np.clip((t - 10) / 10, 0, 1)[:, None]

    def between(i, k):
        return PALETTE[i] + (PALETTE[i + 1] - PALETTE[i]) * k
    under = np.where(low < 0.5, between(0, 2 * low), between(1, 2 * low - 1))
    under = under + (PALETTE[3] - under) * rays.smoothstep(0.85, 1.0, low)
    return np.where(t[:, None] > 10, np.where(high < 0.5, between(3, 2 * high), between(4, 2 * high - 1)), under)


def force(l, a):
    """The field on the lines' surface n.x = 0 at the angle a from straight up: along l and along a, in g."""
    f, slope = solution().f(l)
    return np.stack([-slope * np.cos(a), f * np.sin(a) / rays.r_of(l)], -1)
