"""Read the Turnip compiler log collected by adreno_stats.sh."""
import json
from pathlib import Path
import re
import sys

PATHS = json.loads((Path(__file__).resolve().parents[1] / 'godot/tests/floor_paths.json').read_text())
# Foveation._build compiles these last, after Godot's own compute shaders.
FOVEATION = ("the eyes", "the way out's table", "the floor", "the floor by gravity",
             "the floor's tiles left", "the floor's tiles left, by gravity", "the tail's view of the bodies", "the tail's tiles", "the tail's quads", "the tail: balls", "the tail: cubes",
             "the tail: balls on cylinder", "the tail: cubes on cylinder")
FIELDS = ('instr', 'nops', 'full', 'constlen', 'cat4', 'cat5', 'loops', 'max_waves', 'double_threadsize')
FIELD = re.compile(r'(\d+) (' + '|'.join(FIELDS) + r')\b')


def programs(text, stage):
    # Compiler threads interleave individual lines, including disassembly and stats for
    # other stages. Only the stage and N/M identify which lines describe one variant.
    records = {}
    for m in re.finditer(rf'; {stage} prog (\d+/\d+): .*', text):
        records.setdefault(m[1], []).append(m[0])
    if not records:
        raise ValueError(f'no {stage} program statistics in the log')
    result = {}
    for key, lines in records.items():
        fields = FIELD.findall('\n'.join(lines))
        stats = {name: int(n) for n, name in fields}
        if len(fields) != len(FIELDS) or stats.keys() != set(FIELDS):
            raise ValueError(f'{stage} prog {key}: incomplete or duplicate statistics')
        result[key] = dict(stats, lines=lines)
    return result


def show(label, stats, full, mode):
    waves = 128 if stats['double_threadsize'] else 64
    line = ('{instr} instr ({nops} nops), {full} full regs, {max_waves} waves of '
            + str(waves) + ', {cat4} cat4, {cat5} cat5')
    if mode != 'paths':
        line += ', {loops} loops'
    if mode == 'scene':
        line += ', constlen {constlen}'
    print(f'  {label}: ' + line.format_map(stats))
    if full:
        for raw in stats['lines']:
            print('      ' + raw)


def specialised(name, body):
    # A depth-only pass has no colour output. ir3's output declaration is unnumbered
    # and precedes the first numbered line. Refuse ambiguous interleaved declarations.
    stats = programs(body, 'FRAG')
    groups = {}
    pending = []
    for outputs, key in re.findall(r'; FRAG: outputs:(.*)|; FRAG prog (\d+/\d+): \d+ instr,', body):
        if not key:
            pending.append('FRAG_RESULT_DATA0' in outputs)
            continue
        if len(set(pending)) != 1:
            raise ValueError(f'{name}: ambiguous or missing outputs for {key}')
        if pending.pop():
            program, variant = map(int, key.split('/'))
            groups.setdefault(program, {})[variant] = stats[key]
    if pending or len(groups) != 2:
        raise ValueError(f'{name}: expected the generic and specialised floor programs, found {len(groups)}')
    # Compare programs, not individual N/1, N/2, ...: the two largest entries can
    # both be variants of the generic shader. Report every variant of the smaller one.
    sizes = {p: max(s['instr'] for s in variants.values()) for p, variants in groups.items()}
    if len(set(sizes.values())) < 2:
        raise ValueError(f'{name}: cannot distinguish the two floor programs by size')
    return groups[min(sizes, key=sizes.get)]


def report(log, mode, path='', full=False):
    text = log.replace('MESA: info: ', '')
    if mode == 'paths':
        if path and path not in PATHS:
            raise ValueError(f'unknown floor path {path!r}')
        expected = [path] if path else list(PATHS)
        parts = re.split(r'^variant (.*)$', text, flags=re.M)
        if parts[1::2] != expected + ['end']:
            raise ValueError(f'expected floor paths {expected} and end, got {parts[1::2]}')
        print('a floor pixel on each way (the specialised program):')
        for name, body in zip(expected, parts[2::2]):
            variants = specialised(name, body)
            for variant, stats in sorted(variants.items()):
                suffix = f' /{variant}' if len(variants) > 1 else ''
                show(PATHS[name]['label'] + suffix, stats, full, mode)
    elif mode == 'fov':
        compute = list(programs(text, 'CL').items())
        if len(compute) < len(FOVEATION):
            raise ValueError('missing compute program statistics in the log')
        print("foveation's compute programs (foveation.gd):")
        for name, (key, stats) in zip(FOVEATION, compute[-len(FOVEATION):]):
            show(f'{name} (prog {key})', stats, full, mode)
    elif mode == 'scene':
        for stage, label in [('FRAG', "fragment programs (the tail's, the biggest)"), ('VERT', 'vertex programs (the bodies)')]:
            entries = programs(text, stage)
            big = max(s['instr'] for s in entries.values())
            print(label + ':')
            # Equal instruction counts are common. Break ties by the other metrics
            # so the order does not depend on which thread wrote its lines first.
            for key in sorted(entries, key=lambda k: tuple(entries[k][f] for f in FIELDS), reverse=True):
                stats = entries[key]
                if stats['instr'] >= big / 3:
                    show(f'prog {key}', stats, full, mode)
    else:
        raise ValueError(f'unknown Adreno report {mode!r}')


if __name__ == '__main__':
    try:
        report(Path(sys.argv[1]).read_text(errors='replace'), sys.argv[2], sys.argv[3], bool(sys.argv[4]))
    except ValueError as e:
        sys.exit(str(e))
