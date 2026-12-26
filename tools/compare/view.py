"""Stereo with gravity shown (tests/curved_check.gd's other picture of a place, prefix <unit>-view):
the floor coloured by gravity, the field lines with their arrows, the scene's objects, a hand's beam,
each eye's picture against rays traced independently (curved.py). Every ray is followed on its own;
from the app come only what is to be seen (the json's view: the lines' chunks, the objects, the
beam's points, gravity's beta) and the head.
The field lines lie on the surface n.x = 0. So a pixel shows one where its ray crosses that surface
within a line's strip or arrow (Renderer.line_chunks: flat pieces between points 0.2 m apart), before
anything that hides it, within the first LINE_IMAGES half turns round the throat.
Checks per eye:
  everything but the lines, the beam and the bodies (curved.py has those): each pixel's colour, as
    curved.py's background; at most MAX_WRONG of them of another. Pixels within APART px of a line are
    left to the lines;
  the objects, the lines seen first and those seen past half a turn round the throat, the beam, each: the
    picture is laid over what must be seen, moved by up to SHIFT px each way: no move may fit it
    better (by MAX_GAIN: moved along itself a straight line fits as well), and unmoved at most
    MAX_OFF of the pixels may be of another colour. That alone would not do: a line's
    pieces are straight in the picture where the line is a curve, and an image a fraction of a pixel
    thick comes and goes with a hair of the ray's direction;
  a line behind a body must not show (HIDDEN), nor the beam anywhere else (STRAY). KNOWN: what of this
    does not hold yet.
And as in curved.py the check itself: the picture spoiled each way a wrong eye may look (spoiled)
must fail, every way, or the eye does: every part black, the other eye's, moved by a pixel, the
lines or the beam gone.
   python3 tools/compare/view.py prefix [left|right]
With CURVED_DIFF=1 in the environment it writes prefix_diff_left.png, _right.png: the picture, what
must be seen, and what differs bright."""
import json, os, sys
import numpy as np
from PIL import Image
from scipy import ndimage

import curved as rays

APART = 2               # px
SHIFT = 2               # px
MIN_SEEN = 300          # px: fewer of a kind say nothing of where it is
MIN_REST = 0.25         # of the picture: that much must be left to compare by the pixel
MAX_WRONG = 0.01        # of that may be of another colour: right eyes have up to 0.005, next to the lines
MAX_VIEW = 0.2          # and of each view of it (the sky and the floor of each universe, the objects), however
                        # small: right eyes have up to 0.07 where a view is next to the photon sphere
MAX_GAIN = 0.05         # of a kind's pixels, that much better a moved picture may fit: right ones do by up to
                        # 0.007, and with the lines or the beam moved by a pixel from 0.097 on
# Of a kind's pixels, over every place, with foveation and without: right eyes have up to 0.02, 0.11,
# 0.59 (images a pixel wide and less) and 0.07. Moved by a pixel the objects have 0.12 on: next to them
# is what has not moved, so no move fits
MAX_OFF = {'objects': 0.06, 'lines': 0.2, 'lines round the throat': 0.75, 'the beam': 0.15}
HIDDEN = 0.2            # of the pixels where a body hides a line, at most this may show it (the body's edge)
MIN_HIDDEN = 40         # px: fewer say nothing, of that or of a stray beam
# Faults of the game this test sees and lets pass: the lines show through bodies out in a flat universe
# seen through the curved zone (the depth buffer has no such bodies: they are the floor's quad's), and
# the beam is seen in more images than the one that goes on from the hand. The same change mends both.
# Once a body hides the lines behind it, this fails until both are taken off here
ISSUES = 'https://github.com/pomid0rko0/steam-frame-wromhole/issues/'
KNOWN = {'lines through bodies': ISSUES + '270', 'stray beam': ISSUES + '80'}
STRAY = 3               # px off the beam's place and more: another image of it
# docs/gravity.md, «Показ»: nought, half of 1 g, just under it, 1 g; then the middle of the way to 10 g, 10 g
PALETTE = np.array([[0.03, 0.03, 0.10], [0.45, 0.08, 0.50], [0.95, 0.40, 0.12], [0.95, 0.80, 0.18], [0.95, 0.12, 0.05], [1.0, 1.0, 1.0]])


