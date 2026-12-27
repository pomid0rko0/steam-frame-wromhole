"""Does shares.py fail a picture it must fail? Rings thinner than a texel, drawn here from its own rays, without a
GPU: whole, torn as one ray a texel tears them, and spoiled in other ways."""
import contextlib
import io
import json
from pathlib import Path
import tempfile
import unittest

import numpy as np
from PIL import Image

import curved
import shares

W, H = 480, 96
SCALE = 745.0           # the headset's pixels per unit of the tangent


def scene(turn):
    """In the throat, looking up round it, the head turned by so many degrees: a ball and a cube on its far side, whose light
    comes round it every way, by each odd number of half turns: their images are lines one beside another, the
    farther the thinner. So are those of universe B's sun. The eye looks to the left of them, where their texels are 2 to 5
    pixels wide."""
    l, r, a, up = 1.0, 3.0, np.radians(turn), np.radians(72.0)
    c, s, back = float(np.cos(a)), float(np.sin(a)), [0.0, -float(np.sin(up)), float(np.cos(up))]
    eye = {'origin': [0, 0, 0], 'basis': [[c, -s * back[1], -s * back[2]], [0, float(np.cos(up)), float(np.sin(up))], [s, c * back[1], c * back[2]]],
           'frustum': [-0.45, -0.45 + W / SCALE, -0.5 * H / SCALE, 0.5 * H / SCALE]}
    return {'profile': [3.0, 5.0, 1.0], 'lift': 5.0, 'size': [W, H],
            'head': {'l': l, 'n': [1, 0, 0], 'frame': [[1, 0, 0, 0], [0, 0, 0, 1], [0, 0, -1, 0]], 'pos': [0, 0, 0]},
            'eyes': [eye, eye], 'balls': [{'c': [-r, 0, 0, l - 1.5], 'r': 0.1}],
            'cubes': [{'c': [-r, 0, 0, l + 1.5], 'half': 0.08, 'e1': [0, 1, 0, 0], 'e2': [0, 0, 1, 0]}],
            'fovea': [40.0, 0.5 * H, 30.0, 0.01215] * 2, 'back': [0.33, 0.45, 0.94]}


class Shares(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.scenes = [scene(0.0), scene(0.05)]
        cls.eyes, cls.true = [], []
        for data in cls.scenes:
            shares.load(data)
            eye = shares.Eye(0)
            cls.eyes.append(eye)
            # by other rays than shares.py's own
            cls.true.append({thing: eye.true(thing, chance=1)[0] for thing in shares.THINGS})

    def judge(self, thing, drawn):
        """The verdict on the left eye's two pictures if this thing covers drawn(eye, true shares, k) of the texels, and the other
        its true shares."""
        with tempfile.TemporaryDirectory() as tmp:
            pre = f'{tmp}/eye'
            for k, (data, eye, true) in enumerate(zip(self.scenes, self.eyes, self.true)):
                Path(f'{pre}_{k}.json').write_text(json.dumps(data))
                covers = dict(true)
                if thing:
                    covers[thing] = drawn(eye, true[thing], k)
                bodies, sun = (covers[q][:, None] for q in ('bodies', 'the sun'))
                texels = np.array(data['back']) * (1 - bodies - sun) + bodies * [1.0, 0.0, 0.0] + sun
                Image.fromarray(eye.mix(texels).round().astype(np.uint8)).save(f'{pre}_{k}_app_left.png')
            text = io.StringIO()
            with contextlib.redirect_stdout(text):
                shares.main([pre, 'left'])
        return text.getvalue().splitlines()[-1], text.getvalue()

    def test_whole_lines_pass_and_torn_ones_fail(self):
        result, text = self.judge(None, None)
        self.assertEqual(result, 'PASS', text)
        thin = lambda true: (true > 0) & (true < 0.6)      # (the sun's under 0.4 are gone just unseen: 0.9 of what may be)
        for thing in shares.THINGS:
            for name, drawn in (
                    ('one ray a texel', lambda eye, true, k: eye.middle[thing]),
                    ('thin ones lost', lambda eye, true, k: np.where(thin(true), 0, true)),
                    ('a texel off', lambda eye, true, k: np.roll(true.reshape(eye.px.shape), 1, 1).ravel()),
                    ('gone in the second picture', lambda eye, true, k: true if k == 0 else 0 * true)):
                with self.subTest(thing=thing, spoiled=name):
                    result, text = self.judge(thing, drawn)
                    self.assertEqual(result, 'FAIL', text)


if __name__ == '__main__':
    unittest.main()
