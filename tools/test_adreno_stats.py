"""Compiler coverage must not depend on ir3's program order or number of variants."""
from contextlib import redirect_stdout
from io import StringIO
import unittest

from adreno_stats import programs, report


def program(key, size, colour=True):
    p = f'; FRAG prog {key}:'
    return f"""; FRAG: outputs: {'r0.x (FRAG_RESULT_DATA0)' if colour else ''}
; FRAG: inputs: r1.z
{p} {size} instr, 5 nops
{p} 0 half, 12 full, 180 constlen
{p} 3 cat4, 2 cat5
{p} 2 loops
{p} 8 max_waves, 1 double_threadsize
"""


def run(body, end='variant end\n', path='straight_floor'):
    output = StringIO()
    with redirect_stdout(output):
        report('variant straight_floor\n' + body + end, 'paths', path)
    return output.getvalue()


class CompilerTests(unittest.TestCase):
    def test_equal_size_programs_keep_their_order_by_metrics(self):
        a = program('1/1', 2954)
        b = program('1/3', 2954).replace('5 nops', '7 nops')
        vertex = program('2/1', 1201).replace('FRAG', 'VERT')

        def scene(text):
            output = StringIO()
            with redirect_stdout(output):
                report(text + vertex, 'scene')
            return output.getvalue()

        self.assertEqual(scene(a + b), scene(b + a))

    def test_interleaved_compiler_threads(self):
        a = program('1/1', 1300)
        b = program('2/1', 1000)
        vertex = a.replace('FRAG', 'VERT')
        # A compiler thread can print anything between two lines of statistics,
        # even lines for another program of the same stage.
        lines = [text.splitlines(True) for text in (a, b, vertex)]
        mixed = ''.join(''.join(group) + 'MESA: info: add.f r8.x, c150.w, r8.x\n' for group in zip(*lines))
        self.assertEqual(programs(mixed, 'VERT'), programs(vertex, 'VERT'))
        self.assertEqual(programs(mixed, 'FRAG'), programs(a + b, 'FRAG'))
        self.assertEqual(run(mixed), run(a + b))

    def test_no_guessing_if_colour_and_depth_cannot_be_distinguished(self):
        colour = program('1/1', 1300).splitlines(True)
        depth = program('3/1', 25, False).splitlines(True)
        mixed = ''.join(x + y for x, y in zip(colour, depth))
        with self.assertRaisesRegex(ValueError, 'ambiguous'):
            run(mixed + program('2/1', 1000))

    def test_unknown_report(self):
        with self.assertRaisesRegex(ValueError, 'unknown Adreno report'):
            report('', 'missing')

    def test_compare_programs_not_individual_variants(self):
        generic = program('1/1', 1300) + program('1/2', 1290)
        floor = program('2/2', 990) + program('2/1', 1000)
        depth = program('3/1', 25, False)
        result = run(generic + depth + floor)
        self.assertEqual(result, run(floor + generic + depth))
        self.assertEqual(result.count(' instr '), 2)
        self.assertIn('/1: 1000 instr', result)
        self.assertIn('/2: 990 instr', result)

    def test_incomplete_or_unexpected_results_are_errors(self):
        pair = program('1/1', 1300) + program('2/1', 1000)
        for body in ('', program('1/1', 1300), pair + program('1/1', 1300), pair + program('2/2', 1300),
                     pair + program('2/2', 990)[:-30], pair + program('3/1', 25)):
            with self.subTest(body=body), self.assertRaises(ValueError):
                run(body)
        for end, path in [('', 'straight_floor'), ('variant end\n', ''), ('variant end\n', 'missing')]:
            with self.subTest(end=end, path=path), self.assertRaises(ValueError):
                run(pair, end, path)


if __name__ == '__main__':
    unittest.main()
