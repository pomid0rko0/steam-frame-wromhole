"""Gravity as the app shows it, from ref/gravity.py's own solution of the field: how strong it is somewhere and its colour
(view.py), and the field lines themselves. view.py compares the picture with the lines the app hands over; whether those lines are
the field's is judged here, once for each picture (check):
  every line that must start does, STEP m apart at one height, in both universes (Renderer.LINE_TOP, LINE_STEP, LINE_REACH), and
    goes on until the floor or a place without gravity;
  it keeps to the field: along a line r^2 f' sin^2 a stays the same (docs/gravity.md, «Показ»), so how much that has changed tells
    how far aside it is, at most MAX_ASIDE; each step goes down the field;
  it has the colour of gravity's strength where it is;
  its arrows stand GAP m apart on it, and point down the field.
And as everywhere the check itself: the lines spoiled (spoiled) must fail."""
import os
import sys

import numpy as np

import curved as rays
sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../ref'))
import geo
import gravity

MAX_ASIDE = 0.003       # m: a line off the field's. The app's own steps leave up to 0.0014
MAX_TURN = 0.06         # rad between a step and the field at its middle (0.035: a line's last step, cut short by the floor)
MAX_ARROW = 0.01        # rad for an arrow (0.004),
MAX_OFF_LINE = 0.01     # and m it is off its line (0.004), or off its place along it
MAX_SHADE = 1e-4        # of the colour, linear: single precision
MAX_END = 1e-3          # m over the floor, or g left where a line ends in the air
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


def between_ways(d, F):
    """The angle between the steps d and the field F."""
    return np.abs(np.arctan2(d[:, 0] * F[:, 1] - d[:, 1] * F[:, 0], np.sum(d * F, 1)))


def read(v):
    """The json's lines: of each its points' l and a, colours, and its arrows, [arrow, corner, (l, a)]."""
    steps, each = v['steps'], v['arrows']
    size = 2 * (steps + 1) + 3 * each
    parts = np.array(v['vertices'], float).reshape(-1, size, 4)
    colour = np.array(v['data'], float).reshape(-1, size, 3, 4)[:, :, 0, :3]
    if not len(parts):
        return []
    places = np.stack([parts[..., 0], np.arctan2(parts[..., 1], parts[..., 2])], -1)
    # a chunk goes on the line of the one before if it starts where that ends
    first = np.flatnonzero(np.r_[True, np.abs(parts[1:, 0] - parts[:-1, 2 * steps]).max(1) > 1e-4])
    out = []
    for a, b in zip(first, np.r_[first[1:], len(parts)]):
        # a point is the middle of its two corners, and a chunk's first the last of the one before
        points, shade = places[a:b, :2 * (steps + 1)].reshape(b - a, steps + 1, 2, 2).mean(2), colour[a:b, :2 * (steps + 1):2]
        points, shade = (np.concatenate([q[0, :1], q[:, 1:].reshape((-1,) + q.shape[2:])]) for q in (points, shade))
        whole = np.r_[True, np.abs(np.diff(points, axis=0)).max(1) > 1e-9]          # a short chunk repeats its last
        arrows = places[a:b, 2 * (steps + 1):].reshape(-1, 3, 2)
        out.append((points[whole], shade[whole], arrows[np.abs(arrows - arrows[:, :1]).max((1, 2)) > 0]))
    return out


