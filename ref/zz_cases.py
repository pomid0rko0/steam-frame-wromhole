"""Trial, not for main: the exact cases of issues #145, #317, #118 and #277 asked of what the app draws now.   zz_cases.py 145|317|118|277"""
import json
import math
import sys

import in_flake  # noqa: F401
import numpy as np
import moderngl
import app
import test_bodies as tb
import test_gpu as tg

F32 = lambda v: np.asarray(v, 'f4').astype(float)


def passes_of(shape):
    rho0, R, cyl = shape
    return tb.space(shape), tb.Pixels(moderngl.create_standalone_context(backend='egl', require=430), app.uploads([(rho0, R + 0.5 * cyl, R)])[0])


def body_by(S, rng, l, n, ball, size):
    """A body with its centre at l, n, a cube turned anyhow (test_bodies.case's)."""
    n = tg.unit(n)
    C = F32(np.r_[float(S.r(abs(l))) * n, float(S.w(l))])
    dr, dw = float(S.dr(l)), float(S.dw(l))
    a = tg.unit(np.cross(n, rng.normal(size=3)))
    T = [np.r_[dr * n, dw], np.r_[a, 0.0], np.r_[np.cross(n, a), 0.0]]
    Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
    E = [F32(sum(Q[i, j] * T[j] for j in range(3))) for i in range(3)]
    return C, [*E, tg.normal4(S, C)]


def asked(S, passes, rng, el, en, t, alpha, C, E, ball, size, asks=None):
    """test_bodies.shape_checks' verdict on a ray at a body: (what is wrong or None, whether the reference meets it, whether the app does, a share of a
    third of a pixel it is off). asks: the launch the app's pixel has instead of the reference's."""
    en = F32(en)
    t = tg.unit(t - (t @ en) * en / (en @ en))
    side = 1.0 if el >= 0 else -1.0
    sol, s, l, phi, X = tb.way_of(S, el, alpha, en, t)
    g = tb.outside(ball, X, C, E, size)
    if g[0] < 0.01:
        return None
    a = alpha if asks is None else asks
    row = np.r_[el, en, side * np.cos(a), np.sin(a) * t, C, E[0], E[1], size, 0.0 if ball else 1.0, 0.0, 0.0]
    body = (en, t, ball, C, E, size, el, alpha)
    o, _, _ = passes.ask(S, row, rng)
    y = sol.sol(s)
    loose = np.minimum(tb.aside(S, el, alpha, en, t, s, y, tb.embed(S, y[0], y[2], en, t)), 0.3 * size)
    why, m, e = tb.judge(S, sol, s, g, body, o, loose)
    if why and asks is None:
        for sol2, s2, again in tb.rays_near(S, body, o, max(float(s[-1]), tb.RAY)):
            if not again[0]:
                why, m, e = again
                break
    return why, bool((g < 0).any()), m, e[0] if e else 0.0


def report(name, got):
    got = [q for q in got if q]
    wrong = [q[0] for q in got if q[0]]
    share = [q[3] for q in got if not q[0] and q[2]]
    print(f'{name}: {len(got)} rays, {sum(q[1] for q in got)} meet the body, {len(wrong)} wrong; off the ray by up to {max(share, default=0):.2f} of a third of a pixel' + ''.join(f'\n    {w}' for w in wrong[:6]), flush=True)
    return len(wrong), len(got)


def crease(rng):
    """#145: the recorded rays by the crease, on bodies there. Each on the body of the record, turned to where the ray comes by, and on 24 with the point
    asked next to their surface. And the same with the pixel's ray 4e-3 rad off, as the table of ways had it: that has to be found."""
    import zz_crease_main as old
    shape = (3.0, 1.0, -1.2)
    S, passes = passes_of(shape)
    assert np.allclose(old.PROFILE, (3.0, 0.4, 1.0)), old.PROFILE
    print('recorded', len(old.RAYS), 'eyes,', sum(len(q[-1]) for q in old.RAYS), 'points')
    found = {}
    for of, off in (('as it is', None), ('the pixel 4e-3 rad off', 4e-3)):
        got = []
        for el, lc, reach, en, t, m, points in old.RAYS:
            en, t = tg.unit(np.array(en, float)), np.array(t, float)
            for alpha, s in points:
                l, _, phi = tb.Way(S, el, alpha, s + 1).sol(np.array(s))
                by = lambda a: np.cos(a) * en + np.sin(a) * tg.unit(t - (t @ en) * en)
                for k in range(26):
                    ball = k % 2 == 0
                    passes.take(not ball)
                    size = reach if k < 2 else float(np.float32(rng.uniform(0.05, 0.3)))
                    size = size if ball or k >= 2 else reach / 1.8
                    at = lc if k < 2 else float(l) + rng.uniform(-0.8, 0.8) * size
                    C, E = body_by(S, rng, at, by(float(phi)) + (0 if k < 2 else rng.uniform(-0.8, 0.8, 3) * size / 3), ball, size)
                    got.append(asked(S, passes, rng, el, en, t, alpha, C, E, ball, size, None if off is None else alpha + off))
        found[of] = report(f'#145, {of}', got)
    return found['as it is'][0] > 0 or found['the pixel 4e-3 rad off'][0] < 0.2 * found['the pixel 4e-3 rad off'][1]


