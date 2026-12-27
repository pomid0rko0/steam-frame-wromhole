"""What the app works out on the CPU for its shaders, read back from the running app: the uniforms of
the space out of its materials, and gravity (godot/tests/uploads.gd, headless). The checks here feed
the shaders with these, and with the sweep table the app's own pass makes of them (test_gpu.py,
sweep_table), not with a copy the reference builds: the app's own could then be off and every check
still pass, while the headset showed both eyes the same wrong picture. As in inputs.py, only data crosses over, never the maths."""
import base64
import json
import os
from pathlib import Path
import subprocess
import tempfile

import numpy as np
from inputs import GODOT

# as tools/test.sh runs a test: scripts imported, user data of its own (else a saved throat length)
RUN = '''ROOT=$1; . "$ROOT/tools/env.sh"; import_scripts || { echo "the import failed" > "$2"; exit 2; }
godot_x "$2" 120 --path "$ROOT/godot" --headless --xr-mode off -s res://tests/uploads.gd -- "${@:3}"'''


def save(throats, path):
    """Run the app through throats, [(rho0, h, R)] in metres, and leave what it gives in path."""
    with tempfile.TemporaryDirectory() as directory:
        log = Path(directory) / 'log'
        args = [','.join(map(repr, map(float, t))) for t in throats]
        run = subprocess.run(['bash', '-c', RUN, 'uploads', GODOT.parent, log, path, *args],
                             env=dict(os.environ, XDG_DATA_HOME=directory))
        text = log.read_text(errors='replace') if log.exists() else ''
    if run.returncode:
        raise RuntimeError(f'the app gave no data for the shaders (status {run.returncode}):\n{text}')


def load(path):
    """For each throat in turn a dictionary: the uniforms by name and the fillet's gravity
    and the field lines' numbers (float32, as the GPU has them), gravity [(l, f, f')], floor [(m along the floor,
    g)] in float64."""
    def array(text, dtype):
        return np.frombuffer(base64.b64decode(text), dtype)

    throats = json.loads(Path(path).read_text())
    for t in throats:
        for name in ('g_prof', 'g_prof2', 'g_tabx', 'g_lift', 'g_beta', 'g_grav'):
            t[name] = np.array(t[name], 'f4')
        for name in ('g_gravtab', 'lines'):
            t[name] = array(t[name], '<f4')
        t['gravity'] = array(t['gravity'], '<f8').reshape(-1, 3)
        t['floor'] = array(t['floor'], '<f8').reshape(-1, 2)
    return throats


def uploads(throats):
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / 'uploads.json'
        save(throats, path)
        return load(path)
