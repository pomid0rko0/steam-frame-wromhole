"""Read the Turnip compiler log collected by adreno_stats.sh."""
from pathlib import Path
import re
import sys

# Foveation._build compiles these last, after Godot's own compute shaders.
FOVEATION = ("the eyes", "the way out's table", "the floor", "the floor by gravity", "the floor's tiles left",
             "the floor's tiles left, by gravity", "the zone's tiles", "the zone's bodies")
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
    line += ', {loops} loops'
    if mode == 'scene':
        line += ', constlen {constlen}'
    print(f'  {label}: ' + line.format_map(stats))
    if full:
        for raw in stats['lines']:
            print('      ' + raw)


def report(log, mode, full=False):
    text = log.replace('MESA: info: ', '')
    if mode == 'fov':
        compute = list(programs(text, 'CL').items())
        if len(compute) < len(FOVEATION):
            raise ValueError('missing compute program statistics in the log')
        print("foveation's compute programs (foveation.gd):")
        for name, (key, stats) in zip(FOVEATION, compute[-len(FOVEATION):]):
            show(f'{name} (prog {key})', stats, full, mode)
    elif mode == 'scene':
        for stage, label in [('FRAG', 'fragment programs'), ('VERT', 'vertex programs (the bodies)')]:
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
        report(Path(sys.argv[1]).read_text(errors='replace'), sys.argv[2], bool(sys.argv[3]))
    except ValueError as e:
        sys.exit(str(e))
