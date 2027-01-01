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
    for kind, colour in (('balls', [0.84, 0, 0]), ('cubes', [0, 0.84, 0])):
        for b in data[kind]:
            b['colour'] = colour
    return data


def bodies(back, rays, shape, only, mesh=False):
    """What a grid of rays shows of the bodies in only, drawn as meshes or by the picture's quad: the pixels, and their colours (linear)."""
    more = {}
    kind = curved.trace(back.l0, back.n0, rays, only=only, more=more)[0]
    on = np.flatnonzero((kind == 1) | (kind == 2))
    if not len(on):
        return on, np.zeros((0, 3))
    colour, face, edge = curved.lit(more['body'][on], more['met'][on])
    faces, edges = np.full(len(kind), -1), np.zeros(len(kind))
    faces[on], edges[on] = np.where(face < 0, -1, face + 6 * more['body'][on]), edge
    return on, colour * curved.dark_edges(faces, edges, shape, np.full(len(kind), mesh))[1][on, None]


def arcs(fovea):
    """In a narrow throat looking along it into B, where one ball is, small and a little aside: seen once by some thin arcs round the throat's end, none of which
    covers a texel whole."""
    data = scene(fovea)
    colour = data['balls'][0]['colour']
    data.update(profile=[0.6, 5.0, 0.5], balls=[], cubes=[])
    curved.load(data)
    more = {}
    l0, n0, axes = curved.eye_of(data['eyes'][0])
    curved.trace(l0, n0, curved.to_tangent(n0, np.array([[0.1, 0.0, -1.0]]), axes), bodies=(), more=more)
    data['balls'] = [{'c': [*(more['start'][0] + 3.0 * more['aim'][0]).tolist(), -5.0], 'r': 0.3, 'colour': colour}]
    return data


