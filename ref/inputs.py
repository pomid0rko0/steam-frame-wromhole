"""Inputs shared with Godot. Only data crosses this boundary, never the reference maths."""
import json
from pathlib import Path

GODOT = Path(__file__).resolve().parents[1] / 'godot'
APP = json.loads((GODOT / 'inputs.json').read_text())
LAYOUT = APP['layout']


def check_layout(layout):
    # foveation.gdshaderinc: a tile has a 5-bit count and one uint per
    # body (index above the range mask). A pick is a 9-bit range index.
    slots = layout['BODY_SLOTS']
    ranges = 2 * (layout['TAIL_STRIPS'] + 1)
    if slots >= 1 << 5 or slots * ranges > 1 << 9 or (slots - 1).bit_length() + ranges > 32:
        raise ValueError(f'{slots} bodies × {ranges} ranges do not fit the tail masks and picks')
    if layout['LENS_MAX'] % 4:
        raise ValueError('lens_cull needs whole groups of four bodies')
    if layout['ZC_ITEMS'] % 4 or layout['ZC_ITEMS'] >= 1 << 5:
        raise ValueError('cube section items need whole texels and 5-bit links')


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
