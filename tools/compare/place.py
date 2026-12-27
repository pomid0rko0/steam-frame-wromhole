"""One eye's pictures of a place (tests/curved_check.gd), all of them: each prefix (curved.py), then with
everything the player can have shown (view.py, <prefix>-view). They are taken from one spot, so their
rays, most of the work, are traced once (curved.py's texels_of), and what of the curved zone's bodies
they meet too (Texels.meet), if the picture with the most of them comes first. Its lines, then PASS if
every picture does.
   python3 tools/compare/place.py left|right prefix [prefix ...]"""
import json
import os
import sys

import curved
import view


def main(eye, *prefixes):
    ok = bool(prefixes)
    side = ('left', 'right').index(eye)
    for prefix in prefixes:
        print(f'{os.path.basename(prefix)}:')
        scenes = {}
        for pre in (prefix, prefix + '-view'):
            with open(pre + '.json') as f:
                scenes[pre] = json.load(f)
        # the rays at once with what the second picture needs of them besides
        curved.load(scenes[prefix])
        curved.texels_of(side, None, scenes[prefix + '-view']['view']['lines']['images'])
        for check, pre in ((curved, prefix), (view, prefix + '-view')):
            curved.load(scenes[pre])
            ok &= check.check_eye(pre, side, eye)
    print('PASS' if ok else 'FAIL')


if __name__ == '__main__':
    main(*sys.argv[1:])
