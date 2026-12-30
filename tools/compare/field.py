"""Gravity as the app shows it, from ref/gravity.py's own solution of the field: how strong it is somewhere and its colour
(view.py), and the field lines themselves. view.py compares the picture with the lines the app hands over; whether those lines are
the field's is judged here, once for each picture (check):
  every line that must start does, STEP m apart at one height, in both universes (start: Renderer.LINE_TOP, LINE_STEP, LINE_REACH),
    and goes on until the floor or a place without gravity;
  it keeps to the field: along a line r^2 f' sin^2 a stays the same (docs/gravity.md, «Показ»), so how much that has changed tells
    how far aside it is, at most MAX_ASIDE; each step goes down the field;
  it has the colour of gravity's strength where it is;
  its arrows stand GAP m apart on it, and point down the field;
  its strip and its arrows are as wide and as long as Renderer says (LINE_WIDTH, ARROW_LENGTH, ARROW_HALF and ARROW_RIM round
    them), each of one colour, their outline where it must be (shape).
And as everywhere the check itself: the lines spoiled (spoiled, shaped) must fail."""
import os
import sys

import numpy as np

import curved as rays
sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../../ref'))
import geo
import gravity

MAX_ASIDE = 0.001       # m: a line off the field's. The app's own steps leave up to 0.0002
MAX_TURN = 0.01         # rad between a step and the field at its middle (0.002)
MAX_ARROW = 0.01        # rad for an arrow (0.006),
MAX_OFF_LINE = 0.01     # and m it is off its line (0.005), or off its place along it
MAX_SHADE = 1e-4        # of the colour, linear: single precision
MAX_SIZE = 5e-3         # m a strip's width or a side of an arrow may be off (0.004, where the space bends the most),
MAX_TILT = 0.2          # a cosine: a strip's way across from the line's, an arrow's base from its axis (0.07),
MAX_HUE = 0.04          # of an arrow's colour (0.02), and
MAX_TOLD = 1e-3         # of what a corner says of its colour against its other corners', of where the outline is, and of its height (m)
MAX_END = 1e-3          # m over the floor, or from the place without gravity (deep in a long throat there is next to none anywhere)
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


def between_ways(d, F):
    """The angle between the steps d and the field F."""
    return np.abs(np.arctan2(d[:, 0] * F[:, 1] - d[:, 1] * F[:, 0], np.sum(d * F, 1)))


def read(v):
    """The json's lines: of each its points' l and a, colours, and its arrows, [arrow, corner, (l, a)]."""
    steps = v['steps']
    parts, data = corners(v)
    colour = data[:, :, 0, :3]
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


def corners(v):
    """The json's corners by chunks, and what each says: [chunk, corner, 4], [chunk, corner, 3, 4]."""
    size = 2 * (v['steps'] + 1) + 3 * v['arrows']
    return np.array(v['vertices'], float).reshape(-1, size, 4), np.array(v['data'], float).reshape(-1, size, 3, 4)


def high(parts):
    """The corners' heights over the throat's centre, m."""
    return rays.r_of(parts[..., 0]) * np.cos(np.arctan2(parts[..., 1], parts[..., 2]))


