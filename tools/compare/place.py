"""One eye's pictures of a place (tests/curved_check.gd), all of them: each prefix with everything the
player can have shown (view.py, <prefix>-view), then without (curved.py). They are taken from one spot,
so their rays, most of the work, are traced once (curved.py's texels_of). Its lines, then PASS if every picture does.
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
        for check, pre in ((view, prefix + '-view'), (curved, prefix)):
            with open(pre + '.json') as f:
                curved.load(json.load(f))
            ok &= check.check_eye(pre, side, eye)
    print('PASS' if ok else 'FAIL')


if __name__ == '__main__':
    main(*sys.argv[1:])
