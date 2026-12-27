"""Fast checks for the repeat-image experiment, without rendering a frame."""
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import numpy as np
from PIL import Image

import curved
from repeats import choose, measure, timings


LIMITS = [20, 1, 8, 40]


def scene():
    return {'profile': [3., 41., 1.], 'lift': 5., 'size': [2160, 2160],
            'eyes': [{'origin': [x, 0, 0], 'frustum': [-1, 1, -1, 1]} for x in (-.032, .032)],
            'head': {'l': 0., 'pos': [0, 0, 0]}, 'balls': [], 'cubes': []}


class Repeats(unittest.TestCase):
    def test_long_jump_and_occlusion(self):
        # On the unrolled cylinder take one step of 30 mm per turn.
        # The ray goes through the centres on turns 10 and 1000. Even the
        # nearest preceding turn misses by more than either body's diameter.
        data = scene()
        data['balls'] = [{'c': [0., 3., 0., 30.], 'r': .01}]
        data['cubes'] = [{'c': [0., 3., 0., .3], 'half': .005,
                          'e1': [1., 0., 0., 0.], 'e2': [0., 0., 1., 0.]}]
        curved.load(data)
        slope = .03 / (2 * np.pi * 3)
        direction = np.array([[slope, 0., 1., 0.]]) / np.hypot(slope, 1)
        for bodies, expected, image in [((1, 2), 2, 20), ((1,), 1, 2000)]:
            angle = np.empty(1)
            kind, _, _, distance = curved.trace(-.03 / 4, np.array([1., 0., 0.]), direction,
                                                 bodies=bodies, turn=angle)
            self.assertEqual(kind[0], expected)
            self.assertEqual(int(angle[0] / np.pi), image)
            # The two measurements use the same chord fraction for the last
            # step. Only accumulation roundoff should separate them.
            np.testing.assert_allclose(angle, distance * direction[0, 2] / 3, rtol=1e-12)

        # Zoom one pixel onto the same thousandth turn, well inside the
        # ball even at the four quarter-pixel offsets (less than 0.1 mm).
        data['cubes'] = []
        data['size'] = [1, 1]
        data['head'].update(l=-.03 / 4, n=[1, 0, 0], frame=[[1, 0, 0, 0], [0, 0, 0, 1], [0, 0, -1, 0]])
        data['eyes'][0].update(origin=[0, 0, 0], basis=np.eye(3),
                               frustum=[slope - 1e-8, slope + 1e-8, -1e-8, 1e-8])
        curved.load(data)
        with tempfile.TemporaryDirectory() as tmp:
            pre = Path(tmp) / 'ring'
            back = curved.Backdrop(0)
            red, black = (np.full((1, 1, 3), colour) for colour in ([255, 0, 0], [0, 0, 0]))
            check = lambda img: curved.check_bodies(pre, 0, 'left', img, back, np.zeros((1, 1), bool))[1]
            self.assertTrue(check(red))
            for diff in ('', '1'):
                with patch.dict(os.environ, CURVED_DIFF=diff):
                    self.assertFalse(check(black))
            self.assertTrue((Path(tmp) / 'ring_diff_left.png').is_file())

    def test_split(self):
        data = scene()
        for w, expected in [(.5, 8), (8., 20), (35., 40), (39.8, 20)]:
            data['cubes'] = [{'c': [3., 0., 0., w], 'half': .25}]
            self.assertEqual(choose(data, LIMITS), expected)
        data['head']['l'] = 39.99
        data['cubes'][0]['c'][3] = 39.
        self.assertEqual(choose(data, LIMITS), 20)

    def test_occlusion_and_missing_ring_are_separate(self):
        # A visible edge, a ball behind a cube, a hole in a ring and
        # a spurious ball on the sky. Only the second is a reversed hit.
        data = scene()
        data['size'] = [4, 1]
        curved.load(data)
        kind = np.array([2, 2, 1, 0])
        groups = {'overlap': kind > 0, 'edge': kind == 2, 'background': kind == 0}
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / 'left.png'
            img = Image.new('RGB', (4, 1))
            img.putdata([(0, 100, 0), (255, 0, 0), (80, 80, 80), (255, 0, 0)])
            img.save(path)
            wrong = measure(path, np.arange(4), np.zeros(4, int), kind, groups)
            self.assertEqual(wrong, {'overlap': 2, 'edge': 1, 'background': 1, 'swapped': 1})

    def test_changed_fovea_or_duplicate_query(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            for order in ('forward', 'reverse'):
                folder = out / f'{order}-20'
                folder.mkdir()
                for level in (0, 5):
                    s = scene()
                    s['fovea'] = [1., 2., 3., 4.] * 2 if level else []
                    prefix = folder / f'rings-{level}'
                    prefix.with_suffix('.json').write_text(json.dumps(s))
                    row = {'images': 20, 'case': 'rings', 'level': level, 'textures': 10, 'buffers': 20,
                           'samples': [[i, i, i + 1, 3., 2., .9, float(level > 0)] for i in range(2)]}
                    prefix.with_suffix('.timing').write_text(json.dumps(row))
            self.assertEqual(timings(out, [20])[2], 2)
            s['fovea'][0] += 1
            prefix.with_suffix('.json').write_text(json.dumps(s))
            with self.assertRaisesRegex(ValueError, 'different input'):
                timings(out, [20])
            s['fovea'][0] -= 1
            prefix.with_suffix('.json').write_text(json.dumps(s))
            row['samples'][1][2] = row['samples'][0][2]
            prefix.with_suffix('.timing').write_text(json.dumps(row))
            with self.assertRaisesRegex(ValueError, 'invalid samples'):
                timings(out, [20])


if __name__ == '__main__':
    unittest.main()
