"""Stereo with gravity shown (tests/curved_check.gd's other picture of a place, prefix <unit>-view):
the floor coloured by gravity, the field lines with their arrows, the scene's objects, a hand's beam,
each eye's picture against rays traced independently (curved.py). Every ray is followed on its own, also to where it
meets the field lines, and those are followed along the field of ref/gravity.py (lines.py);
from the app come only what is to be seen (the json's view: whether the lines are shown, the objects, the
beam's points), the throat, the head, and how sharp foveation's texture is
where (curved.py's check_gaze has that against the gaze).
Checks per eye:
  every pixel is explained (curved.py's Near): its colour is one that must be there or next to it. So
    nothing is there that must not be, a second line, an object in the sky, and no part of a thing is missing;
  everything but the lines, the beam and the bodies: each pixel's colour, as curved.py's background; at
    most MAX_WRONG of them of another;
  the objects, the lines seen first and those seen past half a turn round the throat, the beam, each: the
    picture is laid over what must be seen, moved by up to SHIFT px each way: no move may fit it
    better (by MAX_GAIN: moved along itself a straight line fits as well), and unmoved at most
    MAX_OFF of the pixels may be of another colour;
  each line, each piece of one, each arrow, each object, each image of one round the throat (the small ones by squares) and each
    piece of the beam by itself, or one missing would be lost among hundreds: at most MAX_LOST of its pixels, and a few more (LOST), are of another colour,
    so an arrow points the way it must; no line and no object fits better moved (by MAX_BETTER px);
  so are the pixels next to each line and at the edge of each object and of each view of what is behind them: wider by a
    pixel, or drawn once more a pixel aside, a thing is right but there, and of the colours Near allows;
  the bodies, as curved.py has them (Bodies), where nothing else is drawn over them;
  no line shows through a body, the floor or an object in front of it (HIDDEN, MAX_SHOWN), and the beam nowhere but in its place
    (MAX_STRAY);
  not one pixel of a line is of what is under the floor: how high it is there says so, however near the floor and the rest of the
    line, where the ways of the light to them are all but the same;
  all of it is there to see, but for what the test says is not (the json's unseen): a picture with nothing
    to compare would pass;
  a fault the test says the app has here (the json's known: Judge.through's name, how many px at most for each eye) must be found,
    no larger, and nothing else: the rest is judged with it mended.
And as in curved.py the check itself: the picture spoiled each way a wrong eye may look (Judge.spoiled)
must fail, every way, or the eye does:
  all but the lines, the objects, the beam and the bodies: black, the other eye's, moved by a pixel;
  the objects, the lines, the beam, each kind whole: gone, black, the other eye's, moved by a pixel; the
    lines in dashes;
  each line, each piece of one, each arrow, each object and each piece of the beam: gone; each line and each object: moved by a
    pixel, a pixel wider, a line once more a pixel aside, an object a pixel smaller, and either once more next to itself;
    each arrow the other way round; half of each object gone; a view of what is behind them all a pixel wider; the beam paler;
  the bodies, as in curved.py;
  a black square here and there, small where no hair decides what is there, a second beam, the other eye's beam besides its own, the lines drawn through the bodies
    and through the floor, a line a pixel on under the floor, the beam through what hides it, the bodies of the texture gone where a line is over them, the lines over
    the objects with each pixel all the one's or all the other's, and those over the bodies drawn as meshes gone and half as strong, by squares.
A spoiled picture that changes less than a right one may be off is not tried (the MIN_ numbers): how many are not is printed.
   python3 tools/compare/view.py prefix [left|right]
With CURVED_DIFF=1 in the environment it writes prefix_diff_left.png, _right.png: the picture, what
must be seen, and what differs bright."""
import json, os, sys
import numpy as np
from PIL import Image
from scipy import ndimage

import curved as rays
import field
import lines
from sights import covers, outlines

APART = 2               # px
SHIFT = 2               # px
PIECE = 80              # px: a line is looked for by squares as wide
MIN_SEEN = 300          # px: fewer of a kind say nothing of where it is
MIN_REST = 0.25         # of the picture: that much must be left to compare by the pixel, the lines with the rest
MAX_WRONG = 0.006       # of that may be of another colour: right eyes have up to 0.0032, next to the photon sphere
MAX_VIEW = 0.2          # and of each view of it (the sky and the floor of each universe, the objects), however
                        # small: right eyes have up to 0.07 where a view is next to the photon sphere
MAX_GAIN = 0.05         # of a kind's pixels, that much better a moved picture may fit: right ones do by up to
                        # 0.007, and with the lines or the beam moved by a pixel from 0.097 on
# Of a kind's pixels, over every place, with foveation and without: right eyes have up to 0.019, 0.01,
# 0.026 and 0.007. Moved by a pixel the objects have 0.12 on: next to them is what has not moved, so no move fits
MAX_OFF = {'objects': 0.06, 'lines': 0.03, 'lines round the throat': 0.09, 'the beam': 0.05}
MAX_LOOSE = 0.3, 0.8    # of the lines' pixels, without foveation and with it, a line may be missing from unnoticed (Expected's maybe): up to 0.22 and 0.75
                        # (of 640 px across, foveation's texels are three times as wide as in the headset). None too many goes unnoticed there
MIN_LINE = 1 / 255      # of a pixel's colour: a line that brings less is not to be seen there
MAX_BARE = 10           # px: curved.py's; there other bodies stand next to a far image a pixel thick by the photon
                        # sphere, here nothing does, and right eyes lack up to 7 px of one
HIDDEN = 0.2            # of the pixels where a body hides a line, at most this may show it (its edge)
MAX_SHOWN = 2           # px of the lines where the floor or an object hides them: right eyes have none
MIN_HIDDEN = 40         # px: fewer say nothing
BEAM = 255, 0, 255      # the beam's colour in the test
STRAY = 3               # px off the beam's place and more: another beam
MAX_STRAY = 10          # px
MIN_PIECE = 15          # px: of a line, or its piece in a square of the picture, as many must be to look for it,
MIN_OBJECT = 30         # px: and of an object;
MIN_EDGE = 60           # px: of the edge of one, or of the edges in a square;
MIN_HEAD = 20           # px: and of an arrow, beside its line; the smaller ones of a square of the picture count as one
MAX_LOST = 0.1          # that much of one may be of another colour, and as many pixels more: right ones have up to 8, 2, 2, 53
LOST = {'line': 14, 'arrow': 5, 'small arrows': 5, 'object': 40, 'small objects': 20, 'beam': 5, 'edge': 15, 'beside': 25}
                        # (with foveation), 14, 0, 7, 20 (next to a line's image by the photon sphere); and an object's and an
                        # edge's MAX_SPOT_TEXELS of foveation's texture, if that is more
STEP = 20               # of 255: what must be seen changes by as much from a pixel to the next: an edge
MOST_LOST = 0.65        # but no more than that of it
MIN_TEXELS = 4          # and of an object in foveation's texture there must be as many texels
MIN_KIND = 200          # px: of what is to be seen from a place (the json's unseen: what is not)
MIN_FIT = 150           # px: one of as many must fit best where it is, or be no more than
MAX_BETTER = 5          # px better moved: right ones are none, a line moved by a pixel 27 or more
MIN_HALF = 0.3          # of an object's pixels: it is tried without a half of it where that changes as many
MIN_TURNED = 0.45       # of an arrow's pixels: the other way round it is tried where that changes as many
MIN_FAINT = 0.7, 0.15, 20   # of the pixels where a line is over a body: half as strong it is tried where that changes as many, or as many of a large one's and so many px more
MIN_MOVED = 300         # px of one that change as it moves by a pixel, from which that is tried,
MIN_LEFT = 10           # if it leaves as many of its own: a line that runs along the move is on the same ones, a step on in the colour of its gravity,
MIN_WIDER = 40          # or px of its edge that change as it grows by one (or curved.py's TRIED of its texels),
MIN_ROUND = 0.2         # and as much of its edge more
IMAGES = 1000           # of an object, more than are counted


