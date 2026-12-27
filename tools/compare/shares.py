"""Bodies' thin images where foveation's texels are coarse (tests/curved_check.gd with eye: the headset's
own pixels and frustum, one colour behind everything, the head turned by a fraction of a pixel from
picture to picture): is a ring thinner than a texel drawn whole, and does it stay so as the head turns?
curved.py holds each texel to the rays the game itself looks along; a ring that those rays miss in
every other texel is a row of dots there and passes. Here a texel is held to what is in it: the share
of it that bodies cover, by many of curved.py's rays all over it (Eye.true). The picture's own
share: bodies have no blue (curved_check.gd's colours), so a pixel lacks as much of the background's
blue as they cover of it, whatever their light. The sun is looked at in the same way, by its white: the
throat repeats it too, and a white line that breaks up into dots flickers the most of all. The background
is one colour, or this could not be told: next to the photon sphere the rays of one texel end all over both
universes, and any light there could be a body missed or the floor in another place.
What counts is what the wearer sees of the difference. The eye's threshold of contrast at f cycles a degree, e
degrees from where it looks, is CT0 exp(ALPHA f (e + E2) / E2) (Geisler, Perry 1998, «A real-time foveated
multiresolution system for low-bandwidth video communication»): it looks through a blur with that
fall, past which CT0 is just visible. So the difference goes through it (Eye.sees), a body taken for a
black one, a contrast of 1 to what is behind it, whatever its colour here; the sun has its own.
How much of it may be left: what the same eye sees at the same place without foveation. There a pixel is all of a
body or none, so a body's edge along the pixels' rows stands up to half a pixel off its place. Where not even that
is visible, CT0.
Checks per eye, wherever a texel is wider than a pixel and no mesh is over it:
  each picture: nowhere more than that off its texels' true shares;
  each two pictures one after another: nowhere in the world does the difference change by more: that would
    flicker though the scene stands still. (How a ring's light passes from texel to texel is in the true shares
    too, and does not count.)
  the check itself: one ray a texel, each texel all of a body or none by its middle ray, must fail each of these, or the
    view has nothing to tell a torn ring by, and the eye fails.
   python3 tools/compare/shares.py prefix [left|right]   (prefix_K.json, prefix_K_app_left.png, _right.png for K = 0, 1..)
With CURVED_DIFF=1 in the environment it also writes prefix_K_shares_left.png, _right.png: the picture
dimmed, redder where it shows too much of a body, bluer where too little."""
import json, os, sys
import numpy as np
from PIL import Image
from scipy import fft, ndimage

import curved

ALPHA, E2, CT0 = 0.106, 2.3, 1 / 64
# what is looked at: the light it is told from what is behind it by, of red, green and blue, and how much of it it has.
# curved_check.gd's bodies are red or green, of any brightness; the sun is white: by all its brightness
THINGS = {'bodies': ((0.0, 0.0, 1.0), 0.0), 'the sun': ((0.2126, 0.7152, 0.0722), 1.0)}
RAYS = 34               # a texel
GOLDEN = 0.6180339887498949
ODD = 0.1               # of a pixel's colour: a texel whose pixels are so far off its middle ray's answer is looked at too
BLURS = 14              # of the picture, between which each place's own is found
STEPS = 2               # curved.py's steps in one here, a third less time: a chord strays a millimetre or two from the path, and
                        # the shares by 0.006


def light(img):
    """The light of the picture's 0 to 255."""
    v = img / 255.0
    return np.where(v <= 0.04045, v / 12.92, ((v + 0.055) / 1.055) ** 2.4)


def load(scene):
    curved.load(scene)
    curved.step, curved.step_cyl = STEPS * curved.step, STEPS * curved.step_cyl


def meets(thing, kind, l, n):
    """How much of the thing the rays that end so (curved.trace) meet."""
    if thing == 'bodies':
        return (curved.shows(kind) > 0) * 1.0
    # look_sky's disc
    d = curved.chart(l, n)
    cos = np.sum(d * np.where((l > 0)[:, None], curved.LOOK['SUN_A'], curved.LOOK['SUN_B']), -1)
    return (kind == 0) * curved.smoothstep(curved.LOOK['SUN_COS'] - 4e-5, curved.LOOK['SUN_COS'] + 4e-5, cos)


def grown(texels):
    """These texels (a mask, by rows) and those round them."""
    return ndimage.binary_dilation(texels, np.ones((3, 3)))


