"""Do curved.py and view.py fail an eye they must fail? Their own rays draw the pictures here, without a GPU: they
say nothing about the renderer (tools/test_stereo.sh does), only that a spoiled eye, a limit that
lets one through and an eye with nothing to check all end in the FAIL the suite reads."""
import contextlib
import io
import json
import os
from pathlib import Path
import re
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image
from scipy import ndimage

import curved
import field
import lines
import view

SIZE = 128
CHECK = field.check     # (setUp puts another in its place)
ARROW = 0.4             # where round the throat gravity_shown's arrow stands
# m: the throat's centre so high over the floor that this cuts gravity_shown's line: a pixel is right on the cut, and with
# foveation one is under the floor and yet nearer than what its texel shows
LOW = {False: 1.52, True: 1.4}
SMALL = {'MIN_SEEN': 60, 'MIN_KIND': 60, 'MIN_EDGE': 40, 'MIN_WIDER': 20, 'MIN_MOVED': 100, 'MIN_FIT': 100, 'MAX_BOW': 3.0}        # view.py's in so small a picture; its line's pieces are broad


def scene(fovea):
    """In the throat looking along it into B, a ball and a cube before the eyes, each hiding a part
    of one of the other kind, and out in B, seen through the throat's end, a ball that hides a part of a
    cube; the eyes canted outward as a headset's (parallel ones see much the same sky)."""
    l, r = 1.0, 3.0
    frame = [[0, 0, -1, 0], [0, 0, 0, 1], [1, 0, 0, 0]]       # right, up, back: ahead is -l
    at = lambda dl, y, z: [float(np.sqrt(r * r - y * y - z * z)), y, z, l + dl]
    eyes = []
    for x, turn in ((-0.032, 0.1), (0.032, -0.1)):
        c, s = float(np.cos(turn)), float(np.sin(turn))
        eyes.append({'origin': [x, 0, 0], 'basis': [[c, 0, -s], [0, 1, 0], [s, 0, c]], 'frustum': [-1, 1, -1, 1]})
    data = {'profile': [3.0, 5.0, 1.0], 'lift': 5.0, 'size': [SIZE, SIZE],
            'head': {'l': l, 'n': [1, 0, 0], 'frame': frame, 'pos': [0, 0, 0]}, 'eyes': eyes,
            'balls': [{'c': at(-1.0, 0.35, 0.3), 'r': 0.25}, {'c': at(-1.6, -0.6, -0.75), 'r': 0.3}],
            'cubes': [{'c': at(-1.0, -0.35, -0.3), 'half': 0.2, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]},
                      {'c': at(-1.6, 0.6, 0.75), 'half': 0.25, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]}],
            'gaze': [0, 0, -1], 'fovea': [q for x in (70, 58) for q in (x, SIZE / 2, 12.0, 0.05)] if fovea else []}     # (0.1 rad off the middle)
    curved.load(data)
    more = {}
    l0, n0, axes = curved.eye_of(eyes[0])
    curved.trace(l0, n0, curved.to_tangent(n0, np.array([[0.0, 0.5, -0.83]]), axes), bodies=(), more=more)
    out = lambda way, up: [*(more['start'][0] + way * more['aim'][0] + [0, 0, up]).tolist(), -5.0]
    data['balls'].append({'c': out(4.0, 0.0), 'r': 1.5})
    data['cubes'].append({'c': out(8.0, 4.0), 'half': 2.5, 'e1': [1, 0, 0, 0], 'e2': [0, 1, 0, 0]})
    return data


def arcs(fovea):
    """In a narrow throat looking along it into B, where one ball is, small and a little aside: seen once by some thin arcs round the throat's end, none of which
    covers a texel whole."""
    data = scene(fovea)
    data.update(profile=[0.6, 5.0, 0.5], balls=[], cubes=[])
    curved.load(data)
    more = {}
    l0, n0, axes = curved.eye_of(data['eyes'][0])
    curved.trace(l0, n0, curved.to_tangent(n0, np.array([[0.1, 0.0, -1.0]]), axes), bodies=(), more=more)
    data['balls'] = [{'c': [*(more['start'][0] + 3.0 * more['aim'][0]).tolist(), -5.0], 'r': 0.3}]
    return data


