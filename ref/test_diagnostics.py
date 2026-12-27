"""Exercise the compiled shader paths, including ordinary shaders without the diagnostic preamble."""
from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import in_flake  # noqa: F401
import moderngl
import numpy as np
import app
from geo import Space, app_profile
from inputs import GODOT, LAYOUT, check_layout
from test_app import table_check
from test_gpu import HEADER, SHADERS, Gpu, UsageError, cli, godot_literals, search_trials, sweep_check


class DiagnosticTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ctx = moderngl.create_standalone_context(backend='egl', require=430)
        cls.uploads, = app.uploads([app_profile()])

    @classmethod
    def tearDownClass(cls):
        cls.ctx.release()

    def test_numeric_tokens(self):
        comments = '// /* 1e-20\n/* 1e-20 */\n#include "res://v1.2/1e-20"\n'
        self.assertEqual(godot_literals(comments + 'vec2(.5, 1E-20)'), comments + 'vec2(0.5, 0.0)')

    def test_unknown_modes_and_empty_selections(self):
        for args in (['missing'], ['-missing'], ['profile', 'missing'], ['eye', '-eye'],
                     ['--piece', '0', 'missing', ''], ['--piece', '0', 'eye']):
            with self.subTest(args=args), self.assertRaises(UsageError):
                cli(args)

    def test_app_table_faults(self):
        # Limits loosened past any of these would let a misplaced or a coarser table by.
        def moved(table, axis, at=slice(None)):
            out = table.swapaxes(0, axis).copy()
            out[at] = np.roll(out, 1, 0)[at]
            return out.swapaxes(0, axis)

        table = self.uploads['g_tab']
        faults = {'every column one on': moved(table, 1), 'every row one on': moved(table, 0),
                  'one column': moved(table, 1, 77), 'one row': moved(table, 0, 20),
                  'turn and length changed over': table[..., ::-1], 'half floats': table.astype('f2').astype('f4')}
        self.assertTrue(table_check('as it is', Space(), self.uploads))
        for name, fault in faults.items():
            with self.subTest(fault=name), redirect_stdout(StringIO()):
                self.assertFalse(table_check(name, Space(), dict(self.uploads, g_tab=fault)))

    def test_stale_compiled_layout(self):
        for key in ('GEO_XN', 'BODY_SLOTS', 'LENS_MAX'):
            with self.subTest(key=key), patch.dict(LAYOUT, {key: LAYOUT[key] + 1}), \
                    self.assertRaisesRegex(RuntimeError, 'compiled layout'):
                Gpu(self.ctx, Space(), self.uploads)

    def test_packed_body_limits(self):
        # 18 ranges per body. The last of 28 fits in nine bits, the 29th spills.
        check_layout(dict(LAYOUT, BODY_SLOTS=28, TAIL_STRIPS=8))
        for changes in (dict(BODY_SLOTS=29, TAIL_STRIPS=8), dict(BODY_SLOTS=32, TAIL_STRIPS=1),
                        dict(BODY_SLOTS=16, TAIL_STRIPS=14), dict(LENS_MAX=31),
                        dict(ZC_ITEMS=15), dict(ZC_ITEMS=32)):
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                check_layout(dict(LAYOUT, **changes))

    def test_missing_counter_and_no_op_faults(self):
        gpu = Gpu(self.ctx, Space(), self.uploads)
        with self.assertRaisesRegex(ValueError, 'unknown GPU mode'):
            gpu.run(99, [])
        with self.assertRaisesRegex(RuntimeError, 'counter'):
            search_trials(gpu, np.zeros((16, 3)))
        with self.assertRaisesRegex(RuntimeError, 'NaN'):
            search_trials(gpu, np.tile([0, 4, 0], (16, 1)), np.full(16, 4))

    def test_reformat_and_wrong_logarithm(self):
        def measure(shaders):
            s = Space()
            gpu = Gpu(self.ctx, s, self.uploads, shaders=shaders)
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
            # The compiler accepts all three mutations. The probes must catch
            # disabled emulation even on hardware that already rounds the weights.
            for flag, error in [('REF_GEOMETRY', '1/256'), ('sin', 'Turnip'), ('cos', 'Turnip')]:
                geo.write_text(f'#undef {flag}\n' + source)
                with self.subTest(flag=flag), self.assertRaisesRegex(RuntimeError, error):
                    Gpu(self.ctx, Space(), self.uploads, shaders=shaders)
            # A calculation error must instead reach the independent reference.
            geo.write_text('#define log log2\n' + source + '\n#undef log\n')
            failed, output = measure(shaders)
            self.assertEqual(failed, 1, output)
            self.assertIn('FAIL app: sweep from the origin', output)

    def floor(self, force):
        prefix = '\n'.join(f'#define {k}(test) {str(v).lower()}' for k, v in force.items())
        sources = [(SHADERS / f'{name}.gdshaderinc').read_text() for name in ('layout', 'geo', 'look', 'lens')]
        kernel = (Path(__file__).with_name('floor_probe.glsl')).read_text()
        program = self.ctx.compute_shader('\n'.join((HEADER, prefix, '#define LENS_PLANE_CULL',
            'vec4 lens_body[4], lens_cull[4]; vec2 lens_n;', *sources, kernel)))
        # A fixed fixture, independent of changes to the initial scene.
        for k, v in dict(g_prof=(3, 1, 4, 4 + np.pi/2), g_prof2=(4, 0, 3, 0),
                         g_lift=5, g_tabx=(0, 1, 2, 2)).items():
            if k in program:
                program[k] = v
        texture = self.ctx.texture((2, 2), 2, dtype='f4', data=bytes(32))
        texture.use(0)
        out = self.ctx.buffer(reserve=4 * 16)
        out.bind_to_storage_buffer(1)
        program.run()
        return np.frombuffer(out.read(), 'f4').reshape(4, 4).T

    def test_floor_paths(self):
        paths = json.loads((GODOT / 'tests/floor_paths.json').read_text())
        self.assertEqual(set(paths), {'straight_floor', 'straight_sky', 'flat_floor', 'flat_sky',
                                      'flat_body', 'fillet_floor', 'cylinder_floor'})
        enters, way, bare, body = self.floor({})
        np.testing.assert_array_equal(enters, [1, 1, 1, 0])
        np.testing.assert_array_equal(bare, [1, 0, 1, 0])
        np.testing.assert_array_equal(body, [2, 0, 2, 0])
        self.assertEqual(len(set(way)), 4)  # distinguish the three eye positions and the miss
        for name, path in paths.items():
            with self.subTest(path=name):
                eye, target = name.split('_')
                hit, distance, floor, sphere = self.floor(path['force'])
                np.testing.assert_array_equal(hit, int(eye != 'straight'))
                expected = dict(flat=way[0], fillet=way[1], cylinder=way[2], straight=0)
                np.testing.assert_array_equal(distance[:3], expected[eye])
                kind = int(target == 'floor')
                np.testing.assert_array_equal(floor, bare if target == 'body' else kind)
                with_body = [2, kind, 2, kind] if eye == 'straight' else (2 if target == 'body' else kind)
                np.testing.assert_array_equal(sphere, with_body)


if __name__ == '__main__':
    unittest.main()