def dot(a, b):
    return np.sum(a * b, -1)


def contours(l, t, fw, px):
    """What the field's contours leave of the floor's colour at l, level t: a line of the picture wide at each whole level from 1 on, and a
    darker one twice as wide at 1 g, level 10; fw metres of l a pixel. They fade where they crowd, that of 1 g where
    its ring's two sides do: across it is 2 rho, and a metre of l is (1 + (r' lift / rho)^2)^1/2 along the floor."""
    half = rays.LOOK['LINE'] / px
    rate, one = field.along(l)
    n = np.where(t < 10, np.clip(np.round(t), 1, 9), np.maximum(np.round(t), 11))
    with np.errstate(divide='ignore', invalid='ignore'):
        thin, wide = (np.clip(np.fmin(2 * h, h + 0.5 - off), 0, 1) for h, off in ((half, np.abs(t - n) / (rate * fw)), (2 * half, one / fw)))
    r, rise = rays.radius(l)
    rho = np.sqrt(np.maximum(r**2 - rays.lift**2, 1e-12))
    across = fw * np.hypot(1, rise * rays.lift / rho) / (2 * px * rho)
    thin, wide = (line * (1 - rays.smoothstep(0.15, 0.35, dense)) for line, dense in ((thin, rate * fw), (wide, across)))
    return ((1 - 0.4 * thin) * (1 - 0.9 * wide))[:, None]


def scenery():
    """The scene's objects (scene.json: in each universe's chart, z from the floor), rows as lens.gdshaderinc has
    them: [centre (R^4's xyz: chart B is mirrored in x), kind (0 a sphere, 1 a box, 3 an upright cylinder)], [., s1],
    [., s2], [colour, s3]; and which universe each is in."""
    scene, colours = (rays.D['view'][k] for k in ('scene', 'colours'))
    rows, universes = [], []
    for key, mirror in (('A', 1), ('B', -1)):
        spheres = scene.get('spheres_' + key, [])
        things = [((x, y, z), 0, (r, 0, 0), colours['spheres'][(i + (0 if key == 'A' else len(spheres))) % len(colours['spheres'])])
                  for i, (x, y, z, r) in enumerate(spheres)]
        things += [((x, y, tall / 2), 3, (r, 0, tall / 2), colours['pillars']) for x, y, r, tall in scene.get('pillars_' + key, [])]
        things += [((x, y, z), 1, (half, half, half), colours['boxes']) for x, y, z, half in scene.get('boxes_' + key, [])]
        for (x, y, z), kind, size, colour in things:
            rows.append([[mirror * x, y, z - rays.lift, kind], [1, 0, 0, size[0]], [0, 1, 0, size[1]], [*colour, size[2]]])
            universes.append(mirror)
    return np.array(rows, float).reshape(-1, 4, 4), np.array(universes, int)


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
        near = (u > 0) & (u <= 1) & (u * far[on] < t[on])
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
    look = rays.LOOK
    sun = np.where(side[:, None] > 0, look['SUN_A'], look['SUN_B'] * (-1.0, 1.0, 1.0))
    return q[:, 3, :3] * rays.light(dot(N, sun), N[:, 2], -dot(N, d), side[:, None] > 0)


class Backdrop(rays.Backdrop):
    """curved.py's, with gravity on the floor if that is shown and, where a texel's rays have been through the curved zone,
    the objects out beyond it: the picture's quad has those, as colour, as much of it as they cover of the texel. Seen straight they are meshes.
    But next to the zone's disc, within two texels, the texture has those too, or the pixels that mix
    texels on either side of its edge would show a seam (docs/geometry.md, «Фовеация»)."""

    def further(self, kind, l, way, more, colour):
        thing = super().further(kind, l, way, more, colour)
        i = np.flatnonzero(more['flat'] & ~more['straight'] & (kind >= 0) & (more['body'] < 0))
        _, which, x, d = beyond(more, i, l, way)
        met = which >= 0
        thing[i[met]], colour[i[met]] = which[met], lit(which[met], x[met], d[met])
        return thing

    def solids(self):
        q, universe = scenery()
        size = q[:, 1:, 3]
        kind = q[:, 0, 3]
        reach = np.where(kind == 0, size[:, 0], np.where(kind == 3, np.hypot(size[:, 0], size[:, 2]), np.sqrt(3.0) * size[:, 0]))
        inner = np.where(kind == 3, np.minimum(size[:, 0], size[:, 2]), size[:, 0])
        return super().solids() + [(s, C, a, b) for s, C, a, b in zip(universe, q[:, 0, :3], reach, inner)]

    def scenery(self, P, d, side, reach):
        t, which = objects(P, d, side, reach)
        met, colour = which >= 0, np.zeros((len(P), 3))
        colour[met] = np.minimum(lit(which[met], P[met] + t[met, None] * d[met], d[met]), 1.0)
        return t, colour, which

    def colours(self):
        col = super().colours()
        if rays.D['view']['gravity']:
            q, t = rays.cells(self.l, self.n), field.level(self.l, self.n)
            hue = field.palette(t)
            floor = rays.pattern(hue, 0.85 * hue, q, self.footprint(q), self.size)
            floor = floor * contours(self.l, t, self.footprint(self.l)[:, 0], self.size)
            col = np.where((self.kind == 3)[:, None], rays.hazed(floor, self.l, self.way), col)
        more = dict(self.more)
        wanted = more['flat'] & ~more['straight']
        if rays.FOVEA and abs(self.l0) >= rays.L:
            P, d = more['start'], more['aim']
            along = np.maximum(-dot(P, d), 0.0)
            near = P + along[:, None] * d
            b = np.linalg.norm(near, axis=1)
            e = rays.D['eyes'][self.side]
            px, py = self.px.ravel()[self.used], self.py.ravel()[self.used]
            aside = rays.pixel_rays(e, px + 2 * self.along.ravel()[self.used], py)
            angle = np.linalg.norm(aside - rays.pixel_rays(e, px, py), axis=1)
            # from where the ray is nearest to the zone on, if it does not meet the floor before
            beside = more['straight'] & (along > 0) & (b < rays.Rout + angle * along) & (near[:, 2] >= -rays.lift)
            more['start'], more['before'] = np.where(beside[:, None], near, P), np.where(beside, along, more['before'])
            wanted |= beside
        i = np.nonzero(wanted & (self.kind[self.used] >= 0))[0]
        t, which, x, d = beyond(more, i, self.l[self.used], self.way[self.used])
        met = which >= 0
        self.far = np.where(self.kind <= 0, np.inf, self.way)      # how far away what a texel shows is (a ray that never ends: nothing)
        self.far[self.used[i[met]]] = t[met]
        self.thing = np.full(len(col), -1)      # which object a texel shows, and which image of it
        self.thing[self.used[i[met]]] = which_image(self.n0, self.rays[self.used[i[met]]], self.more, i[met], which[met], x[met])
        self.lines = lines.Shown(self, self.far)
        return col


def beyond(more, i, l, way):
    """The objects rays i meet on their last straight stretch: the whole way there, which, where, along
    what."""
    P, d, before = more['start'][i], more['aim'][i], more['before'][i]
    t, which = objects(P, d, np.sign(l[i]), way[i] - before)
    return before + t, which, P + np.where(which >= 0, t, 0.0)[:, None] * d, d


def which_image(n0, T, more, i, which, x):
    """The object (IMAGES a piece) and which image of it (curved.py's image_of) the rays i from n0 along T meet at x."""
    a = more['start'][i]
    turn = more['turned'][i] + np.arctan2(np.linalg.norm(np.cross(a, x), axis=1), dot(a, x))
    return IMAGES * which + np.minimum(rays.image_of(n0, T, scenery()[0][which][:, 0, :3], turn), IMAGES - 1)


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
        whole = i[s[i] >= rays.step]
        S[:, whole] = rays.rk4(S[:, whole], rays.step)
        for k in i[s[i] < rays.step]:
            S[:, [k]] = rays.rk4(S[:, [k]], s[k])
        s[i] = np.maximum(s[i] - rays.step, 0.0)
    return rays.embed(S[0], S[1:4].T)


