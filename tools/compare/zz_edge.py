"""Trial, not for main: a cube's dark edges along its outline against the mean of 8 x 8 rays of each pixel.   zz_edge.py prefix left|right"""
import json
import sys

import numpy as np
from PIL import Image
from scipy import ndimage

import curved


def main(pre, eye):
    with open(pre + '.json') as f:
        curved.load(json.load(f))
    side = ('left', 'right').index(eye)
    back = curved.Backdrop(side)
    img = back.settled(np.asarray(Image.open(f'{pre}_app_{eye}.png').convert('RGB'), int))
    b = curved.Bodies(back)
    balls = len(curved.BALLS)
    at = (np.arange(8) + 0.5) / 8 - 0.5
    dx, dy = (q.ravel() for q in np.meshgrid(at, at))
    for cube in range(len(curved.CUBES)):
        here = b.known & (b.body == balls + cube)
        if here.sum() < 300:
            continue
        # the outline: pixels of the cube's largest image next to one that is not
        lab, _ = ndimage.label(here)
        here = lab == np.argmax(np.bincount(lab.ravel())[1:]) + 1
        rim = here & ~ndimage.binary_erosion(here, np.ones((3, 3)), border_value=1)
        y, x = np.nonzero(rim)
        T = curved.to_tangent(back.n0, curved.pixel_rays(curved.D['eyes'][side], (x[:, None] + dx).ravel(), (y[:, None] + dy).ravel()), back.axes)
        got = {}
        curved.trace(back.l0, back.n0, T, more=got)
        on = np.flatnonzero(got['body'] == balls + cube)
        light, face = np.zeros((len(T), 3)), np.full(len(T), -1)
        colour, face[on], edge = curved.lit(got['body'][on], got['met'][on])
        light[on] = colour * np.where(edge < 0.04, 0.45, 1.0)[:, None]
        light, face = light.reshape(len(x), -1, 3), face.reshape(len(x), -1)
        whole = (face == face[:, :1]).all(1) & (face[:, 0] >= 0)
        if whole.sum() < 20:
            continue
        must, shown = curved.srgb(light[whole].mean(1)), img[y[whole], x[whole]]
        k = int(np.argmax(must.sum(0)))
        off = shown[:, k] - must[:, k]
        ratio = curved.linear(shown[:, k] / 255).sum() / curved.linear(must[:, k] / 255).sum()
        zoned = bool(curved.ZONED[balls + cube])
        print(f'{pre.split("/")[-1]} {eye}: cube {cube} ({"in" if zoned else "out of"} the zone, {int(here.sum())} px): {int(whole.sum())} px of its outline whole on one face, '
              f'{int((np.abs(off) > 3).sum())} more than 3 of 255 off, {int((np.abs(off) > 10).sum())} more than 10, the lightest by {off.max():.0f}, the darkest by {off.min():.0f}; their light {100 * (ratio - 1):+.1f} %')


main(*sys.argv[1:])