class Eye(curved.Texture):
    """The texels of an eye's picture, for each of the THINGS: middle, how much of it (0 or 1, but in the sun's soft rim) each one's
    middle ray meets; behind, the light of the background by THINGS."""

    def __init__(self, side_i):
        super().__init__(side_i)
        size = self.px.size
        self.used = np.zeros(size, bool)
        self.used[self.texels()] = True
        kind, l, n = np.full(size, -1), np.ones(size), np.zeros((size, 3))
        at = np.flatnonzero(self.used)
        kind[at], l[at], n[at], _ = curved.trace(self.l0, self.n0, self.rays(self.px.ravel()[at], self.py.ravel()[at]), behind=True)
        self.middle = {thing: meets(thing, kind, l, n) for thing in THINGS}
        self.behind = {thing: np.dot(curved.D['back'], of) for thing, (of, _) in THINGS.items()}
        x, y = (q.ravel().astype(float) for q in np.meshgrid(np.arange(curved.W), np.arange(curved.H)))
        self.mesh = grown(self.straight_kind(x, y).reshape(curved.H, curved.W) > 0)

    def light(self, thing, share):
        """The pixels' light if the thing covers this share of the texels."""
        return self.behind[thing] + self.share(share) * (THINGS[thing][1] - self.behind[thing])

    def more(self, thing, light, than):
        """How much more of each pixel the thing covers in one picture (its light) than in another, times its contrast
        to what is behind it: 1 for a body, which has nothing of its light."""
        return (light - than) * (1 if THINGS[thing][1] else -1) / self.behind[thing]

    def true(self, thing, light=None, chance=0):
        """The share of each texel that the thing covers, and the texels an edge of its images may be in, outside the
        sharp part of the picture. light: the picture's, by THINGS, to look also where it is not as the texels' middle
        rays make it."""
        shape = self.px.shape
        share, looked, coarse = self.middle[thing].astype(float), np.zeros(self.px.size, bool), self.along.ravel() > 1
        # the texels beside another answer, or under a pixel of another colour than their middle rays make; then
        # along every image from one to the next
        near = share.reshape(shape)
        look = (grown(near > 0) & grown(near < 1)).ravel()
        if light is not None:
            other = np.abs(self.more(thing, light, self.light(thing, share))) > ODD
            for i, w in self.four:
                look[i[other & (w > ODD)]] = True
        spread = np.random.default_rng(chance)
        while True:
            at = np.flatnonzero(look & self.used & coarse & ~looked)
            if len(at) == 0:
                break
            share[at] = self.shares(thing, at, spread)
            looked[at] = True
            look |= grown((looked & (share > 0) & (share < 1)).reshape(shape)).ravel()
        return share, looked

    def off(self, img, chance=0):
        """For each of the THINGS, by how much the picture (its light) shows more of it than its true shares, and by how much
        one ray a texel would: each pixel by its edges, outside the sharp part of the picture."""
        light = {thing: img @ of for thing, (of, _) in THINGS.items()}
        true = {'bodies': self.true('bodies', light['bodies'], chance)}
        # (a body is not of the background's light either, and no place to look for the sun)
        body = self.share((true['bodies'][0] > 0) | (self.middle['bodies'] > 0)) > 0
        true['the sun'] = self.true('the sun', np.where(body, np.nan, light['the sun']), chance)
        out, self.where = {}, {}
        for thing, (share, looked) in true.items():
            where = (self.share(looked) > 0) & (self.share(self.along.ravel() <= 1) == 0) & ~self.mesh
            # a pixel with both has neither's colour
            for other in set(true) - {thing}:
                where &= self.share((true[other][0] > 0) | (self.middle[other] > 0)) == 0
            self.where[thing] = where
            out[thing] = [where * self.more(thing, drawn, self.light(thing, share)) for drawn in (light[thing], self.light(thing, self.middle[thing]))]
        return out

    def shares(self, thing, texels, spread):
        """The share of each of these texels that the thing covers, by RAYS rays over it. Images far round the throat are rings
        about the eye's axis, several in a texel near the photon sphere: so the rays part the texel into strips of one area
        across the rings, one ray in each, somewhere along it. (As many spread evenly over the texel both ways
        stray several times as far there: more than a picture may be off.)"""
        qx, qy = (q.ravel()[texels] for q in self.q)
        angle = lambda dx, dy: np.arccos(np.clip(self.rays(*self.place(qx + dx, qy + dy))[:, 0], -1.0, 1.0))
        gx, gy = angle(0.5, 0.0) - angle(-0.5, 0.0), angle(0.0, 0.5) - angle(0.0, -0.5)
        turned = np.abs(gy) > np.abs(gx)
        a, b = (np.where(np.abs(q) < 1e-12, 1e-12, q)[:, None] for q in (np.where(turned, gy, gx), np.where(turned, gx, gy)))
        # of a point (x, y) anywhere in the texel, |a| x + |b| y has a trapezoid's density: its place for a share u of the area
        u = (spread.random((len(texels), 1)) + np.arange(RAYS)) / RAYS
        A, B = np.abs(a), np.abs(b)
        low = np.minimum(u, 1 - u)
        across = np.where(low < B / (2 * A), np.sqrt(2 * A * B * low) - (A + B) / 2, A * (low - 0.5)) * np.where(u < 0.5, 1, -1)
        # and along the strip there
        lo, hi = np.maximum(-0.5, (across - A / 2) / B), np.minimum(0.5, (across + A / 2) / B)
        y = lo + (hi - lo) * ((spread.random((len(texels), 1)) + np.arange(RAYS) * GOLDEN) % 1)
        x = (across - B * y) / A
        x, y = x * np.sign(a), y * np.sign(b)
        px, py = self.place(qx[:, None] + np.where(turned[:, None], y, x), qy[:, None] + np.where(turned[:, None], x, y))
        kind, l, n, _ = curved.trace(self.l0, self.n0, self.rays(px.ravel(), py.ravel()), behind=True)
        return meets(thing, kind, l, n).reshape(px.shape).mean(1)

    def blurs(self):
        """How fast the eye's sight falls with frequency at each pixel (the log of its fall over a cycle a pixel), and the row of
        falls the blurs are worked out for, between two of which each pixel's is."""
        lt, rt, bt, tp = self.e['frustum']
        x, y = np.meshgrid(lt + (rt - lt) * (np.arange(curved.W) + 0.5) / curved.W, tp - (tp - bt) * (np.arange(curved.H) + 0.5) / curved.H)
        gx, gy = lt + (rt - lt) * self.g[0] / curved.W, tp - (tp - bt) * self.g[1] / curved.H
        n = np.sqrt(1 + x * x + y * y)
        e = np.degrees(np.arccos(np.clip((1 + x * gx + y * gy) / n / np.sqrt(1 + gx * gx + gy * gy), -1, 1)))
        degree = curved.W / (rt - lt) * n ** 1.5 * np.pi / 180       # pixels: the mean of along and across the way from the axis
        fall = np.log(ALPHA * (e + E2) / E2 * degree)
        return fall, np.linspace(fall.min(), fall.max(), BLURS)

    def sees(self, off):
        """The difference (of the pixels' cover) as the eye sees it, by the most it may be (over 1: too much)."""
        fall, row = self.blurs()
        f = np.hypot(np.fft.fftfreq(curved.H)[:, None], np.fft.rfftfreq(curved.W))
        waves = fft.rfft2(off.astype(np.float32))
        out = np.zeros(off.shape, np.float32)
        for v in row:
            near = np.maximum(1 - np.abs(fall - v) / (row[1] - row[0]), 0)
            out += near * fft.irfft2(waves * np.exp(-np.exp(v) * f).astype(np.float32), off.shape)
        # half a pixel along a straight line through this blur, k / (2 pi) (r^2 + k^2)^(-3/2) for a fall of 2 pi k
        edge = np.arctan(np.pi / np.exp(fall)) / np.pi
        return out / np.maximum(edge, CT0)

    def was(self, before, seen):
        """What eye before saw at the places of the world this eye's pixels show."""
        lt, rt, bt, tp = self.e['frustum']
        x, y = (q.ravel().astype(float) for q in np.meshgrid(np.arange(curved.W), np.arange(curved.H)))
        d = curved.pixel_rays(self.e, x, y) @ np.array(self.e['basis']) @ np.linalg.inv(np.array(before.e['basis']))
        px = (d[:, 0] / -d[:, 2] - lt) / (rt - lt) * curved.W - 0.5
        py = (tp - d[:, 1] / -d[:, 2]) / (tp - bt) * curved.H - 0.5
        return ndimage.map_coordinates(seen, [py, px], order=1, mode='nearest').reshape(seen.shape)