def draw(pre, data, by_a_ray=False):
    """Both eyes' pictures as a right renderer draws them: what is in the curved zone by the pixel, what is
    out beyond it, with foveation, by the texel of its texture, as much of a texel (without foveation of a pixel) as it covers.
    by_a_ray: a wrong one, that shows there what a single ray through the middle meets."""
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    curved.load(data)
    y, x = (q.ravel().astype(float) for q in np.mgrid[:SIZE, :SIZE])
    beyond = np.array([abs(b['c'][3]) == 5.0 for b in data['balls'] + data['cubes']])
    for i, name in enumerate(('left', 'right')):
        back = curved.Backdrop(i)
        rays = curved.to_tangent(back.n0, curved.pixel_rays(data['eyes'][i], x, y), back.axes)
        near = curved.trace(back.l0, back.n0, rays, only=~beyond)[0]
        share = back.bodies
        if by_a_ray:
            far = curved.trace(back.l0, back.n0, back.rays, only=beyond)[0]
            share = np.stack([far == 1, far == 2]).astype(float)
        img = back.mix(np.minimum(back.colour, 1.0) * (1 - share.sum(0)[:, None]) + 4 * np.c_[share.T, np.zeros(share.shape[1])]).round().reshape(-1, 3)
        img[near == 1], img[near == 2] = (255, 0, 0), (0, 255, 0)
        Image.fromarray(img.reshape(SIZE, SIZE, 3).astype(np.uint8)).save(f'{pre}_app_{name}.png')


def fovea_of(data):
    return bool(data['fovea'])


