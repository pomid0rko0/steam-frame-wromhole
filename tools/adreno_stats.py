"""The report of adreno_stats.sh from its log: godot/tests/shader_programs.gd's sections, a shader
each, with the lines of Turnip's compiler (ir3) in them.

A program is named by its shader, stage and variant. The numbers ir3 gives programs only pair a
section's lines up and never reach the report: they count everything compiled before."""
import json
from pathlib import Path
import re
import sys

GODOT = Path(__file__).resolve().parents[1] / 'godot'
PATHS = json.loads((GODOT / 'tests/floor_paths.json').read_text())
FIELDS = ('instr', 'nops', 'full', 'constlen', 'cat4', 'cat5', 'loops', 'max_waves', 'double_threadsize')
FIELD = re.compile(r'(\d+) (' + '|'.join(FIELDS) + r')\b')
STAGES = {'FRAG': 'fragment', 'VERT': 'vertex', 'BVERT': 'vertex for binning', 'CL': 'compute'}
LINE = re.compile(r'^(?:compil(?P<edge>ing|ed) (?P<shader>[^\s:]+)(?:: (?P<asked>.*))?'
                  r"|(?P<wrong>ir3: an array read at another read's index)"
                  r'|Native code for unnamed (?P<starts>\w+) shader .* with blake3 (?P<code>\w+):'
                  r'|; (?P<stage>\w+) prog (?P<prog>\d+)/(?P<variant>\d+): (?P<stats>.*))$', re.M)
# shader_programs.gd's last program: the compiler gets an array's index wrong there, and has to say so
WRONG = 'wrong_index'
# The programs Godot asks for when a mesh gets its material, in its order (RenderForwardMobile::
# _mesh_compile_pipelines_for_surface): they draw until the specialised one is compiled. The app has
# no shadows, and only the shaders that write depth get the last two.
UBERSHADER = ('for one eye', 'for both eyes', 'for a shadow', "for both eyes' shadow")
# ir3_compiler.c, gen 7: constants (vec4) a vertex and a fragment program may have together, and at
# which each of them stays if they exceed that
CONSTANTS = 512
CONSTANTS_SAFE = 100


def sections(text):
    """{shader: (what was asked for, its programs in order)}, a program {stage: [variants]}."""
    result = {}
    shader = programs = block = None
    for m in LINE.finditer(text):
        if m['edge'] == 'ing':
            if shader or m['shader'] in result:
                raise ValueError(f'{m["shader"]}: begins inside {shader} or for the second time')
            shader, programs, block, wrong = m['shader'], {}, None, []
        elif shader is None:
            pass                                    # the app's start
        elif m['edge']:
            if m['shader'] != shader:
                raise ValueError(f'{m["shader"]} ends inside {shader}')
            for number, stages in programs.items():
                for variant in sum(stages.values(), []):
                    if len(variant['fields']) != len(FIELDS) or {n for _, n in variant['fields']} != set(FIELDS):
                        raise ValueError(f'{shader}: incomplete or duplicate statistics of program {number}')
                    variant.update({name: int(n) for n, name in variant.pop('fields')})
            if wrong and shader != WRONG:
                raise ValueError(f'{shader}: of its programs ({m["asked"]}) these would read an array at a wrong index '
                                 f'in the headset: {sorted(set(wrong))}. tools/ir3_wrong_index.patch says how. Pick '
                                 'the element without an index there, as in "i == 0 ? a[0] : a[1]"')
            if shader == WRONG and not wrong:
                raise ValueError(f'{shader}: the compiler gets the index right now, and tools/ir3_wrong_index.patch can go, '
                                 'or it no longer says that it does not')
            result[shader] = m['asked'], list(programs.values())
            shader = None
        elif m['wrong']:                            # it comes before the program's own lines
            wrong.append(len(programs) + 1)
        elif m['starts']:
            block = dict(stage=m['starts'], code=m['code'], fields=[], lines=[])
        else:
            # Two threads compiling at once would mix their lines, and a line could go to the other's
            # program. Refuse such a log instead of guessing.
            key = m['prog'], m['variant']
            if block is None or m['stage'] != block['stage'] or block.setdefault('key', key) != key:
                raise ValueError(f'{shader}: mixed lines of programs at {m[0]!r}')
            if not block['lines']:
                programs.setdefault(m['prog'], {}).setdefault(m['stage'], []).append(block)
            block['fields'] += FIELD.findall(m['stats'])
            block['lines'].append(m[0])
    if shader:
        raise ValueError(f'the log ends inside {shader}')
    return result


