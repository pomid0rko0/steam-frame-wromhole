"""The gravity view's field lines (godot/shaders/field_lines.gdshaderinc) on a GPU, float32, against float64.

Crossings: rays from eyes anywhere cross the lines' surface n.x = 0 each half turn round the throat. The place of each that the shader finds
is against that of the same ray followed by DOP853: as the eye sees it, how far aside it is. A third of the eyes are next to the surface, down to a
millimetre from it: there a place off by a hair is far aside for that eye and not for the other.
Lines: places near them. The shader has to know which line is the nearest, how far off it is and how far along it, and how strong the pull is: that is all the picture is made
of. The lines are tools/compare/lines.py's, followed along the field of ref/gravity.py.
Throats of the app's radii at any length, some of other radii, each with its centre at another height. The numbers the shader goes by are the app's own (app.py).
   python3 ref/test_field_lines.py [--seed N] [rho0,R,length ...]"""
import concurrent.futures
import math
import os
import re
import sys

import in_flake  # noqa: F401
import moderngl
import numpy as np
from scipy import integrate

import app
import test_gpu as tg
from geo import Space
sys.path.append(os.path.join(os.path.dirname(os.path.abspath(__file__)), '../tools/compare'))
import curved  # noqa: E402
import field  # noqa: E402
import lines  # noqa: E402

SHAPES = [(3.0, 1.0, x) for x in (0.0, 0.8, 2.5227, 8.0, 19.80275, 79.37)] + [(1.0, 2.0, 3.0), (5.0, 0.6, 12.0), (0.2, 2.65, 2.0)]
LIFTS = (5.0, 2.9, -2.0, -5.64, 0.98, 3.26, 0.7, 4.0, 1.8)
RAYS, PLACES = 200, 1500
ASIDE = 3e-4            # rad: a quarter of the headset's pixel
SLACK = 5e-7            # of the size of the throat, the eye's l and the way: what single precision leaves of a place, two thousandths of a millimetre next to the eye
OFF = 2e-4, 6e-3, 0.35  # m a place is off a line, a share of that, and of its cube, m^-2: 0.4 mm at a line's edge, 8 mm of outline from it, and 2 mm at an arrow's corner, 14 cm off
WAY = 3e-3, 0.25        # m along it, and a share of what the place is off it, squared: an equipotential bends
PULL = 1e-3, 2e-3       # of the pull, and g: a fiftieth of what the floor's thin lines are apart by
REACH = 0.14            # m: nothing of a line is further off it
COLOUR = 2              # steps of 255 of a colour's root, about as many of the screen's own: one is its rounding

KERNEL = '''
uniform int ask;
void main() {
	int i = int(gl_GlobalInvocationID.x), I = 3 * i, O = 2 * i;
	vec4 a = inp[I], c = inp[I + 1];
	if (ask == 0) {
		// the ray c of the eye a = (l, n) after inp[I + 2].x half turns
		float al = abs(a.x), ca, sa, b, gap, sigma, l = 0.0, len = 0.0, x = -1.0;
		vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al)), t;
		vec2 sc;
		geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma);
		LineRay q = line_ray(a.x, eye, ca, sa);
		float psi = line_first(a.yzw, t, sc) + GEO_PI * inp[I + 2].x;
		int on = line_piece(q, psi);
		bool met = line_cross(q, psi, on, x, l, len);
		vec2 n = normalize(sc.y * a.zw + sc.x * t.yz) * ((int(inp[I + 2].x) & 1) == 0 ? 1.0 : -1.0);
		outp[O] = vec4(met ? 1.0 : 0.0, l, len, float(on));
		outp[O + 1] = vec4(n, psi, 0.0);
	} else if (ask == 2) {
		// the roots of a pull's colours: the one looked up, and it itself
		outp[O] = unpackUnorm4x8(hues[line_hue(a.x)]);
		outp[O + 1] = vec4(sqrt(min(LINE_GLOW * look_grav_colour(look_grav_level(a.x)), vec3(1.0))), 0.0);
	} else {
		float r = geo_r(a.x), off, way;
		vec2 F = look_field(a.x, r), across, along;
		int line = line_near(a.x, r, geo_drdw(a.x).x, a.yz, F, off, way, across, along);
		outp[O] = vec4(float(line), off, way, line_pull(F, a.yz));
		outp[O + 1] = vec4(across, along);
	}
}
'''


def constant(name):
    return re.search(rf'const {name} := (\d+)', (tg.SHADERS.parent / 'field_lines.gd').read_text())[1]


