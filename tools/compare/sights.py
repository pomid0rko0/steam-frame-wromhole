"""Where in its picture an eye sees a point of the space, by the light from that point (curved.py goes the other way,
from the eye along each pixel's ray), and what flat triangles between such points cover: the app draws the field lines
(lines.py) and the bodies in the curved zone as those."""
import numpy as np

import curved as rays

OUT = 60.0              # m from the throat's centre: past the field lines' ends (Renderer.LINE_REACH) a ray is straight
BEHIND = 0.02           # m before the eye: a corner nearer has no place in the picture


def ending(l):
    """l on a scale that ends: out in a flat universe 1 / r is a cosine of the turn made, and where that is 0
    is the ray's end."""
    return np.where(np.abs(l) <= rays.L, l, np.sign(l) * (rays.L + rays.Rout * (1 - rays.Rout / rays.r_of(l))))


class Sights:
    """The directions in which an eye at l0 sees a point at l that lies a given turn round the throat's centre
    away. A ray stays in the plane through the centre, and of a plane's rays from one place no two meet
    again after the same turn (its curvature is nowhere positive): one ray gets there, and the farther it
    leans to +l, the greater the l it has after that turn. So the rays of one plane are traced once, densely round
    those that wind round the throat for ever, and the one wanted is found between two of them."""

    def __init__(self, l0, turns):
        r0 = rays.r_of(l0)
        lean = np.arcsin(min(rays.r_of(0.0) / r0, 1.0))
        for_ever = np.pi - lean if l0 > 0 else lean
        aside = np.logspace(-12, 0.5, 1500)
        angle = np.concatenate([np.linspace(1e-5, np.pi - 1e-5, 2500), for_ever + aside, for_ever - aside, [for_ever]])
        self.angle = angle = np.unique(angle[(angle > 0) & (angle < np.pi)])[::-1]      # from +l
        self.b = b = r0 * np.sin(angle)

        def rate(l, vl):
            r, slope = rays.radius(l)
            return vl, b / r**2, b * b * slope / r**3
        l, turn, vl, way = np.full(len(b), float(l0)), np.zeros(len(b)), np.cos(angle), np.zeros(len(b))
        rows, going = [], np.ones(len(b), bool)
        # (single precision, or the many turns of a small throat take a gigabyte)
        keep = lambda: rows.append([q.astype(np.float32) for q in (turn, way, ending(l))])
        keep()
        while going.any():
            al, r = np.abs(l), rays.r_of(l)
            step = np.where(al < rays.Lc, np.maximum(rays.step, 0.5 * (rays.Lc - al)), rays.step * (1 + np.maximum(r - rays.Rout, 0.0)))
            step = np.where(going, np.minimum(step, 0.02 + 0.1 * way), 0.0)
            k1 = rate(l, vl)
            k2 = rate(l + step / 2 * k1[0], vl + step / 2 * k1[2])
            k3 = rate(l + step / 2 * k2[0], vl + step / 2 * k2[2])
            k4 = rate(l + step * k3[0], vl + step * k3[2])
            l, turn, vl = (q + step / 6 * (a + 2 * b_ + 2 * c + d) for q, a, b_, c, d in zip((l, turn, vl), k1, k2, k3, k4))
            way = way + step
            keep()
            going &= (turn < turns) & ~((rays.r_of(l) > OUT) & (l * vl > 0))
        self.turn, self.way, self.scale = (np.array(q) for q in zip(*rows))
        self.last = rays.r_of(l), np.sign(l), np.abs(vl)

    @classmethod
    def of(cls, side, images):
        """An eye's, for so many images; worked out once for a place."""
        l0 = rays.eye_of(rays.D['eyes'][side])[0]
        key = 'sights', l0, rays.rho0, rays.h, rays.R
        if key not in rays.TRACED or rays.TRACED[key][0] < images:
            rays.TRACED[key] = images, cls(l0, images * np.pi + 0.1)
        return rays.TRACED[key][1]

    def after(self, j, turn):
        """ending(l) and 1 / the way there of the j-th rays after these turns."""
        low, high = np.zeros(len(j), int), np.full(len(j), len(self.turn) - 1)
        while (high - low > 1).any():
            mid = (low + high) // 2
            on = self.turn[mid, j] <= turn
            low, high = np.where(on, mid, low), np.where(on, high, mid)
        a, b = self.turn[low, j].astype(float), self.turn[high, j].astype(float)
        part = np.clip((turn - a) / np.maximum(b - a, 1e-300), 0, 1)
        scale, way = (q[low, j] + part * (q[high, j].astype(float) - q[low, j]) for q in (self.scale, self.way))
        # past the last place: straight on, and past the end of the universe, where 1 / r is less than 0
        on = turn - self.turn[-1, j]
        r, side, vl = (q[j] for q in self.last)
        u = np.cos(on) / r - vl / np.maximum(self.b[j], 1e-300) * np.sin(on)
        u = np.where(on < np.pi / 2, np.maximum(u, -1e3), -1e3)
        with np.errstate(divide='ignore'):
            near = np.where(on > 0, u / np.where(on > 0, 1 + (self.way[-1, j] - r) * u, 1), 1 / way)
        return np.where(on > 0, side * (rays.L + rays.Rout * (1 - rays.Rout * u)), scale), np.where(np.isfinite(near), near, 0.0)

    def to(self, l, turn):
        """The angle from +l at which the eye sees points at l after these turns, and the way there."""
        want = ending(l)
        low, high = np.zeros(len(l), int), np.full(len(l), len(self.angle) - 1)
        while (high - low > 1).any():
            mid = (low + high) // 2
            on = self.after(mid, turn)[0] <= want
            low, high = np.where(on, mid, low), np.where(on, high, mid)
        (a, near_a), (b, near_b) = self.after(low, turn), self.after(high, turn)
        part = np.clip((want - a) / np.maximum(b - a, 1e-300), 0, 1)
        return self.angle[low] + part * (self.angle[high] - self.angle[low]), 1 / np.maximum(near_a + part * (near_b - near_a), 1e-4)


