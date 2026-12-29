"""Inputs shared with Godot. Only data crosses this boundary, never the reference maths."""
import json
from pathlib import Path

GODOT = Path(__file__).resolve().parents[1] / 'godot'
APP = json.loads((GODOT / 'inputs.json').read_text())
LAYOUT = APP['layout']


def check_layout(layout):
    # zone_passes.gdshaderinc: ZONE_NEAR's jobs name a body by four bits, a tile's list by a bit each.
    if layout['BODY_SLOTS'] > 16:
        raise ValueError(f"{layout['BODY_SLOTS']} bodies do not fit a stretch's four bits")
    if layout['LENS_MAX'] % 4:
        raise ValueError('lens_cull needs whole groups of four bodies')
    if layout['OUTLINE_ROOM'] % 256 or layout['OUTLINE_ROOM'] % layout['OUTLINE_QUADS']:
        raise ValueError('the outlines\' squares need whole rows of their table and whole meshes')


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
