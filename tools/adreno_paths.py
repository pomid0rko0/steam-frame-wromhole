"""Verify the floor paths in a Turnip log and report the specialised programs."""
import json
from pathlib import Path
import re
import sys

PATHS = json.loads((Path(__file__).resolve().parents[1] / 'godot/tests/floor_paths.json').read_text())

# The floor writes colour. Ignore Godot's depth-only shader, which has no colour output.
# Group ir3's N/1, N/2, ... by program N before comparing sizes: otherwise the largest
# two entries can both be variants of the generic shader.
PROGRAM = re.compile(
    r'; FRAG: outputs: .*FRAG_RESULT_DATA0.*\n; FRAG: inputs: .*\n'
    r'(?P<stats>; FRAG prog (?P<id>\d+/\d+): (?P<instr>\d+) instr, (\d+) nops.*\n'
    r'; FRAG prog (?P=id): .*?(\d+) full, .*\n'
    r'; FRAG prog (?P=id): .*?(\d+) cat4, (\d+) cat5.*\n'
    r'; FRAG prog (?P=id): .*\n'
    r'; FRAG prog (?P=id): (\d+) max_waves, (\d+) double.*)')


def specialised(name, body):
    groups = {}
    for m in PROGRAM.finditer(body):
        program, variant = map(int, m['id'].split('/'))
        variants = groups.setdefault(program, {})
        if variant in variants:
            raise ValueError(f'{name}: duplicate statistics for {m["id"]}')
        variants[variant] = m
    colours = len(re.findall(r'; FRAG: outputs: .*FRAG_RESULT_DATA0', body))
    if colours != sum(map(len, groups.values())):
        raise ValueError(f'{name}: incomplete fragment program statistics')
    if len(groups) != 2:
        raise ValueError(f'{name}: expected the generic and specialised floor programs, found {len(groups)}')
    # Godot specialises away the generic program's extra branches. Keep all the
    # variants of the smaller program, regardless of compilation order.
    sizes = {p: max(int(m['instr']) for m in variants.values()) for p, variants in groups.items()}
    if len(set(sizes.values())) < 2:
        raise ValueError(f'{name}: cannot distinguish the two floor programs by size')
    return groups[min(sizes, key=sizes.get)]


def report(log, path='', full=False):
    if path and path not in PATHS:
        raise ValueError(f'unknown floor path {path!r}')
    expected = [path] if path else list(PATHS)
    parts = re.split(r'^variant (.*)$', log.replace('MESA: info: ', ''), flags=re.M)
    if parts[1::2] != expected + ['end']:
        raise ValueError(f'expected floor paths {expected} and end, got {parts[1::2]}')
    print('a floor pixel on each way (the specialised program):')
    for name, body in zip(expected, parts[2::2]):
        variants = specialised(name, body)
        for variant, m in sorted(variants.items()):
            n, nops, regs, cat4, cat5, waves, dbl = map(int, m.groups()[2:])
            suffix = f' /{variant}' if len(variants) > 1 else ''
            print(f'  {PATHS[name]["label"]}{suffix}: {n} instr ({nops} nops), {regs} full regs, '
                  f'{waves} waves of {128 if dbl else 64}, {cat4} cat4, {cat5} cat5')
            if full:
                print(m['stats'])


if __name__ == '__main__':
    try:
        report(Path(sys.argv[1]).read_text(errors='replace'), sys.argv[2], bool(sys.argv[3]))
    except ValueError as e:
        sys.exit(str(e))
