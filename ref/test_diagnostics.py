"""Exercise the compiled shader paths, including ordinary shaders without the diagnostic preamble."""
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import in_box  # noqa: F401
import moderngl
import numpy as np
from geo import Space
from inputs import GODOT, LAYOUT, check_layout
from test_gpu import HEADER, SHADERS, Gpu, UsageError, cli, godot_literals, search_trials, sweep_check


class DiagnosticTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = moderngl.create_standalone_context(backend='egl', require=430)

    @classmethod
    def tearDownClass(cls):
        cls.ctx.release()

    def test_numeric_tokens(self):
        comments = '// /* 1e-20\n/* 1e-20 */\n#include "res://v1.2/1e-20"\n'
        self.assertEqual(godot_literals(comments + 'vec2(.5, 1E-20)'), comments + 'vec2(0.5, 0.0)')

    def test_unknown_modes_and_empty_selections(self):
        for args in (['missing'], ['-missing'], ['profile', 'missing'], ['eye', '-eye'],
                     ['--piece', '0', 'missing'], ['--piece', '0', 'eye', 'extra']):
            with self.subTest(args=args), self.assertRaises(UsageError):
                cli(args)

    def test_stale_compiled_layout(self):
        for key in ('GEO_XN', 'BODY_SLOTS', 'LENS_MAX'):
            with self.subTest(key=key), patch.dict(LAYOUT, {key: LAYOUT[key] + 1}), \
                    self.assertRaisesRegex(RuntimeError, 'compiled layout'):
                Gpu(self.ctx, Space())

    def test_packed_body_limits(self):
        check_layout(dict(LAYOUT, BODY_SLOTS=32))
        for changes in (dict(BODY_SLOTS=33), dict(LENS_MAX=31)):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                check_layout(dict(LAYOUT, **changes))

    def test_missing_counter_and_no_op_faults(self):
        gpu = Gpu(self.ctx, Space())
        with self.assertRaisesRegex(ValueError, 'unknown GPU mode'):
            gpu.run(20, [])
        with self.assertRaisesRegex(RuntimeError, 'counter'):
            search_trials(gpu, np.zeros((16, 3)))
        with self.assertRaisesRegex(RuntimeError, 'NaN'):
            search_trials(gpu, np.tile([0, 4, 0], (16, 1)), np.full(16, 4))

    def test_reformat_and_wrong_logarithm(self):
        def measure(shaders):
            s = Space()
            gpu = Gpu(self.ctx, s, shaders=shaders)
            output = StringIO()
            with redirect_stdout(output):
                failed = sweep_check('app', s, gpu, np.random.default_rng(42))
            return failed, output.getvalue()

        with tempfile.TemporaryDirectory() as directory:
            shaders = Path(directory)
            for path in SHADERS.glob('*.gdshaderinc'):
                # Break all the old statement/call spellings, keeping macro declarations valid.
                lines = path.read_text().splitlines(keepends=True)
                spaces = str.maketrans({'(': ' ( ', ')': ' ) ', ',': ' , ', '\t': '  ', ';': ' ;'})
                (shaders / path.name).write_text(''.join(
                    line if line.lstrip().startswith('#') else line.translate(spaces) for line in lines))
            baseline = measure(SHADERS)
            self.assertEqual(baseline[0], 0, baseline[1])
            self.assertEqual(measure(shaders), baseline)
            geo = shaders / 'geo.gdshaderinc'
            source = geo.read_text()
            # The compiler accepts both mutations. The probe must catch disabled emulation.
            for flag, error in [('sin', 'Turnip'), ('cos', 'Turnip')]:
                geo.write_text(f'#undef {flag}\n' + source)
                with self.subTest(flag=flag), self.assertRaisesRegex(RuntimeError, error):
                    Gpu(self.ctx, Space(), shaders=shaders)
            # A calculation error must instead reach the independent reference.
            geo.write_text('#define log log2\n' + source + '\n#undef log\n')
            failed, output = measure(shaders)
            self.assertEqual(failed, 1, output)
            self.assertIn('FAIL app: sweep from the origin', output)



if __name__ == '__main__':
    unittest.main()