def check_eye(pre, side_i, name):
    looks = []              # what is looked at, the thing's pixels in it, by how much it is off, and with one ray a texel
    before, k = None, 0
    while os.path.exists(f'{pre}_{k}.json'):
        at = f'{pre}_{k}'
        with open(at + '.json') as f:
            load(json.load(f))
        img = np.asarray(Image.open(f'{at}_app_{name}.png').convert('RGB'), int)
        eye = Eye(side_i)
        off = {thing: [eye.sees(q) for q in both] for thing, both in eye.off(light(img)).items()}
        looks.append((f'picture {k}', eye.where, off))
        if before:
            looks.append((f'the turn to picture {k}', eye.where, {
                thing: [now - eye.was(before[0], was) for now, was in zip(off[thing], before[1][thing])] for thing in off}))
        if os.environ.get('CURVED_DIFF'):
            seen = sum(both[0] for both in off.values())
            out = 0.35 * img + 40 * np.stack([np.clip(seen, 0, 5), np.zeros_like(seen), np.clip(-seen, 0, 5)], -1)
            Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).save(f'{at}_shares_{name}.png')
        before, k = (eye, off), k + 1
    ok = k > 1
    if not ok:
        print(f'{name}: {k} pictures, no turn to look at')
    for what, where, offs in looks:
        noticed = False
        for thing, both in offs.items():
            if where[thing].any():
                off, one = np.abs(both)
                ok &= off.max() <= 1
                noticed |= one.max() > 1
                y, x = np.unravel_index(off.argmax(), off.shape)
                print(f'{name}, {what}, {thing}: off by {off[y, x]:.2f} of what it may be, at ({x}, {y}), by more than it may on '
                      f'{(off > 1).sum()} px, {where[thing].sum()} looked at; one ray a texel: {one.max():.1f}, {(one > 1).sum()} px')
        if not noticed:
            print(f'{name}, {what}: NOT NOTICED: one ray a texel')
            ok = False
    return ok


def main(args):
    eyes = args[1:2] or ['left', 'right']
    results = [check_eye(args[0], i, name) for i, name in enumerate(('left', 'right')) if name in eyes]
    print('PASS' if results and all(results) else 'FAIL')


if __name__ == '__main__':
    main(sys.argv[1:])
