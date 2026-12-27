"""Does curved.py fail an eye it must fail? Its own rays draw the pictures here, without a GPU: they
say nothing about the renderer (tools/test_stereo.sh does), only that a spoiled eye, a limit that
lets one through and an eye with nothing to check all end in the FAIL the suite reads."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

import curved

SIZE = 128


def scene(fovea):
    """In the throat looking along it into B, a ball and a cube before the eyes, these canted
    outward as a headset's (parallel ones see much the same sky)."""
    l, r = 1.0, 3.0
    frame = [[0, 0, -1, 0], [0, 0, 0, 1], [1, 0, 0, 0]]       # right, up, back: ahead is -l
    at = lambda dl, y, z: [float(np.sqrt(r * r - y * y - z * z)), y, z, l + dl]
    eyes = []
    for x, turn in ((-0.032, 0.1), (0.032, -0.1)):
        c, s = float(np.cos(turn)), float(np.sin(turn))
        eyes.append({'origin': [x, 0, 0], 'basis': [[c, 0, -s], [0, 1, 0], [s, 0, c]], 'frustum': [-1, 1, -1, 1]})
    return {'profile': [3.0, 5.0, 1.0], 'lift': 5.0, 'size': [SIZE, SIZE],
            'head': {'l': l, 'n': [1, 0, 0], 'frame': frame, 'pos': [0, 0, 0]}, 'eyes': eyes,
            'balls': [{'c': at(-1.0, 0.3, 0.3), 'r': 0.2}],
            'cubes': [{'c': at(-1.0, -0.3, -0.2), 'half': 0.15, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]}],
            'fovea': [SIZE / 2, SIZE / 2, 12.0, 0.05] * 2 if fovea else []}


def rings():
    """In the throat looking round it, a ball before the eyes, a ball and a cube on the throat's far side:
    light reaches those round the eyes every way, by each odd number of half turns, so their images
    are rings one in another, the farther the thinner."""
    data, l, r = scene(True), 1.0, 3.0
    data['head']['frame'] = [[1, 0, 0, 0], [0, 0, 0, 1], [0, 0, -1, 0]]
    data['balls'] = [{'c': [r * float(np.cos(0.4)), r * float(np.sin(0.4)), 0.0, l + 0.1], 'r': 0.2}, {'c': [-r, 0, 0, l - 1.5], 'r': 0.1}]
    data['cubes'][0].update(c=[-r, 0, 0, l + 1.5], half=0.08)
    return data


def draw(pre, data):
    """Both eyes' pictures as a right renderer draws them, whose bodies are all meshes."""
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    curved.load(data)
    y, x = (q.ravel().astype(float) for q in np.mgrid[:SIZE, :SIZE])
    for i, name in enumerate(('left', 'right')):
        back = curved.Backdrop(i)
        kind = curved.trace(back.l0, back.n0, curved.to_tangent(back.n0, curved.pixel_rays(data['eyes'][i], x, y), back.axes))[0]
        img = back.seen.reshape(-1, 3).round()
        img[kind == 1] = 255, 0, 0
        img[kind == 2] = 0, 255, 0
        Image.fromarray(img.reshape(SIZE, SIZE, 3).astype(np.uint8)).save(f'{pre}_app_{name}.png')


def shares(data):
    """The left eye's Backdrop and the share of each of its texels that balls and cubes cover, by 9 x 9 rays."""
    curved.load(data)
    back = curved.Backdrop(0)
    u = (np.arange(9) + 0.5) / 9 - 0.5
    dx, dy = (a.ravel()[:, None] for a in np.meshgrid(u, u))
    x, y = back.place(back.q[0] + dx, back.q[1] + dy)
    kind = curved.trace(back.l0, back.n0, curved.to_tangent(back.n0, curved.pixel_rays(back.eye, x.ravel(), y.ravel()), back.axes))[0]
    return back, *((kind.reshape(x.shape) == k).mean(0).reshape(back.px.shape) for k in (1, 2))


def draw_shares(pre, data, back, ball, cube):
    """That eye's picture with the bodies drawn by rays: a texel of foveation's texture takes a body's colour
    by its share. (The other's is as good as none: only the spoiled views take from it.)"""
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    ball, cube = ball.reshape(-1, 1), cube.reshape(-1, 1)
    texture = (1 - ball - cube) * back.col + ball * np.array([1.0, 0, 0]) + cube * np.array([0, 1.0, 0])
    img = curved.srgb(sum(w[..., None] * texture[at] for at, w in back.four)).round().astype(np.uint8)
    Image.fromarray(img).save(f'{pre}_app_left.png')
    Image.fromarray(255 - img).save(f'{pre}_app_right.png')


