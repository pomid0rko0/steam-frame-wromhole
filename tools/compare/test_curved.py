"""Do curved.py and view.py fail an eye they must fail? Their own rays draw the pictures here, without a GPU: they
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
import view

SIZE = 128


def scene(fovea):
    """In the throat looking along it into B, a ball and a cube before the eyes, each hiding a part
    of one of the other kind; the eyes canted outward as a headset's (parallel ones see much the
    same sky)."""
    l, r = 1.0, 3.0
    frame = [[0, 0, -1, 0], [0, 0, 0, 1], [1, 0, 0, 0]]       # right, up, back: ahead is -l
    at = lambda dl, y, z: [float(np.sqrt(r * r - y * y - z * z)), y, z, l + dl]
    eyes = []
    for x, turn in ((-0.032, 0.1), (0.032, -0.1)):
        c, s = float(np.cos(turn)), float(np.sin(turn))
        eyes.append({'origin': [x, 0, 0], 'basis': [[c, 0, -s], [0, 1, 0], [s, 0, c]], 'frustum': [-1, 1, -1, 1]})
    return {'profile': [3.0, 5.0, 1.0], 'lift': 5.0, 'size': [SIZE, SIZE],
            'head': {'l': l, 'n': [1, 0, 0], 'frame': frame, 'pos': [0, 0, 0]}, 'eyes': eyes,
            'balls': [{'c': at(-1.0, 0.35, 0.3), 'r': 0.25}, {'c': at(-1.6, -0.6, -0.75), 'r': 0.3}],
            'cubes': [{'c': at(-1.0, -0.35, -0.3), 'half': 0.2, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]},
                      {'c': at(-1.6, 0.6, 0.75), 'half': 0.25, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]}],
            'fovea': [SIZE / 2, SIZE / 2, 12.0, 0.05] * 2 if fovea else []}


def draw(pre, data, texture=False):
    """Both eyes' pictures as a right renderer draws them, whose bodies are all meshes, or all in
    foveation's texture."""
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    curved.load(data)
    y, x = (q.ravel().astype(float) for q in np.mgrid[:SIZE, :SIZE])
    for i, name in enumerate(('left', 'right')):
        back = curved.Backdrop(i)
        kind = curved.trace(back.l0, back.n0, curved.to_tangent(back.n0, curved.pixel_rays(data['eyes'][i], x, y), back.axes))[0]
        img = back.seen.reshape(-1, 3).round()
        img[kind == 1] = 255, 0, 0
        img[kind == 2] = 0, 255, 0
        if texture:
            front = back.meets(np.arange(back.px.size))
            colour = back.colour.copy()
            colour[front == 1] = 4, 0, 0
            colour[front == 2] = 0, 4, 0
            img = back.mix(colour).round()
        Image.fromarray(img.reshape(SIZE, SIZE, 3).astype(np.uint8)).save(f'{pre}_app_{name}.png')


