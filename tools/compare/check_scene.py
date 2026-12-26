"""Does Godot's green overlay sit on the app's floor lines and balls, in each eye?
Floor: share of the app's white line pixels (inside the area where green may be drawn,
away from its edges) that green does NOT cover. With green wider than the white lines, this is
~0 when aligned, but also when green covers everything. So the same comparison also has to fail
with green shifted by 2 px, each way. And there must be white enough for the green: the app's lines
missing from a part of the floor leave nothing uncovered there.
Balls: share of green ball-grid pixels outside the app's red silhouette, and the
difference of their outlines (bounding boxes). The cube: the same
for Godot's green edges and the app's magenta cube. Where <prefix>_lens_<eye>.png exists (the same picture with
what the floor's quad draws through the curved zone blue), its blue is left out of the red and the
magenta: there the app draws the images light makes through the zone, Godot none. A white line is
brighter than what is round it, not just beside a darker line (the gravity view's 1 g contour). With
--floor-only (the scene without the app's balls) only the floor is compared. With --fovea (the
pictures foveated, <prefix>_fovea.json: foveation.gd) the floor's lines only in the fovea, where
they are as sharp as without it: away from it they are softer and wider than green by design, and
tools/compare/fovea.py checks that nothing there moved. Some foveae hold only level lines: there
green is shifted up and down only, and fovea.py's comparison with the plain picture is what sees a
shift sideways. Exit status 1 on FAIL."""
import os, sys, json, numpy as np
from PIL import Image
from scipy import ndimage
pre = sys.argv[1]
floor_only = '--floor-only' in sys.argv[2:]
fovea = json.load(open(f'{pre}_fovea.json')) if '--fovea' in sys.argv[2:] else None
MIN_WHITE = 1000    # white line pixels to judge by (in the fovea: FOVEA_WHITE of its pixels)
FOVEA_WHITE = 0.005
UNCOVERED = 0.01    # of the white pixels at most
WHITE_SHARE = 0.12  # white pixels to green ones at least: 0.16 (the narrowest fovea) to 0.3 in the suite's pictures
def img(m, eye): return np.asarray(Image.open(f'{pre}_{m}_{eye}.png').convert('RGB'), int)
def green(a): return (a[..., 1] - np.maximum(a[..., 0], a[..., 2])) > 80
ok = not np.array_equal(img('app', 'left'), img('app', 'right'))
if not ok:
    print('both eyes got the same picture')
for i, eye in enumerate(('left', 'right')):
    R = img('app', eye)
    # the balls' red: green and blue both under 0.45 of red (between the shaded balls and the
    # gravity view's red and orange floor)
    gb = np.maximum(R[..., 1], R[..., 2])
    red = ((R[..., 0] - gb) > 60) & (gb < 0.45 * R[..., 0])
    gray = R.mean(axis=2)
    dark = (ndimage.grey_closing(gray, size=(7, 7)) - gray) > 25
    W = ((gray - ndimage.grey_opening(gray, size=(7, 7))) > 10) & ~ndimage.binary_dilation(dark, iterations=3)
    lens_png = f'{pre}_lens_{eye}.png'
    lens = np.zeros_like(W)
    if os.path.exists(lens_png):
        L = np.asarray(Image.open(lens_png).convert('RGB'), int)
        lens = (L[..., 2] > 128) & (L[..., 0] < 64)
    red &= ~lens
    dom = ndimage.binary_erosion(green(img('domain', eye)), iterations=6)
    G = green(img('floor', eye))
    if fovea is not None:
        gx, gy, r0 = fovea[4 * i:4 * i + 3]
        ys, xs = np.mgrid[0:R.shape[0], 0:R.shape[1]] + 0.5
        dom &= np.hypot(xs - gx, ys - gy) < r0 - 2
        MIN_WHITE = FOVEA_WHITE * np.pi * (r0 - 2) ** 2
    wl = W & dom
    unc = lambda g: (wl & ~g).sum() / max(wl.sum(), 1)
    u0 = unc(G)
    # the least noticed of the shifts
    u2 = min(unc(np.roll(G, by, axis=axis)) for axis in ((0, 1) if fovea is None else (0,)) for by in (2, -2))
    ok &= wl.sum() > max(MIN_WHITE, WHITE_SHARE * (G & dom).sum()) and u0 < UNCOVERED < u2
    if floor_only:
        print(f'{eye}: floor white px checked {wl.sum()}, uncovered {100*u0:.2f}% '
              f'(if green were 2 px off: {100*u2:.1f}% or more)')
        continue
    def objects(sil, mode):
        """Green of a mode against an app's silhouette: (share outside it, regions, the largest
        difference of their outlines in px)."""
        B = green(img(mode, eye))
        out = (B & ~ndimage.binary_dilation(sil, iterations=1)).sum() / max(B.sum(), 1)
        lab, nb = ndimage.label(ndimage.binary_dilation(sil, iterations=3))
        bbd = 0
        for k in range(1, nb + 1):
            reg = lab == k
            r_ys, r_xs = np.nonzero(sil & reg); g_ys, g_xs = np.nonzero(B & reg)
            if len(g_xs) == 0: bbd = 99; continue
            bbd = max(bbd, abs(r_xs.min() - g_xs.min()), abs(r_xs.max() - g_xs.max()),
                      abs(r_ys.min() - g_ys.min()), abs(r_ys.max() - g_ys.max()))
        return out, nb, bbd
    out, nb, bbd = objects(red, 'balls')
    line = (f'{eye}: floor white px checked {wl.sum()}, uncovered {100*u0:.2f}% '
            f'(if green were 2 px off: {100*u2:.1f}% or more) | balls {nb}: green outside red {100*out:.2f}%, '
            f'outline difference {bbd} px')
    ok &= nb >= 1 and out < 0.01 and bbd <= 2
    # magenta, its dark edges too, near Godot's cube (the gravity view's floor has purple)
    Cg = green(img('cube', eye))
    near = np.zeros_like(Cg)
    if Cg.any():
        ys, xs = np.nonzero(Cg)
        near[max(ys.min() - 12, 0):ys.max() + 13, max(xs.min() - 12, 0):xs.max() + 13] = True
    mag = ((np.minimum(R[..., 0], R[..., 2]) - R[..., 1]) > 25) & near & ~lens
    cout, cn, cbd = objects(mag, 'cube')
    line += f' | cube: green outside magenta {100*cout:.2f}%, outline difference {cbd} px'
    ok &= cn == 1 and cout < 0.01 and cbd <= 2
    print(line)
print('PASS' if ok else 'FAIL')
sys.exit(not ok)
