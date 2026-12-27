"""The stereo check scene's floor and sky (tests/multiview_check.gd's pictures of mode app), and what of them
is seen through the throat: each pixel's colour against the one its own ray brings, traced here (curved.py;
view.py for gravity and the scene's objects). check_scene.py sees whether the floor's lines stand where Godot
draws them; not whether one is white, nor what is out of the reach of Godot's straight lines. The balls and the
cube (check_scene.py has them), the field lines (view.py) and the pixels next to them are left out.
Each eye passes with at most MAX_WRONG of its pixels of another colour, and MAX_TILE of any TILE px square's.
And as in curved.py the picture is spoiled each way a wrong eye may look: the other eye's, moved by a pixel,
the floor's lines black or gone from a half of it; each must fail.
   python3 tools/compare/floor.py prefix [prefix ...]      (<prefix>.json, <prefix>_app_left.png, _right.png)
The prefixes of one case are seen from one spot: their rays are traced once. Exit status 1 on FAIL."""
import json
import os
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

import curved as rays
import view

TILE = 80               # px
MIN_TILE = 500          # px of one to judge it by
MAX_TILE = 0.05         # of them may be of another colour: right ones have up to 0.03
MAX_WRONG = 0.001       # and of all: right ones up to 0.0006
MIN_JUDGED = 0.5        # of the picture
APART = 2               # px from what is left out
BRIGHT = 10             # of 255: a line of the floor is that much brighter than what is round it
MIN_CHANGED = 2 * MAX_WRONG    # of its pixels: a spoiled picture that differs in fewer is not tried


def tiles(a):
    at = [np.arange(0, size, TILE) for size in a.shape]
    return np.add.reduceat(np.add.reduceat(a.astype(int), at[0], 0), at[1], 1)


class Judge:
    def __init__(self, side):
        e = view.Expected(side)
        self.seen, back = e.seen, e.back
        covered = rays.texels_of(side).covered() | back.covered()
        self.plain = back.ends & ~view.grown(covered | e.any_line, APART)

    def wrong(self, img):
        """Whether a picture is wrong, and in what share: whole, of the worst square."""
        off = view.differs(img, self.seen) & self.plain
        n, bad = tiles(self.plain), tiles(off)
        worst = float(np.max(bad[n >= MIN_TILE] / n[n >= MIN_TILE], initial=0.0))
        whole = off.sum() / max(self.plain.sum(), 1)
        return whole > MAX_WRONG or worst > MAX_TILE or self.plain.mean() < MIN_JUDGED, whole, worst

    def spoiled(self, img, other):
        yield "the other eye's", other
        for way, by, axis in rays.MOVES:
            yield way, np.roll(img, by, axis)
        gray = self.seen.mean(-1)
        lines = (gray - ndimage.grey_opening(gray, size=(7, 7)) > BRIGHT) & self.plain
        without = np.stack([ndimage.grey_opening(img[..., k], size=(9, 9)) for k in range(3)], -1)
        y, x = np.ogrid[:rays.H, :rays.W]
        for half, here in {'left': x < rays.W // 2, 'right': x >= rays.W // 2, 'top': y < rays.H // 2, 'bottom': y >= rays.H // 2}.items():
            for how, instead in (('black', 0), ('gone', without)):
                yield f'the lines of the {half} half {how}', np.where((lines & here)[..., None], instead, img)


def main(prefixes):
    ok = bool(prefixes)
    for pre in prefixes:
        with open(pre + '.json') as f:
            rays.load(json.load(f))
        imgs = [np.asarray(Image.open(f'{pre}_app_{eye}.png').convert('RGB'), int) for eye in ('left', 'right')]
        for side, eye in enumerate(('left', 'right')):
            judge, img = Judge(side), imgs[side]
            wrong, whole, worst = judge.wrong(img)
            tried = [(name, judge.wrong(bad)[0]) for name, bad in judge.spoiled(img, imgs[1 - side])
                     if (view.differs(bad, img) & judge.plain).sum() >= MIN_CHANGED * judge.plain.sum()]
            blind = [name for name, noticed in tried if not noticed]
            ok &= not wrong and not blind and bool(tried)
            print(f'{os.path.basename(pre)} {eye}: {100 * judge.plain.mean():.0f}% of the picture, {100 * whole:.3f}% of another colour, {100 * worst:.2f}% '
                  f'of a {TILE} px square at most; spoiled {len(tried)} ways: ' + (f'NOT NOTICED: {", ".join(blind)}' if blind else 'each noticed'))
    print('PASS' if ok else 'FAIL')
    return ok


if __name__ == '__main__':
    sys.exit(not main(sys.argv[1:]))