def dot(a, b):
    return np.sum(a * b, -1)


def level(xy, beta):
    """Gravity on the floor at the chart place xy as the contours' coordinate: 10 g / g0 up to 1 g, then
    ten for each tenfold."""
    along = np.linalg.norm(xy, axis=-1)
    r = np.hypot(along, rays.lift)
    # the gradient of z (1 + beta / r^3)
    g = np.hypot(3 * beta * rays.lift * along / r**5, 1 + beta / r**3 - 3 * beta * rays.lift**2 / r**5)
    return np.where(g < 1, 10 * g, 10 + 10 * np.log10(np.maximum(g, 1e-9)))


def palette(t):
    low, high = np.clip(t / 10, 0, 1)[:, None], np.clip((t - 10) / 10, 0, 1)[:, None]

    def between(i, k):
        return PALETTE[i] + (PALETTE[i + 1] - PALETTE[i]) * k
    under = np.where(low < 0.5, between(0, 2 * low), between(1, 2 * low - 1))
    under = under + (PALETTE[3] - under) * rays.smoothstep(0.85, 1.0, low)
    return np.where(t[:, None] > 10, np.where(high < 0.5, between(3, 2 * high), between(4, 2 * high - 1)), under)


def contours(t, fw, px):
    """What the field's contours leave of the colour at level t: one at each whole number, a line of the
    picture wide, and a darker one twice as wide at 1 g."""
    half = rays.LOOK['LINE'] / px
    fw = np.maximum(fw, 1e-5)
    thin = np.clip(np.minimum(half + 0.5 - np.abs(t - np.round(t)) / fw, 2 * half), 0, 1) * (1 - rays.smoothstep(0.15, 0.35, fw))
    one = np.clip(np.minimum(2 * half + 0.5 - np.abs(t - 10) / fw, 4 * half), 0, 1)
    return ((1 - 0.4 * thin) * (1 - 0.85 * one))[:, None]


def scenery():
    """The scene's objects, rows as lens.gdshaderinc has them: [centre, kind (0 a sphere, 1 a box, 3 an
    upright cylinder)], [., s1], [., s2], [colour, s3]; and which universe each is in."""
    q = np.array(rays.D['view']['statics'], float).reshape(-1, 4, 4)
    return q, np.where(np.arange(len(q)) < rays.D['view']['statics_a'], 1, -1)


def objects(P, d, side, reach):
    """The first object along the straight lines P + t d (R^4's xyz) in universe side, t up to reach: t
    (none: infinite) and which."""
    far = np.minimum(reach, 1e4)
    Q = P + far[:, None] * d
    t, which = np.full(len(P), np.inf), np.full(len(P), -1)
    for i, (q, universe) in enumerate(zip(*scenery())):
        on = np.nonzero(side == universe)[0]
        a, b, C, size = P[on], Q[on], q[0, :3], q[1:, 3]
        if q[0, 3] == 0:
            u = rays.seg_ball(a, b, C, size[0])
        elif q[0, 3] == 3:
            # its side, or the end it is seen from
            flat, o, w = np.array([1.0, 1.0, 0.0]), a - C, b - a
            u = rays.seg_ball(a * flat, b * flat, C * flat, size[0])
            u = np.where(np.abs(o[:, 2] + u * w[:, 2]) <= size[2], u, 2.0)
            with np.errstate(divide='ignore', invalid='ignore'):
                v = np.where(np.abs(o[:, 2]) > size[2], (np.sign(o[:, 2]) * size[2] - o[:, 2]) / w[:, 2], 2.0)
            v = np.where((v >= 0) & (v <= 1), v, 2.0)
            u = np.minimum(u, np.where(np.linalg.norm((o + v[:, None] * w)[:, :2], axis=1) <= size[0], v, 2.0))
        else:
            u = rays.seg_box(a, b, C, np.eye(3), size)
        near = (u <= 1) & (u * far[on] < t[on])
        t[on[near]], which[on[near]] = (u * far[on])[near], i
    return t, which


