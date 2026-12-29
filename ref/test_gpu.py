"""The shaders' geometry (godot/shaders/geo.gdshaderinc) on a GPU, float32,
against float64: headless (EGL), as a compute shader, with the uniforms and the table the app itself
gives its shaders (app.py; what is in them: test_app.py), for PROFILES below: standard throats
and, for the floor, three other pairs of radii on the app's cylinder.
Every built-in sin and cos goes through the headset driver's range reduction
(diagnostics.glsl). The table is read by texelFetch and interpolated by the shader itself.
  sweep and length from a ray's origin: against quadrature of the integrals (ref/geo.py, exact);
  which way the eye sees a point, the first image (geo_see): rays shot by DOP853 from an eye to a
    point within its first half turn, the GPU given the point must find that ray (angle) and its
    length, no ray of its search coming out not finite; half of them launched within a hair to a
    third of a radian of the tangent, eyes also at the cylinder's end;
  every image (geo_see_image, the field lines' vertices): points along long rays shot by DOP853, eyes in
    and out of the zone, a third of them launched near the tangent and a third with b next to r_min,
    a tenth radial; a quarter of the points on the line through the eye and the centre (a turn of a
    whole number of pi, alpha 0 or pi exactly);
    the image a point is of is the ray's turn in its plane up to there (j = 0, 1, 2... as turns
    alpha, 2 pi - alpha, 2 pi + alpha...), and the GPU given that image must find that ray
    (direction as a tangent vector at the eye) and its length; on the app's throat up to j >= 7;
  both also with a quarter of the search's rays made NaN: every vertex still a number, never the
    stand-in (the angular error under fault injection is diagnostic only);
  a ray's way out of the curved zone (geo_exit_way, each pixel's): rays from eyes in the flat universes
    and in the zone, half near the tangent and a quarter with b next to r_min on either side, against
    ref/geo.py's leave (the sweeps by quadrature; itself checked against DOP853 on some of them):
    whether it enters the zone, the universe it leaves into, where (the exit point's direction from
    the centre), its direction there and its length; then where that line meets the floor (z =
    -lift, as lens.gdshaderinc finds it) within gpu.floor_seen, beyond which the haze leaves nothing of
    it. Where the exit is ill-posed (the reference's own exit moves by more than half a limit, or
    into the other universe, as the launch turns by ALPHA_TOL: next to b = r_min and the photon
    sphere, a ray grazing the zone's ball), the GPU's exit must be the reference's for a launch
    within ALPHA_TOL (found by bisection on the turn);
  the same by the eye's table (geo_xt, our own foveation's floor), on the same rays: its texels about
    each ray worked out as the table's pass does, the ray by the line between them or by
    geo_exit_way where the cell is not good;
  the floor in the zone (geo_floor): first contact along DOP853 rays from both worlds, also
    shooting backwards from known tangencies on sharp and broad fillets; and no ray that meets it is one of those
    an eye's row (zone_way.gdshaderinc) tells to be clear of it;
  the eye (geo_eye): against the head moved along its geodesic by RK4, the frame carried along;
  balls and cubes seen straight (geo_flat_vertex): positions in both flat sheets, including
    the winding in B, against the full frame of the body in float64;
See docs/geometry.md, «Точность» for coverage. Eye offsets are checked only on the app profile (main).
Every number of godot/shaders as Godot writes it into the GLSL it compiles (14 decimals): the same
float32; the GPU here is given them so written.
Each throat's checks run in pieces, each in a process of its own (a GPU context and random draws
of its own, seeded by the throat and the piece), as many at once as there are cores, the longest
first; their lines come throat by throat. Exit status 1 on any failure.
   python3 ref/test_gpu.py [numbers profile images exit eye floor]   (all, or those checks;
                                                                             -check: all but it)
With --seed N before them other random draws. A check has to hold on any of them."""
import math
from itertools import product
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import time
import in_flake  # noqa: F401 (first: into the flake's shell)
import numpy as np
import moderngl
from scipy import optimize
import app
from geo import Space, shoot, plane_rhs, app_profile, app_lift, leave
from inputs import APP, GODOT, LAYOUT, check_layout
from scipy import integrate

SHADERS = GODOT / 'shaders'
# Godot writes a shader's numbers into the GLSL it compiles as String::num does: 14 decimals, fewer
# above 10 (a smaller number comes out 0). Here the shaders' numbers are written so too, and the check
# 'numbers' wants every number of godot/shaders to stay the same float32 so written. Consume each
# comment or include path as one token: neither its numbers nor comment markers inside it count.
TOKEN = re.compile(r'//[^\n]*|/\*.*?\*/|"[^"\n]*"|'
                   r'(?<![\w.])(?P<number>(?:\d+\.\d*|\.\d+)(?:[eE][-+]?\d+)?|\d+[eE][-+]?\d+)(?![\w.])', re.S)


def godot_number(text):
    v = float(text)
    t = '%.*f' % (max(14 - (int(np.floor(np.log10(abs(v)))) if abs(v) > 10 else 0), 0), v)
    t = t.rstrip('0') if '.' in t else t + '.'
    return t + '0' if t.endswith('.') else t


def godot_literals(src):
    return TOKEN.sub(lambda m: godot_number(m[0]) if m['number'] else m[0], src)


# The long one is no whole number: float32 holds 41 itself, and what other lengths lose to rounding
# would not show.
STANDARD = {'the app': app_profile(), 'h = R': (3.0, 1.0, 1.0), 'crease, h < R': (3.0, 0.4, 1.0),
            'long, h = 40.685': (3.0, 40.685, 1.0)}
# Hold the cylinder length and random draws fixed while varying both radii.
PROFILES = STANDARD | {f'r = {r}, R = {R}': (r, R + APP['half_length_m'] - APP['fillet_radius_m'], R)
                       for r, R in [(4, 0.5), (1.5, 3.5), (0.8, 8)]}
LIFT = app_lift()           # the floor at z = -LIFT
# the limits: radians of sweep (with a share of the sweep for long rays round the photon sphere),
# radians of direction (the headset's pixel is about 1e-3: half a pixel 5e-4), metres; a ray's length
# only orders bodies in depth and hazes the floor: a share of it
SWEEP_ABS, SWEEP_REL = 5e-5, 1e-5
DIRECTION = 5e-4
LENGTH_REL = 1e-2
FLOOR_ABS, FLOOR_REL = 1e-3, 2e-3     # metres where a pixel's ray meets the floor, and a share of its way
ALPHA_TOL = 1e-5             # radians of launch (a hundredth of a pixel): an ill-posed exit is the GPU's
EYE_POS, EYE_AXES = 2e-5, 3e-4
CHORD = 5e-5                 # metres off a body's surface (a ball's chord, a cube's slab)
IMAGE_S = 100.0              # m: the longest ray the images' points are taken along
IMAGE_J = 7                  # the app's throat: images up to at least this one

HEADER = '''#version 430
layout(local_size_x=64) in;
uniform vec4 g_prof; uniform vec4 g_prof2; uniform vec4 g_tabx; uniform sampler2D g_tab; uniform float g_lift;
uniform float g_beta;
uniform float head_l; uniform vec3 head_n; uniform vec4 head_f[3]; uniform vec3 head_pos;
uniform vec3 vb0; uniform vec3 vb1; uniform vec3 vb2;
layout(std430, binding=0) buffer In { vec4 inp[]; };
layout(std430, binding=1) buffer Out { vec4 outp[]; };
uniform int mode;
uniform int in_per;         // vec4s in and out per case
uniform int out_per;
'''

