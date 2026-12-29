"""Does foveation leave every pixel where it is? For each pair of prefixes a:b (b foveated, a the
same without), each eye:
- the fovea: <dir>/<b>_app_<eye>.png against <dir>/<a>_app_<eye>.png at the pixels whose centres
  are nearer than r0 - MARGIN to the pixel g the eye looks at, both from <dir>/<b>.json's
  fovea (Foveation.fovea: g's x, y, r0 and m per eye, x from the left, y from the top row as the images
  are saved). There a pixel takes the centre of a texel worked out at its own centre (docs/geometry.md,
  «Фовеация»), so only the GPU's rounding tells them apart: the largest difference of any colour channel,
  in 1/255, and how many pixels differ by more than ROUNDING. Passes when those are fewer than
  MAX_SHARE of the fovea's pixels (a pixel right on a sharp edge, the sky's against what the curved
  zone shows, may fall either way).
- away from it: the floor there is softer, not another colour. Every whole BLOCK of pixels has the
  mean colour of the plain picture's within BLOCK_LIMIT (thin white lines differ most), and more
  than SOFTER of the pixels do differ: foveation is on.
- everywhere, for a pair a:b:probe, <dir>/<b>_probe_<eye>.png (tests/multiview_check.gd's mode probe: blue
  where the floor's quad draws, red by how far from its own place each pixel took its colour, 0.5 px
  full, linear and stored as sRGB): away from the fovea the floor is softer by design, but a pixel
  must take what was worked out where it is, or the eyes' pictures would part. Passes when no
  pixel is off by more than PROBE_LIMIT px or PROBE_SHARE of its texel (the larger: the filter on a
  curved grid of texels errs by a share of the texel), over enough of the picture.
- for a pair a:b:zones, <dir>/<b>_zones_<eye>.png (the mode zones, the menu's «зоны фовеации»): away from
  the fovea the background is the foveated picture's tinted by its texel's size, over more than TINTED
  of the picture there, and in the fovea nothing changes.
   python3 tools/compare/fovea.py dir a:b[:probe|:zones] ...     (in the flake: nix develop -c)
Exit status 1 on FAIL."""
import sys, os, json
import numpy as np
from PIL import Image

ROUNDING = 1
MAX_SHARE = 5e-4
MARGIN = 2
PROBE_LIMIT = 0.1
PROBE_SHARE = 0.01
BLOCK = 32
BLOCK_LIMIT = 32    # of 255: 22 at most in the suite's pictures, on a floor of 100 to 200
SOFTER = 0.01       # 9% and more there
TINTS = [(0.1, 0.8, 0.2), (0.95, 0.85, 0.1), (1.0, 0.45, 0.05), (0.9, 0.05, 0.05)]   # foveation.gdshaderinc, fov_tint
TINT_FROM = np.array([2.0, 3.0, 4.0])
TINT_ROUNDING = 3
TINTED = 0.8        # the rest are bodies seen straight, which the zones leave alone


def linear(c):
    c = c / 255.0
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def srgb(c):
    return 255.0 * np.where(c <= 0.0031308, 12.92 * c, 1.055 * np.maximum(c, 0.0) ** (1 / 2.4) - 0.055)


d = sys.argv[1]
ok = True
n = 0
for pair in sys.argv[2:]:
    a, b, *probed = pair.split(':')
    fovea = json.load(open(os.path.join(d, b + '.json')))['fovea']
    for i, eye in enumerate(('left', 'right')):
        A = np.asarray(Image.open(os.path.join(d, f'{a}_app_{eye}.png')).convert('RGB'), int)
        B = np.asarray(Image.open(os.path.join(d, f'{b}_app_{eye}.png')).convert('RGB'), int)
        gx, gy, r0, m = fovea[4 * i:4 * i + 4]
        ys, xs = np.mgrid[0:A.shape[0], 0:A.shape[1]] + 0.5
        r = np.hypot(xs - gx, ys - gy)
        inside = r < r0 - MARGIN
        diff = np.abs(A - B).max(axis=2)[inside]
        big = int((diff > ROUNDING).sum())
        n += 1
        line = (f'{b} {eye}: fovea at ({gx:.0f}, {gy:.0f}), r0 {r0:.0f} px, {inside.sum()} px; '
                f'max {diff.max() if diff.size else 0}/255, {big} off by more than {ROUNDING}')
        ok &= inside.sum() > 1000 and big <= MAX_SHARE * inside.sum()
        away = r > r0
        softer = (np.abs(A - B).max(axis=2)[away] > ROUNDING).mean()
        h, w = (n // BLOCK * BLOCK for n in r.shape)
        def means(X): return X[:h, :w].reshape(h // BLOCK, BLOCK, w // BLOCK, BLOCK, -1).mean(axis=(1, 3))
        off = np.abs(means(A) - means(B)).max(axis=2)[means(away)[..., 0] == 1]
        line += f' | away: {100 * softer:.1f}% differ, {off.size} blocks off by up to {off.max():.0f}/255'
        ok &= softer > SOFTER and off.max() < BLOCK_LIMIT
        if probed == ['zones']:
            Z = np.asarray(Image.open(os.path.join(d, f'{b}_zones_{eye}.png')).convert('RGB'), int)
            texel = np.sqrt(1 + (m * np.maximum(r - r0, 0)) ** 2)
            tint = np.array(TINTS)[np.digitize(texel, TINT_FROM)]
            want = srgb(0.65 * linear(B) + 0.35 * tint)
            # a texel is of one colour of tint: the filter mixes two only next to a border of theirs
            sure = away & (r > r0 + 2) & (np.abs(texel[..., None] - TINT_FROM).min(axis=2) > 0.1 * texel)
            tinted = (np.abs(Z - want).max(axis=2)[sure] <= TINT_ROUNDING).mean()
            plain = int((np.abs(Z - B).max(axis=2)[inside] > ROUNDING).sum())
            line += f' | zones: {100 * tinted:.1f}% of {sure.sum()} px tinted as they should be, {plain} tinted in the fovea'
            ok &= tinted > TINTED and plain == 0
        elif probed:
            P = np.asarray(Image.open(os.path.join(d, f'{b}_{probed[0]}_{eye}.png')).convert('RGB'), float) / 255.0
            floor = (P[..., 2] > 0.5) & (P[..., 1] < 0.2)
            lin = np.where(P[..., 0] <= 0.04045, P[..., 0] / 12.92, ((P[..., 0] + 0.055) / 1.055) ** 2.4)
            err = 0.5 * lin[floor]
            texel = np.where(r > r0, np.sqrt(1 + (m * (r - r0)) ** 2), 1.0)[floor]
            limit = np.maximum(PROBE_LIMIT, PROBE_SHARE * texel)
            far = floor & ~inside
            line += (f' | probe: {floor.sum()} px ({far.sum()} out of the fovea, texels up to {texel.max():.1f} px), '
                     f'off by up to {err.max() if err.size else 0:.3f} px, {int((err > limit).sum())} over the limit')
            ok &= far.sum() > 0.3 * P.shape[0] * P.shape[1] and err.size > 0 and (err <= limit).all()
        print(line)
print(f'{n} pictures compared')
ok &= n > 0
print('PASS' if ok else 'FAIL')
sys.exit(not ok)
