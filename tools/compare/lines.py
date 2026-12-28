"""Where an eye sees the gravity view's field lines and their arrows, worked out without the app's
geodesics and shaders (view.py compares its picture with that). From the app come only the lines
themselves (Renderer.line_chunks, in the json): strips and arrows of flat triangles, their corners points
of the surface n.x = 0. Each corner is drawn where the light from it reaches the eye, and a triangle flat
between them, so a pixel shows one if its line of sight passes inside: that is worked out here by the
pixel, exactly. (Following each pixel's own ray to the surface instead gives the curve the flat piece
stands for: up to 5 px from it where one piece is 150 px long, and next to the photon sphere, where a line's
image is a hair thick, not one pixel in ten the same. How far the pieces are from the curves is judged on its own: bow.)"""
import numpy as np

import curved as rays

OUT = 60.0              # m from the throat's centre: past the lines' ends (Renderer.LINE_REACH) a ray is straight
CULL = 0.25             # px: the app leaves out a chunk's image no triangle of which is as thick for either eye
SURE = 1.1              # (zone_sections.gdshaderinc, LINE_LISTS): times as thick one is sure to be there, and as thin not
OVER = 1e-3             # an arrow is that much nearer the eye than its line, to lie over it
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
        rows, going = [(turn, way, ending(l))], np.ones(len(b), bool)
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
            rows.append((turn, way, ending(l)))
            going &= (turn < turns) & ~((rays.r_of(l) > OUT) & (l * vl > 0))
        self.turn, self.way, self.scale = (np.array(q) for q in zip(*rows))
        self.last = rays.r_of(l), np.sign(l), np.abs(vl)

    def after(self, j, turn):
        """ending(l) and 1 / the way there of the j-th rays after these turns."""
        low, high = np.zeros(len(j), int), np.full(len(j), len(self.turn) - 1)
        while (high - low > 1).any():
            mid = (low + high) // 2
            on = self.turn[mid, j] <= turn
            low, high = np.where(on, mid, low), np.where(on, high, mid)
        a, b = self.turn[low, j], self.turn[high, j]
        part = np.clip((turn - a) / np.maximum(b - a, 1e-300), 0, 1)
        scale, way = (q[low, j] + part * (q[high, j] - q[low, j]) for q in (self.scale, self.way))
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


def places(side, l, n, images):
    """The points (l, n) in an eye's own axes (x right, y up, z back), as far as the light goes: [image,
    point, 3]. An image a half turn round the throat, the first the shorter way."""
    l0, n0, axes = rays.eye_of(rays.D['eyes'][side])
    sights = Sights(l0, images * np.pi + 0.1)
    ahead = n @ n0
    across = n - ahead[:, None] * n0
    size = np.linalg.norm(across, axis=1)
    turn, across = np.arctan2(size, ahead), across / np.maximum(size, 1e-12)[:, None]
    out = []
    for i in range(images):
        back = i % 2 == 1
        angle, way = sights.to(l, i * np.pi + (np.pi - turn if back else turn))
        T = np.c_[np.cos(angle), np.sin(angle)[:, None] * (-across if back else across)]
        out.append(way[:, None] * (T @ np.array(axes).T))
    return np.array(out)


def seen_at(side, points, images):
    """Points (l, n.y, n.z) of the surface n.x = 0 in an eye's own axes (places), those of a place's pictures worked
    out once: they all have the same lines."""
    key = 'lines', side, points.tobytes()
    if key not in rays.TRACED:
        one, which = np.unique(points, axis=0, return_inverse=True)
        rays.TRACED[key] = places(side, one[:, 0], np.c_[np.zeros(len(one)), one[:, 1:]], images)[:, which.ravel()]
    return rays.TRACED[key]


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