KERNEL = '''
void main() {
	int i = int(gl_GlobalInvocationID.x);
	int I = in_per * i, O = out_per * i;
	vec4 a = inp[I], c = inp[I + 1];
	if (mode == 0) {            // a = (b, |l|, b - rho0, r - b): (psi, len) from the origin
		vec2 sweep = geo_from_origin(a.x, geo_sigma(a.z), a.y, a.w);
		outp[O] = vec4(sweep, 0.0, 0.0);
	} else if (mode == 1) {     // Read constants from the compiled shader, including constant expressions.
		outp[O] = vec4(LOOK_HAZE, 0.0, 0.0, 0.0);
		outp[O + 1] = vec4(sin (a.x), cos /* built-in */ (a.y), GEO_ITERS, GEO_SPARE);
		#include_layout_probe
	} else if (mode == 2) {     // a = (eye l, n), c = (point l, n): direction, search as in mode 6
		float len, fell; vec4 arr;
		vec4 d = geo_see(a.x, a.yzw, c.x, c.yzw, len, arr, fell);
		outp[O] = vec4(d.x, length(d.yzw), len, 0.0);
		outp[O + 1] = vec4(0.0, fell, ref_rays, ref_injected);
	} else if (mode == 3) {     // a = the eye's place in the room: (l, n), then ex, ey, ez
		mat4 iv = mat4(vec4(vb0, 0.0), vec4(vb1, 0.0), vec4(vb2, 0.0), vec4(a.xyz, 1.0));
		float el; vec3 en; vec4 ex, ey, ez;
		geo_eye(iv, vec3(0.0), el, en, ex, ey, ez);
		outp[O] = vec4(el, en); outp[O + 1] = ex; outp[O + 2] = ey; outp[O + 3] = ez;
	} else if (mode == 5 || mode == 10) {   // a = (eye l, n), c = a ray (tangent vector there): (hit, sheet, way,
		// the way to the floor or -1), pos, dir, the floor's point; the eye's numbers as foveation.gdshaderinc
		// works them out, the floor along the line out as lens.gdshaderinc finds it. 10: the way across
		// by the eye's table (geo_xt), its texels k and k + 1 worked out here as foveation's table pass
		// works them out; and 1 in the floor's point's .w if the ray took the table's line, not geo_exit_way
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		float ca, sa, b, gap, sigma;
		vec3 t;
		bool hit = geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma);
		float sheet = a.x < 0.0 ? -1.0 : 1.0, way = 0.0, took = 0.0;
		vec3 pos = eye.x * a.yzw, dir = ca * a.yzw + sa * t;
		if (hit) {
			bool outw = ca >= 0.0;
			vec3 w;
			if (mode == 5) {
				w = geo_exit_way(al, eye, b, sigma, gap, outw);
			} else {
				vec2 xr = geo_xt_range(al, eye);
				int k;
				float x = geo_xt_place(al, b, gap, sigma, xr, k);
				vec4 ta = geo_xt_texel(al, eye, outw, xr, k), tc = geo_xt_texel(al, eye, outw, xr, k + 1);
				took = ta.w;
				w = took > 0.5 ? geo_xt_way(ta, tc, x, al, b, sigma, outw) : geo_exit_way(al, eye, b, sigma, gap, outw);
			}
			if (w.z > 0.5) sheet = -sheet;
			geo_exit_at(a.yzw, t, b, w.x, pos, dir);
			way = w.y;
		}
		float ft = dir.z < 0.0 ? (-g_lift - pos.z) / dir.z : -1.0;
		outp[O] = vec4(hit ? 1.0 : 0.0, sheet, way, ft < 0.0 ? -1.0 : way + ft);
		outp[O + 1] = vec4(pos, 0.0);
		outp[O + 2] = vec4(dir, 0.0);
		outp[O + 3] = vec4(pos.xy + max(ft, 0.0) * dir.xy, 0.0, took);
	} else if (mode == 6) {     // a = (eye l, n), c = (point l, n), (t, alpha), (image): the direction, (len, fell)
		vec4 e = inp[I + 2];
		float len, fell; vec4 arr;
		vec4 d = geo_see_image(a.x, a.yzw, c.x, c.yzw, e.xyz, e.w, int(inp[I + 3].x), len, arr, fell);
		outp[O] = d;
		outp[O + 1] = vec4(len, fell, ref_rays, ref_injected);
	} else if (mode == 19) {    // a = (eye l, n), c = a ray there: the floor before the ray leaves the zone
		// (geo_floor): (0 none, 1 in the zone, 2 before it; psi, l, way), (r, wd, exit sheet or 0, turn)
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		float ca, sa, b, gap, sigma;
		vec3 t;
		bool hit = geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma);
		GeoFloor f;
		f.psi = 0.0; f.l = 0.0; f.way = 0.0; f.r = 0.0; f.wd = 0.0;
		int code = 0;
		float turn = 0.0, sheet = 0.0;
		if (hit) {
			vec3 way = geo_exit_way(al, eye, b, sigma, gap, ca >= 0.0);
			turn = way.x;
			sheet = (a.x < 0.0 ? -1.0 : 1.0) * (way.z > 0.5 ? -1.0 : 1.0);
			code = geo_floor(a.x, eye, a.yzw, t, ca, sa, b, gap, sigma, turn, f);
		}
		outp[O] = vec4(float(code), f.psi, f.l, f.way);
		outp[O + 1] = vec4(f.r, f.wd, sheet, turn);
	} else if (mode == 20) {    // a = (eye l, n), c = a ray there: (geo_floor's code, 1 if the eye's row (foveation's
		// ZONE_FLOOR) has it clear of the floor all through the zone; the way, the ray's plane's z)
		float al = abs(a.x);
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
		float ca, sa, b, gap, sigma;
		vec3 t;
		outp[O] = vec4(-1.0);
		if (geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma)) {
			GeoFloor f;
			int code = geo_floor(a.x, eye, a.yzw, t, ca, sa, b, gap, sigma, geo_exit_way(al, eye, b, sigma, gap, ca >= 0.0).x, f);
			float wide = GEO_PI / FLOOR_BINS.0, k = floor(geo_atan2(sa, ca) / wide);
			vec2 clear = zone_span_clear(zone_chi_clear(a.x, eye, a.yzw, k * wide), zone_chi_clear(a.x, eye, a.yzw, min((k + 1.0) * wide, GEO_PI)));
			outp[O] = vec4(float(code), t.z > clear.x && t.z < clear.y ? 1.0 : 0.0, f.way, t.z);
		}
	} else if (mode == 17) {    // a = centre, c = (mesh vertex, size), E1, E2: a flat body's vertex
		vec4 E3;
		outp[O] = geo_flat_vertex(a, inp[I + 2], inp[I + 3], c.xyz, c.w, E3);
	}
}'''


def shader_source(*, faults=False, shaders=SHADERS):
    files = ('layout', 'geo', 'look', 'zone_way')
    geometry = '\n'.join((shaders / f'{name}.gdshaderinc').read_text() for name in files)
    diagnostic = Path(__file__).with_name('diagnostics.glsl').read_text()
    # Ask for every name in the CPU layout. Only the shader supplies the values.
    probe = '\n'.join(f'outp[O + {2 + i // 4}][{i % 4}] = float({name});' for i, name in enumerate(LAYOUT))
    bins = re.search(r'#define FLOOR_BINS (\d+)', (SHADERS / 'foveation.gdshaderinc').read_text())[1]
    kernel = KERNEL.replace('#include_layout_probe', probe).replace('FLOOR_BINS', bins)
    return '\n'.join((HEADER, '#define REF_NAN' if faults else '', diagnostic, godot_literals(geometry), kernel))


