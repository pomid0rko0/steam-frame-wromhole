"""Inputs shared with Godot. Only data crosses this boundary, never the reference maths."""
import json
from pathlib import Path

GODOT = Path(__file__).resolve().parents[1] / 'godot'
APP = json.loads((GODOT / 'inputs.json').read_text())
LAYOUT = APP['layout']


def check_layout(layout):
    if layout['BODY_SLOTS'] > 32:
        raise ValueError('a tile lists its bodies in the bits of a uint (foveation.gdshaderinc)')
    if layout['LENS_MAX'] % 4:
        raise ValueError('lens_cull needs whole groups of four bodies')


if __name__ == '__main__':
    # Godot's spatial shader preprocessor cannot read JSON. Commit this include so
    # a clean checkout runs in the editor too. test_gpu checks the compiled values.
    header = '// From inputs.json. Regenerate with python3 ref/inputs.py.\n'
    for name, count in LAYOUT.items():
        if type(count) is not int or count < 1:
            raise ValueError(f'{name}: expected a positive count, got {count!r}')
        header += f'const int {name} = {count};\n'
    check_layout(LAYOUT)
    (GODOT / 'shaders/layout.gdshaderinc').write_text(header)
