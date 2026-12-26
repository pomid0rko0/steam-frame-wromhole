"""Per-eye comparison of red silhouettes, balls, cubes or beams: union IoU and per-object centroid
offsets. Arguments: the image prefix (<prefix>_app_left.png, <prefix>_mesh_left.png, ...), and
how many objects at least (MIN_CHECKED by default). PASS: in each eye at least that many objects
lie wholly in the picture (a turned head can lose one or two past its edge), each of them has its
app's silhouette's centre within MAX_OFFSET px of Godot's, and the union IoU is at least MIN_IOU
(no object of the app's where Godot drew none). Where <prefix>_lens_<eye>.png exists (the app's picture with what the
floor's quad draws through the curved zone blue, multiview_hmd.gd's mode "lens"), its blue pixels
are left out of both: there the app draws the images light makes through the zone, Godot none.
Exit status 1 on FAIL, also when both eyes got the same picture."""
import os, sys, numpy as np
from PIL import Image
from scipy import ndimage
def mask(p):
    a = np.asarray(Image.open(p).convert('RGB'), int)
    return (a[..., 0] - np.maximum(a[..., 1], a[..., 2])) > 60
MIN_CHECKED = int(sys.argv[2]) if len(sys.argv) > 2 else 3
MIN_IOU = 0.99
MAX_OFFSET = 0.5
worst = 0.0
ok = True
if np.array_equal(*(np.asarray(Image.open(f'{sys.argv[1]}_app_{eye}.png')) for eye in ('left', 'right'))):
    print('both eyes got the same picture')
    ok = False
for eye in ('left', 'right'):
    A = mask(f'{sys.argv[1]}_app_{eye}.png'); B = mask(f'{sys.argv[1]}_mesh_{eye}.png')
    lens_png = f'{sys.argv[1]}_lens_{eye}.png'
    if os.path.exists(lens_png):
        L = np.asarray(Image.open(lens_png).convert('RGB'), int)
        lens = (L[..., 2] > 128) & (L[..., 0] < 64)
        A &= ~lens; B &= ~lens
    iou = (A & B).sum() / max((A | B).sum(), 1)
    lb, nb = ndimage.label(B)
    print(f'{eye}: union IoU {iou:.4f}, mesh blobs {nb}')
    checked = 0
    for k in range(1, nb + 1):
        mb = lb == k
        ys, xs = np.nonzero(mb)
        if xs.min() == 0 or ys.min() == 0 or xs.max() == B.shape[1] - 1 or ys.max() == B.shape[0] - 1:
            print('   blob at edge, skipped'); continue
        # the app blob is whatever app pixels lie in this blob's neighbourhood
        near = ndimage.binary_dilation(mb, iterations=25) & A
        if near.sum() == 0:
            print(f'   mesh blob ({xs.mean():.1f},{ys.mean():.1f}) n={mb.sum()}: NO app blob'); worst = 1e9; continue
        ry, rx = np.nonzero(near)
        d = np.hypot(rx.mean() - xs.mean(), ry.mean() - ys.mean())
        worst = max(worst, d)
        checked += 1
        print(f'   mesh ({xs.mean():7.2f},{ys.mean():7.2f}) n={mb.sum():6d} | app ({rx.mean():7.2f},{ry.mean():7.2f}) n={near.sum():6d} | offset {d:.2f} px')
    if checked < MIN_CHECKED or iou < MIN_IOU:
        print(f'   {checked} objects checked (at least {MIN_CHECKED}), union IoU {iou:.4f} (at least {MIN_IOU})')
        ok = False
print(f'worst centroid offset {worst:.2f} px')
ok &= worst < MAX_OFFSET
print('PASS' if ok else 'FAIL')
sys.exit(not ok)