def lit(which, x, d):
    """Objects' colour (linear) at the places x seen along d: look.gdshaderinc's look_body."""
    q, side = (a[which] for a in scenery())
    o, kind = x - q[:, 0, :3], q[:, 0, 3]
    N = np.zeros_like(o)
    k = kind == 0
    N[k] = o[k] / q[k, 1, 3:]
    around = np.maximum(np.linalg.norm(o[:, :2], axis=1), 1e-9)
    end = np.abs(q[:, 3, 3] - np.abs(o[:, 2])) < np.abs(q[:, 1, 3] - around)
    k = (kind == 3) & end
    N[k, 2] = np.sign(o[k, 2])
    k = (kind == 3) & ~end
    N[k, :2] = o[k, :2] / around[k, None]
    k = np.nonzero(kind == 1)[0]
    face = np.argmax(np.abs(o[k]) / q[k, 1:, 3], 1)
    N[k, face] = np.sign(o[k, face])
    A = (side > 0)[:, None]
    look = rays.LOOK
    sun = np.where(A, look['SUN_A'], look['SUN_B'] * (-1.0, 1.0, 1.0))
    zenith, horizon = (np.where(A, look[k + '_A'], look[k + '_B']) for k in ('ZENITH', 'HORIZON'))
    ambient = 0.45 * (horizon + (zenith - horizon) * (0.5 + 0.5 * N[:, 2:]))
    rim = 1 - np.clip(-dot(N, d), 0, 1)[:, None]
    return q[:, 3, :3] * (ambient + 0.75 * look['SUN'] * np.maximum(dot(N, sun), 0)[:, None] + 0.25 * rim**3)


class Backdrop(rays.Backdrop):
    """curved.py's, with gravity on the floor and, where a texel's ray has been through the curved zone,
    the objects out beyond it: the picture's quad has those, as colour. Seen straight they are meshes.
    But next to the zone's disc, within two texels, the texture has those too, or the pixels that mix
    texels on either side of its edge would show a seam (docs/geometry.md, «Фовеация»)."""

    def colours(self):
        xy = rays.chart(self.l, rays.r_of(self.l)[:, None] * self.n)[:, :2]
        t = level(xy, rays.D['view']['beta'])
        hue = palette(t)
        floor = rays.pattern(hue, 0.85 * hue, xy, self.footprint(xy), self.size) * contours(t, self.footprint(t)[:, 0], self.size)
        col = np.where((self.kind == 3)[:, None], rays.hazed(floor, self.l, self.way), rays.look_sky(self.l, rays.chart(self.l, self.n)))
        wanted = ~self.more['straight']
        if rays.FOVEA and abs(self.l0) >= rays.L:
            P, d = self.more['start'], self.more['aim']
            along = np.maximum(-dot(P, d), 0.0)
            b = np.linalg.norm(P + along[:, None] * d, axis=1)
            e = rays.D['eyes'][self.side]
            px, py = self.px.ravel()[self.used], self.py.ravel()[self.used]
            aside = rays.pixel_rays(e, px + 2 * self.along.ravel()[self.used], py)
            angle = np.linalg.norm(aside - rays.pixel_rays(e, px, py), axis=1)
            wanted |= (along > 0) & (b < rays.Rout + angle * along)
        i = np.nonzero(wanted & (self.kind[self.used] >= 0))[0]
        t, which, x, d = beyond(self.more, i, self.l[self.used], self.way[self.used])
        met = which >= 0
        col[self.used[i[met]]] = lit(which[met], x[met], d[met])
        return col


def beyond(more, i, l, way):
    """The objects rays i meet on their last straight stretch: the whole way there, which, where, along
    what."""
    P, d, before = more['start'][i], more['aim'][i], more['before'][i]
    t, which = objects(P, d, np.sign(l[i]), way[i] - before)
    return before + t, which, P + np.where(which >= 0, t, 0.0)[:, None] * d, d


