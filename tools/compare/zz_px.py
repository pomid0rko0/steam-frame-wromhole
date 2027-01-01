"""Trial, not for main: every pixel of a picture that shows another kind of body than its own ray meets, and how far off the
nearest ray is that does meet what it shows.   zz_px.py prefix left|right [x,y ...]"""
import json
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

import curved

RINGS = (0.01, 0.02, 0.05, 0.1, 0.2, 0.35, 0.5, 0.75, 1.0, 1.5, 2.0, 3.0)


def main(pre, eye, *points):
    with open(pre + '.json') as f:
        curved.load(json.load(f))
    side = ('left', 'right').index(eye)
    back = curved.Backdrop(side)
    img = back.settled(np.asarray(Image.open(f'{pre}_app_{eye}.png').convert('RGB'), int))
    b = curved.Bodies(back)
    show = b.shows(img)

    def kinds(x, y):
        T = curved.to_tangent(back.n0, curved.pixel_rays(curved.D['eyes'][side], x, y), back.axes)
        k = curved.trace(back.l0, back.n0, T)[0]
        return np.where((k == 1) | (k == 2), k, 0)

    def nearest(x, y, kind):
        near = np.full(len(x), np.inf)
        at = np.arange(48) * (2 * np.pi / 48)
        for r in RINGS:
            left = np.flatnonzero(np.isinf(near))
            if not len(left):
                break
            px, py = x[left, None] + r * np.cos(at), y[left, None] + r * np.sin(at)
            found = (kinds(px.ravel(), py.ravel()).reshape(px.shape) == kind[left, None]).any(1)
            sought = ~found & (kind[left] > 0) & (r >= 0.05)
            for k in (1, 2):
                i = np.flatnonzero(sought & (kind[left] == k))
                if len(i):
                    found[i] = b.thin(x[left[i]], y[left[i]], k, r, np.zeros(len(i), bool))
            near[left[found]] = r
        return near
    off = b.known & (show != b.want)
    y, x = np.nonzero(off)
    near = nearest(x.astype(float), y.astype(float), show[y, x])
    far = np.zeros_like(off)
    far[y, x] = near > 0.05
    lab, n = ndimage.label(far, np.ones((3, 3)))
    sizes = np.bincount(lab.ravel())[1:] if n else np.zeros(0, int)
    print(f'{pre.split("/")[-1]} {eye}: of {int((b.known & (b.want > 0)).sum())} px of bodies {len(x)} differ from their own ray; the nearest ray that shows what they do: '
          + ', '.join(f'{r:g} px {int((near == r).sum())}' for r in (*RINGS, np.inf) if (near == r).any())
          + f'. Farther than 0.05 px: {int(far.sum())}, in {n} spots, the largest {sizes.max(initial=0)} px')
    for i in np.argsort(-sizes)[:6]:
        q = np.argwhere(lab == i + 1)
        print(f'    a spot of {sizes[i]} px, x {q[:, 1].min()}..{q[:, 1].max()}, y {q[:, 0].min()}..{q[:, 0].max()}, shows {np.unique(show[lab == i + 1])}, its rays {np.unique(b.want[lab == i + 1])}')
    for p in points:
        px, py = (int(v) for v in p.split(','))
        d = nearest(np.array([float(px)]), np.array([float(py)]), show[py, px:px + 1])[0] if show[py, px] != b.want[py, px] else 0.0
        print(f'    ({px}, {py}): shows {show[py, px]}, its ray {b.want[py, px]}' + (f', the nearest such ray {d:g} px off' if d else '') + ('' if b.known[py, px] else ' (not known)'))


main(*sys.argv[1:])