def wrong(lines, v):
    """What is wrong with the lines, and how near they are to it."""
    bad, most = [], dict.fromkeys(('aside', 'turn', 'shade', 'end', 'arrow', 'off'), 0.0)
    top = rays.Rout + v['top']
    reach = int((rays.Rout + v['reach']) / v['step'])
    must = {(side, i) for side in (1, -1) for i in range(-reach, reach + 1)} if top + rays.lift > 0 else set()
    start = [(int(np.sign(p[0, 0])), rays.r_of(p[0, 0]) * np.sin(p[0, 1]) / v['step'], rays.r_of(p[0, 0]) * np.cos(p[0, 1]) - top) for p, _, _ in lines]
    if any(abs(y - round(y)) > MAX_ASIDE or abs(z) > MAX_ASIDE for _, y, z in start) or sorted((s, round(y)) for s, y, _ in start) != sorted(must):
        bad.append(f'{len(start)} lines start, {len(must)} must')
    for p, shade, arrows in lines:
        l, a = p.T
        r, F = rays.r_of(l), force(l, a)
        kept = r * r * np.abs(solution().f(l)[1]) * np.sin(a)**2
        away = np.abs(r * np.sin(a))
        # (a line along the axis has nothing to keep but to be on it)
        aside = np.where(away > 1e-5, np.abs(kept - kept[0]) / np.maximum(2 * away * np.linalg.norm(F, axis=1), 1e-12), 0) if away[0] > 1e-5 else away
        d = np.stack([np.diff(l), (r[1:] + r[:-1]) / 2 * np.diff(a)], -1)
        long = np.linalg.norm(d, axis=1)
        along = np.r_[0, np.cumsum(long)]
        now = {'aside': aside.max(), 'turn': between_ways(d, force((l[1:] + l[:-1]) / 2, (a[1:] + a[:-1]) / 2)).max(initial=0),
               'shade': np.abs(shade - v['glow'] * palette(level(l, np.c_[0 * l, np.sin(a), np.cos(a)]))).max(),
               'end': min(abs(r[-1] * np.cos(a[-1]) + rays.lift), np.linalg.norm(F[-1]))}
        places = np.arange(0.5, along[-1] / v['gap']) * v['gap']
        if len(arrows) != len(places):
            bad.append(f'{len(arrows)} arrows on {along[-1]:.2f} m of a line')
        elif len(arrows):
            tip, base = arrows[:, 0], arrows[:, 1:].mean(1)
            m = (tip + base) / 2
            rm = rays.r_of(m[:, 0])
            now['arrow'] = between_ways(np.c_[tip[:, 0] - base[:, 0], rm * (tip[:, 1] - base[:, 1])], force(*m.T)).max()
            # where along the line each stands, and how far off it
            to = np.stack([m[:, :1] - l[:-1], rm[:, None] * (m[:, 1:] - a[:-1])], -1)
            part = np.clip(np.sum(to * d, -1) / long**2, 0, 1)
            off = np.linalg.norm(to - part[..., None] * d, axis=-1)
            k, each = off.argmin(1), np.arange(len(m))
            now['off'] = max(off.min(1).max(), np.abs(along[k] + part[each, k] * long[k] - places).max())
        most = {k: max(q, float(now.get(k, 0.0))) for k, q in most.items()}
    limits = {'aside': MAX_ASIDE, 'turn': MAX_TURN, 'shade': MAX_SHADE, 'end': MAX_END, 'arrow': MAX_ARROW, 'off': MAX_OFF_LINE}
    return bad + [f'{k} {most[k]:.2g}' for k in most if most[k] > limits[k]], most


def spoiled(lines):
    """The lines wrong each way they may be."""
    long = [i for i, (p, _, _) in enumerate(lines) if len(p) > 8]
    if not long:
        return
    yield 'a line gone', lines[:long[0]] + lines[long[0] + 1:]
    yield 'one universe without lines', [q for q in lines if q[0][0, 0] > 0]
    i = long[len(long) // 3]
    p, shade, arrows = lines[i]

    def instead(*line):
        return lines[:i] + [line] + lines[i + 1:]
    yield 'a line cut short', instead(p[:-3], shade[:-3], arrows)
    slope = np.arange(len(p))[:, None] / len(p) * np.array([[0.0, 0.01]]) / rays.r_of(p[:, :1])
    yield 'a line a centimetre aside at its end', instead(p + slope, shade, arrows)
    yield 'gravity a hundredth more', instead(p, v_shade(p, 1.01), arrows)
    yield 'an arrow backwards', instead(p, shade, np.concatenate([arrows[:1, [1, 0, 0]], arrows[1:]]))
    yield 'an arrow gone', instead(p, shade, arrows[1:])


def v_shade(p, times):
    """The colours of a line where gravity were so many times as strong."""
    l, a = p.T
    t = level(l, np.c_[0 * l, np.sin(a), np.cos(a)])
    g = np.where(t < 10, t / 10, 10**((t - 10) / 10)) * times
    return rays.D['view']['lines']['glow'] * palette(np.where(g < 1, 10 * g, 10 + 10 * np.log10(g)))


def check(of):
    """Whether the picture's lines are the field's."""
    v = rays.D['view']['lines']
    lines = read(v)
    bad, most = wrong(lines, v)
    tried = [(name, wrong(other, v)[0]) for name, other in spoiled(lines)]
    blind = [name for name, found in tried if not found]
    print(f'{of}, the {len(lines)} field lines against the field: {1000 * most["aside"]:.1f} mm aside at most, arrows {most["arrow"]:.3f} rad off it, '
          f'colours {most["shade"]:.1g}' + (f': WRONG: {"; ".join(sorted(set(bad))[:6])}' if bad else '')
          + f'; spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed'))
    return not bad and not blind and bool(tried)