def pixels(side, X):
    """Where in an eye's picture points in its own axes are (px, from the first pixel's centre)."""
    left, right, down, up = rays.D['eyes'][side]['frustum']
    with np.errstate(divide='ignore', invalid='ignore'):
        return np.stack([(X[..., 0] / -X[..., 2] - left) / (right - left) * rays.W - 0.5, (up - X[..., 1] / -X[..., 2]) / (up - down) * rays.H - 0.5], -1)


def outlines(side, X):
    """Of triangles in an eye's axes [triangle, corner, 3]: the first and last column and row of the picture each may
    be in, whether it is in the picture (or 2 px past its edge, as the app has it), and how thick it is there,
    px: its least height, infinite if a corner is behind the eye and another before it."""
    end = np.array([rays.W - 1, rays.H - 1])
    before = X[..., 2] < -BEHIND
    P, whole = pixels(side, X), before.all(1)
    low, high = (np.where(whole[:, None], q, other) for q, other in ((np.ceil(P.min(1)), 0), (np.floor(P.max(1)), end)))
    inside = before.any(1) & (high >= -2).all(1) & (low <= end + 2).all(1)
    longest = np.linalg.norm(P - np.roll(P, 1, 1), axis=2).max(1)
    (ax, ay), (bx, by) = (P[:, 1] - P[:, 0]).T, (P[:, 2] - P[:, 0]).T
    thick = np.where(whole, np.abs(ax * by - ay * bx) / np.maximum(longest, 1e-300), np.inf)
    return np.maximum(low, 0).astype(int), np.minimum(high, end).astype(int), inside, thick


def covers(side, X, low, high):
    """The pixels of a triangle X in an eye's axes [corner, 3], of those of the columns and rows low to high: y, x,
    each corner's share in the point there, how far away it is. A line of sight d passes inside if it is a sum of the
    corners with no weight below 0."""
    left, right, down, up = rays.D['eyes'][side]['frustum']
    try:
        M = np.linalg.inv(X.T)
    except np.linalg.LinAlgError:
        M = np.full((3, 3), np.nan)
    (x0, y0), (x1, y1) = low, high + 1
    px, py = left + (np.arange(x0, x1) + 0.5) / rays.W * (right - left), up - (np.arange(y0, y1)[:, None] + 0.5) / rays.H * (up - down)
    w = M[:, 0, None, None] * px + M[:, 1, None, None] * py - M[:, 2, None, None]
    y, x = np.nonzero((w >= 0).all(0))
    w = w[:, y, x]
    depth = 1 / w.sum(0)
    return y0 + y, x0 + x, w * depth, depth * np.sqrt(1 + px[x]**2 + py[y, 0]**2)