def pipelines(shader, asked, programs):
    """[(ubershader's use or '', vertex program, fragment program)] of a material's shader."""
    m = re.fullmatch(r'(\d+) ubershader, (\d+) specialised', asked)
    uber, special = int(m[1]), int(m[2])
    stages = [set(p) for p in programs]
    if stages != [{'VERT', 'BVERT'}, {'FRAG'}] * (uber + special):
        raise ValueError(f'{shader}: Godot asked for {asked} programs, '
                         f'compiled {stages.count({"FRAG"})} of {uber + special}')
    if uber > len(UBERSHADER) or special != 1:
        raise ValueError(f'{shader}: {asked} programs, no names for so many (UBERSHADER)')
    return list(zip(UBERSHADER[:uber] + ('',), programs[::2], programs[1::2]))


def runs(vertex, fragment):
    """Which variant of each Turnip draws with: 0, or 1 with fewer constants (ir3_trim_constlen). It
    compiles that one ahead for every program with over CONSTANTS_SAFE of them."""
    length = {'FRAG': fragment['FRAG'][0]['constlen'], 'VERT': vertex['VERT'][0]['constlen']}
    total = sum(length.values())
    pick = dict.fromkeys(length, 0)
    for stage in sorted(length, key=length.get, reverse=True):
        if total > CONSTANTS:
            total -= length[stage] - CONSTANTS_SAFE
            pick[stage] = 1
    return {'VERT': pick['VERT'], 'BVERT': pick['VERT'], 'FRAG': pick['FRAG']}


def show(name, stats, full):
    waves = 128 if stats['double_threadsize'] else 64
    print(f'{name}: ' + ('{instr} instr ({nops} nops), {full} full regs, {max_waves} waves of ' + str(waves)
          + ', {cat4} cat4, {cat5} cat5, {loops} loops, {constlen} constants, code {code:.8}').format_map(stats))
    if full:
        for raw in stats['lines']:
            print('    ' + re.sub(r' prog \d+/\d+', '', raw))


def report(log, path=None, full=False):
    """path: None for the app's shaders, '' for all the floor's paths, or one of them."""
    found = sections(log.replace('MESA: info: ', ''))
    if path is None:
        expected = sorted(p.name for p in (GODOT / 'shaders').glob('*.gdshader')) + [WRONG]
    else:
        expected = [path] if path else list(PATHS)
    if [name for name in found if not name.endswith('.gd')] != expected:
        raise ValueError(f'expected the shaders {expected}, got {list(found)}')
    found.pop(WRONG, None)
    for shader, (asked, programs) in found.items():
        if shader.endswith('.gd'):                  # compute: the names in the order of compiling
            names = asked.split()
            if [set(p) for p in programs] != [{'CL'}] * len(names):
                raise ValueError(f'{shader}: built {names}, compiled {len(programs)} programs')
            for name, program in zip(names, programs):
                show(f'{shader} {name}', program['CL'][0], full)
            continue
        for use, vertex, fragment in pipelines(shader, asked, programs):
            if use and not full:
                continue
            picks = runs(vertex, fragment)
            for stage, variants in {**fragment, **vertex}.items():
                if path is None:
                    name = f'{shader} {STAGES[stage]}' + (f', ubershader {use}' if use else '')
                    show(name, variants[picks[stage]], full)
                elif stage == 'FRAG' and not use:
                    show(PATHS[shader]['label'], variants[picks[stage]], full)


if __name__ == '__main__':
    try:
        report(Path(sys.argv[1]).read_text(errors='replace'), None if sys.argv[2] == 'app' else sys.argv[3], bool(sys.argv[4]))
    except ValueError as e:
        sys.exit(f'adreno_stats.py: {e}')
