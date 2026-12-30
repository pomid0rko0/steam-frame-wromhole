"""Where an eye sees the gravity view's field lines and their arrows, worked out without the app's
geodesics and shaders (view.py compares its picture with that). From the app come only the lines
themselves (Renderer.line_chunks, in the json): strips and arrows of flat triangles, their corners points
of the surface n.x = 0. Each corner is drawn where the light from it reaches the eye, and a triangle flat
between them, so a pixel shows one if its line of sight passes inside: that is worked out here by the
pixel, exactly. (Following each pixel's own ray to the surface instead gives the curve the flat piece
stands for: off it where a piece is long and seen from near, and next to the photon sphere, where a line's
image is a hair thick, not one pixel in ten the same. How far the pieces are from the curves is judged on its own: bow.)"""
import numpy as np

import curved as rays
from sights import BEHIND, Sights, covers, outlines, pixels

CULL = 0.25             # px: the app leaves out a chunk's image no triangle of which is as thick for either eye
SURE = 1.1              # (zone_sections.gdshaderinc, LINE_LISTS): times as thick one is sure to be there, and as thin not
OVER = 1e-3             # an arrow is that much nearer the eye than its line, to lie over it
NUDGE = 0.05            # px: the video card has a corner on a grid of 1/256, and so a point of a triangle a little aside,
HAIR = 1e-4             # m: and its height in single precision


def places(side, l, n, images):
    """The points (l, n) in an eye's own axes (x right, y up, z back), as far as the light goes: [image,
    point, 3]. An image a half turn round the throat, the first the shorter way."""
    l0, n0, axes = rays.eye_of(rays.D['eyes'][side])
    sights = Sights.of(side, images)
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


def heights(side, X, tall, y, x, share):
    """How high over the floor a triangle X is at its pixels (covers), and how far off that may be (NUDGE, HAIR). tall: its corners'."""
    left, right, down, up = rays.D['eyes'][side]['frustum']
    M = np.linalg.inv(X.T)
    high, depth = share.T @ tall, 1 / (M[:, 0].sum() * (left + (x + 0.5) / rays.W * (right - left))
                                       + M[:, 1].sum() * (up - (y + 0.5) / rays.H * (up - down)) - M[:, 2].sum())
    slope = [np.abs((M[:, k] @ tall - high * M[:, k].sum()) * depth) * step for k, step in enumerate(((right - left) / rays.W, (up - down) / rays.H))]
    return high, NUDGE * (slope[0] + slope[1]) + HAIR


class Pieces:
    """The lines' triangles as an eye sees them, whatever may hide them: a row a pixel of one: pixel (its
    number in the picture), way (how far away it is), colour (linear), line, step (of all the lines'), arrow
    (which; -1 on a strip), image, sure (whether the app is sure to draw it, not on the verge of leaving it
    out: CULL), universe (1 or -1, as l), high (m over the floor) and hair (how far off that may be: heights). arrows: how many there are; bow [image, step]: how many
    px the middle of a flat piece is off the curve it stands for. backwards: with each arrow the other way round."""

    def __init__(self, side, backwards=False):
        W, H, v = rays.W, rays.H, rays.D['view']['lines']
        q = np.array(v['vertices'], float).reshape(-1, 4)
        data = np.array(v['data'], float).reshape(-1, 3, 4)       # (colour), (how far in the coloured part), (in the line, height)
        steps, each, images = v['steps'], v['arrows'], v['images']
        size = 2 * (steps + 1) + 3 * each
        chunks = len(q) // size
        kinds = {'pixel': int, 'way': float, 'colour': float, 'line': int, 'step': int, 'arrow': int, 'image': int, 'sure': bool, 'universe': int, 'high': float, 'hair': float}
        for name, kind in kinds.items():
            setattr(self, name, np.zeros((0, 3) if name == 'colour' else 0, kind))
        self.arrows, self.bow = chunks * each, np.zeros((images, chunks * steps))
        if not chunks:
            return
        parts = q.reshape(chunks, size, 4)
        # a chunk goes on the line of the one before if it starts where that ends
        line = np.r_[0, np.cumsum(np.abs(parts[1:, 0] - parts[:-1, 2 * steps]).max(1) > 1e-4)]
        universe = np.sign(parts[:, 0, 0]).astype(int)
        if backwards:
            # an arrow's tip to the middle of its base, and that where the tip was
            heads = parts[:, 2 * (steps + 1):].reshape(-1, 3, 4)
            tip, base = heads[:, 0].copy(), 0.5 * (heads[:, 1] + heads[:, 2])
            heads[:, 0], heads[:, 1:] = base, heads[:, 1:] + (tip - base)[:, None]
            parts = np.concatenate([parts[:, :2 * (steps + 1)], heads.reshape(chunks, 3 * each, 4)], 1)
            q = parts.reshape(-1, 4)
        tall = rays.r_of(q[:, 0]) * q[:, 2] + rays.lift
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
                            n * line[chunk[t]], n * step[t], n * arrow[t], n * image, n * thickest[chunk[t]] > CULL * SURE, n * universe[chunk[t]],
                            *heights(side, X[t], tall[T[t]], y, x, share)))
            # how far each side's middle is off the straight line between its ends
            A, m = at[side][image].reshape(chunks, size, 3)[:, :2 * (steps + 1)], middles[image].reshape(chunks, 2 * steps, 3)
            before = (A[:, :-2, 2] < -BEHIND) & (A[:, 2:, 2] < -BEHIND) & (m[..., 2] < -BEHIND)
            a, b, m = (pixels(side, X) for X in (A[:, :-2], A[:, 2:], m))
            along, off = b - a, m - a
            off = np.abs(along[..., 0] * off[..., 1] - along[..., 1] * off[..., 0]) / np.maximum(np.linalg.norm(along, axis=-1), 1e-300)
            self.bow[image] = np.where(before, off, 0.0).reshape(chunks, steps, 2).max(2).ravel()
        for name, rows in zip(kinds, zip(*out)):
            setattr(self, name, np.concatenate(rows))