def stop_short(S, s):
    """Where rays out in a flat universe are after s, short of the curved zone: l, n."""
    side = np.sign(S[0])
    P = rays.r_of(S[0]) * S[1:4] + s * (side * S[4] * S[1:4] + S[5:8])
    r = np.linalg.norm(P, axis=0)
    return side * (rays.L + r - rays.Rout), P / r


def beam(side):
    """Where an eye sees the hand's beam (its first image, the one that goes on from the hand): which
    pixels, and the light's way to it at each. Each point's direction is sought by Newton's steps from the one before."""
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
    # the ribbon: the beam's radius to either side, across the line of sight and the beam's own way, and round at both ends
    way = np.gradient(seen, axis=0)
    across = np.cross(seen, way)
    across *= (radii / np.linalg.norm(across, axis=1))[:, None]
    near, a, b = seen[:, 2] < -0.05, seen + across, seen - across
    far = np.full((rays.H, rays.W), np.inf)
    pieces = [np.array([[a[i], a[i + 1], b[i]], [a[i + 1], b[i + 1], b[i]]]) for i in np.flatnonzero(near[:-1] & near[1:])]
    turn = np.linspace(0, 2 * np.pi, 33)[:, None]
    for i in (0, -1):
        if near[i]:
            rim = seen[i] + np.cos(turn) * across[i] + np.sin(turn) * np.cross(across[i], seen[i] / np.linalg.norm(seen[i]))
            pieces.append(np.stack([np.broadcast_to(seen[i], rim[1:].shape), rim[:-1], rim[1:]], 1))
    for corners in pieces:
        low, high, inside, _ = outlines(side, corners)
        for k in np.flatnonzero(inside & (low <= high).all(1)):
            y, x, _, way = covers(side, corners[k], low[k], high[k])
            far[y, x] = np.minimum(far[y, x], way)
    return np.isfinite(far), far