def gravity_shown(data):
    """The same place with a strip of a field line round the throat's end out in B with an arrow on it, broad enough for
    so small a picture, a ball further out, and a beam."""
    steps, corners, strip = 5, 18, []
    colour = []
    for k in range(corners):
        i, side = min(k // 2, steps), 1 - 2 * (k % 2)
        beta = -0.8 + 0.6 * i
        strip += [-6.5 + 0.4 * side, float(np.cos(beta)), float(np.sin(beta)), 0.0]
        across = [0.1 + side * 0.1, 0.1 - side * 0.1]
        colour += [0.5, 0.1, 0.6, 0.0, *across, 1.0, 0.0, *across, 0.0, 0.0]
    for k, (l, beta) in enumerate(((-6.5, ARROW + 0.5), (-5.3, ARROW), (-7.7, ARROW))):
        strip[4 * (12 + k):4 * (13 + k)] = [l, float(np.cos(beta)), float(np.sin(beta)), 1.0]
        colour[12 * (12 + k):12 * (13 + k)] = [0.5, 0.1, 0.6, 1.0, *np.eye(3)[k].tolist(), 0.0, -1.0, -1.0, 0.0, 0.0]
    points = [[3.0 * float(np.cos(0.1 + 0.02 * k)), -0.3, 3.0 * float(np.sin(-0.1 - 0.02 * k)), 0.5 - 0.25 * k] for k in range(8)]
    data['balls'], data['cubes'] = [], []
    data['view'] = {'gravity': True, 'scene': {'spheres_B': [[7.0, 1.0, 1.0 + data['lift'], 2.5]]},
                    'colours': {'spheres': [[0.3, 0.4, 0.5]], 'pillars': [0, 0, 0], 'boxes': [0, 0, 0]},
                    'lines': {'vertices': strip, 'data': colour, 'steps': steps, 'arrows': 2, 'images': 6, 'rim': 0.02},
                    'beam': {'points': points, 'radii': [0.02] * len(points)},
                    'unseen': [['lines round the throat', 'balls', 'cubes']] * 2, 'known': {}}
    return data


def field_lines():
    """The json's lines as a right app makes them (Renderer.line_chunks), of the throat loaded: traced here."""
    v = {'steps': 5, 'arrows': 2, 'top': 2.0, 'reach': 3.0, 'step': 1.0, 'gap': 1.0, 'glow': 1.15, 'wide': 0.03, 'edge': 0.008, 'arrow': [0.24, 0.12],
         'vertices': [], 'data': []}
    # how far in the coloured part and in the line's a strip's two corners and an arrow's three are, and those of no arrow; each corner's
    # height over the throat's centre goes after them
    says = [[-0.008, 0.068, 1, 0, -0.008, 0.068], [0.068, -0.008, 1, 0, 0.068, -0.008]]
    heads = [[16 / 15, -1 / 30, -1 / 30, 0, 0.03, 0.03], [-1 / 30, 13 / 12, -1 / 20, 0, -0.106, 0.166], [-1 / 30, -1 / 20, 13 / 12, 0, 0.166, -0.106]]
    none = [-1, -1, -1, 0, 0, 0]
    top, reach = curved.Rout + v['top'], int(curved.Rout + v['reach'])

    def way(p):
        t = field.force(*p)
        t = t / max(np.linalg.norm(t), 1e-300)
        return np.array([t[0], t[1] / curved.r_of(p[0])])

    def corners(p, out, across, up):
        # points (out, across) metres off p, along the direction up and across it
        r = curved.r_of(p[0])
        return [(p[0] + o * up[0] - q * up[1], p[1] + (o * up[1] + q * up[0]) / r) for o, q in zip(out, across)]
    for side in (1, -1):
        for i in range(-reach, reach + 1):
            points = [np.array([side * (np.hypot(i, top) - curved.Rout + curved.L), np.arctan2(i, top)])]
            while curved.r_of(points[-1][0]) * np.cos(points[-1][1]) + curved.lift > 1e-9:
                p = points[-1]
                step = min(0.2, np.hypot(p[0], curved.rho0 * np.sin(p[1])))
                if step < 1e-6:
                    break
                a = way(p)
                b = way(p + step / 2 * a)
                to = p + step * way(p + step / 2 * b)
                low, high = 0.0, 1.0
                for _ in range(40 if curved.r_of(to[0]) * np.cos(to[1]) + curved.lift < 0 else 0):
                    middle = (low + high) / 2
                    q = p + middle * (to - p)
                    low, high = (middle, high) if curved.r_of(q[0]) * np.cos(q[1]) + curved.lift > 0 else (low, middle)
                points.append(p + high * (to - p))
            points = np.array(points)
            d = np.diff(points, axis=0) * np.c_[np.ones(len(points) - 1), curved.r_of(points[1:, 0] / 2 + points[:-1, 0] / 2)]
            along = np.r_[0, np.cumsum(np.linalg.norm(d, axis=1))]
            places = np.arange(0.5, along[-1])
            for k in range(0, len(points) - 1, 5):
                rows = []
                for i in np.minimum(np.arange(k, k + 6), len(points) - 1):
                    # (across the line: where it ends without gravity it has no way but the one it came)
                    p, last = points[i], d[max(i - 1, 0)]
                    rows += [(*q, p, 0, said) for q, said in zip(corners(p, (0, 0), (0.038, -0.038), last / np.linalg.norm(last)), says)]
                for s in places[(places > along[k]) & (places <= along[min(k + 5, len(points) - 1)])]:
                    m = np.searchsorted(along, s) - 1
                    p = points[m] + (s - along[m]) / (along[m + 1] - along[m]) * (points[m + 1] - points[m])
                    rows += [(*q, p, 1, said) for q, said in zip(corners(p, (0.136, -0.128, -0.128), (0, 0.136, -0.136), d[m] / np.linalg.norm(d[m])), heads)]
                rows += [(*rows[11][:4], none)] * (18 - len(rows))
                for l, a, p, arrow, said in rows:
                    shade = 1.15 * field.palette(field.level(p[:1], np.array([[0, np.sin(p[1]), np.cos(p[1])]])))[0]
                    v['vertices'] += [l, np.sin(a), np.cos(a), arrow]
                    v['data'] += [*shade, arrow, *said, curved.r_of(l) * np.cos(a), 0]
    return v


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
        # in so small a picture fewer pixels say as much
        # and the lines drawn here are not the field's (test_field_lines has those)
        for part in (patch.multiple(curved, FEW=8, MIN_CHANGED=40, MAX_DECIDED=0.0006), patch.object(view.field, 'check', return_value=True)):
            part.start()
            self.addCleanup(part.stop)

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

    def test_a_body_by_one_ray_a_texel_fails(self):
        # an outline of whole texels: an image thinner than one is a row of dots there, that run along it as the head turns (issue #309)
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, scene(fovea), by_a_ray=True)
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)
                self.assertEqual(text.count('with a body of the texture are of another colour'), 2, text)

    def test_a_thin_arc_gone_fails(self):
        # one of several, and no texel is all its own: the share of each says it is not there
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, arcs(fovea))
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                back = curved.Backdrop(1)
                bodies = curved.Bodies(back)
                tried = 0
                for body, image, n, _ in bodies.arcs(img):
                    here = bodies.of_arc(body, image)
                    if n < 20 or max(back.bodies[0][at[here]].max() for at, _ in back.four) >= 1:
                        continue
                    tried += 1
                    Image.fromarray(np.where(here[..., None], back.seen.round(), img).astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, eyes=['right'])
                    self.assertEqual(verdicts, ['FAIL'], f'image {image}, {n} px: {text}')
                    self.assertRegex(text, f'ball 0, image {image}, an arc of {n} px, 0[.]0. as strong')
                self.assertGreater(tried, 1)

    def test_spoiled_bodies(self):
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, scene(fovea))
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                # and in the file, drawn here: a body gone, a pixel aside, or behind what it hides
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                back = curved.Backdrop(1)
                y, x = (q.ravel().astype(float) for q in np.mgrid[:SIZE, :SIZE])
                rays = curved.to_tangent(back.n0, curved.pixel_rays(curved.D['eyes'][1], x, y), back.axes)
                more = {}
                front = curved.trace(back.l0, back.n0, rays, more=more)[0].reshape(SIZE, SIZE)
                body = more['body'].reshape(SIZE, SIZE)
                alone = [curved.trace(back.l0, back.n0, rays, bodies=b)[0].reshape(SIZE, SIZE) for b in ((1,), (2,))]
                self.assertEqual(set(range(6)) - set(body.ravel()), set())
                spoils = {}
                for b in range(6):
                    here, code = body == b, 1 if b < 3 else 2
                    wide = ndimage.binary_dilation(here, iterations=3 if fovea and b in (2, 5) else 1) & (front != 3 - code)
                    bare = np.where((here | wide)[..., None], back.seen.round(), img)
                    spoils[f'body {b} gone'] = bare
                    if here.sum() < 300:
                        continue        # too short an outline to tell a pixel by
                    for way, by, axis in curved.MOVES[1:3]:
                        moved = bare.copy()
                        moved[np.roll(here, by, axis) & (front != 3 - code)] = np.eye(3)[code - 1] * 255
                        spoils[f'body {b} {way}'] = moved
                for code, kind in ((1, 'balls'), (2, 'cubes')):
                    behind = img.copy()
                    behind[(front == code) & (alone[2 - code] == 3 - code)] = np.eye(3)[2 - code] * 255
                    spoils[f'{kind} behind what they hide'] = behind
                for name, bad in spoils.items():
                    Image.fromarray(bad.astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, eyes=['right'])
                    self.assertEqual(verdicts, ['FAIL'], f'{name}: {text}')
                # and what differs is drawn where that is asked for
                with patch.dict(os.environ, CURVED_DIFF='1'):
                    self.judge(pre, eyes=['right'])
                self.assertTrue(Path(f'{pre}_diff_right.png').is_file())

    def test_a_blind_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            draw(pre, scene(True))
            for i, limits in enumerate(({'MAX_WRONG': 1.0}, {'MAX_COLOUR': 255}, {'MAX_WRONG': 0.2}, {'MAX_SPOT': 100000, 'MAX_SURE': 100000, 'MAX_STRANGE': 1.0, 'MAX_DECIDED': 1.0},
                                        {'MAX_SURE': 100, 'MAX_DECIDED': 1.0}, {'MAX_GAIN': 1.0, 'MAX_OFFSET': 2.0}, {'MAX_GROWN': 2.0, 'MAX_GROWN_BALL': 2.0},
                                        {'MIN_THERE': 0.0, 'MAX_GROWN': 2.0, 'MAX_GROWN_BALL': 2.0, 'MAX_FAR': 10000}, {'MAX_TINTED': 1.0, 'MAX_TAILED': 1.0}, {'MAX_ARC': 1.0})):
                with self.subTest(limits=limits), patch.multiple(curved, **limits):
                    verdicts, text = self.judge(pre)
                    self.assertEqual(verdicts.count('FAIL'), 2 if i < 5 else max(1, verdicts.count('FAIL')), text)
                    self.assertIn('NOT NOTICED', text)

    def test_a_kind_nobody_sees_fails(self):
        # the cubes behind the eyes, whose light all goes on away from them; and what the place says of it
        right = scene(False)
        behind = {**right, 'cubes': [{'c': [float(np.sqrt(8.75)), 0.5, 0.0, 2.5], 'half': 0.2, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]}]}
        for data, unseen, verdict in ((right, [[], []], ['PASS', 'PASS']), (right, [['cubes'], []], ['FAIL', 'PASS']), (behind, None, ['FAIL', 'FAIL']),
                                      (behind, [['cubes'], []], ['PASS', 'FAIL']), (behind, [['cubes'], ['balls']], ['PASS', 'FAIL'])):
            with self.subTest(cubes=len(data['cubes']), unseen=unseen), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, {**data, 'unseen': unseen} if unseen else data)
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, verdict, text)
                self.assertEqual(text.count('against what the test says'), verdict.count('FAIL'), text)

    def test_bodies_met_the_cheap_way(self):
        # Texels.meet() takes what is out in the flat universes in closed form and traces the zone's bodies once
        # for every picture of a place: it must meet what trace() does, ray by ray
        data = scene(True)
        fewer = {**data, 'balls': data['balls'][1:], 'cubes': data['cubes'][:1] + data['cubes'][2:]}
        for bodies in (data, fewer, data):
            curved.load(bodies)
            for t in (curved.texels_of(0), curved.texels_of(0, curved.FOVEA[:4])):
                body, far, turn, _ = t.meet()
                more, angle = {}, np.zeros(len(t.used))
                way = curved.trace(t.l0, t.n0, t.rays[t.used], more=more, turn=angle)[3]
                np.testing.assert_array_equal(body, more['body'])
                hit = body >= 0
                self.assertTrue(hit.any())
                np.testing.assert_allclose(far[hit], way[hit], atol=1e-3)        # a chord strays that much
                np.testing.assert_allclose(turn[hit], angle[hit], atol=1e-3)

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

    def test_field_lines(self):
        check = patch.object(view.field, 'check', CHECK)
        for lift in (5.0, 1.0, -2.0):
            data = scene(False)
            data['lift'] = lift
            curved.load(data)
            data['view'] = {'lines': field_lines()}
            for limits, right in (({'MAX_ASIDE': 0.003}, True), ({'MAX_SHADE': 1.0}, False), ({'MAX_ARROW': 4.0, 'MAX_OFF_LINE': 1.0}, False),
                                  ({'MAX_ASIDE': 1.0, 'MAX_SHADE': 1.0, 'MAX_END': 1.0, 'MAX_OFF_LINE': 1.0}, False),
                                  ({'MAX_SIZE': 1.0}, False), ({'MAX_TILT': 1.1}, False), ({'MAX_TOLD': 10.0}, False), ({'MAX_HUE': 1.0}, False)):
                text = io.StringIO()
                with self.subTest(lift=lift, limits=limits), check, patch.multiple(field, **limits), contextlib.redirect_stdout(text):
                    ok = field.check('here')
                self.assertEqual(ok, right, text.getvalue())
                self.assertEqual('NOT NOTICED' in text.getvalue(), not right, text.getvalue())
            # (and the lines of another throat are not this one's)
            curved.load({**data, 'profile': [3.0, 5.2, 1.0]})
            with check, contextlib.redirect_stdout(io.StringIO()):
                self.assertFalse(field.check('here'))

    def test_floor_in_the_curved_zone(self):
        # wherever the throat stands a ray is over the floor all the way, and ends on it if it meets it: followed again
        # by places on its way, not by what crosses the floor
        data = scene(False)
        rng = np.random.default_rng(1)
        for lift in (3.5, 3.0, 1.0, 0.0, -2.0, -3.0, -4.0):
            curved.load({**data, 'lift': lift})
            for l0 in (1.0, 4.5, 7.0):
                up = min((1.0 - lift) / float(curved.r_of(l0)), 1.0)        # a metre over the floor
                if up * curved.r_of(l0) + lift < 0.1:
                    continue        # no room there
                n0 = np.array([np.sqrt(1 - up * up), 0.0, up])
                T = curved.to_tangent(n0, rng.normal(size=(1500, 3)), np.array([[1.0, 0, 0, 0], [0, 0, 1, 0], [0, -up, 0, n0[0]]]))
                kind, l, n, way = curved.trace(l0, n0, T, bodies=())
                on = kind == 3
                with self.subTest(lift=lift, l=l0):
                    self.assertTrue(on.any())
                    self.assertLess(np.abs(curved.r_of(l[on]) * n[on, 2] + lift).max(), 1e-3)
                    start = np.vstack([np.full(1500, l0), np.tile(n0, (1500, 1)).T, T.T])
                    ends = np.where(kind == 0, np.minimum(way, 100.0), way)
                    for part in np.linspace(0.04, 1, 25):
                        self.assertGreater((view.march(start, ends * part)[:, 2] + lift).min(), -2e-3)

    def test_gravity_shown(self):
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp, patch.multiple(view, **SMALL):
                pre = Path(tmp) / 'crv-view'
                draw_view(pre, gravity_shown(scene(fovea)))
                verdicts, text = self.judge(pre, view)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                for part in ('objects', 'lines', 'the beam'):
                    self.assertRegex(text, f'{part}: \\d+ px, [\\d.]+% off')
                with patch.object(view, 'MAX_BOW', 0.5):
                    self.assertEqual(self.judge(pre, view)[0], ['FAIL', 'FAIL'])
                # limits that let a part through, one after another
                for limits in ({'MAX_GAIN': 1.0, 'MAX_OFF': dict.fromkeys(view.MAX_OFF, 1.0)}, {'MAX_WRONG': 1.0, 'MAX_VIEW': 1.0},
                               {'MAX_LOST': 1.0}):
                    with patch.multiple(view, **limits):
                        verdicts, blind = self.judge(pre, view)
                    self.assertEqual(verdicts, ['FAIL', 'FAIL'], blind)
                    self.assertIn('NOT NOTICED', blind)
                # the right eye with the left's picture, and with the line, the ball and the beam a pixel aside
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                other = np.asarray(Image.open(f'{pre}_app_left.png')).astype(int)
                judge = view.Judge(img, view.Expected(1))
                spoils = {name: view.whole(img, picture) for name, picture, _ in judge.spoiled(img, other)}
                alone = [name for name in spoils if 'field line' in name or name.startswith('object 0') or 'beam' in name]
                alone += [name for name in spoils if name.startswith(('arrow', 'half', 'a black s')) or 'wider' in name]
                tried = {re.sub(r', image \d+', '', name) for name in alone}
                self.assertTrue({'field line 0 gone', 'field line 0 at (0, 0) gone', 'object 0 gone', 'object 0 a pixel right', 'a second beam 40 px right', "the other eye's beam too",
                                 'field line 0 twice', 'half of object 0 gone', 'arrow 0 gone', 'arrow 0 backwards', 'the beam paler',
                                 'field line 0 a pixel wider'} <= tried, alone)
                # (in foveation's texture so small a one changes too little)
                self.assertTrue(fovea or {'object 0 a pixel wider', 'object 0 a pixel smaller'} <= tried, alone)
                for some in ('a black square', 'a black speck'):
                    self.assertTrue(any(name.startswith(some) for name in alone), f'{some}: {alone}')
                for name in ['lines a pixel right', 'objects gone', 'lines in dashes', "the other eye's", *alone]:
                    Image.fromarray(spoils[name].astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, view)
                    self.assertEqual(verdicts[1], 'FAIL', f'{name}: {text}')

    def test_a_line_under_the_floor(self):
        # one pixel of it is a fault, right next to the rest of the line; where the floor cuts the line either is right
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp, patch.multiple(view, **SMALL):
                pre = Path(tmp) / 'crv-view'
                draw_view(pre, {**gravity_shown(scene(fovea)), 'lift': LOW[fovea]})
                e, left = view.Expected(0), Path(f'{pre}_app_left.png')
                img = np.asarray(Image.open(left)).astype(int)
                # (of all under the floor the pixel nearest to it, that the way of the light would not hide)
                q = lines.Pieces(0)
                low = np.flatnonzero((q.high < -q.hair) & ((not fovea) | (q.way <= e.reach.ravel()[q.pixel])))
                k = low[np.argmax(q.high[low])]
                y, x = divmod(q.pixel[k], SIZE)
                self.assertTrue(view.grown(e.any_line)[y, x])
                one = img.copy()
                one[y, x] = curved.srgb(q.colour[k:k + 1]).round()
                self.assertTrue(fovea or e.maybe.any())
                either = np.where(e.maybe[..., None], e.other, img).round()
                for picture, verdict in ((img, 'PASS'), (either, 'PASS'), (one, 'FAIL')):
                    Image.fromarray(picture.astype(np.uint8)).save(left)
                    verdicts, text = self.judge(pre, view, ('left',))
                    self.assertEqual(verdicts, [verdict], text)
                self.assertIn('wrong: lines under the floor', text)

    def test_a_body_the_app_took_for_a_flat_one(self):
        # its rays are followed all the same: what is not in the picture is missing
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            data = scene(False)
            draw(pre, {**data, 'balls': data['balls'][1:]})
            for zone, balls, verdict in (([0, 1, 0, 1, 1, 0], data['balls'], 'FAIL'), ([0, 0, 1, 1, 0], data['balls'][1:], 'PASS')):
                Path(f'{pre}.json').write_text(json.dumps({**data, 'balls': balls, 'zone': zone}))
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, [verdict] * 2, text)

    def test_a_blurred_eye_fails(self):
        # foveation's texture the sharpest where the other eye looks: every picture worked out by it is right
        data = scene(True)
        for fovea, verdicts in ((data['fovea'], ['PASS', 'PASS']), (data['fovea'][4:] + data['fovea'][:4], ['FAIL', 'FAIL']), (data['fovea'][:4] * 2, ['PASS', 'FAIL']),
                                ([*data['fovea'][:7], 0.06], ['FAIL', 'FAIL'])):
            with tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, {**data, 'fovea': fovea})
                got, text = self.judge(pre)
                self.assertEqual(got, verdicts, text)

    def test_a_known_fault(self):
        # must be there, no more of it than was known, and excuses nothing else
        with tempfile.TemporaryDirectory() as tmp, patch.multiple(view, **SMALL, MAX_STRAY=3):
            pre = Path(tmp) / 'crv-view'
            data = gravity_shown(scene(False))
            data['view']['known'] = {'another beam': [0, 8]}
            draw_view(pre, data)
            verdicts, text = self.judge(pre, view, ['right'])
            self.assertEqual(verdicts, ['FAIL'], text)
            self.assertIn('another beam: not found', text)
            right = Path(f'{pre}_app_right.png')
            img = np.asarray(Image.open(right)).astype(int)
            bad = {name: view.whole(img, picture) for name, picture, _ in view.Judge(img, view.Expected(1)).spoiled(img, img)}
            # (a few pixels of it: more are a spot nothing explains besides)
            beam = np.argwhere((bad['a second beam 40 px right'] != img).any(-1))
            for picture, much, verdict in ((img, 8, 'PASS'), (img, 9, 'FAIL'), (bad['object 0 gone'], 8, 'FAIL')):
                picture = picture.copy()
                picture[beam[:much, 0], beam[:much, 1]] = 255, 0, 255
                Image.fromarray(picture.astype(np.uint8)).save(right)
                verdicts, text = self.judge(pre, view, ['right'])
                self.assertEqual(verdicts, [verdict], text)

    def test_nothing_shown_fails(self):
        # what the picture and the json both lack, a comparison of the two does not see
        with tempfile.TemporaryDirectory() as tmp, patch.multiple(view, **SMALL):
            pre = Path(tmp) / 'crv-view'
            data = gravity_shown(scene(False))
            data['view'].update(scene={}, lines={**data['view']['lines'], 'vertices': [], 'data': []})
            draw_view(pre, data)
            verdicts, text = self.judge(pre, view)
            self.assertEqual(verdicts, ['FAIL', 'FAIL'], text)
            self.assertIn('objects: seen or not', text)
            self.assertIn('lines: seen or not', text)

    def test_lines_corners_are_where_light_shows_them(self):
        # light sent from the eye where lines.places() says a point is seen gets there, about as far as it says (that
        # orders what hides what)
        curved.load(scene(False))
        rng = np.random.default_rng(1)
        l, n = rng.uniform(-20, 20, 200), rng.normal(size=(200, 3))
        n /= np.linalg.norm(n, axis=1)[:, None]
        for side in (0, 1):
            l0, n0, axes = curved.eye_of(curved.D['eyes'][side])
            for image, X in enumerate(lines.places(side, l, n, 3)):
                way = np.linalg.norm(X, axis=1)
                T = X / way[:, None] @ np.array(axes)
                start = np.vstack([np.full(200, l0), np.tile(n0, (200, 1)).T, T.T])
                off = np.min([np.linalg.norm(view.march(start, way * part) - curved.embed(l, n), axis=1) / way for part in np.linspace(0.99, 1.01, 41)], 0)
                self.assertLess(off.max(), 2e-3, f'eye {side}, image {image}')        # rad: a pixel of the suite's pictures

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
