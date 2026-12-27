"""The gravity view's field lines (godot/shaders/field_lines.gdshaderinc) on a GPU, float32, against lines
traced along the force and rays integrated by DOP853, both in float64.

Crossings: rays from eyes anywhere cross the surface n.x = 0 each half turn. The shader's place and length of
each against the reference's ray, whatever piece of the way it is on.
Lines: points at a known way along a traced line and a known way off it. The shader has to know which line it
is, how far off and how far along, and how strong the pull is there: that is all the picture is made of.
The numbers it goes by are the app's own (app.py).
   python3 ref/test_lines.py [--seed N] [--cases N] [rho0,R,cylinder ...]"""
import concurrent.futures
import math
import os
import re
import sys
import time
import in_box  # noqa: F401
import numpy as np
import moderngl
from scipy import integrate
import app
from gravity import Gravity
import test_bodies as tb
import test_gpu as tg

# Of the lines' unit (FieldLines.unit), a metre on the video's throat, where half a line is 0.038 wide
OFF = 0.002                  # how far off a line a point at its edge is taken to be, and a share of
OFF_SHARE = 0.04             # the way there: a point off a line that bends
WAY = 0.02                   # how far along: an arrow's place
PULL = 5e-3, 1e-3            # a share of the pull, and g: the colour
REACH = 0.13                 # the furthest anything of a line is off it
TURNS = 40                   # half turns of a ray looked at
SEEN = 3e-4                  # rad: a crossing by the fillets' table, off by a third of the headset's pixel at most
NEAR = 2.5e-4                # of the unit: and next to the eye
LENGTH = 5e-3                # and a share of the way there, which tells only what hides a line
RING, RING_LENGTH = 1e-4, 3e-2      # and a share next to the photon sphere, so near its impact: less than a pixel of the picture

KERNEL = '''
uniform int ask;
void main() {
	int i = int(gl_GlobalInvocationID.x);
	int I = in_per * i, O = out_per * i;
	vec4 a = inp[I], c = inp[I + 1];
	if (ask == 0) {
		float al = abs(a.x), l = 0.0, len = 0.0;
		LineRay q = line_ray_of(a, vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al)), c, 31u);
		float psi = q.first + GEO_PI * inp[I + 2].x;
		int on = line_piece(q, psi);
		bool met = line_cross(q, psi, on, l, len);
		outp[O] = vec4(met ? 1.0 : 0.0, l, len, psi);
		outp[O + 1] = vec4((int(inp[I + 2].x) & 1) == 0 ? q.n : -q.n, q.z.g.sigma, float(on));
	} else {
		LinePlace o = line_place(a.x, a.yz);
		float off;
		int line = line_near(o, a.yz, off);
		outp[O] = vec4(float(line), off, line_way(line, a.x, o.phi), o.pull);
		outp[O + 1] = vec4(o.across, o.rate, o.level);
	}
}
'''


def sources(kernel):
    """The app's own texts, bound as moderngl has them."""
    text = lambda name: (tg.SHADERS / f'{name}.gdshaderinc').read_text()
    body = '\n'.join(text(name) for name in ('layout', 'geo', 'look', 'zone_rays', 'field_lines'))
    body = re.sub(r'layout\(set = 1, binding = (\d+)', lambda m: f'layout(binding = {int(m[1]) + 2}', body)
    diagnostic = (tg.Path(tg.__file__).with_name('diagnostics.glsl')).read_text()
    head = tg.HEADER + '#define GRAVITY\nuniform vec2 g_grav; uniform sampler2D g_gravtab;\n'
    return '\n'.join((head, diagnostic, tg.godot_literals(body), kernel))