def draw(pre, data, by_a_ray=False):
    """Both eyes' pictures as a right renderer draws them: what is in the curved zone by the pixel, what is
    out beyond it, with foveation, by the texel of its texture, as much of a texel (without foveation of a pixel) as it covers.
    by_a_ray: a wrong one, that shows there what a single ray through the middle meets."""
    pre.with_name(pre.name + '.json').write_text(json.dumps(data))
    curved.load(data)
    y, x = (q.ravel().astype(float) for q in np.mgrid[:SIZE, :SIZE])
    beyond = np.array([abs(b['c'][3]) == 5.0 for b in data['balls'] + data['cubes']], bool)
    for i, name in enumerate(('left', 'right')):
        back = curved.Backdrop(i)
        rays = curved.to_tangent(back.n0, curved.pixel_rays(data['eyes'][i], x, y), back.axes)
        # (as many rays as the judge has for the texels an edge may cross; the others show what the one through their middle meets)
        share, light = back.bodies.sum(0), back.glow[1].copy()
        one = np.full(len(share), by_a_ray) | ~back.partly
        light[one], share[one] = 0.0, 0.0
        on, lit = bodies(back, back.rays, back.shape, beyond)
        light[on[one[on]]], share[on[one[on]]] = lit[one[on]], 1.0
        img = back.mix(back.behind(share[:, None]) + light).round().reshape(-1, 3)
        on, lit = bodies(back, rays, (SIZE, SIZE), ~beyond, True)
        img[on] = curved.srgb(lit).round()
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
    top, reach = field.start(v), int(curved.Rout + v['reach'])

    def way(p):
        t = field.force(*p)
        t = t / max(np.linalg.norm(t), 1e-300)
        return np.array([t[0], t[1] / curved.r_of(p[0])])

    def onto(p, step):
        b = way(p + step / 2 * way(p))
        return p + step * way(p + step / 2 * b)

    def over(p):
        return curved.r_of(p[0]) * np.cos(p[1]) + curved.lift

    def corners(p, out, across, up):
        # points (out, across) metres off p, along the direction up and across it
        r = curved.r_of(p[0])
        return [(p[0] + o * up[0] - q * up[1], p[1] + (o * up[1] + q * up[0]) / r) for o, q in zip(out, across)]
    for side in (1, -1):
        for i in range(-reach, reach + 1):
            points = [np.array([side * (np.hypot(i, top) - curved.Rout + curved.L), np.arctan2(i, top)])]
            last = False
            while not last:
                p = points[-1]
                zero = np.hypot(p[0], curved.rho0 * np.sin(p[1]))
                if zero < 1e-6:
                    break
                # what is left to the floor or the place without gravity, once that is within two steps, evenly divided
                left = min(0.4, zero)
                lands = over(onto(p, left)) <= 0
                low = 0.0
                for _ in range(40 if lands else 0):
                    middle = (low + left) / 2
                    low, left = (middle, left) if over(onto(p, middle)) > 0 else (low, middle)
                step = left / np.ceil(left / 0.2)
                last = lands and step == left
                points.append(onto(p, step))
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

    def test_far_turns(self):
        # Unrolled, the cylinder is a plane, so what a ray meets on which turn is known by hand: this one goes on by 30 mm a turn,
        # through the middle of the cube on turn 10 and of the ball on turn 1000. On the turn before it misses either by more than its size.
        data = scene(False)
        data['profile'] = [3.0, 41.0, 1.0]
        data['balls'] = [{'c': [0.0, 3.0, 0.0, 30.0], 'r': 0.01}]
        data['cubes'] = [{'c': [0.0, 3.0, 0.0, 0.3], 'half': 0.005, 'e1': [1, 0, 0, 0], 'e2': [0, 0, 1, 0]}]
        curved.load(data)
        slope = 0.03 / (2 * np.pi * 3)
        ray = np.array([[slope, 0.0, 1.0, 0.0]]) / np.hypot(slope, 1)
        for bodies, met, half_turns in (((1, 2), 2, 20), ((1,), 1, 2000)):
            turn = np.empty(1)
            kind, _, _, way = curved.trace(-0.03 / 4, np.array([1.0, 0.0, 0.0]), ray, bodies=bodies, turn=turn, floor=False)
            self.assertEqual((kind[0], int(turn[0] / np.pi)), (met, half_turns))
            np.testing.assert_allclose(turn, way * ray[0, 2] / 3, rtol=1e-12)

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
        # one of several, of a ball or of a sun, and no texel is all its own: the share of each says it is not there (without foveation the sun's are a few pixels in so small a picture)
        for fovea, suns in ((False, False), (True, False), (True, True)):
            with self.subTest(fovea=fovea, suns=suns), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                data = {**arcs(fovea), **({'balls': []} if suns else {})}
                draw(pre, data)
                verdicts, text = self.judge(pre)
                self.assertEqual(verdicts, ['PASS', 'PASS'], text)
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                back = curved.Backdrop(1)
                bodies = curved.Bodies(back)
                tried = 0
                for body, image, n, *_ in bodies.arcs(img):
                    here = bodies.of_arc(body, image)
                    if n < 20 or max((back.sunny if body == -1 else back.bodies[0])[at[here]].max() for at, _ in back.four) >= 1:
                        continue
                    tried += (body == -1) == suns
                    Image.fromarray(bodies.without_arc(img, body, image).round().astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, eyes=['right'])
                    who = bodies.name_of(body, image)
                    self.assertEqual(verdicts, ['FAIL'], f'{who}, {n} px: {text}')
                    self.assertRegex(text, f'{re.escape(who)}, an arc of {n} px, 0[.]0. as strong')
                self.assertGreater(tried, 0 if suns else 1)
                draw(pre, data)
                with patch.object(curved, 'MAX_ARC', 1.0):
                    self.assertIn('NOT NOTICED', self.judge(pre)[1])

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
                        there = np.roll(here, by, axis) & (front != 3 - code)
                        moved[there] = np.roll(img, by, axis)[there]
                        spoils[f'body {b} {way}'] = moved
                for code, kind in ((1, 'balls'), (2, 'cubes')):
                    behind = img.copy()
                    on, lit = bodies(back, rays, (SIZE, SIZE), np.arange(6) // 3 == 2 - code)
                    hidden = on[front.ravel()[on] == code]
                    behind.reshape(-1, 3)[hidden] = curved.srgb(lit[front.ravel()[on] == code]).round()
                    spoils[f'{kind} behind what they hide'] = behind
                for name, bad in spoils.items():
                    Image.fromarray(bad.astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre, eyes=['right'])
                    self.assertEqual(verdicts, ['FAIL'], f'{name}: {text}')
                # and what differs is drawn where that is asked for
                with patch.dict(os.environ, CURVED_DIFF='1'):
                    self.judge(pre, eyes=['right'])
                self.assertTrue(Path(f'{pre}_diff_right.png').is_file())

    def test_light(self):
        # worked out by hand from look.gdshaderinc's numbers: the sky at the normal's height, 0.75 of the sun, a quarter of the
        # rim's cube. White balls, but for one (0.5 of sRGB's scale is 0.21404 of the light), seen from right before the point or aside
        flat = {'r': 1.0, 'colour': [1, 1, 1]}
        curved.load({**scene(False), 'balls': [{'c': [10, 0, 0, 5], **flat}, {'c': [10, 0, 0, -5], **flat}, {'c': [3, 0, -1, 0], **flat}, {'c': [3, 0, 0, -1], **flat},
                                               {'c': [10, 0, 0, 5], 'r': 1.0, 'colour': [0.5, 0, 0]}], 'cubes': []})
        up = 0.45 * 0.2957 + 0.75 * 0.7155
        # in the middle of the throat half of each light. Of the sun, (0.49085, -0.13470, 0.75865), what is along the space at
        # (3, 0, 0, 0) is (0, -0.13470, 0.75865), as long as any other: 0.98460 of it up
        throat = 0.45 * (0.2957 + 0.0397) / 2 + 0.75 * 0.98460
        for what, body, at, along, colour in (
                ('up in A', 0, [10, 0, 1, 5], [0, 0, -1, 0], [up, 0.45 * 0.1873 + 0.75 * 0.7155 * 0.9551, 0.45 * 0.3672 + 0.75 * 0.7155 * 0.8276]),
                ('up in A, all rim', 0, [10, 0, 1, 5], [1, 0, 0, 0], [up + 0.25, None, None]),
                ('up in A, half rim', 0, [10, 0, 1, 5], [np.sqrt(0.75), 0, -0.5, 0], [up + 0.25 / 8, None, None]),
                ('up in A, half grey', 4, [10, 0, 1, 5], [0, 0, -1, 0], [0.21404 * up, 0, 0]),
                # (B is mirrored: its sun, at x = -0.5345 of its chart, is on R^4's +x side)
                ('to the sun in B', 1, [11, 0, 0, -5], [-1, 0, 0, 0], [0.45 * (0.5071 + 0.0397) / 2 + 0.75 * 0.5345, None, 0.45 * (1.0 + 0.7106) / 2 + 0.75 * 0.5345 * 0.8276]),
                ('away from it in B', 1, [9, 0, 0, -5], [1, 0, 0, 0], [0.45 * (0.5071 + 0.0397) / 2, None, 0.45 * (1.0 + 0.7106) / 2]),
                ('up in the throat', 2, [3, 0, 0, 0], [0, 0, -1, 0], [throat, None, None]),
                ('along the throat', 3, [3, 0, 0, 0], [0, 0, 0, -1], [0.45 * (1.0 + 0.5071 + 0.2957 + 0.0397) / 4, None, None])):
            with self.subTest(what):
                for a, b in zip(curved.lit(np.array([body]), np.array([[at, along]], float))[0][0], colour):
                    self.assertTrue(b is None or abs(a - b) < 2e-4, f'{a}, not {b}')
        # which face of a cube, and how far from its nearest edge: near its corner at (1, 1, 1) of its half on two of them
        curved.load({**scene(False), 'balls': [], 'cubes': [{'c': [10, 0, 0, 5], 'half': 2.0, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0], 'colour': [1, 1, 1]}]})
        for at, normal, left in (([10, 2, 1.8, 5], [0, 1, 0, 0], 0.1), ([10, -0.4, -2, 5], [0, 0, -1, 0], 0.8)):
            (red, _, _), = (got := curved.lit(np.array([0]), np.array([[at, np.negative(normal)]], float)))[0]
            self.assertAlmostEqual(got[2][0], left)
            self.assertAlmostEqual(red, 0.45 * (1 + (0.2957 - 1) * (0.5 + 0.5 * normal[2])) + 0.75 * max(np.dot(normal[:3], [0.4472, -0.5367, 0.7155]), 0), delta=2e-4)
        # a cube's dark edges, 0.04 of its half, blurred over a pixel: well inside, in the middle of the band's end, on the edge
        for edge, left in ((0.5, 1.0), (0.04, 0.725), (0.0, 0.45)):
            for got in curved.dark_edges(np.zeros(4, int), np.array([edge, edge + 0.01, edge, edge + 0.01]), (2, 2), np.zeros(4, bool)):
                self.assertAlmostEqual(got[0], left)

    def test_a_darker_eye_fails(self):
        # in one eye all the bodies darker, as issue #348 has them, or one of them, and brighter: by nothing but their light
        for fovea in (False, True):
            with self.subTest(fovea=fovea), tempfile.TemporaryDirectory() as tmp:
                pre = Path(tmp) / 'crv'
                draw(pre, scene(fovea))
                right = Path(f'{pre}_app_right.png')
                img = np.asarray(Image.open(right)).astype(int)
                shown = curved.Bodies(curved.Backdrop(1))
                # (the cube out in B is 22 px, too small to say how it is lit)
                large = [b for b in range(6) if (shown.body == b).sum() >= 60]
                self.assertEqual(large, list(range(5)))
                # (in so small a picture a texel of foveation's turns so much that a right one has the light on the ball out in B to LIGHT_OFF only)
                told = {b: 0.9 if (shown.inside & (shown.body == b)).sum() >= 20 else 0.7 for b in large}
                self.assertEqual([b for b in large if told[b] < 0.9], [2] if fovea else [])
                spoils = {f'all {k}': (shown.want > 0, k) for k in (0.5, 0.7, 0.9, 1.1)} | {f'body {b}': (shown.body == b, k) for b, k in told.items()}
                # and round their outlines: dark, a third of one, and in dashes with as much light as before
                y, x = np.mgrid[:SIZE, :SIZE]
                large = shown.lit_rim & (shown.body == 0)
                spoils.update({'rims': (shown.lit_rim, 0.3), 'a third of a rim': (large & (y < np.quantile(np.nonzero(large)[0], 0.35)), 0.3),
                               'rims in dashes': (shown.lit_rim, np.where((x + y) // 4 % 2, 1.7, 0.3)[..., None])})
                for name, (where, k) in spoils.items():
                    bad = np.where(where[..., None], curved.srgb(k * curved.linear(img / 255)).round(), img)
                    Image.fromarray(bad.astype(np.uint8)).save(right)
                    verdicts, text = self.judge(pre)
                    self.assertEqual(verdicts, ['PASS', 'FAIL'], f'{name}: {text}')
                    self.assertRegex(text, 'lit otherwise|px with a body of the texture are of another colour')

    def test_a_blind_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'crv'
            draw(pre, scene(True))
            for i, limits in enumerate(({'MAX_WRONG': 1.0}, {'MAX_COLOUR': 255}, {'MAX_WRONG': 0.2}, {'MAX_SPOT': 100000, 'MAX_SURE': 100000, 'MAX_STRANGE': 1.0, 'MAX_DECIDED': 1.0},
                                        {'MAX_SURE': 100, 'MAX_DECIDED': 1.0}, {'MAX_GAIN': 1.0, 'MAX_OFFSET': 2.0}, {'MAX_GROWN': 2.0, 'MAX_GROWN_BALL': 2.0},
                                        {'MIN_THERE': 0.0, 'MAX_GROWN': 2.0, 'MAX_GROWN_BALL': 2.0, 'MAX_FAR': 10000}, {'MAX_TINTED': 1.0, 'MAX_TAILED': 1.0},
                                        {'MAX_SHADE': 1.0}, {'MAX_DIM': 1.0}, {'MAX_ODD': 1.0}, {'MAX_ARC': 1.0})):
                with self.subTest(limits=limits), patch.multiple(curved, **limits):
                    verdicts, text = self.judge(pre)
                    self.assertEqual(verdicts.count('FAIL'), 2 if i < 5 else max(1, verdicts.count('FAIL')), text)
                    self.assertIn('NOT NOTICED', text)

    def test_a_kind_nobody_sees_fails(self):
        # the cubes behind the eyes, whose light all goes on away from them; and what the place says of it
        right = scene(False)
        behind = {**right, 'cubes': [{**right['cubes'][0], 'c': [float(np.sqrt(8.75)), 0.5, 0.0, 2.5]}]}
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
                body, far, turn, _, met = t.meet()
                more, angle = {}, np.zeros(len(t.used))
                way = curved.trace(t.l0, t.n0, t.rays[t.used], more=more, turn=angle)[3]
                np.testing.assert_array_equal(body, more['body'])
                hit = body >= 0
                self.assertTrue(hit.any())
                np.testing.assert_allclose(far[hit], way[hit], atol=1e-3)        # a chord strays that much
                np.testing.assert_allclose(turn[hit], angle[hit], atol=1e-3)
                np.testing.assert_allclose(met[hit], more['met'][hit], atol=1e-3)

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
        for lift in (5.0, 1.0, -2.0, -5.64):
            data = scene(False)
            data['lift'] = lift
            curved.load(data)
            data['view'] = {'lines': field_lines()}
            for limits, right in (({'MAX_ASIDE': field.MAX_ASIDE}, True), ({'MAX_SHADE': 1.0}, False), ({'MAX_ARROW': 4.0, 'MAX_OFF_LINE': 1.0}, False),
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