class Gpu:
    """The shaders of throat S with uploads, what the app gives them for it (app.uploads)."""
    def __init__(self, ctx, S, uploads, *, faults=False, shaders=SHADERS):
        self.ctx = ctx
        p = self.prog = ctx.compute_shader(shader_source(faults=faults, shaders=shaders))
        p['g_tab'] = 0
        for name in ('g_prof', 'g_prof2', 'g_lift', 'g_tabx'):
            p[name] = uploads[name]
        height, width, channels = uploads['g_tab'].shape
        self.tex = ctx.texture((width, height), channels, dtype='f4', data=uploads['g_tab'].tobytes())
        self.tex.filter = (moderngl.NEAREST, moderngl.NEAREST)
        self.tex.repeat_x = self.tex.repeat_y = False
        self._probe()

    def _probe(self):
        # For Turnip, 1e-8 rad disappears on adding 1/2, and 2^26 / (2 pi)
        # has no fractional bits left, so the two reduced angles are 0 and -pi.
        values = self.run(1, [[1e-8, 2**26, 0, 0, 0, 0, 0, 0]], out_per=2 + (len(LAYOUT) + 3) // 4)
        limits, trig = values[:2]
        if not np.array_equal(trig[:2], [0, -1]):
            raise RuntimeError(f'Turnip sin/cos reduction inactive: got {trig[:2]}, expected [0, -1]')
        compiled = dict(zip(LAYOUT, values[2:].ravel().tolist()))
        if compiled != LAYOUT:
            raise RuntimeError(f'compiled layout {compiled} differs from inputs.json {LAYOUT}; run python3 ref/inputs.py')
        check_layout(LAYOUT)
        # Where haze leaves less than half an 8-bit step of the floor's colour, its position is invisible.
        self.floor_seen = float(limits[0]) * np.log(2 * 255)
        self.iters, self.spare = map(int, trig[2:])

    def run(self, mode, rows, in_per=2, out_per=1):
        if mode not in (0, 1, 2, 3, 5, 6, 10, 17, 19, 20):
            raise ValueError(f'unknown GPU mode {mode!r}')
        rows = np.asarray(rows, 'f4').reshape(-1, 4 * in_per)
        n = len(rows)
        rows = np.vstack([rows, np.zeros(((-n) % 64, 4 * in_per), 'f4')])
        bi = self.ctx.buffer(rows.tobytes())
        bo = self.ctx.buffer(reserve=len(rows) * 16 * out_per)
        bi.bind_to_storage_buffer(0)
        bo.bind_to_storage_buffer(1)
        self.tex.use(0)
        self.prog['mode'] = mode
        self.prog['in_per'] = in_per
        self.prog['out_per'] = out_per
        self.prog.run(len(rows) // 64)
        return np.frombuffer(bo.read(), 'f4').reshape(-1, 4)[:n * out_per]


def unit(v):
    return v / np.linalg.norm(v)


def angle(a, b):
    """The angle between two vectors (any length), exact for small ones."""
    a, b = np.asarray(a, float), np.asarray(b, float)
    c = a @ b
    if len(a) == 3:
        s = np.linalg.norm(np.cross(a, b))
    else:
        s = np.sqrt(max((a @ a) * (b @ b) - c * c, 0.0))
    return float(np.arctan2(s, c))


def frame(rng):
    """A random unit en and a unit t orthogonal to it."""
    en = unit(rng.normal(size=3))
    t = rng.normal(size=3)
    return en, unit(t - np.dot(t, en) * en)


def check(name, ok, detail):
    print(('PASS ' if ok else 'FAIL ') + name + '  ' + detail, flush=True)
    return ok


def search_trials(gpu, trials, clean=None):
    """Compare the counts and the solver's own 'fell' to the expected injections,
    including early exits, retries and paths with no search."""
    fell, rays, injected = trials.T
    if not (np.isfinite(trials).all() and (rays >= 0).all() and (rays > 0).any()
            and (rays <= gpu.iters + gpu.spare).all() and np.isin(fell, (0, 0.5, 1)).all()):
        raise RuntimeError('missing or invalid ray search counter')
    if clean is None:
        if injected.any():
            raise RuntimeError('unexpected NaN injection in the clean shader')
    else:
        # PCG hash in diagnostics.glsl, computed here for the attempted rays only.
        i = np.arange(gpu.iters + gpu.spare, dtype=np.uint32)
        v = 16 * np.arange(len(rays), dtype=np.uint32)[:, None] + i
        s = v * 747796405 + 2891336453
        w = ((s >> ((s >> 28) + 4)) ^ s) * 277803737
        expected = (((w >> 22) ^ w) % 4 == 0) & (i < rays[:, None])
        if not np.array_equal(clean > 0, rays > 0):
            raise RuntimeError('NaN injection changed which points entered the search')
        if (not injected.any() or not np.array_equal(injected, expected.sum(axis=1))
                or not np.array_equal(fell > 0, injected > 0)):
            raise RuntimeError('the solver did not report the expected NaN injections')
        print(f'    NaN injection: {int(injected.sum())} of {int(rays.sum())} trials, {(fell > 0).sum()} searches affected')
    return rays, fell


def sweep_check(name, S, gpu, rng):
    # sweep and length from the origin; b as float32 has it, b - rho0 and r - b as the shaders
    # carry them, exact (geo_dr, geo_sigma); any number of turns
    rows, ref = [], []
    while len(rows) < 1500:
        b = float(np.float32(rng.uniform(0, S.Rout * 1.3)))
        lo = 0.0 if b < S.rmin else S.l_turn(b)
        l = lo + rng.uniform(0, 1) ** 2 * 12
        e = S.sweep(b, l)
        if not np.all(np.isfinite(e)):
            continue
        rows.append([b, l, b - S.rho0, float(S.r(l)) - b, 0, 0, 0, 0]); ref.append(e)
    o = gpu.run(0, rows)[:, :2]; ref = np.array(ref)
    err = np.abs(o[:, 0] - ref[:, 0]) / (SWEEP_ABS + SWEEP_REL * np.abs(ref[:, 0]))
    lerr = np.abs(o[:, 1] - ref[:, 1]) / (1e-3 + LENGTH_REL * ref[:, 1])
    return int(not check(f'{name}: sweep from the origin', err.max() <= 1 and lerr.max() <= 1,
                         f'worst {err.max():.2f} of the limit, length {lerr.max():.2f} (1500 rays, turns up to {ref[:, 0].max():.0f} rad)'))


def profile_checks(name, S, gpu, gpu_nan, rng):
    fails = sweep_check(name, S, gpu, rng)
    # which way the eye sees a point, the first image
    rows, cases = [], []
    places = eye_places(S)
    while len(rows) < 1200:
        el = eye_at(places, rng)
        alpha = launch(rng, len(rows) % 2)
        s = rng.choice([rng.uniform(0.05, 0.6), rng.uniform(0.6, 4), rng.uniform(4, 30)])
        sol = shoot(S, el, alpha, smax=s)
        lp, vl, phi = sol.y[:, -1]
        if phi > 0.93 * np.pi:
            continue
        en, t = frame(rng)
        rows.append([el, *en, lp, *(np.cos(phi) * en + np.sin(phi) * t)]); cases.append((el, alpha, s, phi))
    result = gpu.run(2, rows, out_per=2)
    o = result[0::2]
    derr, lerr = [], []
    for (el, alpha, s, phi), g in zip(cases, o):
        derr.append(abs(np.arctan2(g[1], g[0] * (1 if el >= 0 else -1)) - alpha))
        lerr.append(abs(g[2] - s) / (1e-3 + LENGTH_REL * s))
    rays, bad = search_trials(gpu, result[1::2, 1:])
    fell = np.count_nonzero(bad)
    searched = rays[rays > 0]
    fails += not check(f'{name}: which way the eye sees a point (geo_see)', max(derr) <= DIRECTION and max(lerr) <= 1 and fell == 0,
                       f'direction off by {max(derr):.1e} rad at most (median {np.median(derr):.0e}), length {max(lerr):.2f} of the limit, {fell} with a ray not finite (1200 points; '
                       f'{len(searched)} searched, in {searched.mean():.1f} rays on average, {int(searched.max())} at most)')
    result = gpu_nan.run(2, rows, out_per=2)
    o = result[0::2]
    derr = np.array([abs(np.arctan2(g[1], g[0] * (1 if el >= 0 else -1)) - alpha) for (el, alpha, s, phi), g in zip(cases, o)])
    _, bad = search_trials(gpu_nan, result[1::2, 1:], rays)
    stand_in = np.count_nonzero(bad == 1)
    nan = int((~np.isfinite(o[:, :3]).all(1)).sum())
    fails += not check(f'{name}: the same, a quarter of the search\'s rays made NaN', nan == 0 and stand_in == 0,
                       f'{nan} not a number, {stand_in} by the stand-in; direction then off by {np.nanmax(derr):.1e} rad at most (median {np.nanmedian(derr):.0e})')
    return fails


def flat_checks(name, S, gpu, rng):
    """The renderer sends only two axes. Keep all three for the reference, with B mirrored."""
    rows, expected = [], []
    for side in (-1, 1):
        for cube in (False, True):
            for i in range(100):
                axes, _ = np.linalg.qr(rng.normal(size=(3, 3)))
                axes[:, 0] *= side * np.sign(np.linalg.det(axes))
                v = rng.choice([-1., 1.], 3) if cube else unit(rng.normal(size=3))
                size = rng.uniform(0.05, 0.4)
                reach = size * np.sqrt(3) if cube else size
                # Include bodies just touching the boundary of the curved zone.
                C = unit(rng.normal(size=3)) * (S.Rout + reach + (rng.uniform(0, 10) if i % 2 else 0))
                rows.append([*C, side * S.h, *v, size, *axes[0], 0., *axes[1], 0.])
                expected.append([*(C + size * (v @ axes)), side * S.h])
    out = gpu.run(17, rows, in_per=4)
    err = np.linalg.norm(out - expected, axis=1).max()
    return int(not check(f'{name}: direct ball and cube vertices in A and B', err <= CHORD,
                         f'position off by {err:.1e} m at most ({len(rows)} vertices)'))


def eye_places(S):
    """Where the eye stands, (l, spread): on the cylinder if there is one, and at its end; without one,
    off l = 0, the photon sphere's point or the crease (an eye a hair from either is not checked);
    the fillet, its end, the flat universes."""
    places = [(0.0, 0.1), (0.5, 0.1), (S.Lc - 0.1, 0.1), (S.Lc, 0.01), (-S.Lc, 0.01)] if S.Lc > 0 else [(0.3, 0.1), (-0.4, 0.1)]
    return places + [(0.5 * (S.Lc + S.L), 0.1), (S.L - 0.05, 0.1), (S.L + 0.5, 0.1), (S.L + 5, 0.1),
                     (-0.5 * (S.Lc + S.L), 0.1), (-(S.L + 1), 0.1), (25.0, 0.1)]


def eye_at(places, rng):
    c, w = places[rng.integers(len(places))]
    return c + rng.uniform(-w, w)


def launch(rng, near_tangent):
    """A launch angle from the outward radial direction: any, or within 1e-6 to 0.3 rad of the tangent."""
    if near_tangent:
        return 0.5 * np.pi + rng.choice([-1, 1]) * 10 ** rng.uniform(-6, -0.5)
    return rng.uniform(0, np.pi)


def launch_rmin(S, re, rng):
    """A launch angle whose b is 1e-7 to 1e-1 of r_min off it, either side, out (a third) or in; None
    from an eye at r_min."""
    b = S.rmin * (1 + rng.choice([-1, 1]) * 10 ** rng.uniform(-7, -1))
    if b >= re:
        return None
    a = np.arcsin(b / re)
    return a if rng.uniform() < 1 / 3 else np.pi - a


def image_of(phi):
    """The image a turn phi >= 0 in the plane reaches: (j, alpha, the plane's side: +1 toward t, -1)."""
    k = np.floor(phi / (2 * np.pi))
    a = phi - 2 * np.pi * k
    return (int(2 * k), a, 1.0) if a <= np.pi else (int(2 * k) + 1, 2 * np.pi - a, -1.0)


def image_checks(name, S, gpu, gpu_nan, rng):
    """Every image: points along long shot rays, each of the image its turn makes it."""
    fails = 0
    places = eye_places(S)

    def far(s, y):
        return abs(y[0]) - (S.L + 30.0)
    far.terminal, far.direction = True, 1
    rows, cases = [], []
    shots = 0
    while len(rows) < 1200:
        el = float(np.float32(eye_at(places, rng)))
        side = 1.0 if el >= 0 else -1.0
        kind = shots % 3
        radial = shots % 10 == 9
        shots += 1
        alpha = launch_rmin(S, float(S.r(el)), rng) if kind == 2 else launch(rng, kind == 1)
        if alpha is None:
            alpha = launch(rng, True)
        if radial:
            alpha = float(rng.choice([0.0, np.pi]))
        sol = shoot(S, el, alpha, smax=IMAGE_S, events=[far], max_step=0.2)
        s_end = sol.t[-1]
        if s_end < 0.2:
            continue
        en, t = frame(rng)
        D = np.r_[side * np.cos(alpha), np.sin(alpha) * t]
        phi0, phi1 = sol.sol(0.05)[2], sol.y[2, -1]
        j0, j1 = image_of(phi0)[0], image_of(phi1)[0]
        for j in rng.permutation(np.arange(j0, j1 + 1))[:6] if not radial else [0] * 4:
            k, odd = divmod(int(j), 2)
            lo, hi = max(2 * np.pi * k + np.pi * odd, phi0), min(2 * np.pi * k + np.pi * (odd + 1), phi1)
            edge = rng.uniform() < 0.25 and lo > phi0     # a point on the axis: a turn of a whole number of pi
            if hi - lo > 1e-9:
                target = lo if edge else rng.uniform(lo, hi)
                s = optimize.brentq(lambda s: sol.sol(s)[2] - target, 0.05, s_end, xtol=1e-13)
            else:
                s = rng.uniform(0.05, s_end)
            lp, vl, phi = sol.sol(s)
            jj, a, sg = image_of(phi)
            if edge or radial:
                a = 0.0 if a < 0.5 * np.pi else np.pi
            ti = sg * t
            rows.append([el, *en, lp, *(np.cos(a) * en + np.sin(a) * ti), *ti, a, jj, 0, 0, 0])
            cases.append((D, s, jj))
    o = gpu.run(6, rows, in_per=4, out_per=2)
    js = np.array([c[2] for c in cases])
    derr = np.array([angle(g, D) for (D, s, j), g in zip(cases, o[0::2])])
    lerr = np.array([abs(g[0] - s) / (1e-3 + LENGTH_REL * s) for (D, s, j), g in zip(cases, o[1::2])])
    rays, bad = search_trials(gpu, o[1::2, 1:])
    fell = np.count_nonzero(bad)
    searched = rays[rays > 0]
    enough = name != 'the app' or (js >= IMAGE_J).sum() >= 20
    worst = int(np.argmax(derr))
    fails += not check(f'{name}: every image (geo_see_image)', derr.max() <= DIRECTION and lerr.max() <= 1 and fell == 0 and enough,
                       f'direction off by {derr.max():.1e} rad at most (median {np.median(derr):.0e}; the worst image {js[worst]}), length {lerr.max():.2f} of the limit, '
                       f'{fell} with a ray not finite ({len(rows)} points along {shots} rays, images 0 to {js.max()}: {(js >= 2).sum()} past the first turn, '
                       f'{(js >= IMAGE_J).sum()} from the {IMAGE_J}th; {len(searched)} searched, in {searched.mean():.1f} rays on average, {int(searched.max())} at most)')
    for k in [k for k in np.argsort(-np.maximum(derr / DIRECTION, lerr)) if derr[k] > DIRECTION or lerr[k] > 1][:8]:
        r, (D, s, j), g = rows[k], cases[k], o[2 * k:2 * k + 2]
        print(f'    point {k}: eye l {r[0]!r}, n {tuple(r[1:4])}; point l {r[4]!r}, n {tuple(r[5:8])}; t {tuple(r[8:11])}, alpha {r[11]!r}, image {j}: '
              f'GPU direction {tuple(g[0])}, length {g[1][0]!r}; the shot ray\'s {tuple(D)}, {s!r} ({derr[k]:.1e} rad off, length {lerr[k]:.2f} of the limit)')
    o = gpu_nan.run(6, rows, in_per=4, out_per=2)
    derr = np.array([angle(g, D) for (D, s, j), g in zip(cases, o[0::2])])
    _, bad = search_trials(gpu_nan, o[1::2, 1:], rays)
    stand_in = np.count_nonzero(bad == 1)
    nan = int((~(np.isfinite(o[0::2]).all(1) & np.isfinite(o[1::2, 0]))).sum())
    fails += not check(f'{name}: the same, a quarter of the search\'s rays made NaN', nan == 0 and stand_in == 0,
                       f'{nan} not a number, {stand_in} by the stand-in; direction then off by {np.nanmax(derr):.1e} rad at most (median {np.nanmedian(derr):.0e})')
    return fails


class Exit:
    """A pixel's ray as the GPU got it (float32), and the reference's way out of the zone for it and
    for the launches turned by d in its plane."""

    def __init__(self, S, row):
        self.S = S
        self.el = float(row[0])
        self.side = 1.0 if self.el >= 0 else -1.0
        self.en = unit(row[1:4].astype(float))
        u = row[5:8].astype(float)
        self.t = unit(u - (u @ self.en) * self.en)
        ca, sa = self.side * np.longdouble(row[4]), np.sqrt(np.sum(np.square(row[5:8].astype(np.longdouble))))
        h = np.sqrt(ca * ca + sa * sa)
        self.ca, self.sa = ca / h, sa / h
        self.re = float(S.r(abs(self.el)))
        self.known = {}

    def at(self, d=0.0):
        """The way out for the launch turned by d: (hit, sheet), psi, way, pos, dir (R^4's xyz). Worked
        out once: both of the GPU's ways out are judged by it."""
        if d not in self.known:
            self.known[d] = self.leave(d)
        return self.known[d]

    def leave(self, d):
        """The launch in extended precision (ref/geo.py's leave)."""
        S, en, t = self.S, self.en, self.t
        d = np.longdouble(d)
        c, s = np.cos(d), np.sin(d)
        ca, sa = self.ca * c - self.sa * s, self.sa * c + self.ca * s
        with np.errstate(divide='ignore', invalid='ignore'):    # at b = r_min itself: not finite
            res = leave(S, self.el, ca, sa)
        ca, sa = float(ca), float(sa)
        if res is None:
            return (False, self.side), 0.0, 0.0, self.re * en, ca * en + sa * t
        sheet, psi, way = res
        b = self.re * sa
        nx = np.cos(psi) * en + np.sin(psi) * t
        tx = np.cos(psi) * t - np.sin(psi) * en
        return (True, sheet), psi, way, S.Rout * nx, (np.sqrt(max((S.Rout - b) * (S.Rout + b), 0.0)) * nx + b * tx) / S.Rout


def floor_of(pos, dir_, way):
    """Where the straight line from pos along dir meets the floor: (xy, its way from the eye), or None."""
    if dir_[2] >= 0:
        return None
    t = (-LIFT - pos[2]) / dir_[2]
    if t < 0:
        return None
    return pos[:2] + t * dir_[:2], way + t


def compare(ref, g, floor_seen):
    """The GPU's way out g = (hit, sheet, way, floor's way), pos, dir, floor's xy against the reference's
    ((hit, sheet), psi, way, pos, dir): (same universe, pos's angle, dir's angle, way's share of the
    limit, floor: None if both see the sky or the floor beyond floor_seen, its share of the limit if
    both the floor, 'horizon' for floor and sky crossed as near the horizon as the GPU's direction is
    off, else 'flip'))."""
    key, psi, way, pos, dir_ = ref
    same = key == (g[0][0] > 0.5, float(g[0][1]))
    pa, da = angle(g[1][:3], pos), angle(g[2][:3], dir_)
    werr = abs(g[0][2] - way) / (1e-3 + LENGTH_REL * way)
    fr = floor_of(pos, dir_, way)
    if (fr is None) != (g[0][3] < 0):
        fl = 'horizon' if abs(dir_[2]) <= da + 1e-7 else 'flip'
    elif fr is None or (fr[1] > floor_seen and g[0][3] > floor_seen):
        fl = None
    else:
        fl = float(np.linalg.norm(g[3][:2] - fr[0]) / (FLOOR_ABS + FLOOR_REL * fr[1]))
    return same, pa, da, werr, fl


def exit_ok(c):
    same, pa, da, werr, fl = c
    return same and pa <= DIRECTION and da <= DIRECTION and werr <= 1


def floor_ok(c):
    return c[4] != 'flip' and (not isinstance(c[4], float) or c[4] <= 1)


def passes(c):
    return exit_ok(c) and floor_ok(c)


def launch_intervals(X, gkey):
    """Intervals of launch into a given universe. The turn is continuous and monotone on each."""
    grid = np.linspace(-ALPHA_TOL, ALPHA_TOL, 17)
    keys = [X.at(d)[0] for d in grid]
    # the stretches of launches into the GPU's universe, their ends bisected to where it changes
    stretches = []
    k = 0
    while k < len(grid):
        if keys[k] != gkey:
            k += 1
            continue
        m = k
        while m + 1 < len(grid) and keys[m + 1] == gkey:
            m += 1
        ends = []
        for inner, outer in ((k, k - 1), (m, m + 1)):
            a = grid[inner]
            if 0 <= outer < len(grid):
                b = grid[outer]
                for _ in range(60):
                    mid = 0.5 * (a + b)
                    if X.at(mid)[0] == gkey:
                        a = mid
                    else:
                        b = mid
                # where the universe changes the turn has no bound (b = r_min): back to where the
                # reference's numbers are finite
                for f in np.logspace(-15, 0, 46):
                    d = a + (grid[inner] - a) * f
                    if np.isfinite(X.at(d)[1] + X.at(d)[2]):
                        a = d
                        break
            ends.append(a)
        stretches.append(ends)
        k = m + 1
    return stretches


def backward(X, g, floor_seen):
    """An ill-posed ray: the launch within ALPHA_TOL whose way out is the GPU's (its universe, then
    its turn: the GPU's exit point's angle in the plane plus whole turns, bisected on each stretch of
    launches into that universe, where the turn is monotonic; the whole turns picked by the way when
    there are many). Returns (|d|, the comparison) or None."""
    gkey = (g[0][0] > 0.5, float(g[0][1]))
    stretches = launch_intervals(X, gkey)
    psig = np.arctan2(g[1][:3] @ X.t, g[1][:3] @ X.en) % (2 * np.pi)
    best = None
    for d0, d1 in stretches:
        p0, p1 = X.at(d0)[1], X.at(d1)[1]
        lo, hi = min(p0, p1), max(p0, p1)
        k0, k1 = int(np.ceil((lo - DIRECTION - psig) / (2 * np.pi))), int(np.floor((hi + DIRECTION - psig) / (2 * np.pi)))
        if k1 < k0:
            continue
        if k1 - k0 > 6:
            # many whole turns: those the way allows
            w0, w1 = X.at(d0)[2], X.at(d1)[2]
            wg = g[0][2]
            if (w0 - wg) * (w1 - wg) < 0:
                dw = optimize.brentq(lambda d: X.at(d)[2] - wg, d0, d1, xtol=1e-18, rtol=1e-15)
            else:
                dw = d0 if abs(w0 - wg) < abs(w1 - wg) else d1
            kw = int(round((X.at(dw)[1] - psig) / (2 * np.pi)))
            k0, k1 = max(k0, kw - 3), min(k1, kw + 3)
        for kk in range(k0, k1 + 1):
            target = psig + 2 * np.pi * kk
            if (p0 - target) * (p1 - target) < 0:
                d = optimize.brentq(lambda d: X.at(d)[1] - target, d0, d1, xtol=1e-18, rtol=1e-15)
            else:
                d = d0 if abs(p0 - target) < abs(p1 - target) else d1
            c = compare(X.at(d), g, floor_seen)
            if passes(c) and (best is None or abs(d) < best[0]):
                best = (abs(d), c)
    return best


def exit_checks(name, S, gpu, rng):
    """Each pixel's ray out of the curved zone, and the floor along it: by itself, then the same rays
    by the eye's table."""
    places = eye_places(S)
    rows = []
    while len(rows) < 2000:
        el = eye_at(places, rng)
        side = 1.0 if el >= 0 else -1.0
        re = float(S.r(el))
        en, t = frame(rng)
        if re * en[2] < -LIFT + 0.1:         # an eye under the floor: none
            continue
        kind = len(rows) % 4
        alpha = launch_rmin(S, re, rng) if kind == 3 else launch(rng, kind < 2)
        if alpha is None:
            alpha = launch(rng, False)
        rows.append([el, *en, side * np.cos(alpha), *(np.sin(alpha) * t)])
    rows = np.asarray(rows, 'f4')
    rays = [Exit(S, row) for row in rows]
    refdiff = reference_vs_dop853(S, rows[:300])
    return sum(exit_way_checks(name, S, gpu, rows, rays, refdiff, table) for table in (False, True))


def exit_way_checks(name, S, gpu, rows, rays, refdiff, table):
    """table: by the eye's table (geo_xt, our own foveation's floor)."""
    o = gpu.run(10 if table else 5, rows, out_per=4)
    gs = [o[4 * k:4 * k + 4] for k in range(len(rows))]
    took = int(sum(g[3][3] > 0.5 for g in gs))
    worst = dict(pa=0.0, da=0.0, werr=0.0, fl=0.0, back=0.0)
    wrong, wrong_floor, ill, enter, other, horizon, floors = [], [], 0, 0, 0, 0, 0
    for k, (row, g, X) in enumerate(zip(rows, gs, rays)):
        ref = X.at()
        enter += ref[0][0]
        other += ref[0][0] and ref[0][1] != X.side
        # ill-posed: the reference's own way out moves by half a limit within ALPHA_TOL of the launch
        lim_w = 1e-3 + LENGTH_REL * ref[2]
        around = [X.at(d) for d in (-ALPHA_TOL, ALPHA_TOL)]
        if all(a[0] == ref[0] and abs(a[1] - ref[1]) <= 0.5 * DIRECTION and abs(a[2] - ref[2]) <= 0.5 * lim_w for a in around):
            c = compare(ref, g, gpu.floor_seen)
            if exit_ok(c):
                worst['pa'] = max(worst['pa'], c[1]); worst['da'] = max(worst['da'], c[2]); worst['werr'] = max(worst['werr'], c[3])
            else:
                wrong.append((k, row, g, ref, c))
        else:
            ill += 1
            bw = backward(X, g, gpu.floor_seen)
            if bw is None:
                wrong.append((k, row, g, ref, compare(ref, g, gpu.floor_seen)))
                continue
            worst['back'] = max(worst['back'], bw[0])
            c = bw[1]
        if not floor_ok(c):
            wrong_floor.append((k, row, g, ref, c))
        elif isinstance(c[4], float):
            worst['fl'] = max(worst['fl'], c[4]); floors += 1
        horizon += c[4] == 'horizon'
    what = 'by the eye\'s table (geo_xt)' if table else '(geo_exit_way)'
    # about half of the rays go in, and nine tenths of those by the table when it is asked
    enough = enter >= len(rows) // 2 and floors >= len(rows) // 4 and (not table or took >= 0.8 * enter)
    fails = not check(f'{name}: the way out of the zone {what}', not wrong and refdiff <= 1e-6 and enough,
                      f'exit point off by {worst["pa"]:.1e} rad, direction by {worst["da"]:.1e} rad, length {worst["werr"]:.2f} of the limit at most; '
                      f'{len(wrong)} wrong ({len(rows)} rays, {enter} into the zone, {other} of them out into the other universe; '
                      f'{ill} ill-posed, each the reference\'s for a launch within {worst["back"]:.0e} rad; the reference off DOP853 by {refdiff:.0e}'
                      + (f'; {took} of those into the zone by the table\'s line, the rest by geo_exit_way)' if table else ')'))
    for k, row, g, ref, c in (wrong + wrong_floor)[:8]:
        print(f'    ray {k}: eye l {row[0]!r}, n {tuple(row[1:4])}, D {tuple(row[4:8])}: GPU (hit, sheet, way, floor way) {tuple(g[0])}, pos {tuple(g[1][:3])}, dir {tuple(g[2][:3])}; '
              f'reference {ref[0]}, psi {ref[1]:.6f}, way {ref[2]:.6f}, pos {tuple(np.round(ref[3], 6))}, dir {tuple(np.round(ref[4], 6))}; '
              f'(same universe, pos, dir, way, floor) {c}')
    fails += not check(f'{name}: where the way out {"by the table " if table else ""}meets the floor', not wrong and not wrong_floor,
                       f'{worst["fl"]:.2f} of the limit at most ({floors} rays onto the floor within {gpu.floor_seen:.0f} m, where it shows; {len(wrong_floor)} wrong; '
                       f'{horizon} floor for sky or back within the direction\'s error of the horizon)')
    return fails


def floor_lifts(S):
    """The floor's places against the throat the floor's checks take: through each fillet below the
    throat, through the throat's lower half, its middle and its upper half, through the fillets above
    it (the throat's centre under the floor)."""
    return (S.rho0 + 0.5 * S.R, 0.6 * S.rho0, 0.0, -0.5 * S.rho0, -(S.rho0 + 0.4 * S.R))


def floor_reference(S, X, lift, d=0.0):
    """What the ray X (an Exit), its launch turned by d, meets before it leaves the zone, the floor at
    z = -lift: (0, ...) nothing, (1, psi, l, way) the floor in the zone, (2, ...) the flat floor on its
    straight way to the zone; None if it never enters the zone. By DOP853 in the ray's plane with the
    floor as an event, up to where leave says it goes out, FLOOR_RAY at most: (-1, ...) for a ray
    still over the floor in the zone that far (many turns round the throat, next to the photon sphere);
    and FLOOR_PAST on from there: (0, psi, l, way) with way > 0 for the flat floor met that soon after
    the zone (which side of the zone's edge the floor is met on is nothing seen: floor_checks)."""
    c, s = np.cos(d), np.sin(d)
    ca, sa = float(X.ca * c - X.sa * s), float(X.sa * c + X.ca * s)
    with np.errstate(divide='ignore', invalid='ignore'):
        res = leave(S, X.el, ca, sa)
    if res is None:
        return None
    far = not np.isfinite(res[2]) or res[2] > FLOOR_RAY
    zc, zs = X.en[2], X.t[2]

    def under(_s, y):
        l = y[0]
        return float(S.r(l)) * (zc * math.cos(y[2]) + zs * math.sin(y[2])) + lift
    under.terminal = True
    under.direction = -1
    sol = shoot(S, X.el, math.atan2(sa, ca), FLOOR_RAY if far else float(res[2]) + FLOOR_PAST, events=[under])
    if sol.t_events[0].size == 0:
        return (-1 if far else 0, 0.0, 0.0, 0.0)
    l, _, phi = sol.y_events[0][0]
    way = float(sol.t_events[0][0])
    if abs(l) >= S.L:
        # out in a flat universe: on the straight way to the zone (from an eye outside, sqrt(re^2 -
        # b^2) - sqrt(Rout^2 - b^2) long), or past the zone, within FLOOR_PAST of where it left it
        bb = X.re * sa
        before = abs(X.el) >= S.L and way <= np.sqrt(X.re ** 2 - bb ** 2) - np.sqrt(S.Rout ** 2 - bb ** 2)
        return (2 if before else 0, phi, l, way)
    return (1, phi, l, way)


def floor_after_turns(S, X, lift, d):
    """floor_reference's for a ray still over the floor in the zone FLOOR_RAY on, that goes round the cylinder many
    times: there its height is a sine wave of l, so if the floor is lower than its whole turn it is met on
    the fillets alone. The last leg by DOP853 back from where the ray leaves the zone (leave, by
    quadrature). None if this does not tell: no cylinder, the floor in it, or met on the first leg."""
    (hit, sheet), turn, way = X.at(d)[:3]
    zc, zs = X.en[2], X.t[2]
    if not hit or S.Lc <= 0 or S.rho0 * math.hypot(zc, zs) >= lift:
        return None
    c, s_ = np.cos(d), np.sin(d)
    ca, sa = float(X.ca * c - X.sa * s_), float(X.sa * c + X.ca * s_)

    def height(l, phi):
        return S.r(l) * (zc * np.cos(phi) + zs * np.sin(phi)) + lift

    def cylinder(_s, y):
        return abs(y[0]) - S.Lc
    cylinder.terminal, cylinder.direction = True, -1
    legs = []
    for l0, alpha in ((X.el, math.atan2(sa, ca)), (sheet * S.L, math.pi - math.asin(X.re * sa / S.Rout))):
        leg = shoot(S, l0, alpha, FLOOR_RAY, events=[cylinder])
        s = np.linspace(0.0, leg.t[-1], 4000)
        legs.append((leg, s, leg.sol(s)))
    if abs(X.el) > S.Lc and (height(legs[0][2][0], legs[0][2][2]) < 0).any():
        return None
    leg, s, (l, _, phi) = legs[1]
    under = np.flatnonzero(height(l, turn - phi) < 0)
    if len(under) == 0:
        return (0, 0.0, 0.0, 0.0)
    k = under[-1]               # the last back from the exit is the first on the way there
    at = s[k] if k + 1 == len(s) else optimize.brentq(lambda t: height(leg.sol(t)[0], turn - leg.sol(t)[2]), s[k], s[k + 1])
    l, _, phi = leg.sol(at)
    return (1, turn - phi, l, way - at)


def floor_backward(X, lift, off, sheet, turn):
    """At the photon sphere use the same test as for exits. Invert the
    unwrapped turn on each continuous interval within ALPHA_TOL, then
    integrate that launch to the floor independently of the shader."""
    for a, b in launch_intervals(X, (True, sheet)):
        def error(d):
            return X.at(d)[1] - turn
        if error(a) * error(b) > 0:
            continue
        d = optimize.brentq(error, a, b, xtol=1e-18, rtol=1e-15)
        ref = floor_reference(X.S, X, lift, d)
        if ref is not None and ref[0] < 0:
            ref = floor_after_turns(X.S, X, lift, d)
        if ref is not None and ref[0] >= 0:
            e = off(ref)
            if e is not None and e[0] <= 1 and e[1] <= 1:
                return True
    return False


FLOOR_RAY = 400.0            # m: a ray still in the zone and over the floor this far is left out
FLOOR_PAST = 2.0             # m: the reference's ray goes on this far out of the zone, for the floor met at its edge
FLOOR_ILL = 2e-4             # m: a ray whose answer changes as the floor moves by this grazes it


def grazing_checks(name, S, gpu):
    """Start at a known minimum of z and shoot backwards. A double
    root gives no change of sign for a DOP853 event detector to find.
    A millimetre either side gives two simple roots or none nearby."""
    steps = 0.573
    mid = 0.5 * (S.L + S.Lc)
    # z'' changes sign at sin(alpha)^2 = r / Rout. Pick a ray
    # halfway to each end of that interval, in both directions.
    split = float(S.r(mid)) / S.Rout
    low, high = np.sqrt((1 - split) / 2), np.sqrt(1 - split / 2)
    places = [(mid, v) for v in (0., -low, low, -high, high)]
    if S.Lc > 0:
        places.append((S.Lc / 2, 0.))
    wrong = []
    total = 0
    worst = 0.0
    for l, speed in places:
        # A minimum on either half of the bend. The radial and angular
        # velocities cancel vertically, z'' changes sign at r³ = b² Rout.
        r = float(S.r(l))
        sa = np.sqrt(1 - speed * speed)
        b = r * sa
        dr = float(S.dr(l)) * speed
        x, y = np.sign(sa * sa * S.Rout - r) * np.array([sa, dr]) / np.hypot(sa, dr)
        back = shoot(S, l, np.arccos(-speed), steps)
        el, vl, psi = back.y[:, -1]
        tangent = b / S.r(el)
        for A in [1.0, 0.8]:
            up = np.array([0, np.sqrt(1 - A*A), A])
            axis = np.array([1, 0, 0])
            cn, ct = -x * up - y * axis, y * up - x * axis
            en = np.cos(psi) * cn - np.sin(psi) * ct
            t = np.sin(psi) * cn + np.cos(psi) * ct
            rows = [[side*el, *en, -side*vl, *(tangent * t)] for side in [1, -1]]
            for delta in [-0.001, 0.0, 0.001]:
                lift = A*r*x + delta
                gpu.prog['g_lift'] = lift
                result = gpu.run(19, rows, out_per=2)[::2]
                if delta < 0:
                    def height(s):
                        ll, _, phi = back.sol(s)
                        return lift - A*S.r(ll)*(x*np.cos(phi) + y*np.sin(phi))
                    distance = steps - optimize.brentq(height, 0.0, steps)
                else:
                    distance = steps
                for side, (code, angle, ll, way) in zip([1, -1], result):
                    total += 1
                    if delta > 0:
                        ok = code == 0 or way > steps
                    else:
                        lc, _, turn = back.sol(steps - distance)
                        error = max(abs(way - distance), np.hypot(ll - side*lc, float(S.r(lc)) * (angle - psi + turn)))
                        worst = max(worst, error)
                        ok = code == 1 and error <= FLOOR_ABS + distance * FLOOR_REL
                    if not ok:
                        wrong.append((side*l, speed, lift, A, distance, code, ll, way))
    gpu.prog['g_lift'] = LIFT
    return not check(f'{name}: grazing the floor and a millimetre either way', not wrong,
                     f'{total} rays, worst error {worst:.3g} m' + (f', wrong (l, speed, lift, A, expected way, code, l, way): {wrong}' if wrong else ''))


def clear_checks(name, S, gpu, rng):
    """Rays an eye's row of angles (zone_way.gdshaderinc) tells to be clear of the floor all through the zone, which
    foveation then does not look for: geo_floor must meet none there, and few others are left to it. At floors anywhere through the throat."""
    places = eye_places(S)
    n, lifts, wrong, clear, none = 6000, S.Rout * rng.uniform(-0.98, 0.98, 4), [], 0, 0
    for lift in lifts:
        lift = float(np.float32(lift))
        rows = []
        while len(rows) < n:
            el, en = float(np.float32(eye_at(places, rng))), unit(rng.normal(size=3))
            if float(S.r(abs(el))) * en[2] <= -lift + 1e-3:        # an eye under the floor: none
                continue
            d = unit(rng.normal(size=3)) if rng.uniform() < 0.5 else unit(np.r_[-np.sign(el) or 1.0, 0.4 * rng.normal(size=2)])
            p = unit(np.cross(en, rng.normal(size=3)))
            rows.append(np.r_[el, en, d[0], d[1] * p + d[2] * np.cross(en, p)])
        gpu.prog['g_lift'] = lift
        o = gpu.run(20, rows)
        gpu.prog['g_lift'] = LIFT
        wrong += [(lift, rows[k], o[k]) for k in np.nonzero((o[:, 0] == 1) & (o[:, 1] == 1))[0]]
        clear += int((o[:, 1] == 1).sum())
        none += int((o[:, 0] == 0).sum())
    ok = check(f'{name}: rays clear of the floor by their angles', not wrong and clear > 0.7 * none,
               f'{4 * n} rays, {none} do not meet it in the zone, {clear} told so, {len(wrong)} of them wrongly')
    for lift, row, g in wrong[:4]:
        print(f'    lift {lift!r}, eye l {row[0]!r}, n {tuple(row[1:4])}, D {tuple(row[4:8])}: {tuple(g)}')
    return int(not ok)


def floor_checks(name, S, gpu, rng):
    """The floor in the curved zone (geo_floor): rays from eyes over the floor, the floor at each of
    floor_lifts' heights: whether the ray meets it before it leaves the zone, and where (its point on
    the floor within the floor's limit, its way); met at the zone's edge, the point alone is held to
    (inside or just past the edge is the same floor's point). A ray whose way across the zone is
    ill-posed (next to the photon sphere) must have the reference's answer for a launch within
    ALPHA_TOL (floor_backward). A ray that grazes the floor (the reference's answer
    changes as the floor is moved FLOOR_ILL up or down, or as the launch turns by ALPHA_TOL) must be
    one of those answers."""
    places = eye_places(S)
    fails = 0
    for lift in floor_lifts(S):
        rows = []
        while len(rows) < 400:
            el = eye_at(places, rng)
            side = 1.0 if el >= 0 else -1.0
            re = float(S.r(el))
            en, t = frame(rng)
            if re * en[2] + lift < 0.05:        # an eye under the floor: none
                continue
            kind = len(rows) % 4
            alpha = launch_rmin(S, re, rng) if kind == 3 else launch(rng, kind == 0)
            if alpha is None:
                alpha = launch(rng, False)
            rows.append([el, *en, side * np.cos(alpha), *(np.sin(alpha) * t)])
        rows = np.asarray(rows, 'f4')
        gpu.prog['g_lift'] = lift
        o = gpu.run(19, rows, out_per=2)
        gpu.prog['g_lift'] = LIFT
        counts = {0: 0, 1: 0, 2: 0}
        wrong, ill, turned, left, worst, worst_way = [], 0, 0, 0, 0.0, 0.0
        for k, row in enumerate(rows):
            g = o[2 * k:2 * k + 2]
            X = Exit(S, row)
            ref = floor_reference(S, X, lift)
            if ref is None or ref[0] < 0:
                left += ref is not None
                if ref is None and g[1][2] != 0.0:
                    wrong.append((k, row, g, ref, 'enters'))
                continue

            def off(r):
                """The GPU's answer against the reference's r: None if another, else its error's share of the limit."""
                code = int(round(float(g[0][0])))
                lim = FLOOR_ABS + FLOOR_REL * r[3]
                if code == 0 and r[0] == 1 and S.L - abs(r[2]) <= lim:
                    return 0.0, 0.0     # the floor met at the zone's edge, a hair inside: the GPU's meets it past it
                if not (code == r[0] or (code == 1 and r[0] == 0 and r[3] > 0)):
                    return None
                if code != 1:
                    return 0.0, 0.0
                # the floor's point in the zone, or the reference's a hair past the zone's edge
                rr = float(S.r(r[2]))
                dpsi = (float(g[0][1]) - r[1] + np.pi) % (2 * np.pi) - np.pi
                dist = np.hypot(float(g[0][2]) - r[2], rr * dpsi)
                return dist / (FLOOR_ABS + FLOOR_REL * r[3]), abs(float(g[0][3]) - r[3]) / (1e-3 + LENGTH_REL * r[3])
            e = off(ref)
            if e is not None and e[0] <= 1 and e[1] <= 1:
                counts[ref[0]] += 1
                worst, worst_way = max(worst, e[0]), max(worst_way, e[1])
                continue
            # grazing: the floor a hair up or down, the launch a hair either way
            alts = [floor_reference(S, X, lift + dl) for dl in (-FLOOR_ILL, FLOOR_ILL)] + [floor_reference(S, X, lift, d) for d in (-ALPHA_TOL, ALPHA_TOL)]
            alts = [a for a in alts if a is not None and a[0] >= 0]
            if any(a[0] != ref[0] or (a[0] == 1 and np.hypot(a[2] - ref[2], float(S.r(ref[2])) * (a[1] - ref[1])) > 0.5 * (FLOOR_ABS + FLOOR_REL * ref[3])) for a in alts):
                es = [off(a) for a in alts]
                if any(x is not None and x[0] <= 1 and x[1] <= 1 for x in es):
                    ill += 1
                    continue
            # next to the photon sphere a ray's way across the zone moves with a hair of its launch (as
            # its way out: exit_checks): the GPU's answer must be the reference's for a launch within
            # ALPHA_TOL
            if floor_backward(X, lift, off, float(g[1][2]), float(g[1][3])):
                turned += 1
                continue
            wrong.append((k, row, g, ref, e))
        fails += not check(f'{name}: the floor in the zone at lift {lift:.2f} (geo_floor)', not wrong,
                           f'its point off by {worst:.2f} of the limit, the way by {worst_way:.2f} at most; {len(wrong)} wrong '
                           f'({len(rows)} rays: {counts[1]} meet it in the zone, {counts[2]} before the zone, {counts[0]} leave the zone; '
                           f'{ill} grazing it, {turned} the reference\'s for a launch within {ALPHA_TOL:.0e} rad, {left} still over it in the zone {FLOOR_RAY:.0f} m on left out)')
        for k, row, g, ref, e in wrong[:8]:
            print(f'    ray {k}: eye l {row[0]!r}, n {tuple(row[1:4])}, D {tuple(row[4:8])}: GPU (code, psi, l, way) {tuple(g[0])}, (r, wd, sheet, turn) {tuple(g[1])}; '
                  f'reference {ref}; {e}')
    return fails


def reference_vs_dop853(S, rows):
    """The exits by leave (sweeps) against rays integrated by DOP853 to |l| = L going out: the largest
    difference in turn (rad) and length (m), on the reference's well-posed rays into the zone."""
    def edge(s, y):
        return abs(y[0]) - S.L
    edge.terminal, edge.direction = True, 1
    worst, n = 0.0, 0
    for row in rows:
        X = Exit(S, row)
        ref = X.at()
        if not ref[0][0] or ref[2] > 100 or n >= 100:
            continue
        if abs(X.at(ALPHA_TOL)[1] - ref[1]) > 1e-3 or X.at(ALPHA_TOL)[0] != ref[0] or X.at(-ALPHA_TOL)[0] != ref[0]:
            continue
        sol = shoot(S, X.el, float(np.arctan2(X.sa, X.ca)), smax=ref[2] + 5, events=[edge], max_step=0.2)
        if not sol.t_events[0].size:
            return np.inf
        y = sol.y_events[0][0]
        if (1.0 if y[0] > 0 else -1.0) != ref[0][1]:
            return np.inf
        worst = max(worst, abs(y[2] - ref[1]), abs(sol.t_events[0][0] - ref[2]))
        n += 1
    return worst


def l_of(S, P):
    """l at the point of the space nearest P in R^4. Project in (rho, |w|),
    where the profile consists of a flat ray, a circular arc and possibly a cylinder."""
    rho, a = np.linalg.norm(P[:3]), abs(P[3])
    sw = 1.0 if P[3] >= 0 else -1.0
    Ka = S.h - S.R
    # Behind both straight sections, choose the nearer one.
    if rho >= S.Rout and S.h - a <= rho - S.rho0:
        return sw * (S.L + rho - S.Rout)
    if a <= Ka:
        return P[3]
    # The arc ends at the crease. An angle below th0 projects to l = 0,
    # never to a point on the opposite sheet.
    theta = np.arctan2(a - Ka, S.Rout - rho)
    return sw * (S.Lc + S.R * max(theta - S.th0, 0.0))


# issue #147's cubes, on the app's throat (docs/issues/147 on the branch docs/issue-media, repro.gd's
# log): the axis 1e-4 rad off a corner, 1e-3 rad off a face's point, 1e-4 rad off a corner, through a
# corner. C, E1, E2, E3, the half size, the eye's direction from the centre
ISSUE_147 = (
    ((2.969605684, 0.238620833, 0.352848709, 1.871206522), (-0.035447560, 0.193725392, 0.167319223, -0.966032267),
     (-0.105392635, 0.931379139, 0.257130325, 0.235178977), (-0.088295490, -0.297786236, 0.944486499, 0.107110150), 0.25,
     (0.999947369, 0.009940772, 0.002540309)),
    ((2.955003500, -0.376517773, 0.355231017, -1.541054130), (0.118200965, 0.947049677, 0.020540997, 0.297831506),
     (-0.063462868, -0.289088637, 0.221506521, 0.929158270), (-0.108506903, 0.061425351, 0.967725158, -0.219000593), 0.3,
     (0.999943316, -0.010646766, 0.000235083)),
    ((2.970422268, 0.376555264, -0.186543465, -0.707098782), (0.125366583, -0.978970706, 0.020129848, 0.159669697),
     (-0.000038873, 0.158904359, 0.320144147, 0.933947086), (-0.062486708, 0.024717567, -0.945111692, 0.319763064), 0.3,
     (0.999962211, 0.008213704, 0.002850926)),
    ((2.980897903, 0.333923757, 0.052381247, 1.610111237), (-0.007974274, 0.001796874, 0.442342788, -0.896808863),
     (-0.104284145, 0.964974403, -0.217015311, -0.104180135), (-0.041899271, 0.237553492, 0.870018721, 0.429977298), 0.25,
     (0.999943137, 0.010663752, -0.000186108)))



def normal4(S, C):
    """The space's normal at its point C (geo_normal)."""
    x = C[:3]
    rho, a, sw = np.linalg.norm(x), abs(C[3]), (1.0 if C[3] >= 0 else -1.0)
    Ka = S.h - S.R
    if rho >= S.Rout:
        return np.array([0, 0, 0, -sw])
    if a <= Ka:
        return np.r_[x / rho, 0.0]
    q = unit(np.array([rho - S.Rout, a - Ka]))
    return np.r_[-q[0] * x / rho, -q[1] * sw]






def eye_checks(S, gpu, rng):
    """The eye from the head: 300 heads (places, frames, offsets up to 6 cm) against RK4."""
    worst_p = worst_a = 0.0
    for k in range(300):
        l = rng.choice([0.0, S.Lc + 0.3, S.L - 0.2, S.L + 2.0, -(S.Lc + 0.5)]) + rng.uniform(-0.2, 0.2)
        n = unit(rng.normal(size=3)); n[2] = abs(n[2]) + 0.2; n = unit(n)
        # an orthonormal frame of tangent vectors (U_l, u)
        A = []
        for v in rng.normal(size=(3, 4)):
            v[1:] -= np.dot(v[1:], n) * n
            for a in A:
                v -= np.dot(v, a) * a
            A.append(unit(v))
        head_pos = rng.uniform(-1, 1, 3)
        off = unit(rng.normal(size=3)) * rng.uniform(0, 0.06)
        basis = np.linalg.qr(rng.normal(size=(3, 3)))[0]
        p = gpu.prog
        p['head_l'] = l; p['head_n'] = tuple(n); p['head_pos'] = tuple(head_pos)
        p['head_f'].write(np.array(A, 'f4').tobytes())
        p['vb0'] = tuple(basis[:, 0]); p['vb1'] = tuple(basis[:, 1]); p['vb2'] = tuple(basis[:, 2])
        o = gpu.run(3, [[*(head_pos + off), 0, 0, 0, 0, 0]], out_per=4)
        # RK4 along the offset, the frame carried
        T = off[0] * A[0] + off[1] * A[1] + off[2] * A[2]
        dist = np.linalg.norm(T)
        el, en, F = rk4_eye(S, l, n, T, dist, A)
        axes = [basis[0, k2] * F[0] + basis[1, k2] * F[1] + basis[2, k2] * F[2] for k2 in range(3)]
        worst_p = np.max([worst_p, abs(o[0, 0] - el), np.abs(o[0, 1:] - en).max() * float(S.r(el))])
        worst_a = np.max([worst_a, *(np.abs(o[1 + k2] - axes[k2]).max() for k2 in range(3))])
    return not check('the eye from the head', worst_p <= EYE_POS + 1e-6 and worst_a <= EYE_AXES,
                     f'place off by {worst_p:.1e} m, axes by {worst_a:.1e} at most (300 heads, offsets to 6 cm)')


def rk4_eye(S, l, n, T, dist, A):
    if dist == 0:
        return l, n, A

    def f(y):
        l, n, vl, v = y[0], y[1:4], y[4], y[5:8]
        r = float(S.r(l)); k = float(S.dr(l)) / r
        vv = v @ v
        out = [vl, *(v / r), k * vv, *(-k * vl * v - vv / r * n)]
        for j in range(3):
            Ul, u = y[8 + 4 * j], y[9 + 4 * j:12 + 4 * j]
            uv = u @ v
            out += [k * uv, *(-k * Ul * v - uv / r * n)]
        return np.array(out)
    y = np.r_[l, n, T[0] / dist, T[1:] / dist, np.concatenate(A)]
    steps = 200
    hs = dist / steps
    for _ in range(steps):
        k1 = f(y); k2 = f(y + hs / 2 * k1); k3 = f(y + hs / 2 * k2); k4 = f(y + hs * k3)
        y = y + hs / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
    return y[0], unit(y[1:4]), [y[8 + 4 * j:12 + 4 * j] for j in range(3)]


def numbers_check():
    """Every number of the shaders the same float32 as Godot writes it into GLSL."""
    changed, count, files = [], 0, 0
    for path in sorted(SHADERS.iterdir()):
        if path.suffix not in ('.gdshader', '.gdshaderinc'):
            continue
        files += 1
        src = path.read_text()
        for m in TOKEN.finditer(src):
            if m['number']:
                count += 1
                if np.float32(float(m[0])) != np.float32(float(godot_number(m[0]))):
                    n = 1 + src.count('\n', 0, m.start())
                    changed.append(f'{path.name}:{n} {m[0]} -> {godot_number(m[0])}')
    return int(not check('the shaders\' numbers as Godot writes them', not changed and count > 0,
                         f'{count} numbers in {files} files, {len(changed)} changed' + ''.join(f'\n    {c}' for c in changed)))


CHECKS = ('numbers', 'profile', 'images', 'exit', 'eye', 'floor')
# the pieces run apart: (the check that asks for it, its name), the longest first
PIECES = (('exit', 'exit'), ('profile', 'profile'), ('images', 'images'), ('eye', 'eye'), ('floor', 'floor'))


class UsageError(ValueError):
    """A bad command line. Let numerical ValueErrors keep their traceback."""


def piece_checks(index, piece, path):
    """PROFILES' index-th throat's piece of the checks, on a GPU context of its own, with random draws
    of its own (seeded by the throat and the piece; the variations of the radii take the app's); path:
    what the app gives the shaders of PROFILES."""
    if index not in range(len(PROFILES)) or (piece == 'eye' and index != 0):
        raise UsageError(f'no profile {index} for {piece}')
    if piece not in {p for _, p in PIECES}:
        raise UsageError(f'unknown GPU piece {piece!r}')
    ctx = moderngl.create_standalone_context(backend='egl', require=430)
    name, prof = list(PROFILES.items())[index]
    seed = int(os.environ.get('REF_SEED', 0))
    rng = np.random.default_rng([index if name in STANDARD else 0, [p for _, p in PIECES].index(piece)] + [seed] * (seed > 0))
    S = Space(*prof)
    uploads = app.load(path)[index]
    gpu = Gpu(ctx, S, uploads)
    if piece == 'profile':
        return profile_checks(name, S, gpu, Gpu(ctx, S, uploads, faults=True), rng) + flat_checks(name, S, gpu, rng)
    if piece == 'images':
        return image_checks(name, S, gpu, Gpu(ctx, S, uploads, faults=True), rng)
    if piece == 'floor':
        return grazing_checks(name, S, gpu) + floor_checks(name, S, gpu, rng) + clear_checks(name, S, gpu, rng)
    if piece == 'exit':
        return exit_checks(name, S, gpu, rng)
    if piece == 'eye':
        return eye_checks(S, gpu, rng)
    raise ValueError(f'unimplemented GPU piece {piece!r}')


def selected(args):
    """Run only named checks, or exclude names prefixed with a minus."""
    for arg in args:
        if arg.removeprefix('-') not in CHECKS:
            raise UsageError(f'unknown GPU check {arg!r}. Choose from {", ".join(CHECKS)}')
    include = {arg for arg in args if not arg.startswith('-')}
    exclude = {arg[1:] for arg in args if arg.startswith('-')}
    asked = (include or set(CHECKS)) - exclude
    if not asked:
        raise UsageError('no GPU checks selected')
    return asked


def main(checks=CHECKS):
    """The numbers here, then the pieces, all on one run of the app."""
    fails = numbers_check() if 'numbers' in checks else 0
    asked = {piece for check, piece in PIECES if check in checks}
    if asked:
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, 'uploads.json')
            app.save(PROFILES.values(), path)
            fails += pieces(asked, path)
    print(f'FAILURES: {fails}')
    return fails


def pieces(asked, path):
    """Each throat's each piece in a process of its own (this script with --piece), as many at once as
    there are cores, the longest first; their output kept in files and printed throat by throat,
    piece by piece in the checks' order."""
    fails = 0
    runs = [(i, piece) for _, piece in PIECES for i, name in enumerate(PROFILES if piece == 'floor' else STANDARD)
            if piece in asked and (piece != 'eye' or name == 'the app')]
    width = max(1, len(os.sched_getaffinity(0)))
    procs, waiting, took = {}, list(runs), {}
    def start():
        i, piece = waiting.pop(0)
        took[i, piece] = time.monotonic()
        out = tempfile.TemporaryFile('w+')
        procs[i, piece] = (subprocess.Popen([sys.executable, __file__, '--piece', str(i), piece, path],
                                            stdout=out, stderr=subprocess.STDOUT, text=True), out)
    done = {}
    try:
        while waiting and len(procs) < width:
            start()
        while len(done) < len(runs):
            for key, (proc, out) in list(procs.items()):
                if key not in done and proc.poll() is not None:
                    done[key] = proc
                    took[key] = time.monotonic() - took[key]
                    if waiting:
                        start()
            if len(done) < len(runs):
                time.sleep(0.2)
    finally:
        for proc, _ in procs.values():
            proc.kill()     # stopped halfway: nothing else ends them
    order = [piece for check in CHECKS for c, piece in reversed(PIECES) if c == check]
    for i, name in enumerate(PROFILES):
        for piece in order:
            if (i, piece) not in procs:
                continue
            proc, out = procs[i, piece]
            out.seek(0)
            text = out.read()
            last = re.findall(r'^FAILURES: (\d+)$', text, re.M)
            print(re.sub(r'^FAILURES: \d+\n?', '', text, flags=re.M), end='', flush=True)
            # its verdict, the same by its exit status, and at least one line of a check
            if not last or proc.returncode != (int(last[-1]) > 0) or not re.search('^(PASS|FAIL) ', text, re.M):
                print(f'FAIL {name}, {piece}: its checks ended with status {proc.returncode}, {last[-1] if last else "no"} failures', flush=True)
                fails += 1
            else:
                fails += int(last[-1])
    print(f'pieces on {width} cores, seconds each: ' + ', '.join(
        f'{list(PROFILES)[i]} {piece} {took[i, piece]:.0f}' for i, piece in runs))
    return fails


def cli(args):
    if args[:1] == ['--seed']:
        if len(args) < 2 or not args[1].isdecimal():
            raise UsageError('expected --seed N')
        os.environ['REF_SEED'] = args[1]
        args = args[2:]
    if args[:1] == ['--piece']:
        if len(args) != 4 or not args[1].isdecimal():
            raise UsageError('expected --piece PROFILE_INDEX PIECE UPLOADS')
        f = int(piece_checks(int(args[1]), args[2], args[3]))
        print(f'FAILURES: {f}')
        return f
    return main(selected(args))


if __name__ == '__main__':
    try:
        sys.exit(1 if cli(sys.argv[1:]) else 0)
    except UsageError as e:
        print(f'test_gpu.py: {e}', file=sys.stderr)
        sys.exit(2)
