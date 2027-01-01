"""What an eye sees of the gravity view's field lines, worked out without the app's shaders (view.py compares its picture
with that). The lines lie on the surface n.x = 0. Each texel's own ray is followed to the places where it crosses that
(curved.py's trace), and the lines themselves are followed there along the field of ref/gravity.py (Curves): how far such a place is from
the nearest one and how far along it says what the texel shows. No line is made of pieces that could be off its curve.
A texel is as wide on the surface as its ray's place is from its neighbours' in its 2 x 2 square, and shows a line by the share of it that the line covers
(docs/gravity.md, «Показ»), as the floor's lines are filtered (curved.py's pattern)."""
import numpy as np
from scipy import integrate
from scipy.spatial import cKDTree

import curved as rays
import field

# docs/gravity.md, «Показ», m: the lines start TOP over the curved zone, and over the floor as much, STEP apart up to REACH past the zone's radius
TOP, REACH, STEP = 2.0, 3.0, 1.0
WIDTH, RIM = 0.03, 0.008        # half a line's width, its dark outline's
FAR = 3.0               # m: nor is one looked for further from a texel's place
GAP, HALF = 1.0, 0.12           # between the arrows of a line; half an arrow's length, and half its width
THIN = 0.2, 0.35                # a texel as wide: a line fades out
GLOW, DARK = 1.15, 0.02         # how much brighter than the floor's colour of the same gravity; the outline's grey (linear)
ASIDE = 0.1             # of a texel: a line may be as far aside, or a texel as much wider or narrower than it is by the differences to its neighbours. And by as much more as the
                        # picture bends from a texel to the next: the app works out four texels by the place of their middle and how that changes there, and next to the
                        # photon sphere's rings and the horizon that is no straight line
MOST = 0.5              # but where that is more, the texel's own place does not say how much of a line it shows (loose): then as many rays across and down it do
MANY = 4
AT_ONCE = 10000          # of these: their rays take 0.1 GB
# how many times that aside across the line and along it, and wider: the first is what is worked out
TRIED = [(0, 0, 0)] + [(a, b, w) for w in (0, -1, -0.5, 1) for a in (-1, 1) for b in (-1, 1)] + [(0, 0, w) for w in (-1, -0.5, 1)]
UNDER = 2.0                     # m the lines are followed under the floor: what must not be seen
FINE = 0.01                     # m between the places a line is followed by


def start():
    """How high over the throat's centre the lines start."""
    return rays.Rout + TOP + max(-rays.lift, 0.0)


def flat(l, n):
    """Places (l, n) of the lines' surface as points (off the axis, up, along w): R^4 without x."""
    return rays.embed(l, n)[..., 1:]