def shape(parts, data, v):
    """How far strips and arrows are from the size they must have (m), and what their corners say from what they must: the colour
    of an arrow's or a strip's other corners, how far each corner is in the coloured part and in the line's (Renderer._line_chunks), its
    height over the throat's centre, and whether it is an arrow's."""
    split, wide, rim, (length, half) = 2 * (v['steps'] + 1), v['wide'], v['edge'], v['arrow']
    places = np.stack([parts[..., 0], np.arctan2(parts[..., 1], parts[..., 2])], -1)

    def far(a, b, at):
        # (as flat as it is at the place at)
        return np.hypot(a[:, 0] - b[:, 0], rays.r_of(at[:, 0]) * (a[:, 1] - b[:, 1]))
    strip, says = places[:, :split].reshape(-1, 2, 2), data[:, :split].reshape(-1, 2, 3, 4)
    # (but where a chunk repeats its last point: nothing is drawn there)
    middle = strip.mean(1).reshape(len(parts), -1, 2)
    on = np.pad(np.abs(np.diff(middle, axis=1)).max(-1) > 1e-5, ((0, 0), (1, 0)), constant_values=True).ravel()
    size = [(far(strip[:, 0], strip[:, 1], strip.mean(1)) - 2 * (wide + rim))[on]]

    def tilt(a, b, at):
        a, b = (q * np.c_[np.ones(len(q)), rays.r_of(at[:, 0])] for q in (a, b))
        return np.sum(a * b, 1) / np.maximum(np.linalg.norm(a, axis=1) * np.linalg.norm(b, axis=1), 1e-9)
    # (along the line: from the point before to the one after)
    along = middle[:, np.minimum(np.arange(1, middle.shape[1] + 1), middle.shape[1] - 1)] - middle[:, np.maximum(np.arange(middle.shape[1]) - 1, 0)]
    turned = [tilt(strip[:, 0] - strip[:, 1], along.reshape(-1, 2), strip.mean(1))[on]]
    across = np.array([[-rim, 2 * wide + rim], [2 * wide + rim, -rim]])
    told = [says[:, 0, 0] - says[:, 1, 0], says[:, :, 1] - np.c_[across, [1, 1], [0, 0]], says[:, :, 2, :2] - across]
    told += [data[:, :, 2, 2] - high(parts), data[:, :, 2, 3]]
    arrow, says = places[:, split:].reshape(-1, 3, 2), data[:, split:].reshape(-1, 3, 3, 4)
    some = np.abs(arrow - arrow[:, :1]).max((1, 2)) > 0
    arrow, says, flat = arrow[some], says[some], says[~some]
    out = np.array([[length / 2 + 2 * rim, 0], [-length / 2 - rim, half + 2 * rim], [-length / 2 - rim, -half - 2 * rim]])   # along the arrow and across it
    tip, base = arrow[:, 0], arrow[:, 1:].mean(1)
    size += [far(arrow[:, 1], arrow[:, 2], (tip + base) / 2) - 2 * out[1, 1], far(tip, base, (tip + base) / 2) - (out[0, 0] - out[1, 0])]
    turned.append(tilt(arrow[:, 1] - arrow[:, 2], tip - base, (tip + base) / 2))
    first = out[:, 0] / length + 0.5
    inner = np.stack([first, (1 - first + out[:, 1] / half) / 2, (1 - first - out[:, 1] / half) / 2, 0 * first], -1)
    told += [says[:, 1:, 0] - says[:, :1, 0], says[:, :, 1] - inner, says[:, :, 2, :2] - np.stack([wide - out[:, 1], wide + out[:, 1]], -1)]
    told += [parts[:, :split, 3], parts[:, split:, 3].reshape(-1, 3)[some] - 1, np.maximum(flat[:, :, 1, :3] + 1, 0)]
    # (an arrow's colour is that between two points of its line: nearly gravity's where it stands)
    at = (tip + base) / 2
    hue = says[:, 0, 0, :3] - v['glow'] * palette(level(at[:, 0], np.c_[0 * at[:, 1], np.sin(at[:, 1]), np.cos(at[:, 1])]))
    return {name: max((float(np.abs(q).max(initial=0)) for q in values)) for name, values in (('size', size), ('tilt', turned), ('told', told), ('hue', [hue]))}