def gravity_shown(data):
    """The same place with a strip of a field line round the throat's end out in B, broad enough for so
    small a picture, a ball further out, and a beam."""
    steps, corners, strip = 5, 18, []
    colour = []
    for k in range(corners):
        i, side = min(k // 2, steps), 1 - 2 * (k % 2)
        beta = -0.8 + 0.6 * i
        strip += [-6.5 + 0.4 * side, float(np.cos(beta)), float(np.sin(beta)), 0.0]
        across = [0.1 + side * 0.1, 0.1 - side * 0.1]
        colour += [0.5, 0.1, 0.6, 0.0, *across, 1.0, 0.0, *across, 0.0, 0.0]
    points = [[3.0 * float(np.cos(0.1 + 0.02 * k)), -0.3, 3.0 * float(np.sin(-0.1 - 0.02 * k)), 0.5 - 0.25 * k] for k in range(8)]
    data['balls'], data['cubes'] = [], []
    data['view'] = {'beta': 10.0, 'statics': [[-7.0, 1.0, 1.0, 0.0], [1, 0, 0, 2.5], [0, 1, 0, 0], [0.3, 0.4, 0.5, 0]], 'statics_a': 0,
                    'lines': {'vertices': strip, 'data': colour, 'steps': steps, 'arrows': 2, 'images': 6, 'rim': 0.02},
                    'beam': {'points': points, 'radii': [0.02] * len(points)}}
    return data


def draw_view(pre, data):
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    curved.load(data)
    for i, name in enumerate(('left', 'right')):
        e = view.Expected(i)
        img = np.where(e.any_line[..., None], e.line, e.seen).round()
        img[e.beam & (e.beam_way < e.line_way)] = 255, 0, 255
        Image.fromarray(img.astype(np.uint8)).save(f'{pre}_app_{name}.png')


class Curved(unittest.TestCase):
    def setUp(self):
        # so small a picture has no longer outlines
        shorter = patch.object(curved, 'MIN_OUTLINE', 60)
        shorter.start()
        self.addCleanup(shorter.stop)

    def judge(self, pre, script=curved, eyes=('left', 'right')):
        """What the suite reads: the script's verdict on the files, one eye at a time."""
        out = []
        for eye in eyes:
            text = io.StringIO()
            with contextlib.redirect_stdout(text):
                script.main([str(pre), eye])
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
                back = curved.Backdrop(1)
                spoils = dict(curved.spoiled(img, other, back))
                self.assertGreaterEqual(len(spoils), 10)
                # and one whose background is right, the bodies a pixel aside
                body = ~curved.open_background(img)[..., None]
                spoils['bodies'] = np.where(np.roll(body, 1, 1), np.roll(img, 1, 1), np.where(body, back.seen.round(), img))
                for name in ('black', "the other eye's", 'a pixel right', 'a pixel down', 'bodies'):
                    Image.fromarray(spoils[name].astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre)
                    self.assertEqual(verdicts, ['FAIL' if name == "the other eye's" else 'PASS', 'FAIL'], f'{name}: {text}')

    def test_spoiled_bodies(self):
        for fovea, texture in ((False, False), (True, False), (True, True)):
            with self.subTest(fovea=fovea, texture=texture), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, scene(fovea), texture)
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                self.assertIn('the bodies spoiled 12 ways: each noticed', text)
                if texture:
                    continue
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                back = curved.Backdrop(1)
                y, x = (q.ravel().astype(float) for q in np.mgrid[:SIZE, :SIZE])
                rays = curved.to_tangent(back.n0, curved.pixel_rays(curved.D['eyes'][1], x, y), back.axes)
                front, *alone = (curved.trace(back.l0, back.n0, rays, bodies=b)[0].reshape(SIZE, SIZE) for b in ((1, 2), (1,), (2,)))
                spoils = {}
                for code, kind in ((1, 'balls'), (2, 'cubes')):
                    here = front == code
                    for way, by, axis in curved.MOVES[1:3]:
                        moved = np.where(here[..., None], back.seen.round(), img)
                        moved[np.roll(here, by, axis) & (front != 3 - code)] = np.eye(3)[code - 1] * 255
                        spoils[f'{kind} {way}'] = moved
                    behind = img.copy()
                    behind[here & (alone[2 - code] == 3 - code)] = np.eye(3)[2 - code] * 255
                    spoils[f'{kind} behind what they hide'] = behind
                for name, bad in spoils.items():
                    Image.fromarray(bad.astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, eyes=['right'])
                    self.assertEqual(verdicts, ['FAIL'], f'{name}: {text}')

    def test_a_blind_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            draw(pre, scene(False))
            for limits in ({'MAX_WRONG': 1.0}, {'MAX_COLOUR': 255}, {'MAX_WRONG': 0.2}, {'MAX_OFFSET': 1.5, 'MAX_GAIN': 1.0}, {'MAX_FAR': 10000}):
                with patch.multiple(curved, **limits):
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

    def test_gravity_shown(self):
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp, patch.object(view, 'MIN_SEEN', 60):
                pre = Path(tmp) / 'crv-view'
                draw_view(pre, gravity_shown(scene(fovea)))
                verdicts, text = self.judge(pre, view)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                for part in ('objects', 'lines', 'the beam'):
                    self.assertRegex(text, f'{part}: \\d+ px, [\\d.]+% off')
                # limits that let a part through, one after another
                for limits in ({'MAX_GAIN': 1.0, 'MAX_OFF': dict.fromkeys(view.MAX_OFF, 1.0)}, {'MAX_WRONG': 1.0, 'MAX_VIEW': 1.0}):
                    with patch.multiple(view, **limits):
                        verdicts, blind = self.judge(pre, view)
                    self.assertEqual(verdicts, ['FAIL', 'FAIL'], blind)
                    self.assertIn('NOT NOTICED', blind)
                # the right eye with the left's picture, and with the line, the ball and the beam a pixel aside
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                other = np.asarray(Image.open(f'{pre}_app_left.png')).astype(int)
                judge = view.Judge(img, view.Expected(1))
                spoils = {name: picture for name, picture, _ in judge.spoiled(img, other)}
                for name in ('lines a pixel right', 'objects gone', 'the beam a pixel down', "the other eye's"):
                    Image.fromarray(spoils[name].astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, view)
                    self.assertEqual(verdicts[1], 'FAIL', f'{name}: {text}')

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