class Curved(unittest.TestCase):
    def judge(self, pre, eyes=('left', 'right')):
        """What the suite reads: the script's verdict on the files, one eye at a time."""
        out = []
        for eye in eyes:
            text = io.StringIO()
            with contextlib.redirect_stdout(text):
                curved.main([str(pre), eye])
            out.append(text.getvalue().splitlines())
        return [lines[-1] for lines in out], '\n'.join('\n'.join(lines) for lines in out)

    def test_right_and_spoiled_eyes(self):
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, scene(fovea))
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                # a spoiled right eye in the file: that eye fails, the left one does not, but where
                # the right one shows the left's view: that one cannot tell them apart
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                other = np.asarray(Image.open(f'{pre}_app_left.png')).astype(int)
                spoils = dict(curved.spoiled(img, other, curved.Backdrop(1)))
                self.assertGreaterEqual(len(spoils), 10)
                for name in ('black', "the other eye's", 'a pixel right', 'a pixel down'):
                    Image.fromarray(spoils[name].astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre)
                    self.assertEqual(verdicts, ['FAIL' if name == "the other eye's" else 'PASS', 'FAIL'], f'{name}: {text}')

    def test_bodies_by_their_shares(self):
        thin = lambda m: (m > 0) & (m < 0.4)
        changes = {
            'as they are': (lambda b, c: (b, c), 'PASS'),
            'thin rings lost': (lambda b, c: (np.where(thin(b), 0, b), np.where(thin(c), 0, c)), 'FAIL'),
            'thin rings solid': (lambda b, c: (np.where(thin(b), 1 - c, b), c), 'FAIL'),
            'balls for cubes': (lambda b, c: (c, b), 'FAIL'),
            'a faint stain where no body is': (lambda b, c: (np.where(b + c == 0, 0.1, b), c), 'FAIL'),
            'a texel off': (lambda b, c: (np.roll(b, 1, 1), np.roll(c, 1, 1)), 'FAIL'),
        }
        data = rings()
        back, *drawn = shares(data)
        # (every other pixel: the picture is small)
        with tempfile.TemporaryDirectory() as tmp, patch.object(curved, 'GRID', 2):
            for k, (name, (change, verdict)) in enumerate(changes.items()):
                with self.subTest(name):
                    draw_shares(Path(tmp, f's{k}'), data, back, *change(*drawn))
                    verdicts, text = self.judge(Path(tmp, f's{k}'), ('left',))
                    self.assertEqual(verdicts, [verdict], text)

    def test_a_moved_sliver_is_told_from_a_frayed_one(self):
        y, x = np.mgrid[0:120, 0:120]
        def sliver(dy, dx):       # a crescent 12 px thick at most, 100 px long
            return (np.hypot(y - 60 - dy, x + 20 - dx) < 80) & (np.hypot(y - 60 - dy, x + 40 - dx) > 88)
        traced = sliver(0, 0)
        middle = lambda m: np.argwhere(m).mean(0)
        for by in ((0.0, 0.7), (0.0, -0.8), (0.9, 0.0), (0.5, 0.6), (2.0, -1.0)):
            seen = sliver(*by)
            self.assertTrue(curved.moved(seen, traced, middle(seen) - middle(traced)), by)
        frayed = traced | sliver(0, 1) & (y < 40)
        by = middle(frayed) - middle(traced)
        self.assertGreater(np.hypot(*by), curved.MAX_OFFSET)
        self.assertFalse(curved.moved(frayed, traced, by))

    def test_a_blind_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            draw(pre, scene(False))
            for limit, value in (('MAX_WRONG', 1.0), ('MAX_COLOUR', 255), ('MAX_WRONG', 0.2)):
                with patch.object(curved, limit, value):
                    verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)
                self.assertIn('NOT NOTICED', text)

    def test_bodies_left_out_change_nothing(self):
        # trace() skips the bodies a ray's step is too far from. With SPARE 0 it tests every body at
        # every step.
        data = scene(False)
        curved.load(data)
        l, n, axes = curved.eye_of(data['eyes'][0])
        x, y = np.random.default_rng(1).uniform(0, SIZE, (2, 2000))
        rays = curved.to_tangent(n, curved.pixel_rays(data['eyes'][0], x, y), axes)
        for gap in (0, 1, 2):
            with self.subTest(gap=gap):
                got = curved.trace(l, n, rays, gap=gap)
                with patch.object(curved, 'SPARE', 0.0):
                    every = curved.trace(l, n, rays, gap=gap)
                self.assertTrue({1, 2} <= set(every[0]))
                np.testing.assert_array_equal(got[0], every[0])
                for a, b in zip(got[1:], every[1:]):
                    np.testing.assert_allclose(a, b, rtol=1e-9, atol=1e-9)

    def test_no_background_to_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            data = scene(False)
            data['balls'][0].update(c=[3.0, 0.0, 0.0, 0.5], r=0.45)       # a ball over nearly all the view
            draw(pre, data)
            verdicts, text = self.judge(pre)
            self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)


if __name__ == '__main__':
    unittest.main()