def shaped(parts, data, v):
    """The strips and the arrows wrong in each way they may be."""
    split = 2 * (v['steps'] + 1)

    def moved(a):
        # (each corner's height is right for where it is, or that alone would tell)
        b = data.copy()
        b[:, :, 2, 2] = high(a)
        return a, b
    for what, part in (('strips', np.s_[:, :split]), ('arrows', np.s_[:, split:])):
        a, b = parts.copy(), data.copy()
        middle = a[part].reshape(len(a), -1, 2 if what == 'strips' else 3, 4)
        a[part] = (middle + 0.1 * (middle - middle.mean(2, keepdims=True))).reshape(a[part].shape)
        yield f'{what} a tenth wider', *moved(a)
        # (turned round their middles, each as long as it was)
        a = parts.copy()
        middle = a[part].reshape(len(a), -1, 2 if what == 'strips' else 3, 4)
        ends = middle[:, :, -2:]
        q = np.stack([ends[..., 0], np.arctan2(ends[..., 1], ends[..., 2])], -1)
        at, r = q.mean(2, keepdims=True), rays.r_of(q.mean(2, keepdims=True)[..., 0])
        d = (q - at) * np.stack([np.ones_like(r), r], -1)
        d = np.cos(0.5) * d + np.sin(0.5) * np.stack([-d[..., 1], d[..., 0]], -1)
        q = at + d / np.stack([np.ones_like(r), r], -1)
        middle[:, :, -2:, :3] = np.stack([q[..., 0], np.sin(q[..., 1]), np.cos(q[..., 1])], -1)
        a[part] = middle.reshape(a[part].shape)
        yield f'{what} askew', *moved(a)
        b[part][:, 0, 0, :3] *= 0.9
        yield f'{what} with a corner darker', parts, b
        b = data.copy()
        b[part][:, :, 1, :3] = 1.0
        yield f'{what} without an outline', parts, b
    b = data.copy()
    b[:, split:, 0, :3] *= 0.9
    yield 'arrows darker', parts, b
    b = data.copy()
    b[:, :, 2, 2] += 0.01
    yield 'a centimetre higher', parts, b


def start(v):
    """How high over the throat's centre the lines start, m: over it and over the floor alike, whichever is higher (docs/gravity.md, «Показ»)."""
    return rays.Rout + v['top'] + max(-rays.lift, 0.0)


def wrong(lines, v):
    """What is wrong with the lines, and how near they are to it."""
    bad, most = [], dict.fromkeys(('aside', 'turn', 'shade', 'end', 'arrow', 'off'), 0.0)
    top = start(v)
    reach = int((rays.Rout + v['reach']) / v['step'])
    must = {(side, i) for side in (1, -1) for i in range(-reach, reach + 1)}
    tops = [(int(np.sign(p[0, 0])), rays.r_of(p[0, 0]) * np.sin(p[0, 1]) / v['step'], rays.r_of(p[0, 0]) * np.cos(p[0, 1]) - top) for p, _, _ in lines]
    if any(abs(y - round(y)) > MAX_ASIDE or abs(z) > MAX_ASIDE for _, y, z in tops) or sorted((s, round(y)) for s, y, _ in tops) != sorted(must):
        bad.append(f'{len(tops)} lines start, {len(must)} must')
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
               'end': min(abs(r[-1] * np.cos(a[-1]) + rays.lift), np.hypot(l[-1], r[-1] * np.sin(a[-1])))}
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
    limits = {'size': MAX_SIZE, 'tilt': MAX_TILT, 'told': MAX_TOLD, 'hue': MAX_HUE}
    off = shape(*corners(v), v)
    bad += [f'{k} {off[k]:.2g}' for k in off if off[k] > limits[k]]
    tried = [(name, wrong(other, v)[0]) for name, other in spoiled(lines)]
    tried += [(name, any(q > limits[k] for k, q in shape(parts, data, v).items())) for name, parts, data in shaped(*corners(v), v)] if lines else []
    blind = [name for name, found in tried if not found]
    print(f'{of}, the {len(lines)} field lines against the field: {1000 * most["aside"]:.1f} mm aside at most, arrows {most["arrow"]:.3f} rad off it, '
          f'colours {most["shade"]:.1g}, sizes {1000 * off["size"]:.2f} mm, tilted {off["tilt"]:.2g}, what corners say {off["told"]:.1g}, arrows {off["hue"]:.1g} off the colour of their place' + (f': WRONG: {"; ".join(sorted(set(bad))[:6])}' if bad else '')
          + f'; spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed'))
    return not bad and not blind and bool(tried)