class Curves:
    """The lines of the throat loaded, in one universe on one side of the axis: all the others are their mirror images. Places FINE
    apart by the way along each: at (flat), line (its number, the axis's 0), way (from its start)."""

    def __init__(self):
        rows = []
        for line in range(int((rays.Rout + REACH) / STEP) + 1):
            first = np.array([rays.L - rays.Rout + np.hypot(line * STEP, start()), np.arctan2(line * STEP, start())])
            if line == 0:
                way = np.arange(0, first[0], FINE)
                l, a = first[0] - way, 0 * way
            else:
                def down(_, q):
                    F = field.force(np.maximum(q[:1], 0.0), q[1:])[0]
                    return F / np.linalg.norm(F) / [1.0, rays.r_of(q[0])]

                def under(_, q):
                    return rays.r_of(q[0]) * np.cos(q[1]) + rays.lift + UNDER
                under.terminal = True
                got = integrate.solve_ivp(down, (0, 60 + 4 * rays.Rout + abs(rays.lift)), first, method='DOP853', rtol=1e-10, atol=1e-10, dense_output=True, max_step=0.2, events=under)
                way = np.arange(0, got.t[-1], FINE)
                l, a = got.sol(way)
            rows.append((flat(l, np.c_[0 * a, np.sin(a), np.cos(a)]), np.full(len(l), line), way))
        self.at, self.line, self.way = (np.concatenate(q) for q in zip(*rows))
        self.tree = cKDTree(self.at)

    def near(self, X, most):
        """The nearest line to each point X (flat) if it is within most: its number (else -1), how far off it is, how far along, which way it goes."""
        side = np.sign(X) + (X == 0)
        side[:, 1] = 1.0
        X = X * side
        _, k = self.tree.query(X, distance_upper_bound=most + FINE)
        line, off, way, along = np.full(len(X), -1), np.full(len(X), np.inf), np.zeros(len(X)), np.zeros_like(X)
        for a, b in ((-1, 0), (0, 1)):
            i = np.flatnonzero((k < len(self.at)) & (k + a >= 0) & (k + b < len(self.at)))
            p, q = k[i] + a, k[i] + b
            same = self.line[p] == self.line[q]
            i, p, q = i[same], p[same], q[same]
            d = self.at[q] - self.at[p]
            # (above its start a line is cut by the height, not rounded off)
            part = np.clip(np.sum((X[i] - self.at[p]) * d, 1) / np.sum(d * d, 1), np.where(self.way[p] == 0, -np.inf, 0), 1)
            far = np.linalg.norm(X[i] - self.at[p] - part[:, None] * d, axis=1)
            better = far < off[i]
            i, p, q, d, part = i[better], p[better], q[better], d[better], part[better]
            line[i], off[i], way[i] = self.line[p], far[better], self.way[p] + part * (self.way[q] - self.way[p])
            along[i] = d / np.linalg.norm(d, axis=1)[:, None]
        return line, off, way, along * side


def curves():
    key = 'curves', rays.rho0, rays.h, rays.R, rays.lift
    if key not in rays.TRACED:
        rays.TRACED[key] = Curves()
    return rays.TRACED[key]


def stripe(x, w, half):
    """How much of a texel w across, x off a stripe's middle, the stripe covers, half its width."""
    return np.maximum(np.minimum(x + w / 2, half) - np.maximum(x - w / 2, -half), 0) / w


def arrow(x, y, wide, tall, rim):
    """And an arrow's triangle grown by rim, whose middle is x across and y along from the texel's; it points to +y."""
    tip = HALF + np.sqrt(5) * rim
    low, high = np.maximum(y - tall / 2, -HALF - rim), np.minimum(y + tall / 2, tip)
    middle = np.clip((low + high) / 2, -HALF - rim, tip)
    return np.maximum(high - low, 0) / tall * stripe(x, wide + np.minimum(tall, 2 * HALF) / 2, (tip - middle) / 2)