class Pieces:
    """The lines' triangles as an eye sees them, whatever may hide them: a row a pixel of one: pixel (its
    number in the picture), way (how far away it is), colour (linear), line, step (of all the lines'), arrow
    (which; -1 on a strip), image, sure (whether the app is sure to draw it, not on the verge of leaving it
    out: CULL). arrows: how many there are; bow [image, step]: how many
    px the middle of a flat piece is off the curve it stands for. backwards: with each arrow the other way round."""

    def __init__(self, side, backwards=False):
        W, H, v = rays.W, rays.H, rays.D['view']['lines']
        q = np.array(v['vertices'], float).reshape(-1, 4)
        data = np.array(v['data'], float).reshape(-1, 3, 4)       # (colour), (how far in the coloured part), (in the line)
        steps, each, images = v['steps'], v['arrows'], v['images']
        size = 2 * (steps + 1) + 3 * each
        chunks = len(q) // size
        kinds = {'pixel': int, 'way': float, 'colour': float, 'line': int, 'step': int, 'arrow': int, 'image': int, 'sure': bool}
        for name, kind in kinds.items():
            setattr(self, name, np.zeros((0, 3) if name == 'colour' else 0, kind))
        self.arrows, self.bow = chunks * each, np.zeros((images, chunks * steps))
        if not chunks:
            return
        parts = q.reshape(chunks, size, 4)
        # a chunk goes on the line of the one before if it starts where that ends
        line = np.r_[0, np.cumsum(np.abs(parts[1:, 0] - parts[:-1, 2 * steps]).max(1) > 1e-4)]
        if backwards:
            # an arrow's tip to the middle of its base, and that where the tip was
            heads = parts[:, 2 * (steps + 1):].reshape(-1, 3, 4)
            tip, base = heads[:, 0].copy(), 0.5 * (heads[:, 1] + heads[:, 2])
            heads[:, 0], heads[:, 1:] = base, heads[:, 1:] + (tip - base)[:, None]
            parts = np.concatenate([parts[:, :2 * (steps + 1)], heads.reshape(chunks, 3 * each, 4)], 1)
            q = parts.reshape(-1, 4)
        corners = [(2 * i + a, 2 * i + 2, 2 * i + 1 + 2 * a) for i in range(steps) for a in (0, 1)]
        corners += [tuple(2 * (steps + 1) + 3 * a + k for k in range(3)) for a in range(each)]
        T = (np.arange(chunks)[:, None, None] * size + np.array(corners)[None]).reshape(-1, 3)
        chunk, kind = np.divmod(np.arange(len(T)), len(corners))
        head = kind >= 2 * steps
        step, arrow = np.where(head, -1, chunk * steps + kind // 2), np.where(head, chunk * each + kind - 2 * steps, -1)
        # a chunk with fewer arrows has its last corner for the others'
        some = np.abs(q[T] - q[T[:, :1]]).max((1, 2)) > 0
        T, chunk, step, arrow = (a[some] for a in (T, chunk, step, arrow))
        # and the middles of the steps' two sides
        middles = 0.5 * (parts[:, 2:2 * (steps + 1), :3] + parts[:, :2 * steps, :3]).reshape(-1, 3)
        middles[:, 1:] /= np.linalg.norm(middles[:, 1:], axis=1)[:, None]
        at = {eye: seen_at(eye, np.r_[q[:, :3], middles], images) for eye in (side, 1 - side)}
        middles, at = at[side][:, len(q):], {eye: X[:, :len(q)] * (1 - OVER * q[:, 3:]) for eye, X in at.items()}
        out = []
        for image in range(images):
            X = at[side][image][T]
            low, high, inside, thick = outlines(side, X)
            # a chunk is drawn for both eyes if it is thick enough for one
            thickest = np.zeros(chunks)
            np.maximum.at(thickest, chunk[inside], thick[inside])
            _, _, there, thick = outlines(1 - side, at[1 - side][image][T])
            np.maximum.at(thickest, chunk[there], thick[there])
            for t in np.flatnonzero(inside & (low <= high).all(1) & (thickest[chunk] > CULL / SURE)):
                y, x, share, way = covers(side, X[t], low[t], high[t])
                if not len(y):
                    continue
                given = np.einsum('ki,kjm->ijm', share, data[T[t]])
                coloured = (given[:, 1, :3].min(1) >= 0) | (given[:, 2, :2].min(1) >= 0)
                n = np.ones(len(y), int)
                out.append((y * W + x, way, np.where(coloured[:, None], given[:, 0, :3], v['rim']),
                            n * line[chunk[t]], n * step[t], n * arrow[t], n * image, n * thickest[chunk[t]] > CULL * SURE))
            # how far each side's middle is off the straight line between its ends
            A, m = at[side][image].reshape(chunks, size, 3)[:, :2 * (steps + 1)], middles[image].reshape(chunks, 2 * steps, 3)
            before = (A[:, :-2, 2] < -BEHIND) & (A[:, 2:, 2] < -BEHIND) & (m[..., 2] < -BEHIND)
            a, b, m = (pixels(side, X) for X in (A[:, :-2], A[:, 2:], m))
            along, off = b - a, m - a
            off = np.abs(along[..., 0] * off[..., 1] - along[..., 1] * off[..., 0]) / np.maximum(np.linalg.norm(along, axis=-1), 1e-300)
            self.bow[image] = np.where(before, off, 0.0).reshape(chunks, steps, 2).max(2).ravel()
        for name, rows in zip(kinds, zip(*out)):
            setattr(self, name, np.concatenate(rows))