def bundle(rng):
    """#317: the bundle of rays as the old test made it (zz_317.json), 4000 rays of it at its cube."""
    with open('ref/zz_317.json') as f:
        row = np.array(json.load(f), float)
    el, en, D, C, E0, E1, size, cube, rad = float(row[0]), row[1:4], row[4:8], F32(row[8:12]), row[12:16], row[16:20], float(np.float32(row[20])), row[21], row[22]
    S, passes = passes_of((3.0, 1.0, -1.2))
    print(f'#317: cube {size:.3f} at l {tg.l_of(S, C):.4f}, eye l {el:.4f}, outward {D[0]:.4f}, rad {rad:.4f}')
    passes.take(True)
    N = tg.normal4(S, C)
    E0, E1 = F32(E0), F32(E1)
    E2 = tb.cross4(E0, E1, N)
    E = [E0, E1, E2 / np.linalg.norm(E2), N]
    got = []
    for k in range(4000):
        d = D + rad * math.sqrt(rng.uniform()) * tg.unit(rng.normal(size=4) * (1, 1, 1, 1))
        d[1:] -= (d[1:] @ en) * en / (en @ en)
        d /= np.linalg.norm(d)
        side = 1.0 if el >= 0 else -1.0
        got.append(asked(S, passes, rng, el, en, d[1:], math.atan2(np.linalg.norm(d[1:]), side * d[0]), C, E, False, size))
    return report('#317, rays of the bundle', got)[0] > 0


def across(rng):
    """#118: cubes and balls across the crease, rays from everywhere."""
    bad = 0
    for shape in ((3.0, 1.0, -1.2), (4.0, 0.5, -0.5)):
        S, passes = passes_of(shape)
        for ball in (False, True):
            passes.take(not ball)
            got = []
            while len(got) < 3000:
                size = float(np.float32(rng.uniform(0.05, 0.45)))
                C, E = body_by(S, rng, rng.uniform(-0.9, 0.9) * size, rng.normal(size=3), ball, size)
                el = float(np.float32(rng.choice([-1, 1]) * (rng.uniform(0.02, 1.5) if rng.uniform() < 0.6 else rng.uniform(1.5, 12.0))))
                # a ray aimed by a point of the body's: from there back, by a launch that comes near it
                en = tg.unit(C[:3] + rng.normal(size=3) * (0.5 if abs(el) < 2 else 0.15) * np.linalg.norm(C[:3]))
                t = tg.unit(C[:3] - (C[:3] @ en) * en)
                turn = math.atan2(C[:3] @ t, C[:3] @ en)
                best, lowest = None, 1e9
                for alpha in np.linspace(0.02, np.pi - 0.02, 60):
                    _, _, l, phi, X = tb.way_of(S, el, alpha, en, t, length=min(25.0, 3 * abs(el) + 8))
                    d = np.linalg.norm(X - C, axis=1).min()
                    if d < lowest:
                        best, lowest = alpha, d
                a = best + rng.normal() * 0.5 * size / max(abs(el), 0.5)
                got.append(asked(S, passes, rng, el, en, tg.unit(t + rng.normal(size=3) * 0.1 * size), float(np.clip(a, 0.001, np.pi - 0.001)), C, E, ball, size))
            bad += report(f'#118, throat {shape}, {"balls" if ball else "cubes"} across the crease', got)[0]
    return bad > 0


def far(rng):
    """#277: how many of the test's own rays meet which image, by half turns to where they do."""
    for shape in ((3.0, 1.0, 8.0), (3.0, 1.0, 80.0)):
        S, passes = passes_of(shape)
        count, wrong = np.zeros(60, int), 0
        for seed in range(6):
            own = np.random.default_rng([0, seed])
            for k in range(600):
                row, sol, s, g, (en, t, ball, C, E, size, el, alpha) = tb.case(S, own)
                passes.take(not ball)
                o, _, _ = passes.ask(S, row, own)
                if o[0, 0] > 0.5 and o[0, 2] < s[-1]:
                    count[min(int(sol.sol(np.array(float(o[0, 2])))[2] / np.pi), 59)] += 1
        print(f'#277, throat {shape}, 6 seeds of 600 rays, met by the half turn 0 ..: {count[:30].tolist()}, {count[30:].sum()} past that', flush=True)
    return False


sys.exit(1 if {'145': crease, '317': bundle, '118': across, '277': far}[sys.argv[1]](np.random.default_rng(1)) else 0)