class Expected:
    """What an eye must see: seen [H, W, 3], sRGB, everything but the lines, the beam and the bodies; reach: how
    far each pixel's line of sight is clear, before that hides the beam. line [H, W, 3]: the same with the
    lines; any_line: the pixels that have some of one, line_way far off (infinite: less than half of the texel is of it); any_of_line [H, W, 6]: the least and the most of that colour with
    the line as far aside as it may be (lines.TRIED); lines: a kind's name to its
    pixels; maybe: where nothing says how wide a texel is on their surface (lines.Shown's loose).
    whole, images, pieces, heads, objects, solids: which line, which image of it, which piece of it, which arrow, which image of which
    object and which object each pixel shows (-1 none), and their names; own: which object a pixel's own ray meets; head: where an arrow stands out beside its line. veiled: where the floor or an object hides a line and none is before it, veil its colours,
    other_side: where the floor hides a line of the other universe. sunk: where a line would be but that it is under the floor, sunk_line its colours."""

    def __init__(self, side):
        W, H = rays.W, rays.H
        # the rays of the pixels themselves, for what is seen straight
        p = rays.texels_of(side)
        self.back = b = Backdrop(side)
        at = p.four[0][0].ravel()
        T, kind, l, way = p.rays[at], p.kind[at], p.l[at], p.way[at]
        traced = np.full(len(p.l), -1)
        traced[p.used] = np.arange(len(p.used))
        more = {k: v[traced[at]] for k, v in p.more.items()}
        seen = b.seen.reshape(-1, 3).copy()
        reach = np.where(kind == 0, np.inf, way)
        thing = np.full(H * W, -1)
        i = np.nonzero(kind >= 0)[0]
        i = i[more['flat'][i] & ~more['straight'][i]]
        there, which, x, _ = beyond(more, i, l, way)
        met = which >= 0
        reach[i[met]] = there[met]
        thing[i[met]] = which_image(b.n0, T[i[met]], more, i[met], which[met], x[met])
        if rays.FOVEA:
            # all of it is in foveation's texture, and the texel a pixel is in says how far it is (behind.gdshaderinc)
            at, w = (np.stack([q[i] for q in b.four]).reshape(4, -1) for i in (0, 1))
            reach = b.far[np.take_along_axis(at, np.argmax(w, 0)[None], 0)[0]]
        self.straight = np.zeros((H, W), bool)
        if abs(b.l0) >= rays.L:
            # an eye out in a flat universe: the objects before the zone
            n = np.tile(b.n0, (H * W, 1))
            sg = np.sign(b.l0)
            P, d = rays.r_of(b.l0) * n, sg * T[:, :1] * b.n0 + T[:, 1:]
            zone = rays.flat_go(np.vstack([np.full(H * W, b.l0), n.T, T.T]))[0]
            t, which = objects(P, d, np.full(H * W, sg), np.minimum(zone, np.where(more['straight'], way, np.inf)))
            met = which >= 0
            seen[met] = rays.srgb(lit(which[met], P[met] + t[met, None] * d[met], d[met]))
            reach[met] = t[met]
            thing[met] = IMAGES * which[met]
            self.straight.ravel()[met] = True
        thing = thing.reshape(H, W)
        # the lines are in the texture too. A mesh drawn over it has those before it mixed into its own colour, by what they cover of each texel (behind.gdshaderinc)
        q, straight = b.lines, self.straight
        self.seen, self.object, self.reach = seen.reshape(H, W, 3), thing >= 0, reach.reshape(H, W)
        self.four = four = q.before(np.where(straight, self.reach, np.inf))
        at, w = (np.stack([q_[i] for q_ in four]).reshape(4, -1) for i in (0, 1))
        # of the texels a pixel mixes the one that brings the most of a line
        top = np.take_along_axis(at, np.argmax(w * q.cover[at], 0)[None], 0)[0].reshape(H, W)
        self.cover, self.least, most, loose = (sum(w_ * of[at_] for at_, w_ in four) for of in (q.cover, q.least, q.most, q.loose))
        self.any_line = self.cover > MIN_LINE
        self.maybe = (loose > rays.MIN_SHARE) | (most > MIN_LINE) & ~self.any_line
        self.line_way = np.where(self.any_line, q.way[top], np.inf)
        self.line, self.any_of_line = b.mix(q.over(b.colour)), q.range(b, np.maximum(b.colour - b.loose, 0.0), b.colour + b.loose)
        self.over(straight, self.seen, self.seen, four, self.any_of_line, self.line)
        none = ~self.any_line & ~self.maybe & ~straight

        def hidden(what):
            """The lines that must not be seen, where they would be plain to see: the pixels, their colours, the universe they are in."""
            q = lines.Shown(b, b.far, what)
            return none & (b.share(q.cover) > 0.5), b.mix(q.over(b.colour)), q.universe[top_of(q)]

        def top_of(q):
            return np.take_along_axis(at, np.argmax(w * q.cover[at], 0)[None], 0)[0].reshape(H, W)
        self.veiled, self.veil, universe = hidden('veiled')
        self.sunk, self.sunk_line, _ = hidden('sunk')
        self.other_side = self.veiled & (universe == -np.sign(b.l0)) & ~self.object
        image, line, arrow = (np.where(self.any_line, a[top], -1) for a in (q.image, q.line, q.arrow))
        self.lines = {'lines': image == 0, 'lines round the throat': image > 0}
        # by pieces: a line has images all over the picture, and one may lie over another for half its way
        self.square = square = np.add.outer(np.arange(H) // PIECE * 1000, np.arange(W) // PIECE)
        self.pieces = named(line, square, 'field line', place)
        self.whole = line, [f'field line {k}' for k in range(line.max() + 1)]
        self.images = named(line, np.maximum(image, 0), 'field line', lambda q: f', image {q}' if q else '')
        # an arrow is what stands out of its line. Those a few pixels large, all of a square together
        self.head = arrow >= 0
        arrow = np.where(self.head, 10 * arrow + image, -1)
        few = np.bincount(arrow[arrow >= 0], minlength=1)[arrow] < MIN_HEAD
        self.heads = named(np.where(few, -1, arrow), 0, 'arrow')
        self.small = named(np.where(few & self.head, 0, -1), square, 'small arrows', place)
        self.own = np.where(thing < 0, -1, thing // IMAGES)
        thing = self.in_texture(thing)
        # (an image that changes a pixel's colour by no more than that may be off anyhow: whether that is there no pixel says)
        thing = np.where((np.abs(self.seen - self.back.mix(self.back.ground)) > self.back.off + rays.MAX_COLOUR).any(-1), thing, -1)
        which = np.where(thing < 0, -1, thing // IMAGES)
        self.objects = named(which, thing % IMAGES, 'object', lambda q: f', image {q}' if q else '')
        self.solids = which, [f'every image of object {k}' for k in range(len(scenery()[0]))]
        self.beam_place, self.beam_way = beam(side) if 'beam' in rays.D['view'] else (np.zeros((H, W), bool), np.full((H, W), np.inf))
        self.beam = self.beam_place & (self.beam_way < self.reach)

    def over(self, mesh, low, high, four, out, line=None):
        """Puts into out [H, W, 6] the least and the most that the pixels of a mesh may be with the lines before it (Shown's before: four), the mesh alone from low to high
        [H, W, 3]; and into line what is the likeliest."""
        i = np.flatnonzero(mesh)
        for part in np.array_split(i, len(i) // 10 ** 5 + 1):
            tried = self.back.lines.over_mesh(part, four, low.reshape(-1, 3)[part], high.reshape(-1, 3)[part])
            out.reshape(-1, 6)[part] = np.concatenate([tried[..., :3].min(0), tried[..., 3:].max(0)], -1)
            if line is not None:
                line.reshape(-1, 3)[part] = tried[0, :, :3]

    def in_texture(self, thing):
        """The objects by the pixel, those of foveation's texture by the texel that gives a pixel most of its
        colour, if that is a quarter and more; none seen by fewer than MIN_TEXELS: whether one ray meets a
        thin image its last digits decide."""
        b = self.back
        if not rays.FOVEA:
            return thing
        at, w = (np.stack([q[i] for q in b.four]) for i in (0, 1))
        top = np.argmax(np.where(b.thing[at] >= 0, w, 0.0), 0)[None]
        texel, share = (np.take_along_axis(q, top, 0)[0] for q in (at, w))
        texel = np.where((share >= 0.25) & ~self.straight, texel, -1)
        number = np.bincount(b.thing[np.unique(texel[texel >= 0])] + 1, minlength=b.thing.max() + 2)
        of = np.where(texel >= 0, b.thing[texel], -1)
        return np.where(self.straight, thing, np.where(number[of + 1] >= MIN_TEXELS, of, -1))


def named(which, part, what, say=lambda q: ''):
    """Things by numbers (-1 none) and which part of one (a square of the picture, an image) is where: a number each, and their
    names (say: a part's)."""
    H, W = which.shape
    found, number = np.unique(np.where(which < 0, -1, which * 10 ** 6 + part), return_inverse=True)
    return number.reshape(H, W) - (found[0] < 0), [f'{what} {q // 10 ** 6}' + say(q % 10 ** 6) for q in found[found >= 0]]


def place(square):
    return f' at ({square % 1000 * PIECE}, {square // 1000 * PIECE})'


def nearest(there):
    """The place of the nearest pixel of a mask, for each: what an array is there, by a[nearest(mask)]."""
    return tuple(ndimage.distance_transform_edt(~there, return_distances=False, return_indices=True))


def edges(ref, step):
    """Where a picture [H, W, .] changes by over step from a pixel to the next: both."""
    out = np.zeros(ref.shape[:2], bool)
    for a, b in ((np.s_[:-1], np.s_[1:]), (np.s_[:, :-1], np.s_[:, 1:])):
        here = (np.abs(ref[a] - ref[b]) > step).any(-1)
        out[a] |= here
        out[b] |= here
    return out


def grown(a, by=1):
    return ndimage.binary_dilation(a, np.ones((3, 3)), iterations=by)


def beam_mask(img):
    """The beam's magenta: neither gravity's palette nor the lines have it as strong."""
    return np.minimum(img[..., 0], img[..., 2]) - img[..., 1] > 150


def differs(img, ref, by=rays.MAX_COLOUR):
    """Where a picture is of another colour than ref [..., 3], or than all from the least to the most of it [..., 6]."""
    return rays.any_channel((img < ref[..., :3] - by) | (img > ref[..., -3:] + by))


def tells(kind):
    """By how much a pixel of such a thing (Judge's sought) must be of another colour to be lost: an edge's, that change by STEP
    or more from one to the next, by half of that."""
    return STEP / 2 if 'edge' in kind else rays.MAX_COLOUR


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
    off = {m: float(differs(img[y + m[1], x + m[0]], want).mean()) for m in moves}
    best = min(moves, key=lambda m: (off[m], m != (0, 0)))
    return off[0, 0], off[0, 0] - off[best], best, n


def boxes(which):
    """Of things by numbers (-1 none) the box each is in (None: it is not there)."""
    return ndimage.find_objects(which + 1)


def wider(box, by):
    return tuple(np.s_[max(s.start - by, 0):min(s.stop + by, size)] for s, size in zip(box, (rays.H, rays.W)))


def aside(a, by, axis):
    """np.roll, but that nothing comes round from the other edge (a mask)."""
    a = np.roll(a, by, axis)
    np.moveaxis(a, axis, 0)[np.s_[:by] if by > 0 else np.s_[by:]] = False
    return a


class Judge:
    """An eye's picture against Expected; and the same picture spoiled. What changes one thing alone is made and judged
    in the box it is in: (box, the pixels there), all else as it was."""

    def __init__(self, img, e):
        self.e = e
        self.untried = 0                    # the spoiled pictures left out, that change less than a right one may be off
        b, over = e.back, np.where(e.beam, e.beam_way, np.inf)
        drawn = e.any_line | e.maybe
        # what is drawn over a body says nothing of it
        other = grown(drawn, 2) | grown(e.beam_place, STRAY)
        self.solid = rays.Bodies(b, ignore=other, reach=e.reach, most_bare=MAX_BARE, straight=e.straight, seen=e.seen)
        self.show = self.solid.shows(img)
        self.fine = self.solid.fine(self.show)
        mixed = b.covered()
        # and what the picture has of a body's edge past where it must be: not any red, a line can be red
        seen = (self.solid.want > 0) & (self.solid.way < e.reach)
        self.bodies = grown(seen | (~rays.open_background(img) & grown(seen, 3))) | mixed | ~b.ends
        self.clear = clear = ~self.bodies & ~grown(beam_mask(img))
        self.plain = clear & ~grown(drawn, APART) & ~grown(e.beam, APART)
        # what is drawn next to the objects, but for the lines
        self.parts = {'objects': (e.seen, grown(e.object, 2) & clear & ~grown(drawn, SHIFT + 1))}
        # the lines where the beam does not cover them, nor may another that is drawn or not
        # (and only where the picture would be another without it)
        shown = clear & ~grown(e.any_line & (over < e.line_way)) & ~e.maybe & differs(e.seen, e.any_of_line)
        self.parts.update({k: (e.any_of_line, v & shown) for k, v in e.lines.items()})
        # the beam as black and white, where no line is in front of it
        self.parts['the beam'] = (np.repeat(255 * e.beam[..., None], 3, 2),
                                  grown(e.beam) & ~self.bodies & ~grown(drawn & (e.line_way < e.beam_way)))
        # each thing by itself: which it is, a number a pixel, the names, its colours, how many pixels are
        # enough to look for it, and how many of them, besides MAX_LOST, may be of another
        # (a line next to a body too: only where that hides it, within SHIFT px, there is no telling)
        # (or shows through it)
        partly = e.least < 1 - rays.MIN_SHARE
        hidden = e.any_line & ((self.solid.want > 0) & (self.solid.way < e.line_way) | ((self.solid.want > 0) | (b.share(self.solid.lit > 0) > rays.MIN_SHARE)) & partly) | ~b.ends
        visible = shown & ~grown(hidden, SHIFT) & ~grown(e.beam, SHIFT) & e.any_line
        solid = self.plain & (e.objects[0] >= 0)
        number, names = e.objects
        # (its images by themselves, and all as one: many are too small to say anything apart)
        at, every, texel = np.where(solid, number, -1), np.where(solid, e.solids[0], -1), b.share(b.size ** 2)

        # (and those too small to say how they stand, by squares)
        size = np.bincount(at[at >= 0], minlength=1)
        tiny = named(np.where((at >= 0) & (size[at] < MIN_FIT), 0, -1), e.square, 'small images of objects', place)

        def few(kind, which, names):
            """How many of each one's pixels more: LOST, or as many of its texels as a hair may decide (curved.py's Near)."""
            here = which >= 0
            n, area = (np.bincount(which[here], w, minlength=len(names)) for w in (None, texel[here]))
            return np.maximum(LOST[kind], rays.MAX_SPOT_TEXELS * area / np.maximum(n, 1))
        # next to a line is what is behind it: a pixel wider, or drawn once more a pixel aside, all else of it would be right
        beside = grown(e.any_line) & ~grown(e.maybe) & ~drawn & clear & ~grown(e.beam_place, SHIFT)
        by_line = np.where(beside, e.images[0][nearest(e.any_line)] if beside.any() else -1, -1)
        # and an object's edge, on both its sides, and the edges of all else by squares: those change first if one is a pixel wider
        edge = edges(e.seen, STEP) & self.plain
        by_object = np.where(edge & grown(number >= 0), number[nearest(number >= 0)] if (number >= 0).any() else -1, -1)
        # (where one view of what is behind them all ends and the next begins, apart: the floor's lines are many more)
        view_of = np.argmax(list(b.views.values()), 0)
        border = edge & (by_object < 0) & edges(view_of[..., None], 0)
        borders, by_square = (named(np.where(q, 0, -1), e.square, what, place) for q, what in ((border, 'borders'), (edge & (by_object < 0) & ~border, 'edges')))
        # the beam is all of one colour
        beam = e.beam & ~self.bodies & ~grown(drawn & (e.line_way < e.beam_way), SHIFT)
        self.sought = {'piece of a line': (np.where(visible, e.pieces[0], -1), e.pieces[1], e.any_of_line, MIN_PIECE, LOST['line']),
                       'line': (np.where(visible, e.whole[0], -1), e.whole[1], e.any_of_line, MIN_PIECE, LOST['line']),
                       'arrow': (np.where(visible, e.heads[0], -1), e.heads[1], e.any_of_line, MIN_HEAD, LOST['arrow']),
                       'square of small arrows': (np.where(visible, e.small[0], -1), e.small[1], e.any_of_line, MIN_HEAD, LOST['small arrows']),
                       'object': (at, names, e.seen, MIN_OBJECT, few('object', at, names)),
                       'object, every image': (every, e.solids[1], e.seen, MIN_OBJECT, few('object', every, e.solids[1])),
                       'square of small objects': (*tiny, e.seen, MIN_EDGE, few('small objects', *tiny)),
                       'piece of the beam': (*named(np.where(beam, 0, -1), e.square, 'the beam', place), np.broadcast_to(np.array(BEAM), e.seen.shape), MIN_PIECE, LOST['beam']),
                       'edge of a line': (by_line, e.images[1], e.seen, MIN_PIECE, LOST['beside']),
                       'edge of an object': (by_object, names, e.seen, MIN_EDGE, few('edge', by_object, names)),
                       'edge of a view': (*borders, e.seen, MIN_OBJECT, few('edge', *borders)),
                       'edges in a square': (*by_square, e.seen, MIN_EDGE, few('edge', *by_square))}
        # and what must fit best where it is
        self.placed = {'line': (np.where(shown & e.any_line, e.whole[0], -1), e.whole[1], e.any_of_line),
                       'object': (at, names, e.seen),
                       'object, every image': (np.where(self.plain, e.own, -1), e.solids[1], e.seen)}
        # the picture without a line: a body behind one is of its own colour
        self.bare = np.where(self.solid.want[..., None] > 0, self.solid.like, e.seen)
        # the lines behind a body, whole in front of them (what covers less than half of a texel does not hide them: they would break where it is fainter)
        whole = self.solid.mesh | (b.share(self.solid.covered) > 1 - rays.MIN_SHARE)
        self.behind = e.any_line & (self.solid.want > 0) & whole & (self.solid.way < e.line_way) & ~grown(e.beam)
        # and those behind the floor or an object, where that is of another colour
        # (by twice what a colour may be off: a pixel cannot be as right as wrong)
        veiled = e.veiled & self.plain & differs(e.veil, e.seen, 2 * rays.MAX_COLOUR)
        self.veiled = {'lines through the floor': veiled & ~e.other_side, "the other universe's lines through the floor": veiled & e.other_side}
        # and what is under the floor, right next to the rest of its line too
        self.sunk = e.sunk & clear & ~grown(e.beam_place, SHIFT) & differs(e.sunk_line, e.seen, 2 * rays.MAX_COLOUR)
        # every pixel's colours: what is nearest there, and with a line that may be there or not
        low, high = self.solid.least, self.solid.most
        first = np.where(seen, self.solid.way, np.inf)
        # (the lines over the bodies too that the texture has: where a line covers only a part of a pixel what is behind it shows, and has to be there)
        over = np.where(e.straight[..., None], e.any_of_line, b.lines.range(b, *self.solid.texels))
        # (and of a body that is a mesh there is nothing of the texture but the lines before it)
        mesh = self.solid.mesh & (self.solid.want > 0) & (self.solid.way < np.where(e.straight, e.reach, np.inf))
        self.lined = self.solid.like.astype(float)
        e.over(mesh, self.solid.least, self.solid.most, b.lines.before(np.where(mesh, self.solid.way, np.inf)), over, self.lined)
        low, high = (np.where(mesh[..., None], c, q) for q, c in ((low, over[..., :3]), (high, over[..., 3:])))
        # Those by themselves too: a spot of what nothing explains is not all that a fainter line leaves, nor one gone. Where the body is the same all round the pixel, and would be of another
        # colour without them
        which = np.where(mesh, self.solid.body * 10 ** 6 + self.solid.image, -1)
        same = np.equal(*(some(which, 3) for some in (ndimage.minimum_filter, ndimage.maximum_filter)))
        on = mesh & same & ~grown(e.maybe) & ~grown(e.beam_place, SHIFT) & b.ends & differs(self.solid.like, over)
        self.sought['square of lines over bodies'] = (*named(np.where(on, 0, -1), e.square, 'lines over a body', place), over, MIN_PIECE, LOST['line'])
        for here, colour in ((e.any_line & ((e.line_way < first) | np.isinf(first)), over), (e.beam & (e.beam_way < np.minimum(first, e.line_way)), np.array(BEAM, float))):
            low, high = (np.where(here[..., None], c, q) for q, c in ((low, colour[..., :3]), (high, colour[..., -3:])))
        # (and without a line where that covers only a part of a pixel, or may be somewhat aside)
        may = (e.maybe | e.any_line & partly & ~mesh)[..., None]
        low, high = (np.where(may, by(np.stack([q, *others]), 0), q) for by, q, *others in ((np.min, low, self.solid.least, over[..., :3]), (np.max, high, self.solid.most, over[..., 3:])))
        self.near = rays.Near(low, high, b, lines=grown(drawn), bodies=self.solid)
        self.strange = self.near.strange(img)
        # the picture without the objects: the colour next to them, at hand all round their edges
        self.cleared = e.seen[nearest(~grown(e.object | (number >= 0), 2))]
        # what of all this is there to see at all
        # (what a body tints is something to see too, next to a line as well. Where a line covers the most of a pixel there is nothing behind it)
        kinds = np.where(self.solid.shades, self.solid.kinds(np.floor_divide(self.solid.faint, 10 ** 6)), self.solid.want)
        covered = e.cover > 0.5
        self.kinds = {'objects': e.object & ~covered, **e.lines, 'the beam': e.beam & ~(covered & (e.line_way < e.beam_way)),
                      **{what: (seen | self.solid.shades) & (kinds == k) & ~(covered & (e.line_way < self.solid.way)) for k, what in ((1, 'balls'), (2, 'cubes'))}}

    def wrong(self, img, only=None):
        """The parts of a picture that are not as they must be (or of only these), and a line to print of
        each."""
        said, bad = {}, []
        if only is None or 'the rest' in only:
            self.wrong_rest(img, said, bad)
        for name, (ref, where) in self.parts.items():
            if only is None or name in only:
                self.wrong_part(name, img, ref, where, said, bad)
        for each, look in (self.sought, self.missing), (self.placed, self.moved):
            for kind in each if only is None else ():
                faults, said[look.__name__ + kind] = look(kind, img)
                if faults:
                    bad.append(f'{look.__name__} ({kind}): {", ".join(faults[:8])}')
        if only is None:
            # a check with nothing to look at would pass everything
            unseen = {k for k, where in self.kinds.items() if where.sum() < MIN_KIND}
            said['unseen'] = f'not to see: {", ".join(sorted(unseen)) or "nothing"}'
            bad += [f'{k}: seen or not, against what the test says of this place' for k in sorted(unseen ^ set(rays.D['view']['unseen'][self.e.back.side]))]
        if only is None:
            loose, all_ = int((self.e.maybe & self.e.any_line).sum()), int(self.e.any_line.sum())
            said['loose'] = f'{loose} of {all_} px of the lines left out'
            if loose > MAX_LOOSE[bool(rays.FOVEA)] * all_ + MIN_SEEN:
                bad.append(said['loose'])
        if only is None or 'strangers' in only:
            strange, said['strangers'] = self.near.wrong(img)
            if strange:
                bad.append(said['strangers'])
        for name, most in {'another beam': MAX_STRAY, 'lines through bodies': HIDDEN * max(int(self.behind.sum()), MIN_HIDDEN), **dict.fromkeys(self.veiled, MAX_SHOWN), 'lines under the floor': 0}.items():
            if only is None or name in only:
                n = int(self.through(name, img).sum())
                said[name] = f'{name}: {n} px'
                if n > most:
                    bad.append(name)
        return bad, said

    def through(self, name, img):
        """The pixels of a picture that show what is through something, or a beam where there is none."""
        if name == 'another beam':
            return beam_mask(img) & ~grown(self.e.beam_place, STRAY)
        where, line = {'lines through bodies': (self.behind, self.e.line), 'lines under the floor': (self.sunk, self.e.sunk_line)}.get(name) or (self.veiled[name], self.e.veil)
        return where & ~differs(img, line)

    def wrong_rest(self, img, said, bad):
        off, shares = differs(img, self.e.seen), {}
        for name, seen in {**self.e.back.views, 'objects': self.e.object}.items():
            seen = seen & self.plain & (self.e.object == (name == 'objects'))
            if seen.sum() >= MIN_SEEN:
                shares[name] = (off & seen).sum() / seen.sum()
        n = int(self.plain.sum())
        whole = (off & self.plain).sum() / max(n, 1)
        # (the lines are compared by the pixel too, on their own: next to the eyes one covers the most of a picture. And where they may be or not, by the colours from the one
        # to the other (Near), unless that says nothing: black is among them)
        looked = n + sum(int(self.parts[k][1].sum()) for k in self.e.lines) + int((self.e.maybe & self.clear & differs(np.zeros_like(img), self.e.any_of_line)).sum())
        said['the rest'] = (f'the rest: {n} px, {100 * whole:.3f}% of another colour ('
                            + ', '.join(f'{k} {100 * v:.2f}%' for k, v in shares.items()) + ')')
        if looked < MIN_REST * off.size or whole > MAX_WRONG or max(shares.values()) > MAX_VIEW:
            bad.append('the rest')

    def wrong_part(self, name, img, ref, where, said, bad):
        if name == 'the beam':
            img = np.repeat(255 * beam_mask(img)[..., None], 3, 2)
        share, gain, move, n = fit(img, ref, where)
        if n < MIN_SEEN:
            said[name] = f'{name}: {n} px, too few'
            return
        said[name] = f'{name}: {n} px, {100 * share:.1f}% off' + ('' if gain <= MAX_GAIN else f', {100 * gain:.1f}% less moved by {move}')
        # (of large things a pixel aside changes few of their pixels: each by itself says more)
        each = {'objects': 'object, every image', **dict.fromkeys(self.e.lines, 'line')}.get(name)
        if gain > MAX_GAIN or share > MAX_OFF[name] or each and self.moved(each, img)[0]:
            bad.append(name)

    def finds(self, picture, part):
        """Whether a picture spoiled (spoiled's) is found wrong by the part it must be."""
        box, img = picture if isinstance(picture, tuple) else (np.s_[:, :], picture)
        if part == 'strangers':
            return self.near.wrong(img, box, self.strange)[0]
        if isinstance(part, str):
            return bool(self.wrong(img, [part])[0])
        look, kind, one = part
        return bool(look(kind, img, one, box)[0])

    def missing(self, kind, img, one=None, box=np.s_[:, :]):
        """Which things of a kind (or whether one, in the part box of a picture) a picture lacks, and a line to print."""
        which, names, ref, least, few = self.sought[kind]
        which, ref = which[box], ref[box]
        where = which >= 0 if one is None else which == one
        n, lost = (np.bincount(which[q], minlength=len(names)) for q in (where, where & differs(img, ref, tells(kind))))
        over = np.where(n >= least, lost - MAX_LOST * n, 0)
        faults = (n >= least) & (over > np.minimum(few, (MOST_LOST - MAX_LOST) * n))
        return [names[i] for i in np.nonzero(faults)[0]], f'{kind}: {int((n >= least).sum())}, {over.max(initial=0):.0f} px over {100 * MAX_LOST:.0f}% of one lost at most'

    def broken(self, kind, img, one=None, box=np.s_[:, :]):
        """What of a whole picture is not as the lines over things must be: pixels nothing explains, or a line or a piece of one missing."""
        return [q for q in ('strangers', 'lines') if self.finds(img, q)] + [q for k in (kind, 'piece of a line') for q in self.missing(k, img)[0]], ''

    def moved(self, kind, img, one=None, box=np.s_[:, :]):
        """Which things of a kind (or whether one, in the part box) fit better moved, and a line to print."""
        which, names, ref = self.placed[kind]
        which, ref = which[box], ref[box]
        faults, worst = [], 0
        for i in np.nonzero(np.bincount(which[which >= 0], minlength=1) >= MIN_FIT)[0] if one is None else [one]:
            _, gain, _, n = fit(img, ref, which == i)
            worst = max(worst, round(gain * n))
            if gain * n > MAX_BETTER:
                faults.append(names[i])
        return faults, f'no {kind} better by over {worst} px moved'

    def astray(self, kind, img, one=None, box=np.s_[:, :]):
        """Which things of a kind are not where they must be: fit better moved, or are missing there."""
        return self.moved(kind, img, one, box)[0] or self.missing(kind, img, one, box)[0], ''

    def spoiled(self, img, other):
        """The picture spoiled each way (or the part of it that is), with the part that must be found wrong (of a thing by
        itself: by what, of what kind, which one)."""
        e = self.e
        for name, picture in rays.spoiled(img, other, e.back):
            # (next to the eyes a line may cover nearly all of a view)
            if (differs(picture, e.seen) & self.plain).sum() < MIN_SEEN:
                self.untried += 1
                continue
            yield name, picture, 'the rest'
        off = differs(img, e.seen) & ~self.bodies & ~grown(beam_mask(img))
        drawn = {k: ndimage.binary_propagation(v & off, mask=grown(e.lines[k]) & off) for k, v in e.lines.items()}
        drawn['the beam'] = beam_mask(img)
        drawn['objects'] = e.object & ~grown(e.any_line, 1) & ~self.bodies & ~beam_mask(img)
        for part, mask in drawn.items():
            # (nor what is said not to be seen from here: a part is looked at with all round it, and round a far pole thinner than a pixel that is many times as much as there is of the pole)
            if self.parts[part][1].sum() < MIN_SEEN or self.kinds[part].sum() < MIN_KIND:
                continue
            without = self.without(img, mask, part == 'objects')
            yield f'{part} gone', without, part
            yield f'{part} black', np.where(mask[..., None], 0, img), part
            yield f"the other eye's {part}", np.where(grown(mask, 2)[..., None], other, img), part
            for way, by, axis in self.moves(self.parts[part][1], part in e.lines):
                yield f'{part} {way}', np.where(np.roll(mask, by, axis)[..., None], np.roll(img, by, axis), without), part
        near_beam = grown(beam_mask(img))
        for kind, (which, names, _, least, _) in self.sought.items():
            if 'edge' in kind:
                continue
            solid = 'object' in kind
            there = which if 'square' in kind else (e.objects if kind == 'object' else e.solids)[0] if solid else which if 'beam' in kind else np.where(near_beam, -1, which)
            at, n = boxes(np.maximum(there, which)), np.bincount(which[which >= 0], minlength=1)
            self.untried += len(np.unique(there[there >= 0])) - int((n >= least).sum())
            for i in np.nonzero(n >= least)[0]:
                box = at[i]
                gone = self.without(img[box], there[box] == i, solid, box)
                # (an image so faint that most of it is as good as what is behind it says nothing gone)
                if solid and (differs(gone, img[box]) & (which[box] == i)).sum() < MOST_LOST * n[i]:
                    self.untried += 1
                    continue
                yield f'{names[i]} gone', (box, gone), (self.missing, kind, i)
        for kind, (which, names, _) in self.placed.items():
            solid = 'object' in kind
            all_drawn = drawn['objects'] if solid else np.logical_or.reduce([drawn[k] for k in e.lines])
            of = e.objects[0] if kind == 'object' else e.own if solid else e.whole[0]
            whose = of[nearest(of >= 0)]
            at = boxes(np.where(all_drawn | (which >= 0), whose, -1))
            for i in np.nonzero(np.bincount(which[which >= 0], minlength=1) >= MIN_FIT)[0]:
                moves = self.moves(which == i, not solid)
                box = wider(at[i], abs(moves[0][1]) + SHIFT + 1)
                part, mask, mine = img[box], (all_drawn & (whose == i))[box], which[box] == i
                without = self.without(part, mask, solid, box)
                for way, by, axis in moves:
                    on = aside(mask, by, axis)
                    moved = np.where((on & (all_drawn | (of < 0))[box])[..., None], np.roll(part, by, axis), without)
                    if (differs(moved, part) & mine).sum() >= MIN_MOVED and (mine & mask & ~on).sum() >= MIN_LEFT:
                        yield f'{names[i]} {way}', (box, moved), (self.astray, kind, i)
                    else:
                        self.untried += 1
        yield from self.wider(img, drawn['objects'])
        for name, picture in self.twice(img, drawn['objects']):
            yield name, picture, 'strangers'
        at = boxes(e.objects[0])
        for i in np.nonzero(np.bincount(e.objects[0][drawn['objects'] & (e.objects[0] >= 0)], minlength=1) >= MIN_MOVED)[0]:
            box = at[i]
            mine = (drawn['objects'] & (e.objects[0] == i))[box]
            half = self.without(img[box], mine & (np.arange(mine.shape[1]) < np.median(np.nonzero(mine)[1])), True, box)
            here = self.sought['object'][0][box] == i
            if (differs(half, e.seen[box]) & here).sum() >= max(rays.MIN_CHANGED, MIN_HALF * here.sum(), 2 * self.sought['object'][4][i]):
                yield f'half of {e.objects[1][i]} gone', (box, half), (self.missing, 'object', i)
        for part, whole in e.lines.items():
            if self.parts[part][1].sum() >= MIN_SEEN:
                dashes = np.add.outer(np.arange(rays.H), np.arange(rays.W)) // 4 % 2 == 0
                yield f'{part} in dashes', self.without(img, whole & dashes & ~near_beam, False), part
        back = self.backwards(img, near_beam)
        which, names, _, least, _ = self.sought['arrow']
        n, lost = (np.bincount(which[q], minlength=len(names)) for q in (which >= 0, (which >= 0) & differs(back, e.any_of_line)))
        at = boxes(which)
        self.untried += int(((n >= least) & (lost < MIN_TURNED * n)).sum())
        for i in np.nonzero((n >= least) & (lost >= MIN_TURNED * n))[0]:
            yield f'{names[i]} backwards', (at[i], back[at[i]]), (self.missing, 'arrow', i)
        # the lines over the bodies half as strong: as much of the body's own light more
        which, names, ref, least, _ = self.sought['square of lines over bodies']
        light = [rays.linear(np.clip(q, 0, 255) / 255) for q in (self.solid.like, self.lined)]
        faint = np.where((which >= 0)[..., None], rays.srgb(sum(light) / 2), img)
        n, lost = (np.bincount(which[q], minlength=len(names)) for q in (which >= 0, (which >= 0) & differs(faint, ref)))
        at, enough = boxes(which), lost >= np.minimum(MIN_FAINT[0] * n, MIN_FAINT[1] * n + MIN_FAINT[2])
        self.untried += int(((n >= least) & ~enough).sum())
        for i in np.nonzero((n >= least) & enough)[0]:
            yield f'{names[i]} half as strong', (at[i], faint[at[i]]), (self.missing, 'square of lines over bodies', i)
        beam = beam_mask(img)
        beams = {f'a second beam {abs(by)} px {way}': np.roll(beam, by, axis) for by, axis, way in ((40, 1, 'right'), (-40, 1, 'left'), (30, 0, 'down'))}
        beams["the other eye's beam too"] = beam_mask(other)
        which, _, _, least, _ = self.sought['piece of the beam']
        if (np.bincount(which[which >= 0], minlength=1) >= least).any():
            yield 'the beam paler', np.where(beam[..., None], (255, 100, 255), img), (self.missing, 'piece of the beam', None)
        for name, second in beams.items():
            if (second & ~grown(e.beam_place, STRAY)).sum() >= MIN_HIDDEN:
                yield name, np.where(second[..., None], (255, 0, 255), img), 'another beam'
        for name, where, line, least in (('lines through bodies', self.behind, e.line, MIN_HIDDEN), *((name, where, e.veil, 2 * MAX_SHOWN) for name, where in self.veiled.items()),
                                         ('lines under the floor', self.sunk & grown(e.any_line | e.maybe), e.sunk_line, 1)):
            if where.sum() >= least:
                yield name, np.where(where[..., None], line, img), name
        through = e.beam_place & ~e.beam
        beyond = np.where(through[..., None], (255, 0, 255), img)
        if rays.Near(img, img, e.back).foreign(beyond):
            yield 'the beam through what hides it', beyond, 'strangers'
        # what the texture has of the bodies gone where a line is over it: it covers only a part of most pixels
        b, may = e.back, self.solid.slack()
        over, near = b.mix(b.lines.over(b.colour)), rays.Near(img - may, img + may, b, judged=~e.maybe)
        # and a line over an object not mixed with it: in teeth, and torn, where the texels are as wide as it is
        for name, where, picture in (('the bodies behind the lines gone', e.any_line & ~e.straight & self.solid.shades, over),
                                     ('the lines over the objects in teeth', e.any_line & e.straight, np.where((e.cover > 0.5)[..., None], over, e.seen))):
            bad = np.where(where[..., None], picture, img)
            if near.foreign(bad):
                yield name, bad, (self.broken, 'line', None)
            else:
                self.untried += int(where.any())

    def moves(self, where, texels):
        """rays.MOVES of what is at where; if it is all in the texture (texels), and with foveation, by one of its texels there."""
        by = int(np.ceil(self.e.back.share(self.e.back.size)[where].mean())) if rays.FOVEA and texels and where.any() else 1
        return rays.MOVES if by == 1 else [(way.replace('a pixel', f'{by} px'), by * step, axis) for way, step, axis in rays.MOVES]

    def wider(self, img, solid):
        """The picture with a line or an object a pixel wider, the line once more a pixel aside, the object a pixel smaller, or a
        view of what is behind them a pixel wider (what says so is the pixels next to it)."""
        e = self.e
        lines_ = e.any_line & ~grown(beam_mask(img))
        inner = solid & ~ndimage.binary_erosion(solid, np.ones((3, 3)), border_value=1)
        for kind, drawn, ways in (('edge of a line', lines_, ('a pixel wider', 'once more a pixel right', 'once more a pixel down')),
                                  ('edge of an object', solid, ('a pixel wider', 'a pixel smaller'))):
            which, names, _, least, _ = self.sought[kind]
            if not drawn.any():
                continue
            own, at = img[nearest(drawn)], boxes(which)
            pictures = {'a pixel wider': np.where((grown(drawn) & ~drawn)[..., None], own, img),
                        'a pixel smaller': np.where(inner[..., None], self.cleared, img)}
            for way, by, axis in rays.MOVES:
                pictures[f'once more {way}'] = np.where((aside(drawn, by, axis) & ~drawn)[..., None], own, img)
            n = np.bincount(which[which >= 0], minlength=1)
            self.untried += int(((n > 0) & (n < least)).sum())
            for i in np.nonzero(n >= least)[0]:
                box = at[i]
                mine = which[box] == i
                for way in ways:
                    if self.enough(differs(pictures[way][box], img[box], tells(kind)) & mine, mine, box):
                        yield f'{names[i]} {way}', (box, np.where(mine[..., None], pictures[way][box], img[box])), (self.missing, kind, i)
                    else:
                        self.untried += 1
        which = self.sought['edge of a view'][0]
        for name, view_ in e.back.views.items():
            wide = grown(view_) & ~view_ & (which >= 0)
            bad = np.where(wide[..., None], img[nearest(view_)], img) if view_.any() else img
            changed = wide & differs(bad, img, tells('edge'))
            if any(self.enough(changed & (which == i), which == i) for i in np.nonzero(np.bincount(which[changed], minlength=1) >= MIN_WIDER)[0]):
                yield f'{name} a pixel wider', bad, (self.missing, 'edge of a view', None)
            elif view_.any():
                self.untried += 1

    def enough(self, changed, edge, box=np.s_[:, :]):
        """Whether so many pixels of an edge change that it must be noticed (by numbers of their own, not the limits: those too
        loose would leave nothing to try)."""
        texel = self.near.texel[box][edge]
        return changed.sum() >= MIN_ROUND * edge.sum() + max(MIN_WIDER, rays.TRIED[1] * texel.mean() if texel.size else 0)

    def twice(self, img, solid):
        """The picture with something too many: an object or a line once more next to itself, a black square."""
        # (a right picture may be off by as much too, and how a body past the zone is lit nothing says)
        e, may = self.e, self.solid.slack()
        # (one of them once more may fall where a texel takes any colour up to a line's)
        own, clear = (rays.Near(img - may, img + may, e.back, judged=judged) for judged in (True, ~e.maybe))
        for what, (which, names), mask in (('object', e.objects, solid), ('line', e.whole, e.any_line)):
            at = boxes(np.where(mask, which, -1))
            for i in np.nonzero(np.bincount(which[mask & (which >= 0)], minlength=1) >= MIN_MOVED)[0]:
                rows, columns = at[i]
                by = 12 if what == 'line' else columns.stop - columns.start + 7
                box = rows, np.s_[max(columns.start - by, 0):columns.stop + by]
                part, mine = img[box], (mask & (which == i))[box]
                again = [np.where(aside(mine, way, 1)[..., None], np.roll(part, way, 1), part) for way in (by, -by)]
                bad = again[np.argmax([differs(picture, part).sum() for picture in again])]
                if clear.foreign(bad, box):
                    yield f'{names[i]} twice', (box, bad)
                else:
                    self.untried += 1
        for name, bad in rays.squares(img, self.near.texel):
            if own.foreign(bad):
                yield name, bad
        yield from rays.specks(img, own)

    def backwards(self, img, leave):
        """The picture with every arrow the other way round, but for the pixels leave."""
        b = self.e.back
        turned = lines.Shown(b, b.far, backwards=True)
        back = b.mix(turned.over(b.colour))
        on = np.flatnonzero(self.e.straight)
        back.reshape(-1, 3)[on] = turned.over_mesh(on, self.e.four, *[self.e.seen.reshape(-1, 3)[on]] * 2)[0, :, :3]
        return np.where((differs(back, self.e.line) & ~leave & ~self.bodies)[..., None], back, img)

    def without(self, img, mask, solid, box=np.s_[:, :]):
        """The part box of a picture without what is at mask: what is behind it, or for an object (solid) the colour next
        to it."""
        return np.where(mask[..., None], (self.cleared if solid else self.bare)[box], img)


def whole(img, picture):
    """A picture spoiled as spoiled gives it, all of it."""
    if not isinstance(picture, tuple):
        return picture
    out = np.array(img, float)
    out[picture[0]] = picture[1]
    return out


def check_eye(pre, side, eye):
    names = ('left', 'right')
    img, other = (np.asarray(Image.open(f'{pre}_app_{n}.png').convert('RGB'), int) for n in (eye, names[1 - side]))
    e = Expected(side)
    # (a mesh over the texture has nothing to do with what covers its texels)
    bare = (np.abs(e.seen - e.back.seen) < 1).all(-1) & ~e.any_line & ~e.maybe
    raw, img = img, np.where(bare[..., None], e.back.settled(img), img)
    judge = Judge(img, e)
    known, bad = rays.D['view']['known'], []
    if known:
        # all else is judged without it
        fault = {q: judge.through(q, img) for q in known}
        n = {q: int(fault[q].sum()) for q in known}
        print(f'{eye}, a fault of the app known here: ' + ', '.join(f'{q}, {n[q]} px of at most {most[side]}' for q, most in known.items()))
        bad = [f'{q}: not found, and it was known (curved_check.gd, KNOWN)' for q in known if not judge.wrong(img, [q])[0]]
        bad += [f'{q}: more than was known' for q, most in known.items() if n[q] > most[side]]
        img = np.where(np.any(list(fault.values()), 0)[..., None], e.seen.round().astype(int), img)
        judge = Judge(img, e)
    wrong, said = judge.wrong(img)
    bad += wrong
    print(f'{eye}, gravity shown: ' + ' | '.join(said.values()))
    if os.environ.get('CURVED_DIFF'):
        ref = np.where(e.any_line[..., None], e.line, e.seen)
        ref[e.beam & (e.beam_way < e.line_way)] = 255, 0, 255
        Image.fromarray(np.concatenate([img, ref, np.minimum(8 * np.abs(img - ref), 255)], 1).astype(np.uint8)).save(f'{pre}_diff_{eye}.png')
    ok = rays.check_gaze(f'{eye}, gravity shown', side)
    ok &= rays.check_bodies(f'{eye}, gravity shown', judge.solid, img, raw, judge.show, judge.fine)
    if bad:
        # spoiling it more may mend it
        print(f'{eye}: wrong: {", ".join(bad)}')
        return False
    # the spoiled ones must fail by the very part that is spoiled
    tried = [(name, judge.finds(picture, part)) for name, picture, part in judge.spoiled(img, other)]
    blind = [name for name, found in tried if not found]
    print(f'{eye}, gravity shown, spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed')
          + f'; {judge.untried} more change too little to try')
    return ok and not blind


def main(args):
    pre = args[0]
    with open(pre + '.json') as f:
        rays.load(json.load(f))
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(pre, i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
