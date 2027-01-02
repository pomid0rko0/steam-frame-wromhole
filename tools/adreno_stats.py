"""The report of adreno_stats.sh from its log: godot/tests/shader_programs.gd's sections, a shader
each, with the lines of Turnip's compiler (ir3) in them.

A program is named by its shader, stage and variant. The numbers ir3 gives programs only pair a
section's lines up and never reach the report: they count everything compiled before."""
from pathlib import Path
import re
import sys

GODOT = Path(__file__).resolve().parents[1] / 'godot'
FIELDS = ('dwords', 'instr', 'nops', 'full', 'constlen', 'cat4', 'cat5', 'loops', 'max_waves', 'double_threadsize')
FIELD = re.compile(r'(\d+) (' + '|'.join(FIELDS) + r')\b')
STAGES = {'FRAG': 'fragment', 'VERT': 'vertex', 'BVERT': 'vertex for binning', 'CL': 'compute'}
LINE = re.compile(r'^(?:compil(?P<edge>ing|ed) (?P<shader>[^\s:]+)(?:: (?P<asked>.*))?'
                  r'|(?P<wrong>ir3: an array read, its index not loaded again)'
                  r'|Native code for unnamed (?P<starts>\w+) shader .* with blake3 (?P<code>\w+):'
                  r'|; (?P<stage>\w+) prog (?P<prog>\d+)/(?P<variant>\d+): (?P<stats>.*))$', re.M)
# The shaders with a program of their own for while the field lines are shown (behind.gdshaderinc), and its name here
LINES = re.compile(r'#include "res://shaders/(body|behind|zone_bodies|zone_middles)\.gdshaderinc"')
# check_grid.gdshader once more, with a fragment shader that the compiler gets wrong (shader_programs.gd):
# it has to say so
WRONG = 'wrong_index'
ADVICE = ('the compiler reads an array there and does not load the index again (tools/ir3_wrong_index.patch), so the '
          'headset may take another element. Pick the element without an index, as in "i == 0 ? a[0] : a[1]"')
# The programs Godot asks for when a mesh gets its material, in its order (RenderForwardMobile::
# _mesh_compile_pipelines_for_surface): they draw until the specialised one is compiled. The app has
# no shadows, and only the shaders that write depth get the last two.
UBERSHADER = ('for one eye', 'for both eyes', 'for a shadow', "for both eyes' shadow")
# ir3_compiler.c, gen 7: constants (vec4) a vertex and a fragment program may have together, and at
# which each of them stays if they exceed that
CONSTANTS = 512
CONSTANTS_SAFE = 100


def shaders():
    """What has to come, in order: every shader, each with its other program after it, then WRONG."""
    files = sorted((GODOT / 'shaders').glob('*.gdshader'))
    return [name for p in files for name in [p.name] + [p.name + '+lines'] * bool(LINES.search(p.read_text()))] + [WRONG]


def sections(text):
    """{shader: (what was asked for, its programs in order)}, a program {stage: [variants]}, and if the
    compiler complained outside the sections too."""
    result = {}
    shader = programs = block = None
    wrong = outside = False                         # wrong: the program whose lines come next is
    for m in LINE.finditer(text):
        if m['wrong']:
            if shader:
                wrong = True
            else:
                outside = True
        elif m['edge'] == 'ing':
            if shader or m['shader'] in result:
                raise ValueError(f'{m["shader"]}: begins inside {shader} or for the second time')
            shader, programs, block = m['shader'], {}, None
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
            if wrong:
                raise ValueError(f'{shader}: no lines of the program the compiler complained of')
            result[shader] = m['asked'], list(programs.values())
            shader = None
        elif m['starts']:
            block = dict(stage=m['starts'], code=m['code'], wrong=wrong, fields=[], lines=[])
            wrong = False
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
    return result, outside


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
    print(f'{name}: ' + ('{instr} instr ({nops} nops), {dwords} dwords, {full} full regs, {max_waves} waves of ' + str(waves)
          + ', {cat4} cat4, {cat5} cat5, {loops} loops, {constlen} constants, code {code:.8}').format_map(stats))
    if full:
        for raw in stats['lines']:
            print('    ' + re.sub(r' prog \d+/\d+', '', raw))


def named(found):
    """(name, ubershader's use or '', stage, variants, the number of the one Turnip draws with) of every
    program that sections() found."""
    for shader, (asked, programs) in found.items():
        if shader.endswith('.gd'):                  # compute: the names in the order of compiling
            names = asked.split()
            if [set(p) for p in programs] != [{'CL'}] * len(names):
                raise ValueError(f'{shader}: built {names}, compiled {len(programs)} programs')
            for name, program in zip(names, programs):
                yield f'{shader} {name}', '', 'CL', program['CL'], 0
            continue
        for use, vertex, fragment in pipelines(shader, asked, programs):
            picks = runs(vertex, fragment)
            for stage, variants in {**fragment, **vertex}.items():
                yield f'{shader} {STAGES[stage]}' + (f', ubershader {use}' if use else ''), use, stage, variants, picks[stage]


def report(log, full=False):
    found, outside = sections(log.replace('MESA: info: ', ''))
    expected = shaders()
    if [name for name in found if not name.endswith('.gd')] != expected:
        raise ValueError(f'expected the shaders {expected}, got {list(found)}')
    programs = list(named(found))
    wrong = [name for name, _, _, variants, _ in programs if any(v['wrong'] for v in variants)]
    game = [name for name in wrong if not name.startswith(WRONG)]
    if game:                                        # first: WRONG has check_grid.gdshader's mistakes too
        raise ValueError(f'{"; ".join(game)}: {ADVICE}')
    if outside:                                     # the app's shaders come again in the sections, Godot's own don't
        raise ValueError(f'a shader that has no section, one of Godot\'s own maybe: {ADVICE}')
    known = [name for name, *_ in programs if name.startswith(f'{WRONG} fragment')]
    if wrong != known:
        raise ValueError(f'{WRONG}: the compiler should get {known} wrong and say so, it complained of {wrong}. If it '
                         'gets them right now, tools/ir3_wrong_index.patch can go')
    for name, use, stage, variants, pick in programs:
        if name.startswith(WRONG) or use and not full:
            continue
        show(name, variants[pick], full)


if __name__ == '__main__':
    try:
        report(Path(sys.argv[1]).read_text(errors='replace'), bool(sys.argv[2]))
    except ValueError as e:
        sys.exit(f'adreno_stats.py: {e}')