def ball(side, body, image, round_):
    """What the mesh of an image (curved.py's numbered) of a ball in the curved zone covers. The app's has round_ + 1 columns
    (Renderer.ZONE_AZIMUTHS), even in the azimuth about the line from the eye to the throat's centre: from one end of those the
    ball takes to the other, or all the way round. A column is a straight piece, from the least to the greatest angle off that
    line at which its azimuth has the ball, and flat between two: near the ends, where the outline goes as a root, that is less
    than the ball."""
    l0, n0, axes = rays.eye_of(rays.D['eyes'][side])
    C, size = rays.BALLS[body]
    far = np.linalg.norm(C[:3])
    ahead = C[:3] @ n0 / far
    # azimuths from the app's first axis across the line
    e1 = np.cross(n0, np.eye(3)[2 if abs(n0[2]) < 0.9 else 0])
    e1 /= np.linalg.norm(e1)
    e2 = np.cross(n0, e1)
    beside = np.hypot(C[:3] @ e1, C[:3] @ e2) / far

    def least(l):
        """The cosine of the angle from the ball's direction at which it ends at l."""
        there = rays.embed(l, np.zeros(np.shape(l) + (3,)))[..., 3]
        r = rays.r_of(l)
        return (r * r + far * far + (there - C[3])**2 - size * size) / (2 * r * far)
    middle = rays.place_of(C)[0] + size * np.linspace(-1.6, 1.6, 4001)
    deep = least(middle)
    middle, deep = middle[deep.argmin()], deep.min()
    if ahead * ahead >= deep * deep:
        azimuth = np.linspace(0, 2 * np.pi, round_ + 1)
        off = azimuth - np.arctan2(C[:3] @ e2, C[:3] @ e1)
    else:
        off = np.linspace(-1, 1, round_ + 1) * np.arccos(np.sqrt(np.clip((deep * deep - ahead * ahead) / (beside * beside), 0, 1))) * (1 - 1e-9)
        azimuth = off + np.arctan2(C[:3] @ e2, C[:3] @ e1)
    # in a column's half plane the ball is within an angle of a direction there, at each l from one end to the other
    most, to = np.hypot(ahead, beside * np.cos(off)), np.arctan2(beside * np.cos(off), ahead)
    ends = []
    for way in (-1, 1):
        inside, outside = np.full(round_ + 1, middle), np.full(round_ + 1, middle + way * 1.6 * size)
        for _ in range(40):
            half = (inside + outside) / 2
            on = least(half) <= most
            inside, outside = np.where(on, half, inside), np.where(on, outside, half)
        ends.append(inside)
    l = (ends[0] + ends[1]) / 2 - (ends[1] - ends[0]) / 2 * np.cos(np.linspace(0, np.pi, 65))[:, None]
    within = np.arccos(np.clip(least(l) / most, -1, 1))
    turn = np.clip(np.concatenate([to + within, to - within]), 0, np.pi)
    turn = 2 * np.pi * ((image + 1) // 2) + (-turn if image % 2 else turn)
    angle = Sights.of(side, image + 2).to(np.concatenate([l, l]).ravel(), turn.ravel())[0].reshape(turn.shape)
    across = (np.cos(azimuth)[:, None] * e1 + np.sin(azimuth)[:, None] * e2) * (-1 if image % 2 else 1)
    a, b = (np.c_[np.cos(q), np.sin(q)[:, None] * across] @ np.array(axes).T for q in (angle.min(0), angle.max(0)))
    out = np.zeros((rays.H, rays.W), bool)
    X = np.concatenate([np.stack([a[:-1], a[1:], b[:-1]], 1), np.stack([b[:-1], a[1:], b[1:]], 1)])
    low, high, inside, _ = outlines(side, X)
    for k in np.flatnonzero(inside & (low <= high).all(1)):
        y, x, _, _ = covers(side, X[k], low[k], high[k])
        out[y, x] = True
    return out