def ribbons(l, beta):
    """What the field lines show at the places (l, beta) of their surface: the colour (linear), and
    whether there is one. An arrow lies over its line; the outline is what is inside neither."""
    v = rays.D['view']['lines']
    q = np.array(v['vertices'], float).reshape(-1, 4)
    data = np.array(v['data'], float).reshape(-1, 3, 4)       # (colour), (how far in the coloured part), (in the line)
    steps = v['steps']
    size = 2 * (steps + 1) + 3 * v['arrows']
    angle = np.arctan2(q[:, 2], q[:, 1])

    def turn(x):
        return np.mod(x + np.pi, 2 * np.pi) - np.pi
    strip = [(2 * i + a, 2 * i + 2, 2 * i + 1 + 2 * a) for i in range(steps) for a in (0, 1)]
    arrows = [tuple(2 * (steps + 1) + 3 * a + k for k in range(3)) for a in range(v['arrows'])]
    order = np.argsort(l)
    colour, there = np.zeros((len(l), 3)), np.zeros(len(l), bool)
    for corners in (strip, arrows):
        T = (np.arange(len(q) // size)[:, None, None] * size + np.array(corners)[None]).reshape(-1, 3)
        x, y = q[T, 0], angle[T[:, :1]] + turn(angle[T] - angle[T[:, :1]])
        ux, uy, wx, wy = x[:, 1] - x[:, 0], y[:, 1] - y[:, 0], x[:, 2] - x[:, 0], y[:, 2] - y[:, 0]
        area = ux * wy - uy * wx
        first, last = np.searchsorted(l[order], x.min(1)), np.searchsorted(l[order], x.max(1), 'right')
        for t in np.nonzero((np.abs(area) > 1e-12) & (last > first))[0]:
            i = order[first[t]:last[t]]
            dx, dy = l[i] - x[t, 0], turn(beta[i] - y[t, 0])
            a, b = (dx * wy[t] - dy * wx[t]) / area[t], (ux[t] * dy - uy[t] * dx) / area[t]
            on = (a >= 0) & (b >= 0) & (a + b <= 1)
            if on.any():
                at = np.einsum('ik,kjm->ijm', np.stack([1 - a - b, a, b], 1)[on], data[T[t]])
                inside = (at[:, 1, :3].min(1) >= 0) | (at[:, 2, :2].min(1) >= 0)
                colour[i[on]], there[i[on]] = np.where(inside[:, None], at[:, 0, :3], v['rim']), True
    return colour, there


def march(S, s):
    """The ends of the geodesics from the states S (curved.py's rhs), each its own s long."""
    S, s = S.copy(), s.copy()
    while (s > 0).any():
        al = np.abs(S[0])
        cylinder, flat = al < rays.Lc - 1e-6, al >= rays.L
        i = np.flatnonzero(cylinder & (s > 0))
        t = np.minimum(np.maximum(rays.cyl_end(S[0, i], S[4, i]), 1e-9), s[i])
        S[:, i] = rays.cyl_go(S[:, i], t)
        s[i] -= t
        i = np.flatnonzero(flat & (s > 0))
        t, to, _ = rays.flat_go(S[:, i])
        short = t > s[i]
        to[0, short], to[1:4, short] = stop_short(S[:, i[short]], s[i[short]])
        S[:, i], s[i] = to, np.where(short, 0.0, s[i] - t)
        # a step of one length for all, and the last its own
        i = np.flatnonzero(~cylinder & ~flat & (s > 0))
        whole = i[s[i] >= rays.STEP]
        S[:, whole] = rays.rk4(S[:, whole], rays.STEP)
        for k in i[s[i] < rays.STEP]:
            S[:, [k]] = rays.rk4(S[:, [k]], s[k])
        s[i] = np.maximum(s[i] - rays.STEP, 0.0)
    return rays.embed(S[0], S[1:4].T)


def stop_short(S, s):
    """Where rays out in a flat universe are after s, short of the curved zone: l, n."""
    side = np.sign(S[0])
    P = rays.r_of(S[0]) * S[1:4] + s * (side * S[4] * S[1:4] + S[5:8])
    r = np.linalg.norm(P, axis=0)
    return side * (rays.L + r - rays.Rout), P / r


def beam(side):
    """Where an eye sees the hand's beam (its first image, the one that goes on from the hand): which
    pixels, and the light's way there. Each point's direction is sought by Newton's steps from the one before."""
    b, e = rays.D['view']['beam'], rays.D['eyes'][side]
    points, radii = np.array(b['points'], float), np.array(b['radii'], float)
    l0, n0, axes = rays.eye_of(e)
    axes = np.array(axes)
    E = rays.embed(np.array([l0]), n0[None])[0]
    h = 1e-5
    slope = (rays.embed(np.array([l0 + h]), n0[None]) - rays.embed(np.array([l0 - h]), n0[None]))[0] / (2 * h)

    def ends(X):
        """The ends of the geodesics whose starts are X in the eye's axes, as long as X is."""
        T = X @ axes
        s = np.linalg.norm(T, axis=1)
        T = T / s[:, None]
        return march(np.vstack([np.full(len(T), l0), np.tile(n0, (len(T), 1)).T, T.T]), s)
    flat = np.array([a[0] * slope + np.r_[a[1:], 0.0] for a in axes])
    X = np.linalg.lstsq(flat.T, points[0] - E, rcond=None)[0]
    seen = []
    for C in points:
        for _ in range(8):
            P = ends(np.vstack([X, X + 1e-6 * np.eye(3)]))
            step = np.linalg.lstsq(((P[1:] - P[0]) / 1e-6).T, C - P[0], rcond=None)[0]
            X = X + step
            if np.linalg.norm(step) < 1e-7:
                break
        else:
            raise ValueError('the beam is lost')
        seen.append(X)
    seen = np.array(seen)
    # the ribbon: the beam's radius to either side, across the line of sight and the beam's own way
    way = np.gradient(seen, axis=0)
    across = np.cross(seen, way)
    across *= (radii / np.linalg.norm(across, axis=1))[:, None]
    lt, rt, bt, tp = e['frustum']

    def pixel(X):
        return np.stack([(X[:, 0] / -X[:, 2] - lt) / (rt - lt) * rays.W - 0.5, (tp - X[:, 1] / -X[:, 2]) / (tp - bt) * rays.H - 0.5], 1)
    near, side_a, side_b = seen[:, 2] < -0.05, pixel(seen + across), pixel(seen - across)
    length = np.linalg.norm(seen, axis=1)
    y, x = np.mgrid[:rays.H, :rays.W]
    on, far = np.zeros((rays.H, rays.W), bool), np.full((rays.H, rays.W), np.inf)
    for i in range(len(seen) - 1):
        if not (near[i] and near[i + 1]):
            continue
        q = np.array([side_a[i], side_a[i + 1], side_b[i + 1], side_b[i]])
        x0, y0 = np.maximum(np.floor(q.min(0)).astype(int), 0)
        x1, y1 = np.minimum(np.ceil(q.max(0)).astype(int) + 1, (rays.W, rays.H))
        if x1 <= x0 or y1 <= y0:
            continue
        box = np.s_[y0:y1, x0:x1]
        turns = [(b[0] - a[0]) * (y[box] - a[1]) - (b[1] - a[1]) * (x[box] - a[0]) for a, b in zip(q, np.roll(q, -1, 0))]
        inside = np.all([t >= 0 for t in turns], 0) | np.all([t <= 0 for t in turns], 0)
        on[box] |= inside
        far[box] = np.where(inside, np.minimum(far[box], 0.5 * (length[i] + length[i + 1])), far[box])
    return on, far


class Expected:
    """What an eye must see: seen [H, W, 3], sRGB, everything but the lines, the beam and the bodies;
    line [H, W, 3] and lines (which pixels): a kind's name to them; object: where the scene's objects are."""

    def __init__(self, side):
        W, H, images = rays.W, rays.H, rays.D['view']['lines']['images']
        # the rays of the pixels themselves, for the lines and what is seen straight
        p = rays.texels_of(side, None, images)
        self.back = b = Backdrop(side)
        at = p.four[0][0].ravel()
        self.T, kind, l, way = p.rays[at], p.kind[at], p.l[at], p.way[at]
        T = self.T
        traced = np.full(len(p.l), -1)
        traced[p.used] = np.arange(len(p.used))
        more = {k: v[traced[at]] for k, v in p.more.items() if k != 'cross'}
        number = np.full(len(p.l), -1)
        number[at] = np.arange(H * W)
        cross = p.more['cross'].copy()
        cross[0] = number[p.used[cross[0].astype(int)]]
        cross = cross[:, cross[0] >= 0]
        seen = b.seen.reshape(-1, 3).copy()
        # how far each pixel's ray goes before the floor or an object hides what is beyond
        self.reach = np.where(kind == 0, np.inf, way)
        thing = np.zeros(H * W, bool)
        i = np.nonzero(kind >= 0)[0]
        i = i[~more['straight'][i]]
        there, which, _, _ = beyond(more, i, l, way)
        met = which >= 0
        self.reach[i[met]] = there[met]
        thing[i[met]] = True
        if abs(b.l0) >= rays.L:
            # an eye out in a flat universe: the objects before the zone
            n = np.tile(b.n0, (H * W, 1))
            sg = np.sign(b.l0)
            P, d = rays.r_of(b.l0) * n, sg * T[:, :1] * b.n0 + T[:, 1:]
            zone = rays.flat_go(np.vstack([np.full(H * W, b.l0), n.T, T.T]))[0]
            t, which = objects(P, d, np.full(H * W, sg), np.minimum(zone, np.where(more['straight'], way, np.inf)))
            met = which >= 0
            seen[met] = rays.srgb(lit(which[met], P[met] + t[met, None] * d[met], d[met]))
            self.reach[met] = t[met]
            thing |= met
        self.seen, self.object = seen.reshape(H, W, 3), thing.reshape(H, W)
        # the lines: each pixel's first crossing of their surface that shows one
        pixel, l, beta, way, turns = cross
        pixel = pixel.astype(int)
        colour, there = ribbons(l, beta)
        i = np.nonzero(there & (turns < images) & (way <= self.reach[pixel]))[0]
        i = i[np.argsort(-way[i], kind='stable')]
        first = np.full(H * W, -1)
        first[pixel[i]] = i
        # (a pixel without one takes the last, which is none)
        colour, way, turns = np.vstack([colour, np.zeros(3)]), np.r_[way, np.inf], np.r_[turns, -1.0]
        self.any_line = (first >= 0).reshape(H, W)
        self.line = rays.srgb(colour[first]).reshape(H, W, 3)
        self.line_way, turns = way[first].reshape(H, W), turns[first].reshape(H, W)
        self.lines = {'lines': self.any_line & (turns < 1), 'lines round the throat': turns >= 1}
        self.beam_place, self.beam_way = beam(side)
        self.beam = self.beam_place & (self.beam_way < self.reach.reshape(H, W))


def grown(a, by=1):
    return ndimage.binary_dilation(a, np.ones((3, 3)), iterations=by)


def beam_mask(img):
    """The beam's magenta: neither gravity's palette nor the lines have it as strong."""
    return np.minimum(img[..., 0], img[..., 2]) - img[..., 1] > 150


def differs(img, ref):
    return np.abs(img - ref).max(-1) > rays.MAX_COLOUR


def fit(img, ref, where):
    """How a picture fits ref on the pixels where: the share of another colour there with it unmoved, how
    much less there is with the move (across, down) it fits best with, that move, how many pixels
    there are."""
    inner = np.zeros_like(where)
    inner[SHIFT:-SHIFT, SHIFT:-SHIFT] = where[SHIFT:-SHIFT, SHIFT:-SHIFT]
    n = int(inner.sum())
    if n == 0:
        return 0.0, 0.0, (0, 0), 0
    y, x = np.nonzero(inner)
    want = ref[y, x]
    moves = [(dx, dy) for dx in range(-SHIFT, SHIFT + 1) for dy in range(-SHIFT, SHIFT + 1)]
    off = {m: float((np.abs(img[y + m[1], x + m[0]] - want).max(-1) > rays.MAX_COLOUR).mean()) for m in moves}
    best = min(moves, key=lambda m: (off[m], m != (0, 0)))
    return off[0, 0], off[0, 0] - off[best], best, n


class Judge:
    """An eye's picture against Expected; and the same picture spoiled."""

    def __init__(self, img, e):
        self.e = e
        b = e.back
        bodies = ~rays.open_background(img)
        mixed = np.zeros_like(bodies)
        if rays.FOVEA:
            mixed = b.share(np.isin(b.meets(b.texels(bodies)), (1, 2))) > rays.MIN_SHARE
        self.bodies = grown(bodies) | mixed | ~b.ends
        magenta = grown(beam_mask(img))
        clear = ~self.bodies & ~magenta
        self.plain = clear & ~grown(e.any_line, APART) & ~grown(e.beam, APART)
        # what is drawn next to the objects, but for the lines
        near = grown(e.object, 2) & clear & ~grown(e.any_line, SHIFT + 1)
        self.parts = {'objects': (e.seen, near)}
        # the lines where the beam does not cover them
        over = grown(e.beam & (e.beam_way < e.line_way))
        self.parts.update({k: (e.line, v & clear & ~over) for k, v in e.lines.items()})
        # the beam as black and white, where no line is in front of it
        self.parts['the beam'] = (np.repeat(255 * e.beam[..., None], 3, 2),
                                  grown(e.beam) & ~self.bodies & ~grown(e.any_line & (e.line_way < e.beam_way)))

    def wrong(self, img, only=None):
        """The parts of a picture that are not as they must be (or of only these), and a line to print of
        each."""
        said, bad = {}, []
        if only is None or 'the rest' in only:
            self.wrong_rest(img, said, bad)
        for name, (ref, where) in self.parts.items():
            if only is None or name in only:
                self.wrong_part(name, img, ref, where, said, bad)
        return bad, said

    def wrong_rest(self, img, said, bad):
        off, shares = differs(img, self.e.seen), {}
        for name, seen in {**self.e.back.views, 'objects': self.e.object}.items():
            seen = seen & self.plain & (self.e.object == (name == 'objects'))
            if seen.sum() >= MIN_SEEN:
                shares[name] = (off & seen).sum() / seen.sum()
        n = int(self.plain.sum())
        whole = (off & self.plain).sum() / max(n, 1)
        said['the rest'] = (f'the rest: {n} px, {100 * whole:.3f}% of another colour ('
                            + ', '.join(f'{k} {100 * v:.2f}%' for k, v in shares.items()) + ')')
        if n < MIN_REST * off.size or whole > MAX_WRONG or max(shares.values()) > MAX_VIEW:
            bad.append('the rest')

    def wrong_part(self, name, img, ref, where, said, bad):
        if name == 'the beam':
            img = np.repeat(255 * beam_mask(img)[..., None], 3, 2)
        share, gain, move, n = fit(img, ref, where)
        if n < MIN_SEEN:
            said[name] = f'{name}: {n} px, too few'
            return
        said[name] = f'{name}: {n} px, {100 * share:.1f}% off' + ('' if gain <= MAX_GAIN else f', {100 * gain:.1f}% less moved by {move}')
        if gain > MAX_GAIN or share > MAX_OFF[name]:
            bad.append(name)

    def spoiled(self, img, other):
        """The picture spoiled each way, with the part that must be found wrong."""
        e = self.e
        for name, picture in rays.spoiled(img, other, e.back):
            yield name, picture, 'the rest'
        drawn = {k: v & differs(img, e.seen) & ~self.bodies for k, v in e.lines.items()}
        drawn = {k: ndimage.binary_propagation(v, mask=grown(e.lines[k], 2) & differs(img, e.seen) & ~self.bodies & ~grown(beam_mask(img)))
                 for k, v in drawn.items()}
        drawn['the beam'] = beam_mask(img)
        drawn['objects'] = e.object & ~grown(e.any_line, 1) & ~self.bodies & ~beam_mask(img)
        for part, mask in drawn.items():
            if self.parts[part][1].sum() < MIN_SEEN:
                continue
            # what is there without it: for an object the colour next to it, at hand all round its edge
            if part == 'objects':
                nearest = ndimage.distance_transform_edt(grown(e.object, 1), return_distances=False, return_indices=True)
                without = np.where(mask[..., None], e.seen[tuple(nearest)], img)
            else:
                without = np.where(mask[..., None], e.seen, img)
            yield f'{part} gone', without, part
            for way, by, axis in rays.MOVES:
                yield f'{part} {way}', np.where(np.roll(mask, by, axis)[..., None], np.roll(img, by, axis), without), part

    def hidden(self, img):
        """The lines behind a body: how many pixels, how many of them show the line, for bodies that are
        meshes and for those the quad draws (out in a flat universe, seen through the curved zone)."""
        e, b = self.e, self.e.back
        near = grown(~rays.open_background(img), 8) & e.any_line
        i = np.nonzero(near.ravel())[0]
        out = {'a mesh': [0, 0], 'the quad\'s': [0, 0]}
        if not len(i):
            return out
        more = {}
        kind, l, _, way = rays.trace(b.l0, b.n0, e.T[i], more=more)
        behind = ((kind == 1) | (kind == 2)) & (way < e.line_way.ravel()[i])
        if rays.FOVEA:
            # all its texels the body's: past that the texture's body ends a texel sooner or later
            whole = b.share(np.isin(b.meets(b.texels(near)), (1, 2))).ravel()[i] > 1 - rays.MIN_SHARE
        else:
            whole = np.ones(len(i), bool)
        shows = ~differs(img, e.line).ravel()[i]
        quad = (np.abs(l) >= rays.L) & ~more['straight']
        for name, on in (('a mesh', behind & ~quad), ('the quad\'s', behind & quad & whole)):
            out[name] = [int(on.sum()), int((on & shows).sum())]
        return out


def check_eye(pre, side, eye):
    names = ('left', 'right')
    img, other = (np.asarray(Image.open(f'{pre}_app_{n}.png').convert('RGB'), int) for n in (eye, names[1 - side]))
    e = Expected(side)
    judge = Judge(img, e)
    bad, said = judge.wrong(img)
    print(f'{eye}, gravity shown: ' + ' | '.join(said.values()))
    if os.environ.get('CURVED_DIFF'):
        ref = np.where(e.any_line[..., None], e.line, e.seen)
        ref[e.beam & (e.beam_way < e.line_way)] = 255, 0, 255
        Image.fromarray(np.concatenate([img, ref, np.minimum(8 * np.abs(img - ref), 255)], 1).astype(np.uint8)).save(f'{pre}_diff_{eye}.png')
    if bad:
        # spoiling it more may mend it
        print(f'{eye}: wrong: {", ".join(bad)}')
        return False
    # the spoiled ones must fail by the very part that is spoiled
    tried = [(name, judge.wrong(picture, [part])[0]) for name, picture, part in judge.spoiled(img, other)]
    blind = [name for name, found in tried if not found]
    print(f'{eye}, gravity shown, spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed'))
    ok = not blind
    for bodies, (n, shown) in judge.hidden(img).items():
        if n < MIN_HIDDEN:
            continue
        line = f'{eye}: {shown} of {n} px of the lines show through a body in front of them ({bodies})'
        known = KNOWN.get('lines through bodies') if bodies != 'a mesh' else None
        if known and shown > HIDDEN * n:
            line += f', a known fault: {known}'
        elif known:
            line += f': that is mended ({known}), empty KNOWN in view.py'
            ok = False
        else:
            ok &= shown <= HIDDEN * n
        print(line)
    stray = int((beam_mask(img) & ~grown(e.beam_place, STRAY)).sum())
    if stray >= MIN_HIDDEN:
        known = KNOWN.get('stray beam')
        print(f'{eye}: {stray} px of the beam where none must be' + (f', a known fault: {known}' if known else ''))
        ok &= known is not None
    return ok


def main(args):
    pre = args[0]
    with open(pre + '.json') as f:
        rays.load(json.load(f))
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(pre, i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
