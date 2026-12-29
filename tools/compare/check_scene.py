"""Does Godot's green overlay sit on the app's floor lines and balls, in each eye?
Floor: share of the app's white line pixels (inside the area where green may be drawn,
away from its edges) that green does NOT cover. With green wider than the white lines, this is
~0 when aligned, but also when green covers everything, and still ~0 with the white 1 px off its
middle. So how far off it stands is measured too, to a hundredth of a pixel (aside): the white must
stand within MAX_ASIDE px of the green's middle, and the same white moved by a pixel each way must
not. And there must be white enough for the green in every TILE px of the picture: the app's lines
missing from a part of the floor, or black there, leave nothing uncovered. Of what colour they are, and the
floor out of Godot's reach, floor.py has.
Balls: share of green ball-grid pixels outside the app's red silhouette, and the
difference of their outlines (bounding boxes). The cube: the same
for Godot's green edges and the app's magenta cube. Where <prefix>_lens_<eye>.png exists (the same picture with
what the floor's quad draws through the curved zone blue), its blue is left out of the red and the
magenta: there the app draws the images light makes through the zone, Godot none. A white line is
brighter than what is round it, not just beside a darker line (the gravity view's 1 g contour). With
--floor-only (the scene without the app's balls) only the floor is compared. With --fovea (the
pictures foveated, <prefix>.json's fovea: foveation.gd) the floor's lines only in the fovea, where
they are as sharp as without it: away from it they are softer and wider than green by design, and
tools/compare/fovea.py checks that nothing there moved. Some foveae hold only level lines: there
only up and down is measured, and fovea.py's comparison with the plain picture is what sees a
shift sideways. Exit status 1 on FAIL."""
import os, sys, json, numpy as np
from PIL import Image
from scipy import ndimage
pre = sys.argv[1]
floor_only = '--floor-only' in sys.argv[2:]
fovea = json.load(open(f'{pre}.json'))['fovea'] if '--fovea' in sys.argv[2:] else None
MIN_WHITE = 1000    # white line pixels to judge by (in the fovea: FOVEA_WHITE of its pixels)
FOVEA_WHITE = 0.005
REACH = 6           # px: how far the green is moved to find its middle
UNCOVERED = 0.01    # of the white pixels at most
MAX_ASIDE = 0.5     # px: right pictures are up to 0.37 off, and moved by a pixel from 0.63 on. Up and down all
                    # are a quarter off one way: Godot's lines lie 2 mm over the floor (check_scene.gd)
WHITE_SHARE = 0.2   # white pixels to green ones at least, in each tile with TILE_GREEN of these: 0.25 on is right
WHOLE_SHARE = 0.12  # and of the white clear of what is dark, in the whole picture
TILE = 80           # px
TILE_GREEN = 200
def img(m, eye): return np.asarray(Image.open(f'{pre}_{m}_{eye}.png').convert('RGB'), int)
def green(a): return (a[..., 1] - np.maximum(a[..., 0], a[..., 2])) > 80
def aside(white, green, axis):
    """How far white stands off the middle of the lines green, along the picture's axis (px): green
    moved step by step each way leaves more and more of it uncovered; halfway between where either
    way has left half of what that way can leave is the middle. Infinite if there is no telling."""
    left = lambda by: (white & ~np.roll(green, by, axis)).sum() / max(white.sum(), 1)
    ends = []
    for way in (-1, 1):
        u = [left(way * k) for k in range(REACH + 1)]
        ends.append(u)
    half = 0.5 * min(max(u) for u in ends)
    at = []
    for u in ends:
        k = next((k for k in range(1, REACH + 1) if u[k] >= half > u[k - 1]), None)
        if k is None:
            return np.inf
        at.append(k - (u[k] - half) / (u[k] - u[k - 1]))
    return (at[0] - at[1]) / 2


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
    clear = ~ndimage.binary_dilation(dark, iterations=3)
    bright = (gray - ndimage.grey_opening(gray, size=(7, 7))) > 10
    W = bright & clear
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
    axes = (0, 1) if fovea is None else (0,)
    off = max((aside(wl, G, axis) for axis in axes), key=abs)
    # and of the white moved by a pixel, the way it is noticed least
    moved = min((abs(aside(np.roll(W, by, axis) & dom, G, axis)) for axis in axes for by in (1, -1)))
    # the least white to green of the tiles, dark lines or no: black ones must not drop out of both sides
    tile = lambda a: np.add.reduceat(np.add.reduceat(a.astype(int), np.arange(0, a.shape[0], TILE), 0), np.arange(0, a.shape[1], TILE), 1)
    lines, white = tile(G & dom), tile(bright & G & dom)
    share = np.min(white[lines >= TILE_GREEN] / lines[lines >= TILE_GREEN], initial=1.0)
    # and over the whole picture: white enough clear of what is dark, and with the green 2 px off, the way it
    # is noticed least, some of it uncovered
    u2 = min(unc(np.roll(G, by, axis)) for axis in axes for by in (2, -2))
    ok &= (wl.sum() > max(MIN_WHITE, WHOLE_SHARE * (G & dom).sum()) and share > WHITE_SHARE
           and u0 < UNCOVERED < u2 and abs(off) <= MAX_ASIDE < moved)
    floor = (f'{eye}: floor white px checked {wl.sum()} (to the green {share:.2f} at least), uncovered {100*u0:.2f}%, {abs(off):.2f} px off the green '
             f'(moved by a pixel: {moved:.2f} px or more)')
    if floor_only:
        print(floor)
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
    line = f'{floor} | balls {nb}: green outside red {100*out:.2f}%, outline difference {bbd} px'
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
