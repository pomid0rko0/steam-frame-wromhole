"""Inputs shared with Godot. Only data crosses this boundary, never the reference maths."""
import json
from pathlib import Path

GODOT = Path(__file__).resolve().parents[1] / 'godot'
APP = json.loads((GODOT / 'inputs.json').read_text())
LAYOUT = APP['layout']


if __name__ == '__main__':
    # Godot's spatial shader preprocessor cannot read JSON. Commit this include so
    # a clean checkout runs in the editor too. test_gpu checks the compiled values.
    header = '// From inputs.json. Regenerate with python3 ref/inputs.py.\n'
    for name, count in LAYOUT.items():
        if type(count) is not int or count < 1:
            raise ValueError(f'{name}: expected a positive count, got {count!r}')
        header += f'const int {name} = {count};\n'
    (GODOT / 'shaders/layout.gdshaderinc').write_text(header)
