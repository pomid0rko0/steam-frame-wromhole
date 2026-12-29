"""The stereo comparisons on pictures spoilt on purpose: each fault must turn PASS into FAIL.
   python3 tools/compare/test_comparisons.py dir     (dir: what UNITS="desktop check0" tools/test_stereo.sh
                                                      left in OUT; tools/test_faults.sh runs both)"""
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import numpy as np
from PIL import Image
from scipy import ndimage

HERE = Path(__file__).parent
source = Path(sys.argv[1])
EYES = ('left', 'right')
SCENE = ('check_scene.py', 'chk0')
FLOOR = ('check_scene.py', 'pln0', '--floor-only')
COLOURS = ('floor.py', 'chk0', 'fpl0')
FOVEA = ('fovea.py', '.', 'chk0:fov0:zones', 'pln0:fpl0:probe')
BALLS = ('one_ball.py', 'sph_app_left.png', 'sph_mesh_left.png', 'sph_app_right.png', 'sph_mesh_right.png')


def read(path): return np.array(Image.open(path).convert('RGB'))
def write(path, pixels): Image.fromarray(pixels).save(path)


def both(change, *names):
    def spoil(folder):
        for name in names:
            for eye in EYES:
                change(folder / f'{name}_{eye}.png')
    return spoil


def one(change, name):
    return lambda folder: change(folder / f'{name}.png')


def black(path): write(path, 0 * read(path))
def missing(path): path.unlink()
def shifted(by, axis): return lambda path: write(path, np.roll(read(path), by, axis))
def copied(old, new): return lambda path: shutil.copy(str(path).replace(new, old), path)


def black_away(path):
    # only what no eye looks at: the fovea stays as it was
    prefix, eye = path.stem.split('_')[0], EYES.index(path.stem.split('_')[-1])
    gx, gy, r0 = json.loads((path.parent / f'{prefix}.json').read_text())['fovea'][4 * eye:4 * eye + 3]
    pixels = read(path)
    ys, xs = np.mgrid[0:pixels.shape[0], 0:pixels.shape[1]] + 0.5
    pixels[np.hypot(xs - gx, ys - gy) > r0] = 0
    write(path, pixels)


def lines(rows, columns, black=False):
    def change(path):
        pixels = read(path)
        part = pixels[rows, columns]
        # what is thinner than the opening goes: the white lines
        without = ndimage.grey_opening(part, size=(9, 9, 1))
        pixels[rows, columns] = np.where((part.mean(-1) - without.mean(-1) > 10)[..., None], 0, part) if black else without
        write(path, pixels)
    return change


ALL, LEFT, TOP = slice(None), slice(None, 500), slice(None, 550)


FAULTS = [
    ('one eye got the other\'s picture', one(copied('left', 'right'), 'chk0_app_right'), SCENE),
    ('no picture', both(black, 'chk0_app'), SCENE),
    ('Godot\'s lines everywhere, so that every white pixel has one', both(copied('domain', 'floor'), 'pln0_floor'), FLOOR),
    ('the app\'s lines missing from half of the picture', both(lines(ALL, LEFT), 'pln0_app'), FLOOR),
    ('the app\'s lines black in half of the picture', both(lines(ALL, LEFT, black=True), 'pln0_app'), FLOOR),
    ('the lines seen through the throat missing in one eye', one(lines(TOP, ALL), 'chk0_app_right'), COLOURS),
    ('the lines seen through the throat black in one eye', one(lines(TOP, ALL, black=True), 'chk0_app_left'), COLOURS),
    ('the scene of another eye with foveation', one(copied('left', 'right'), 'fpl0_app_right'), COLOURS),
    ('the cube\'s pictures missing', both(missing, 'chk0_cube'), SCENE),
    ('no ball', both(copied('pln0', 'chk0'), 'chk0_app'), SCENE),
    ('the floor black away from the fovea', both(black_away, 'fpl0_app'), FOVEA),
    ('the scene black away from the fovea', both(black_away, 'fov0_app'), FOVEA),
    ('foveation off', both(copied('chk0', 'fov0'), 'fov0_app'), FOVEA),
    ('the probe\'s pictures missing', both(missing, 'fpl0_probe'), FOVEA),
    ('the zones not tinted', both(copied('app', 'zones'), 'fov0_zones'), FOVEA),
    ('no ball in one eye', one(black, 'sph_app_right'), BALLS),
    ('nothing to compare', lambda folder: None, BALLS[:1]),
] + [(f'the {eye} eye {by:+d} px {"right" if axis else "down"}', one(shifted(by, axis), f'pln0_app_{eye}'), FLOOR)
     for eye in EYES for axis in (0, 1) for by in (1, -1)]
failed = 0
for name, spoil, (script, *args) in [('sound pictures', lambda folder: None, c) for c in (SCENE, FLOOR, COLOURS, FOVEA, BALLS)] + FAULTS:
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for prefix in ('chk0', 'pln0', 'fov0', 'fpl0', 'sph'):
            for path in source.glob(prefix + '[_.]*'):
                shutil.copy(path, folder)
        spoil(folder)
        run = subprocess.run([sys.executable, HERE.resolve() / script, *args], cwd=folder,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    sound = name == 'sound pictures'
    said = run.stdout.splitlines()[-1:] == ['PASS']
    ok = (run.returncode == 0) == sound and said == sound
    print(('PASS' if ok else 'FAIL'), f'{script}: {name}')
    if not ok:
        failed = 1
        print(run.stdout)
sys.exit(failed)
