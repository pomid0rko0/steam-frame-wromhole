"""Two reports of adreno_stats.sh can be compared only if nothing but the shaders changes them, and
if a log that doesn't hold every program is refused."""
from contextlib import redirect_stdout
from io import StringIO
import unittest
from unittest import mock

import adreno_stats
from adreno_stats import GODOT, report

SHADERS = sorted(p.name for p in (GODOT / 'shaders').glob('*.gdshader'))
COMPUTE = 'compiling foveation.gd\n{}compiled foveation.gd: eyes floor\n'


def variant(stage, prog, size, constants=80):
    p = f'; {stage} prog {prog}:'
    return f"""NIR (final form) for {stage} shader (null):
Native code for unnamed {stage} shader (null) with sha1 {size:040x}:
; {stage}: inputs: r1.z
{p} {size} instr, 5 nops, 7 non-nops
{p} 0 last-baryf, 0 half, 12 full, {constants} constlen
{p} 1 cat0, 3 cat4, 2 cat5
{p} 2 loops
{p} 8 max_waves, 1 double_threadsize
"""


def pipeline(prog, size, vertex=(80,), fragment=(80,)):
    """What ir3 prints for a vertex and a fragment program with these constants per variant."""
    out = ''
    for i, n in enumerate(vertex):
        out += variant('VERT', f'{prog}/{2 * i + 1}', size + 100 + i, n) + variant('BVERT', f'{prog}/{2 * i + 2}', size + 50 + i, n)
    for i, n in enumerate(fragment):
        out += variant('FRAG', f'{prog + 1}/{i + 1}', size + i, n)
    return out


def section(name, prog=50, size=1000, body=None, asked='1 ubershader, 1 specialised'):
    body = pipeline(prog, size + 1000) + pipeline(prog + 2, size) if body is None else body
    return f'compiling {name}\n{body}compiled {name}: {asked}\n'


def app(changed='', **kwargs):
    """A log of every shader; changed: the one that gets the arguments."""
    log = 'the app starts\n' + pipeline(1, 9000)
    for i, name in enumerate(SHADERS):
        log += section(name, **kwargs) if name == changed else section(name, prog=50 + 4 * i)
    return log


def run(log, *args):
    output = StringIO()
    with redirect_stdout(output):
        report(''.join('MESA: info: ' + s if s.startswith((';', 'N')) else s for s in log.splitlines(True)), *args)
    return output.getvalue().splitlines()


class CompilerTests(unittest.TestCase):
    def test_a_change_shows_in_its_shader_only(self):
        before = run(app())
        self.assertEqual(len(before), 3 * len(SHADERS))
        after = run(app('floor_sample.gdshader', size=1001))
        changed = [b.split(':')[0] for a, b in zip(before, after, strict=True) if a != b]
        self.assertEqual(changed, ['floor_sample.gdshader fragment', 'floor_sample.gdshader vertex', 'floor_sample.gdshader vertex for binning'])

    def test_the_numbers_of_programs_are_not_reported(self):
        for full in (False, True):
            self.assertEqual(run(app(), full), run(app('floor_sample.gdshader', prog=700), full))

    def test_code_shows_a_change_the_statistics_miss(self):
        log = app()
        sha = f'{1000:040x}'
        self.assertNotEqual(run(log), run(log.replace(sha, 'f' + sha[1:])))

    def test_specialised_programs_and_ubershaders_with_full(self):
        fragments = [s for s in run(app(), True) if s.startswith('floor_sample.gdshader fragment')]
        self.assertEqual([s.split(' instr')[0] for s in fragments],
                         ['floor_sample.gdshader fragment, ubershader for one eye: 2000', 'floor_sample.gdshader fragment: 1000'])
        self.assertIn('floor_sample.gdshader fragment: 1000 instr (5 nops), 12 full regs, 8 waves of 128, '
                      '3 cat4, 2 cat5, 2 loops, 80 constants', '\n'.join(run(app())))

    def test_the_variant_the_driver_runs(self):
        # over 512 constants together the longer program goes down to its variant with 100 at most
        for vertex, fragment, sizes in [((200, 90), (312, 88), [1000, 1100, 1050]),
                                        ((200, 90), (316, 88), [1001, 1100, 1050]),
                                        ((316, 90), (200, 88), [1000, 1101, 1051]),
                                        ((440, 90), (450, 88), [1001, 1101, 1051])]:
            body = pipeline(5, 1000, vertex, fragment)
            lines = run(app('floor_sample.gdshader', body=body, asked='0 ubershader, 1 specialised'))
            got = [int(s.split(': ')[1].split()[0]) for s in lines if s.startswith('floor_sample.gdshader')]
            with self.subTest(vertex=vertex, fragment=fragment):
                self.assertEqual(got, sizes)

    def test_compute_programs_by_name(self):
        log = app() + COMPUTE.format(variant('CL', '7/1', 405) + variant('CL', '8/1', 1672) + variant('CL', '8/2', 1600))
        self.assertEqual([s.split(' instr')[0] for s in run(log)[-2:]], ['foveation.gd eyes: 405', 'foveation.gd floor: 1672'])

    def test_registers_kept_in_memory_are_an_error(self):
        body = variant('CL', '7/1', 405) + variant('CL', '8/1', 1672).replace(f'{1672:040x}:\n', f'{1672:040x}:\n(sy)(ss)ldp.f32 r5.x, p[r0.w+8], 1\nstp.u32 p[r0.w], r1.x, 1\n', 1)
        with self.assertRaisesRegex(ValueError, '^foveation.gd floor: 2 loads'):
            run(app() + COMPUTE.format(body))
        with mock.patch.dict(adreno_stats.IN_MEMORY, {'foveation.gd floor': 2}):
            run(app() + COMPUTE.format(body))
        with mock.patch.dict(adreno_stats.IN_MEMORY, {'foveation.gd floor': 1}), self.assertRaisesRegex(ValueError, ': 2 loads'):
            run(app() + COMPUTE.format(body))

    def test_a_program_missing_is_an_error(self):
        pair = pipeline(50, 2000) + pipeline(52, 1000)
        for name, body in dict(nothing='', specialised=pipeline(50, 2000), fragment=pair[:pair.rindex('NIR')],
                               extra=pair + pipeline(54, 30), statistics=pair[:pair.rindex('; FRAG')],
                               twice=pair + pair[pair.rindex('; FRAG'):]).items():
            with self.subTest(name), self.assertRaisesRegex(ValueError, '^floor_sample.gdshader: '):
                run(app('floor_sample.gdshader', body=body))
        for body in ('', variant('CL', '7/1', 405)):
            with self.subTest(compute=body), self.assertRaisesRegex(ValueError, '^foveation.gd: '):
                run(app() + COMPUTE.format(body))

    def test_mixed_threads_are_an_error(self):
        a, b = (variant('FRAG', key, 1000).splitlines(True) for key in ('53/1', '55/1'))
        body = pipeline(50, 2000) + variant('VERT', '52/1', 1100) + variant('BVERT', '52/2', 1050)
        with self.assertRaisesRegex(ValueError, 'mixed lines'):
            run(app('floor_sample.gdshader', body=body + ''.join(x + y for x, y in zip(a, b))))

    def test_an_unfinished_log_is_an_error(self):
        log = app()
        self.assertGreater(log.count('compiling'), 1)
        for end in (log.rindex('compiled'), log.rindex('compiling')):
            with self.assertRaises(ValueError):
                run(log[:end])
        with self.assertRaisesRegex(ValueError, 'expected the shaders'):
            run('')



if __name__ == '__main__':
    unittest.main()
