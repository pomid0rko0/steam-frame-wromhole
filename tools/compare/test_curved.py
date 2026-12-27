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


def draw(pre, data):
    """Both eyes' pictures as a right renderer draws them, from in the throat: all by the texture."""
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    curved.load(data)
    for i, name in enumerate(('left', 'right')):
        view = curved.View(i)
        colour = view.colour.copy()
        colour[view.kind == 1] = 1, 0, 0
        colour[view.kind == 2] = 0, 1, 0
        save(pre, name, view.mix(colour))


def save(pre, name, img):
    Image.fromarray(np.round(img).astype(np.uint8)).save(f'{pre}_app_{name}.png')


def read(pre, name):
    return np.asarray(Image.open(f'{pre}_app_{name}.png')).astype(int)


class Curved(unittest.TestCase):
    def judge(self, pre):
        """What the suite reads: the script's verdict on the files, one eye at a time."""
        out = []
        for eye in ('left', 'right'):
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
                spoils = dict(curved.spoiled(read(pre, 'right'), read(pre, 'left'), curved.View(1)))
                self.assertGreaterEqual(len(spoils), 16)
                for name in ('a pixel right', 'its bodies a pixel down') if fovea else ('black', "the other eye's", 'without its bodies'):
                    save(pre, 'right', spoils[name])
                    verdicts, text = self.judge(pre)
                    self.assertEqual(verdicts, ['PASS', 'FAIL'], f'{name}: {text}')
                # both eyes shown the left one's view: not even that one passes, as it cannot tell them apart
                save(pre, 'right', read(pre, 'left'))
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)
                self.assertIn('NOT NOTICED', text)

    def test_one_wrong_pixel_of_a_body_fails(self):
        """A pixel too many beside a body, one too few in it, one of the body behind."""
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            draw(pre, scene(False))
            right = read(pre, 'left')
            ball = curved.body_masks(right)[0]
            y, x = np.argwhere(ball)[len(np.argwhere(ball)) // 2]
            edge = x + int(np.argmin(ball[y, x:]))
            sky = right[0, 0]
            for name, at, colour in (('beside', edge + 1, (255, 0, 0)), ('in it', x, sky), ('behind', x, (0, 255, 0))):
                img = right.copy()
                img[y, at] = colour
                save(pre, 'left', img)
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['FAIL', 'PASS'], f'{name}: {text}')
                self.assertIn('1 from any within', text)

    def test_a_body_a_fifth_of_a_pixel_off_fails(self):
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp:
                pre, moved = Path(tmp) / 'crv', scene(fovea)
                c = moved['balls'][0]['c']                     # a metre off: a pixel is 2 / SIZE of it wide
                c[2] += 0.2 * 2 / SIZE
                c[0] = float(np.sqrt(9.0 - c[1] ** 2 - c[2] ** 2))
                draw(pre, moved)
                pre.with_name(pre.name + '.json').write_text(json.dumps(scene(fovea)))
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)

    def test_a_blind_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            draw(pre, scene(False))
            for limit, value in (('MAX_WRONG', 1.0), ('MAX_COLOUR', 255), ('MAX_WRONG', 0.5), ('HAIR', 1.5)):
                with patch.object(curved, limit, value):
                    verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)
                self.assertIn('NOT NOTICED', text)

    def test_no_background_to_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            data = scene(False)
            data['balls'][0].update(c=[3.0, 0.0, 0.0, 0.5], r=0.45)       # a ball over nearly all the view
            draw(pre, data)
            verdicts, text = self.judge(pre)
            self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)

    def test_bodies_left_out_change_nothing(self):
        # trace() skips the bodies a ray's step is too far from. With SPARE 0 it tests every body at
        # every step.
        data = scene(False)
        curved.load(data)
        l, n, axes = curved.eye_of(data['eyes'][0])
        x, y = np.random.default_rng(1).uniform(0, SIZE, (2, 2000))
        rays = curved.to_tangent(n, curved.pixel_rays(data['eyes'][0], x, y), axes)
        for bodies in ((1, 2), (1,), (2,)):
            with self.subTest(bodies=bodies):
                got = curved.trace(l, n, rays, bodies=bodies)
                with patch.object(curved, 'SPARE', 0.0):
                    every = curved.trace(l, n, rays, bodies=bodies)
                self.assertTrue(set(bodies) <= set(every[0]))
                np.testing.assert_array_equal(got[0], every[0])
                for a, b in zip(got[1:], every[1:]):
                    np.testing.assert_allclose(a, b, rtol=1e-9, atol=1e-9)


if __name__ == '__main__':
    unittest.main()