def source(kind, kernel=''):
    """The app's own texts, bound as moderngl has them: the buffers' bindings after the kernel's two."""
    body = '\n'.join((tg.SHADERS / f'{name}.gdshaderinc').read_text() for name in ('layout', 'geo', 'look', 'zone_way', 'field_lines'))
    body = re.sub(r'layout\(set = 1, binding = (\d+)', lambda m: f'layout(binding = {int(m[1]) + 2}', body)
    head = tg.HEADER + 'uniform vec4 g_grav; uniform sampler2D g_gravtab;\n'
    head += f'#define GRAVITY\n#define {kind}\n' + ''.join(f'#define LINE_{name} {constant(name)}\n' for name in ('NODES', 'HUES', 'TURNS', 'MOST', 'LISTS'))
    if kind == 'LINE_ARCS':
        head = head.replace('layout(local_size_x=64) in;', '')
    diagnostic = (tg.Path(tg.__file__).with_name('diagnostics.glsl')).read_text()
    return '\n'.join((head, diagnostic, tg.godot_literals(body), kernel))


class Shader:
    def __init__(self, uploads, lift):
        self.ctx = ctx = moderngl.create_standalone_context(backend='egl', require=430)
        self.uploads, self.lift = uploads, lift
        self.textures = []
        for unit, name in enumerate(('g_tab', 'g_gravtab')):
            rows, columns, channels = uploads[name].shape
            tex = ctx.texture((columns, rows), channels, dtype='f4', data=uploads[name].tobytes())
            tex.repeat_x = tex.repeat_y = False
            if name == 'g_tab':
                tex.filter = (moderngl.NEAREST, moderngl.NEAREST)
            tex.use(unit)
            self.textures.append(tex)
        self.arcs = ctx.buffer(reserve=4 * (int(constant('HUES')) + int(constant('NODES')) * int(constant('MOST'))))
        self.arcs.bind_to_storage_buffer(2)
        self.bound(ctx.compute_shader(source('LINE_ARCS'))).run(int(constant('MOST')) + 1)
        ctx.memory_barrier()
        self.prog = self.bound(ctx.compute_shader(source('LINE_NONE', KERNEL)))

    def bound(self, prog):
        values = {**{name: self.uploads[name] for name in ('g_prof', 'g_prof2', 'g_tabx', 'g_beta', 'g_grav')}, 'g_lift': self.lift, 'g_tab': 0, 'g_gravtab': 1}
        for name, value in values.items():
            if name in prog:
                prog[name] = value
        return prog

    def ask(self, what, rows):
        rows = np.asarray(rows, 'f4').reshape(-1, 12)
        n = len(rows)
        rows = np.vstack([rows, np.zeros(((-n) % 64, 12), 'f4')])
        given, got = self.ctx.buffer(rows.tobytes()), self.ctx.buffer(reserve=len(rows) * 32)
        given.bind_to_storage_buffer(0)
        got.bind_to_storage_buffer(1)
        self.prog['ask'] = what
        self.prog.run(len(rows) // 64)
        return np.frombuffer(got.read(), 'f4').reshape(-1, 2, 4)[:n].astype(float)


def crossings(S, el, alpha, first):
    """The places [(half turns, way, l)] of the ray at an angle alpha off +l at the turns first, first + pi and on."""
    b, turns = float(S.r(abs(el))) * math.sin(alpha), int(constant('TURNS'))

    def rate(_, q):
        r, sg = float(S.r(abs(q[0]))), math.copysign(1.0, q[0])
        return [q[1], b * b * sg * float(S.dr(abs(q[0]))) / r**3, b / r**2]
    # piece by piece: the profile's curvature leaps at the pieces' ends. A piece ends where the ray leaves it, or a ray that starts on an end would never get on
    pieces = sorted({-math.inf, -S.L, -S.Lc, S.Lc, S.L, math.inf})       # (without a cylinder its two ends are one)
    last = len(pieces) - 2
    piece = next(k for k in range(last + 1) if el < pieces[k + 1])

    def end(value, direction):
        value.terminal, value.direction = True, direction
        return value
    out, state, way = [], [el, math.cos(alpha), 0.0], 0.0
    while state[2] < first + math.pi * (turns - 1) and abs(state[0]) < 1e4 and way < 5e3:
        low_, high_ = pieces[piece:piece + 2]
        ends = [end(lambda _, q: q[0] - low_, -1), end(lambda _, q: q[0] - high_, 1), end(lambda _, q: q[2] - first - math.pi * (turns - 1) - 1e-3, 1)]
        got = integrate.solve_ivp(rate, (0, 1e5), state, method='DOP853', rtol=1e-12, atol=1e-13, dense_output=True, events=ends, max_step=1e4 if piece in (0, last) else 0.5)
        psi = got.y[2]
        for k in range(len(out), turns):
            if not psi[0] < first + k * math.pi <= psi[-1]:
                break
            low, high = 0.0, got.t[-1]
            for _ in range(60):
                middle = 0.5 * (low + high)
                low, high = (middle, high) if got.sol(middle)[2] < first + k * math.pi else (low, middle)
            out.append((k, way + low, float(got.sol(low)[0])))
        state = got.y[:, -1]
        way += got.t[-1]
        piece += len(got.t_events[1]) - len(got.t_events[0])
    return out


def crossing_checks(name, S, shader, rng):
    places, rays, rows = tg.eye_places(S), [], []
    while len(rays) < RAYS:
        el = float(np.float32(tg.eye_at(places, rng)))
        re_, side = float(S.r(abs(el))), 1.0 if el >= 0 else -1.0
        en, t = tg.frame(rng)
        near = rng.uniform() < 0.35
        if near:                # an eye next to the surface, and a ray toward it
            en = tg.unit(np.r_[rng.choice([-1, 1]) * 10 ** rng.uniform(-3, -1) / re_, en[1:] / np.linalg.norm(en[1:])])
            t = tg.unit(np.cross(en, rng.normal(size=3)))
            t = t if t[0] * en[0] < 0 else -t
        kind = rng.integers(3)
        alpha = tg.launch_rmin(S, re_, rng) if kind == 0 else tg.launch(rng, kind == 1)
        if alpha is None or abs(el) < 1e-3:
            continue
        en = en.astype('f4').astype(float)
        D = np.r_[side * np.cos(alpha), np.sin(alpha) * t].astype('f4').astype(float)
        sa = np.linalg.norm(D[1:]) / np.linalg.norm(D)
        t = D[1:] - (D[1:] @ en) * en / (en @ en)
        if sa < 1e-3 or math.hypot(en[0], t[0] / np.linalg.norm(t)) < 1e-3:
            continue            # (the ray along the radius crosses nowhere, and one whose plane is the surface everywhere)
        t, en = t / np.linalg.norm(t), en / np.linalg.norm(en)
        first = math.atan2(-en[0], t[0]) % math.pi
        got = crossings(S, el, math.atan2(sa, D[0] / np.linalg.norm(D)), first)
        for k, way, l in got[:1] + ([got[rng.integers(1, len(got))]] if len(got) > 1 else []):
            rows.append(np.r_[el, en, D, k, 0, 0, 0])
            rays.append((el, en, t, sa, first + k * math.pi, k, way, l))
    wrong, worst, nearest = [], 0.0, [np.inf, 0.0]
    for (el, en, t, sa, psi, k, way, l), o in zip(rays, shader.ask(0, rows)):
        b, r = float(S.r(abs(el))) * sa, float(S.r(abs(l)))
        # across the ray: a place further along l is so much aside; and round the throat
        n = math.cos(psi) * en[1:] + math.sin(psi) * t[1:]
        aside = math.hypot((o[0, 1] - l) * min(b / r, 1.0), np.linalg.norm(o[1, :2] - n / np.linalg.norm(n)) * r)
        # next to the photon sphere the last digits of the launch decide where the ray goes, and whether it turns so far: by as much as they do it may be off
        ill, may_end = 0.0, False
        if abs(b - S.rmin) < 0.02 * S.rmin:
            alpha = math.asin(min(sa, 1.0)) if l * el > 0 or el < 0 else math.pi - math.asin(min(sa, 1.0))
            both = [[c[2] for c in crossings(S, el, a, psi - k * math.pi) if c[0] == k] for a in (alpha - tg.ALPHA_TOL, alpha + tg.ALPHA_TOL)]
            ill, may_end = max((abs(q - l) for c in both for q in c), default=np.inf) * min(b / r, 1.0), not all(both)
            # (with the sphere's own ray between them it may go anywhere)
            low, high = (float(S.r(abs(el))) * math.sin(a) - S.rmin for a in (alpha - tg.ALPHA_TOL, alpha + tg.ALPHA_TOL))
            if low * high <= 0:
                ill, may_end = np.inf, True
        share = max(aside - SLACK * (S.Rout + abs(el) + way) - ill, 0.0) / way / ASIDE
        ok = share <= 1 if o[0, 0] > 0.5 else may_end
        if way < 0.1 and ok and o[0, 0] > 0.5:
            nearest = [min(nearest[0], way), max(nearest[1], aside / way)]
        worst = max(worst, share) if ok and o[0, 0] > 0.5 else worst
        if not ok:
            wrong.append(f'eye l {el:.4f}, {1e3 * en[0] * S.r(abs(el)):.1f} mm off the surface, b {b:.6f}, half turn {k}, {way:.4f} m on: l {o[0, 1]:.6f}, must be {l:.6f}, met {o[0, 0]:.0f}, {1e3 * aside / way:.2f} mrad aside')
    return int(not tg.check(f'{name}: where rays cross the lines\' surface', not wrong and nearest[0] < 0.02,
                            f'{len(rays)} crossings, {worst:.2f} of the {1e3 * ASIDE:.1f} mrad they may be aside; the nearest {1e3 * nearest[0]:.1f} mm from the eye, those within 10 cm {1e3 * nearest[1]:.2f} mrad at most; {len(wrong)} wrong'
                            + ''.join('\n    ' + w for w in wrong[:8])))


def line_checks(name, S, shader, rng):
    curves = lines.curves()
    # places near one of the places the lines are followed by, over the floor
    over = np.flatnonzero(curves.at[:, 1] + curved.lift > 0)
    i = over[rng.integers(0, len(over), PLACES)]
    l = curved.place_of(np.c_[0 * i, curves.at[i]])[0]
    a = np.arctan2(curves.at[i, 0], curves.at[i, 1])
    turn, far = rng.uniform(0, 2 * np.pi, PLACES), rng.uniform(0, REACH, PLACES) * rng.choice([1, 0.3], PLACES)
    l, a = l + far * np.cos(turn), a + far * np.sin(turn) / curved.r_of(l)
    ok = (l > 0.01) & (a > 0) & (a < np.pi)       # (in the very middle there is no field to go by)
    l, a = (q[ok].astype('f4').astype(float) for q in (l, a))
    n = np.c_[np.sin(a), np.cos(a)] * np.c_[rng.choice([-1, 1], len(a)), np.ones(len(a))]
    n = n.astype('f4').astype(float)
    line, off, way, _ = curves.near(lines.flat(l, np.c_[0 * a, n / np.linalg.norm(n, axis=1)[:, None]]), 1.0)
    rows = np.zeros((len(l), 12))
    rows[:, 0], rows[:, 1:3] = l, n
    o = shader.ask(1, rows)
    keep = (off < REACH) & (way > REACH)
    F, slope = field.solution().f(l)
    pull = np.hypot(slope * n[:, 1], F / curved.r_of(l) * n[:, 0])
    # the pull's floor: the middle of a long throat has next to none
    e = np.stack([np.abs(np.abs(o[:, 0, 1]) - off) / (OFF[0] + OFF[1] * off + OFF[2] * off**3), np.abs(o[:, 0, 2] - way) / (WAY[0] + WAY[1] * off**2), np.abs(o[:, 0, 3] - pull) / (PULL[0] * pull + PULL[1])], 1)
    # (half way between two lines either is the nearest)
    bad = keep & ((o[:, 0, 0] != line) | ~(e <= 1).all(1))
    wrong = [f'line {line[k]} at |l| {l[k]:.4f}, {math.degrees(a[k]):.1f} deg: {int(o[k, 0, 0])}; {1e3 * o[k, 0, 1]:.2f} mm off it, must be {1e3 * off[k]:.2f}; {o[k, 0, 2]:.4f} m along, {way[k]:.4f}; {o[k, 0, 3]:.5f} g, {pull[k]:.5f}'
             for k in np.flatnonzero(bad)]
    most = e[keep & ~bad].max(0)
    return int(not tg.check(f'{name}: the nearest line', not wrong and keep.sum() > PLACES / 2,
                            f'{keep.sum()} places by {len(np.unique(line[keep]))} lines, off by {most[0]:.2f}, along by {most[1]:.2f} and the pull by {most[2]:.2f} of what they may be; {len(wrong)} wrong' + ''.join('\n    ' + w for w in wrong[:8])))


def colour_checks(name, S, shader, rng):
    """The colour of a line where the pull is so strong, from the shader's table."""
    pull = np.r_[0, np.exp(rng.uniform(math.log(1e-4), math.log(100), PLACES))]
    rows = np.zeros((len(pull), 12))
    rows[:, 0] = pull
    o = shader.ask(2, rows)
    off = np.abs(o[:, 0, :3] - o[:, 1, :3]).max(1) * 255
    bad = np.flatnonzero(~(off <= COLOUR))
    return int(not tg.check(f'{name}: the colour of a pull', not len(bad), f'{len(pull)} pulls, {off.max():.1f} steps of 255 off at the most, {len(bad)} over {COLOUR}'
                            + ''.join(f'\n    {pull[k]:.4f} g: {off[k]:.1f} steps' for k in bad[:8])))


def between_checks(name, S, shader, rng):
    """Places anywhere: where none of the lines is near the shader must see none, or a line would stand where there is nothing."""
    curves, n = lines.curves(), 20 * PLACES
    l = np.concatenate([rng.uniform(0, S.L, n // 2), rng.uniform(0, S.L + 5, n // 2)]).astype('f4').astype(float)
    # (a third straight aside of the throat: there S changes along l alone, and what it says of the way to a far line is the furthest from right)
    a = np.where(rng.uniform(size=n) < 1 / 3, np.pi / 2 + rng.normal(0, 0.02, n), np.arccos(rng.uniform(-1, 1, n)))
    n_ = np.c_[np.sin(a) * rng.choice([-1, 1], n), np.cos(a)].astype('f4').astype(float)
    at = lines.flat(l, np.c_[0 * a, n_ / np.linalg.norm(n_, axis=1)[:, None]])
    # (the lines are followed up to 2 m under the floor)
    ok = (at[:, 1] < lines.start()) & (at[:, 1] > -curved.lift - 1) & (l > 0.01)
    off = curves.near(at, 3.0)[1]
    rows = np.zeros((n, 12))
    rows[:, 0], rows[:, 1:3] = l, n_
    o = shader.ask(1, rows)[:, 0]
    ok &= (off > 1.5 * REACH) & np.isfinite(off)
    # (a quarter of the way to it is far from right, and no line)
    bad = np.flatnonzero(ok & ~(np.abs(o[:, 1]) > np.maximum(REACH, 0.25 * off)))
    return int(not tg.check(f'{name}: no line where there is none', not len(bad), f'{int(ok.sum())} places, the nearest to be mistaken {(np.abs(o[ok, 1]) / off[ok]).min(initial=9):.2f} of the way off; {len(bad)} wrong'
                            + ''.join(f'\n    |l| {l[k]:.4f}, {math.degrees(a[k]):.1f} deg: line {o[k, 0]:.0f} at {1e3 * o[k, 1]:.1f} mm, must be {1e3 * off[k]:.0f} and more' for k in bad[:8])))


def throat(shape, lift, uploads, seed):
    """All checks of a throat: how many failed."""
    rho0, R, length = shape
    rng, S = np.random.default_rng(seed), Space(rho0, R + 0.5 * length, R)
    curved.load({'profile': [rho0, R + 0.5 * length, R], 'lift': lift, 'size': [1, 1], 'balls': [], 'cubes': []})
    name, shader = f'radii {rho0:g}, {R:g}, {length:g} m long, centre {lift:g} m', Shader(uploads, lift)
    return crossing_checks(name, S, shader, rng) + line_checks(name, S, shader, rng) + colour_checks(name, S, shader, rng) + between_checks(name, S, shader, rng)


def main(args):
    seed = 0
    if args[:1] == ['--seed']:
        seed, args = int(args[1]), args[2:]
    rng = np.random.default_rng(seed)
    shapes = [tuple(float(x) for x in a.split(',')) for a in args] or SHAPES + [(3.0, 1.0, round(float(rng.uniform(0, 80)), 3))]
    lifts = [LIFTS[k] if k < len(LIFTS) else round(float(rng.uniform(-5.64, 5.64)), 3) for k in range(len(shapes))]
    given = app.uploads([(rho0, R + 0.5 * length, R) for rho0, R, length in shapes])
    with concurrent.futures.ProcessPoolExecutor(min(len(shapes), int(os.environ.get('JOBS', len(os.sched_getaffinity(0)))))) as pool:
        fails = sum(pool.map(throat, shapes, lifts, given, [[seed, k] for k in range(len(shapes))]))
    print(f'FAILURES: {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main(sys.argv[1:]) else 0)