class Shown:
    """What the texels of back (curved.py's) show of the lines, as far as each ray is clear (far) and over the floor. Or, past that and under it, of what must not be
    seen (hidden: 'veiled', 'sunk'). A row a texel: cover, how much of it, 0..1, and least and most, as any of TRIED; way, how far off (infinite: less than half covered), and
    first, that of the crossing that covers more of it than all nearer ones, however little (infinite: none); and of the crossing that it shows the most of line (a number for each one of both universes and sides; -1 none), image (after how many half turns), arrow (which, where
    it stands out beside its line; else -1), universe; loose: nothing says how much of a line that is by a texel's neighbours.
    backwards: every arrow the other way round."""

    def __init__(self, back, far, hidden=None, backwards=False):
        # (the crossings under the floor too: a texel is as wide next to it, where a neighbour's ray has met it before)
        size, cross = back.px.size, back.floorless()
        # How much of a texel, and the colour of that (linear, times how much), as each of tried: only what must be seen is ever asked for as any but the first. In few bytes, and in the
        # end only of the texels (at) that show any: CI's machine judges eight pictures at once, and dies where they take 2 GB each
        tried = TRIED[:1] if hidden or backwards else TRIED
        self.covers, self.sums = np.zeros((len(tried), size), np.float32), np.zeros((len(tried), size, 3), np.float32)
        self.way, self.first = np.full((2, size), np.inf)
        self.line, self.image, self.arrow, self.universe = np.full((4, size), -1)
        self.loose, most = np.zeros(size, bool), np.zeros(size)
        self.back, self.far, self.backwards, self.hues = back, far, backwards, np.stack([np.full((size, 3), np.inf), np.zeros((size, 3))])
        turns = cross['l'].shape[1]
        for image in range(turns if rays.D['view']['lines'] else 0):
            l, n, way = cross['l'][:, image], cross['n'][:, image], cross['way'][:, image]
            there = np.isfinite(way)
            X = np.full((size, 3), np.nan)
            X[there] = flat(l[there], n[there])
            right, down = back.steps(X)
            bent = np.nan_to_num(back.bent(X), nan=np.inf)       # (a neighbour whose ray never crosses there: it is at the horizon)
            middle = back.middle(np.c_[np.where(there, l, np.nan), n])
            on = there & (hidden == 'sunk' or (way > 1.01 * far + 0.05 if hidden else way < far))
            with np.errstate(invalid='ignore'):
                on &= np.abs(X[:, 0]) < rays.Rout + REACH + 1
            i = np.flatnonzero(on)
            # (a texel may be metres long there, and a line cross it far from its middle)
            wide = np.minimum(sum(np.linalg.norm(np.nan_to_num(q[i], nan=np.inf), axis=1) for q in (right, down)) + bent[i], FAR)
            line, off, along_way, along = curves().near(X[i], FAR)
            ok = (line >= 0) & (off < np.maximum(wide, 4 * HALF))
            i, line, off, s, along = i[ok], line[ok], off[ok], along_way[ok], along[ok]
            # a texel's sides there, across the line and along it
            sides = [np.nan_to_num(q[i], nan=np.inf) for q in (right, down)]
            bad = ~np.isfinite(sides[0] + sides[1]).all(1)
            self.loose[i[bad]] = True
            i, line, off, s, along, right, down = (q[~bad] for q in (i, line, off, s, along, *sides))
            to = [np.sum(q * along, 1) for q in (right, down)]
            across = sum(np.linalg.norm(q - t[:, None] * along, axis=1) for q, t in zip((right, down), to))
            # (across the line: a texel that is long along it, seen aslant, bends off it too, or the line does, about as round as the throat)
            round_ = (np.abs(to[0]) + np.abs(to[1]))**2 / (8 * rays.rho0)
            may = ASIDE + (bent[i] + round_) / across
            # (what is an eighth of how much a texel's side changes from it to the next: half of that is between it and the middle of its square)
            wider = np.minimum(ASIDE + (4 * bent[i] + round_) / across, 0.9)
            self.loose[i[(may > MOST) & (off + across > WIDTH)]] = True
            may = np.minimum(may, MOST)
            high, step = X[i, 1], np.maximum(np.abs(right[:, 1]) + np.abs(down[:, 1]), 1e-9)
            # Gravity is a line's colour alone: the app takes one for the four texels of a square. Where it changes from one to the next that is as good as a texel's own
            m = middle[i, 1:]
            col, own = (np.minimum(GLOW * field.palette(field.level(a, b / np.linalg.norm(b, axis=1)[:, None])), 1) for a, b in ((middle[i, 0], m), (l[i], n[i])))
            for colour in (col, own):
                self.hues[0, i], self.hues[1, i] = np.minimum(self.hues[0, i], colour), np.maximum(self.hues[1, i], colour)
            for k, (aside, way_, size_) in reversed(list(enumerate(tried))):
                aside, on_, size_ = aside * may, way_ * may, 1 + size_ * wider
                wide = size_ * across
                tall = np.minimum(size_ * (np.abs(to[0]) + np.abs(to[1])), GAP)
                x, y = off + aside * wide, (np.mod(s / GAP + on_ * tall, 1) - 0.5) * np.minimum(2 * (GAP - tall), GAP) * (-1 if backwards else 1)
                strip = stripe(x, wide, WIDTH + RIM)
                whole = np.maximum(strip, arrow(x, y, wide, tall, RIM))
                bright = np.minimum(np.maximum(stripe(x, wide, WIDTH), arrow(x, y, wide, tall, 0.0)) / np.maximum(whole, 1e-6), 1)
                a = whole * (1 - rays.smoothstep(*THIN, wide)) * np.clip((start() - high) / step + 0.5 + on_, 0, 1)
                floor = np.clip((high + rays.lift) / step + 0.5 + on_, 0, 1)
                a = np.where(floor == 0, a, 0) if hidden == 'sunk' else a * floor
                before = self.covers[k, i]
                a = a * (1 - before)
                self.sums[k, i] += a[:, None] * (DARK + bright[:, None] * ((own if way_ > 0 else col) - DARK))
                self.covers[k, i] += a
            # (the last is tried's first)
            self.way[i] = np.where((before < 0.5) & (self.covers[0, i] >= 0.5), way[i], self.way[i])
            # (or may cover some, where none is likely to)
            self.first[i] = np.where((a > before) | np.isinf(self.first[i]) & (self.covers[:, i].max(0) > 0), way[i], self.first[i])
            main = a > most[i]
            j = i[main]
            most[j] = a[main]
            number = 4 * line[main] + 2 * (n[j, 1] < 0) + (l[j] < 0)
            self.line[j], self.image[j], self.universe[j] = number, image, np.sign(l[j])
            self.arrow[j] = np.where(strip[main] < 0.1 * whole[main], 100 * number + (s[main] / GAP).astype(int), -1)
        self.by_many(hidden)
        self.cover, self.least, self.most = np.array(self.covers[0]), self.covers.min(0), self.covers.max(0)
        self.at = np.flatnonzero(self.most)
        self.covers, self.sums = self.covers[:, self.at], self.sums[:, self.at]

    def of_rays(self, i):
        """Of the texels i by MANY x MANY rays each: how much the lines cover of it, how much of that is not their rim, how far off that is (times how much), and its colour (as much)."""
        cross, texel = self.back.inside(i, MANY), np.repeat(np.arange(len(i)), MANY**2)
        free, (cover, bright, ways) = np.ones(len(texel), bool), np.zeros((3, len(i)))
        hue = np.zeros((len(i), 3))
        for l, n, way in zip(cross['l'].T, cross['n'].transpose(1, 0, 2), cross['way'].T):
            j = np.flatnonzero(free & (way < self.far[i][texel]))
            X = flat(l[j], n[j])
            ok = (np.abs(X[:, 0]) < rays.Rout + REACH + 1) & (X[:, 1] > -rays.lift) & (X[:, 1] < start())
            j, X = j[ok], X[ok]
            line, off, s, _ = curves().near(X, 4 * HALF)
            y = (np.mod(s / GAP, 1) - 0.5) * GAP * (-1 if self.backwards else 1)
            inner, whole = ((line >= 0) & ((off < WIDTH + rim) | (y > -HALF - rim) & (off < (HALF + np.sqrt(5) * rim - y) / 2)) for rim in (0.0, RIM))
            free[j[whole]] = False
            np.add.at(cover, texel[j[whole]], 1 / MANY**2)
            np.add.at(ways, texel[j[whole]], way[j[whole]] / MANY**2)
            j = j[inner]
            np.add.at(bright, texel[j], 1 / MANY**2)
            colour = np.minimum(GLOW * field.palette(field.level(l[j], n[j])), 1)
            np.add.at(hue, texel[j], colour / MANY**2)
            np.minimum.at(self.hues[0], i[texel[j]], colour)
            np.maximum.at(self.hues[1], i[texel[j]], colour)
        return cover, bright, ways, hue

    def by_many(self, hidden):
        """What the loose texels show, by MANY x MANY rays each. The app may take such a texel for too wide to show a line, or have the line a texel aside: so
        it may be any colour from what is behind to the lines' or their rims', in as much of it as the lines cover of it or of a texel next to it, and somewhat more."""
        i = np.flatnonzero(self.loose)
        self.covers[:, i], self.sums[:, i], self.way[i], self.first[i] = 0.0, 0.0, np.inf, np.inf
        if hidden or not len(i):
            return
        cover, bright, ways, hue = map(np.concatenate, zip(*(self.of_rays(part) for part in np.array_split(i, len(i) // AT_ONCE + 1))))
        self.covers[0, i], self.sums[0, i] = cover, hue + (cover - bright)[:, None] * DARK
        self.first[i] = np.where(cover > 0, ways / np.maximum(cover, 1e-9), np.inf)
        self.way[i] = np.where(cover >= 0.5, self.first[i], np.inf)
        # the most of it and of those round it, and their colours
        H, W = self.back.shape
        row, column = np.divmod(i, W)
        round_ = np.stack([np.clip(row + a, 0, H - 1) * W + np.clip(column + b, 0, W - 1) for a, b in [(0, 0)] + [(a, b) for a in (-1, 0, 1) for b in (-1, 0, 1) if a or b]])
        has = self.covers[0][round_]
        self.first[i] = np.where(cover > 0, self.first[i], self.first[round_].min(0))
        more, low, high = np.minimum(1.25 * has.max(0) + 0.1, 1.0), self.hues[0][round_].min(0), self.hues[1][round_].max(0)
        for k, colour in ((2, DARK), (3, np.minimum(1.1 * high, 1.0)), (4, 0.9 * np.minimum(low, high))) if len(self.covers) > 1 else ():
            self.covers[k, i], self.sums[k, i] = more, more[:, None] * colour

    def range(self, back, low, high):
        """What the picture's pixels may be at the least and at the most with the lines over colours from low to high (linear) [H, W, 6], sRGB: each texel as any of TRIED."""
        low, high = (np.minimum(q, 1.0) for q in (low, high))
        least, most = np.array(low), np.array(high)
        for k in range(len(self.covers)):
            a, b = self.lined(low, k), self.lined(high, k)
            least[self.at], most[self.at] = (a, b) if k == 0 else (np.minimum(least[self.at], a), np.maximum(most[self.at], b))
        return np.concatenate([back.mix(least), back.mix(most)], -1)

    def before(self, reach):
        """Of the texels that each pixel mixes what it takes of the lines if a mesh is there, reach [H, W] far (infinite: none is): as many rows of weights as back.four, nought where the
        lines are not before that. What they cover of a texel is before the mesh too (behind.gdshaderinc), the rest of it is not seen."""
        return [(at, w * ((self.first[at] < reach) | np.isinf(reach))) for at, w in self.back.four]

    def over_mesh(self, pixels, four, low, high):
        """What these pixels (numbers) of a mesh may be at the least and at the most, its own colours (sRGB) from low to high [n, 3]: a row of six for each of TRIED, the first the likeliest."""
        number, out = np.full(len(self.cover), -1), []
        number[self.at] = np.arange(len(self.at))
        of = [(number[at.ravel()[pixels]], w.ravel()[pixels]) for at, w in four]
        of = [(np.maximum(i, 0), np.where(i >= 0, w, 0.0)) for i, w in of] if len(self.at) else []
        for covers, sums in zip(self.covers, self.sums):
            line, left = sum((w[:, None] * sums[i] for i, w in of), np.zeros((len(pixels), 3))), 1 - sum((w * covers[i] for i, w in of), np.zeros(len(pixels)))
            out.append(np.concatenate([rays.srgb(line + left[:, None] * rays.linear(q / 255)) for q in (low, high)], -1))
        return np.array(out)

    def lined(self, colour, k):
        """The colours (linear) of the texels at with the lines over them, as TRIED's k-th."""
        return self.sums[k] + (1 - self.covers[k, :, None]) * colour[self.at]

    def over(self, colour):
        """The texels' colours (linear) with the lines over them."""
        colour = np.minimum(colour, 1.0)
        colour[self.at] = self.lined(colour, 0)
        return colour