class Lines:
    def __init__(self, uploads):
        self.ctx = ctx = moderngl.create_standalone_context(backend='egl', require=430)
        self.tab = tg.sweep_table(ctx, uploads)
        grav = uploads['g_gravtab']
        self.grav = ctx.texture((len(grav) // 2, 1), 2, grav.tobytes(), dtype='f4')
        self.grav.repeat_x = self.grav.repeat_y = False
        self.ubo = ctx.buffer(uploads['lines'].tobytes())
        self.arcs = ctx.buffer(reserve=4 * 256 * 7)
        columns = 2 * tg.LAYOUT['GEO_GN'] + 1
        self.legs = ctx.buffer(reserve=8 * (257 + 258 * columns))
        self.uploads = uploads
        for name, groups in (('LINE_LEGS', columns + 1), ('LINE_ARCS', 7)):
            self.bind(table := ctx.compute_shader(sources('').replace('#version 430', f'#version 430\n#define {name}')))
            table.run(groups)
            ctx.memory_barrier()
        self.prog = ctx.compute_shader(sources(KERNEL))

    def bind(self, prog):
        for name in ('g_prof', 'g_prof2', 'g_tabx', 'g_lift', 'g_beta', 'g_grav'):
            if name in prog:
                prog[name] = self.uploads[name]
        for unit, name in enumerate(('g_tab', 'g_gravtab')):
            if name in prog:
                prog[name] = unit
        self.tab.use(0)
        self.grav.use(1)
        self.ubo.bind_to_uniform_block(2)
        self.arcs.bind_to_storage_buffer(3)
        self.legs.bind_to_storage_buffer(6)

    def ask(self, what, rows):
        rows = np.asarray(rows, 'f4').reshape(-1, 12)
        n = len(rows)
        rows = np.vstack([rows, np.zeros(((-n) % 64, 12), 'f4')])
        bi, bo = self.ctx.buffer(rows.tobytes()), self.ctx.buffer(reserve=len(rows) * 32)
        self.bind(self.prog)
        bi.bind_to_storage_buffer(0)
        bo.bind_to_storage_buffer(1)
        self.prog['ask'], self.prog['in_per'], self.prog['out_per'] = what, 3, 2
        self.prog.run(len(rows) // 64)
        return np.frombuffer(bo.read(), 'f4').reshape(-1, 2, 4)[:n].astype(float)


def crossings(way, first):
    """[(half turn, length, l, turn)] of the reference's ray at first + k pi."""
    s1 = float(way.t[-1])
    s = np.linspace(0, s1, 20001)
    phi = way.sol(s)[2]
    out = []
    for k in range(TURNS):
        psi = first + math.pi * k
        if psi >= phi[-1]:
            break
        i = int(np.searchsorted(phi, psi))
        lo, hi = s[max(i - 1, 0)], s[i]
        for _ in range(48):
            mid = 0.5 * (lo + hi)
            if way.sol(mid)[2] < psi:
                lo = mid
            else:
                hi = mid
        out.append((k, lo, float(way.sol(lo)[0]), psi))
    return out


def crossing_checks(i, shape, cases, seed, uploads):
    S = tb.space(shape)
    rng = np.random.default_rng([i, seed])
    t0 = time.time()
    gpu = Lines(uploads)
    f32 = lambda v: np.asarray(v, 'f4').astype(float)
    places = tb.eye_places(S)
    rays, rows = [], []
    while len(rays) < cases:
        el = float(np.float32(tg.eye_at(places, rng)))
        re_ = float(S.r(abs(el)))
        side = 1.0 if el >= 0 else -1.0
        en, t = tg.frame(rng)
        if rng.uniform() < 0.3:         # an eye next to the surface
            en = tg.unit(np.r_[rng.normal() * 0.02, en[1:]])
            t = tg.unit(np.cross(en, rng.normal(size=3)))
        kind = rng.integers(3)
        alpha = tg.launch_rmin(S, re_, rng) if kind == 0 else tg.launch(rng, kind == 1)
        if alpha is None or abs(el) < 1e-3:
            continue
        en = f32(en)
        D = f32(np.r_[side * np.cos(alpha), np.sin(alpha) * t])
        n_ = np.linalg.norm(D)
        sa = np.linalg.norm(D[1:]) / n_
        if sa < 1e-4 or (S.u0 == 0 and abs(re_ * sa - S.rmin) < 2e-6 * S.rmin):
            continue
        t = D[1:] / np.linalg.norm(D[1:])
        t = tg.unit(t - (t @ en) * en)
        alpha = math.atan2(sa, side * D[0] / n_)
        first = math.atan2(-en[0], t[0]) % math.pi
        # the plane's own direction on the surface is lost where the plane is the surface
        if math.hypot(en[0], t[0]) < 1e-3 or first < 1e-5 or math.pi - first < 1e-5:
            continue
        got = crossings(tb.Way(S, el, alpha, tb.RAY), first)
        if not got:
            continue
        picked = got if len(got) <= 4 else got[:2] + [got[k] for k in rng.integers(2, len(got), 2)]
        for k, s, l, psi in picked:
            rows.append(np.r_[el, en, D, k, 0, 0, 0])
            rays.append((el, en, t, alpha, first, k, s, l, psi))
    out = gpu.ask(0, rows)
    wrong, worst, ill, on = [], np.zeros(3), 0, np.zeros(5, int)
    for q, o in zip(rays, out):
        el, en, t, alpha, first, k, s, l, psi = q
        b = float(S.r(abs(el))) * math.sin(alpha)

        def judge(s, l, b):
            r = float(S.r(abs(l)))
            slack = NEAR * float(uploads['lines'][0]) + tb.ULPS * S.Rout * max(math.sqrt(S.R / S.rho0), 1.0) + SEEN * s + tb.TURN * psi * r
            # how far the point is off the ray, across it
            off = abs(o[0, 1] - l) * min(b / r, 1.0)
            n = math.cos(psi) * en + math.sin(psi) * t
            aside = np.linalg.norm(o[1, :2] - n[1:]) * r
            share = RING_LENGTH if abs(b / S.rho0 - 1) < RING else LENGTH
            length = abs(o[0, 2] - s) / (tb.POINT + share * max(s, S.Rout) + abs(o[0, 1] - l))
            return o[0, 0] > 0.5 and off <= slack and aside <= slack and length <= 1, np.array([off / slack, aside / slack, length])

        ok, e = judge(s, l, b)
        if not ok:
            # next to the photon sphere the ray hangs on the launch's last digits: the ray the GPU took
            bg = min((S.rho0 + 2 * S.R * o[1, 2]) / float(S.r(abs(el))), 1.0)
            ag = math.asin(bg) if alpha < 0.5 * math.pi else math.pi - math.asin(bg)
            if abs(ag - alpha) <= tg.ALPHA_TOL:
                again = [g for g in crossings(tb.Way(S, el, ag, tb.RAY, 4), first) if g[0] == k]
                if again:
                    ok, e = judge(again[0][1], again[0][2], bg * float(S.r(abs(el))))
                    ill += ok
        on[int(o[1, 3])] += 1
        if ok:
            worst = np.maximum(worst, e)
        else:
            wrong.append(f'eye l {el:.4f} b {b:.6f} half turn {k} on {int(o[1, 3])}: l {o[0, 1]:.5f}, should be {l:.5f}; '
                         f'length {o[0, 2]:.4f}, {s:.4f}; met {o[0, 0]:.0f}; off by {np.round(e, 2)} of the limits')
    return report(shape, 'crossings', f'{len(rays)}, on the pieces {on.tolist()}, off by {worst[0]:.2f}, {worst[1]:.2f} and in length {worst[2]:.2f} of the limits at most; '
                  f'{ill} by the launch the GPU took', wrong, t0)


def trace(S, G, c, y, length):
    """The line that starts y off the axis: its solution over its length, (|l|, the angle from the top)."""
    top = S.Rout + 2.0 * c

    def force(_s, p):
        al, a = p
        f, fp = G.f(np.array([max(al, 0.0)]))
        r = float(S.r(al))
        v = np.array([-fp[0] * math.cos(a), f[0] / r * math.sin(a)])
        v /= np.linalg.norm(v)
        return [v[0], v[1] / r]

    start = [S.L - S.Rout + math.hypot(y, top), math.atan2(y, top)]
    return integrate.solve_ivp(force, (0, length), start, method='DOP853', rtol=1e-9, atol=1e-10 * c, dense_output=True,
                               max_step=min(0.3 * c, 0.3 * S.R + 0.1 * S.rho0))


def line_checks(i, shape, cases, seed, uploads):
    S = tb.space(shape)
    rng = np.random.default_rng([i, seed, 1])
    t0 = time.time()
    gpu = Lines(uploads)
    G = Gravity(S)
    c, top, n, _ = uploads['lines'][:4].astype(float)
    rows, want = [], []
    traced = {line: trace(S, G, c, line * c, 30 * c + 3 * S.L) for line in range(1, int(n) + 1)}
    drawn = {line: sol.sol(np.arange(0, sol.t[-1], 0.02 * c)) for line, sol in traced.items()}
    for line in range(int(n) + 1):
        if line:
            sol = traced[line]
            s1 = float(sol.t[-1])
        else:
            s1 = 2.0 * c + S.L
        for _ in range(max(cases // int(n + 1), 1)):
            s = rng.uniform(0, s1) if rng.uniform() < 0.5 else rng.uniform(0, min(s1, 12 * c))
            off = rng.uniform(-REACH, REACH) * c
            if line:
                al, a = sol.sol(s)
                f, fp = G.f(np.array([al]))
                r = float(S.r(al))
                p = r * fp[0] / f[0]
                q = math.hypot(p * math.cos(a), math.sin(a))
                al, a = al + off * math.sin(a) / q, a + off * p * math.cos(a) / q / r
                # where the next line is nearer the shader has that one
                near = min((np.hypot(drawn[k][0] - al, r * (drawn[k][1] - a)).min() for k in (line - 1, line + 1) if k in drawn), default=np.inf)
                if al <= 0 or a <= 0 or a >= math.pi or near < 1.2 * abs(off):
                    continue
            else:
                al, off = S.L + 2.0 * c - s, abs(off)
                r = float(S.r(al))
                a = off / r
                if a > 0.3:
                    continue
            f, fp = G.f(np.array([al]))
            pull = float(np.hypot(fp[0] * math.cos(a), f[0] / float(S.r(al)) * math.sin(a)))
            side = rng.choice([-1.0, 1.0])
            rows.append(np.r_[al, side * math.sin(a), math.cos(a), np.zeros(9)])
            want.append((line, off, s, pull, al, a))
    out = gpu.ask(1, rows)
    wrong, worst = [], np.zeros(3)
    for w, o in zip(want, out):
        line, off, s, pull, al, a = w
        e = np.array([abs(o[0, 1] - off) / (OFF * c + OFF_SHARE * abs(off)), abs(o[0, 2] - s) / (WAY * c),
                      abs(o[0, 3] - pull) / (PULL[0] * pull + PULL[1])])
        if int(o[0, 0]) != line or not np.all(e <= 1):
            wrong.append(f'line {line} at |l| {al:.4f}, {math.degrees(a):.1f} deg: {int(o[0, 0])}; {o[0, 1]:.4f} m off it, should be {off:.4f}; '
                         f'{o[0, 2]:.4f} m along, {s:.4f}; {o[0, 3]:.5f} g, {pull:.5f}; {np.round(e, 2)} of the limits')
        else:
            worst = np.maximum(worst, e)
    return report(shape, 'lines', f'{len(rows)} places by {int(n) + 1} lines, off by {worst[0]:.2f}, along by {worst[1]:.2f}, the pull by {worst[2]:.2f} of the limits at most', wrong, t0)


def report(shape, what, text, wrong, t0):
    print(('FAIL ' if wrong else 'PASS ') + f'rho0 {shape[0]:g}, R {shape[1]:g}, cylinder {shape[2]:g} m: {what}  {text}; {len(wrong)} wrong; {time.time() - t0:.0f} s'
          + ''.join('\n    ' + w for w in wrong[:12]), flush=True)
    return len(wrong)


def main(args):
    seed, cases = 0, 300
    while args[:1] in (['--seed'], ['--cases']):
        if args[0] == '--seed':
            seed = int(args[1])
        else:
            cases = int(args[1])
        args = args[2:]
    rng = np.random.default_rng(seed)
    shapes = [tuple(float(x) for x in a.split(',')) for a in args] or tb.SHAPES + [tb.any_shape(rng, k % 2) for k in range(tb.ANY)]
    uploads = app.uploads([(rho0, R + 0.5 * cyl, R) for rho0, R, cyl in shapes])
    with concurrent.futures.ProcessPoolExecutor(int(os.environ.get('JOBS', len(os.sched_getaffinity(0))))) as pool:
        n = len(shapes)
        fails = sum(pool.map(crossing_checks, range(n), shapes, [cases] * n, [seed] * n, uploads))
        fails += sum(pool.map(line_checks, range(n), shapes, [3 * cases] * n, [seed] * n, uploads))
    print(f'FAILURES: {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main(sys.argv[1:]) else 0)
