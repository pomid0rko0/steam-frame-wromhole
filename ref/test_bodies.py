"""What rays meet of balls and cubes in the curved zone (godot/shaders/zone_rays.gdshaderinc) on a GPU,
float32, against rays integrated by DOP853 (ref/geo.py) in float64 and the bodies' own definition:
a ball's points by their distance from its centre in R^4, a cube's by its 4D box (BallWorld).

Each case shoots a ray from an eye anywhere, on the cylinder, on a fillet, at a join or out in a flat
world, takes a point of it, and puts a body near that point: so the body can stand on any piece of the
way or across two of them, and the image can be any the ray makes on its way. The reference samples
the whole way and takes the first way in. A ray that grazes a body (the least distance to it within
GRAZE, and a hundredth of a pixel seen from the eye) may meet it or not.
Then the first copy of a body on the throat's cylinder, on many more rays (cylinder_checks).
   python3 ref/test_bodies.py [--seed N] [--cases N] [rho0,R,cylinder ...]"""
import concurrent.futures
import math
import os
import sys
import time
import in_box  # noqa: F401
import numpy as np
import moderngl
import app
from scipy import integrate
from geo import Space, plane_rhs, shoot
from inputs import APP
import test_gpu as tg

# Throats (rho0, R, the cylinder's length), metres. Length below 0: the fillets meet at a crease.
SHAPES = [(3, 1, 8), (3, 1, 0), (3, 1, 80), (3, 1, -1.2), (3, 0.25, 8), (3, 0.03, 2), (0.3, 1, 4), (1, 3.5, 3),
          (6, 3, 0), (0.1, 0.05, 0.3), (0.5, 8, 1), (4, 0.5, -0.5)]
ANY = 8                      # and as many drawn anew for each seed, half of them of any size the menu gives (any_shape)
GRAZE = 1e-4                 # m
ULPS = 3e-6                  # of the throat's size: float32's last digits of a place there, and as many times more as a
                             # ray may wind round a neck narrower than its bend (sqrt(R / rho0) or so), which it sums
TURN = 4e-7                  # and of a ray's whole turn round the throat
SEEN = 4e-5                  # rad: a twentieth of the headset's pixel, by which a ray's way out may be off
POINT, LENGTH = 1e-3, 1e-3    # m, and a share of the way or of the throat: the length to the way in
RAY = 80.0                   # m: the reference follows a ray this far
STEP = 4e-3                  # m: its samples
ZONE_TURN = 2 * math.pi

COUNTER = '''
#define COUNT_STEPS
int n_steps = 0;
void count_step() { n_steps++; }
'''
KERNEL = '''
void main() {
	int i = int(gl_GlobalInvocationID.x);
	int I = in_per * i, O = out_per * i;
	vec4 a = inp[I], c = inp[I + 1], e = inp[I + 5];
	float al = abs(a.x);
	vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
	float ca, sa, b, gap, sigma;
	vec3 t;
	bool lensed = geo_exit_ray(a.x, eye, a.yzw, c, ca, sa, t, b, gap, sigma);
	ZonePath z = zone_path(a.x, eye, lensed, ca, sa, b, gap, sigma);
	vec4 N = geo_normal(inp[I + 2]);
	ZoneBody q = zone_body(e.y > 0.5, inp[I + 2], inp[I + 3], inp[I + 4], -geo_cross4(inp[I + 3], inp[I + 4], N), N, e.x, a.yzw, t);
	ZoneHit h;
	h.len = 1e9;
	bool met = zone_meet(z, q, h);
	vec4 P = vec4(0.0), arrive = vec4(0.0);
	float l = 0.0;
	if (met) zone_at(z, h, a.yzw, t, P, arrive, l);
	outp[O] = vec4(met ? 1.0 : 0.0, 0.0, h.len, float(h.on));
	outp[O + 1] = P;
	outp[O + 2] = arrive;
	outp[O + 3] = vec4(l, sigma, float(z.first) + 10.0 * float(n_steps), z.passes ? 1.0 : 0.0);
}
'''


class Rays(tg.Gpu):
    def __init__(self, ctx, uploads):
        self.ctx = ctx
        files = ('layout', 'geo', 'zone_rays')
        geometry = '\n'.join((tg.SHADERS / f'{name}.gdshaderinc').read_text() for name in files)
        diagnostic = (tg.Path(tg.__file__).with_name('diagnostics.glsl')).read_text()
        src = '\n'.join((tg.HEADER, diagnostic, COUNTER, tg.godot_literals(geometry), KERNEL))
        p = self.prog = ctx.compute_shader(src)
        self.tex = tg.sweep_table(ctx, uploads)
        p['g_tab'] = 0
        for name in ('g_prof', 'g_prof2', 'g_tabx', 'g_lift'):
            if name in p:
                p[name] = uploads[name]

    def ask(self, rows):
        rows = np.asarray(rows, 'f4').reshape(-1, 24)
        n = len(rows)
        rows = np.vstack([rows, np.zeros(((-n) % 64, 24), 'f4')])
        bi = self.ctx.buffer(rows.tobytes())
        bo = self.ctx.buffer(reserve=len(rows) * 64)
        bi.bind_to_storage_buffer(0)
        bo.bind_to_storage_buffer(1)
        self.tex.use(0)
        self.prog['in_per'] = 6
        self.prog['out_per'] = 4
        self.prog.run(len(rows) // 64)
        return np.frombuffer(bo.read(), 'f4').reshape(-1, 4, 4)[:n]


def any_shape(rng, whole):
    """Each size on its own: between a throat no wider than a fist and one as wide as the scene, or whole: the
    whole of the menu's range (Menu.SIZE_MIN .. SIZE_MAX)."""
    size = lambda lo, hi: round(float(np.exp(rng.uniform(np.log(lo), np.log(hi)))), 3)
    if whole:
        return size(0.01, 100), size(0.01, 100), 0.0 if rng.uniform() < 0.2 else size(0.01, 100)
    return size(0.05, 10), size(0.03, 10), 0.0 if rng.uniform() < 0.2 else size(0.1, 100)


def space(shape):
    """The shape the GPU has: its sizes rounded to float32, as its bodies and eyes are."""
    rho0, R, Lc = (float(np.float32(x)) for x in (shape[0], shape[1], 0.5 * shape[2]))
    return Space(rho0, R + Lc, R)


def outside(ball, X, C, E, size):
    """How far the points X are out of the body (below 0 in it)."""
    d = X - C
    return np.linalg.norm(d, axis=-1) - size if ball else np.max(np.abs(d @ np.array(E).T), -1) - size


def embed(S, l, phi, en, t):
    return np.concatenate([S.r(l)[..., None] * (np.cos(phi)[..., None] * en + np.sin(phi)[..., None] * t), S.w(l)[..., None]], -1)


def eye_places(S):
    out = [(S.L - 0.05, 0.1), (S.L + 0.5, 0.3), (S.L + 5, 1), (-0.5 * (S.Lc + S.L), 0.3 * (S.L - S.Lc)), (0.5 * (S.Lc + S.L), 0.3 * (S.L - S.Lc)),
           (25.0, 0.1), (-S.L - 2, 1)]
    if S.Lc > 0:
        out += [(0, S.Lc), (0, S.Lc), (S.Lc, 0.01), (-S.Lc, 0.02)]
    return out


class Way:
    """A ray by pieces: DOP853 on the fillets, straight lines out in the flat worlds and the closed form on the
    cylinder, where steps fit for a throat of centimetres would take minutes a ray."""

    def __init__(self, S, el, alpha, length, fine=1):
        self.S, self.b, self.pieces = S, float(S.r(abs(el))) * math.sin(alpha), []
        side = 1.0 if el >= 0 else -1.0
        l, vl, phi, s = el, side * math.cos(alpha), 0.0, 0.0
        eps = 1e-12 * max(S.L, 1.0)
        for _ in range(8):
            out = 1.0 if l >= 0 else -1.0
            if s >= length:
                break
            if abs(l) >= S.L - eps and (abs(l) > S.L + eps or out * vl >= 0):          # flat: to the zone, or away
                r, rd = float(S.r(l)), out * vl
                ends = length - s
                if rd < 0 and self.b < S.Rout:
                    ends = min(ends, -r * rd - math.sqrt(S.Rout ** 2 - self.b ** 2))
                piece = lambda t, r=r, rd=rd, out=out, phi=phi: self.flat(t, r, rd, out, phi)
            elif abs(l) <= S.Lc + eps and S.Lc > 0 and (abs(l) < S.Lc - eps or out * vl <= 0):       # the cylinder
                ends = length - s
                if vl != 0:
                    ends = min(ends, (S.Lc - l * math.copysign(1, vl)) / abs(vl))
                piece = lambda t, l=l, vl=vl, phi=phi: np.array([l + vl * t, np.full_like(t, vl), phi + self.b / S.rho0 ** 2 * t])
            else:
                if S.Lc == 0 and abs(l) < eps:
                    out = math.copysign(1.0, vl)
                    l = out * eps
                stop = [lambda _s, y: abs(y[0]) - S.L, lambda _s, y: abs(y[0]) - S.Lc if S.Lc > 0 else out * y[0]]
                stop[0].terminal, stop[0].direction, stop[1].terminal, stop[1].direction = True, 1, True, -1
                sol = integrate.solve_ivp(lambda _s, y: plane_rhs(S, _s, y, self.b, vl), (0, length - s), [l, vl, phi], method='DOP853',
                                          rtol=1e-11 / fine ** 2, atol=1e-13, events=stop, dense_output=True,
                                          max_step=min(0.3 * S.R, 0.3 * max(S.rho0, 0.1 * S.R)) / fine)
                ends, piece = float(sol.t[-1]), sol.sol
            self.pieces.append((s, piece))
            l, vl, phi = (float(x) for x in piece(np.array(ends)))
            for edge in (S.L, S.Lc):
                if abs(abs(l) - edge) < 1e-6 * max(edge, S.R):
                    l = math.copysign(edge, l)
            s += ends
        self.t = np.array([0.0, min(s, length)])

    def flat(self, t, r, rd, out, phi):
        x, y = r + rd * t, self.b / r * t
        r1 = np.hypot(x, y)
        return np.array([out * (r1 - self.S.Rout + self.S.L), out * (x * rd + y * self.b / r) / r1, phi + np.arctan2(y, x)])

    def sol(self, s):
        s = np.asarray(s, float)
        out = np.empty((3,) + s.shape)
        starts = [p[0] for p in self.pieces]
        which = np.clip(np.searchsorted(starts, s, side='right') - 1, 0, None)
        for k, (s0, piece) in enumerate(self.pieces):
            at = which == k
            if at.any():
                out[:, at] = piece(s[at] - s0)
        return out


def way_of(S, el, alpha, en, t, fine=1):
    """The reference's ray and its samples: (solution, lengths, l, turns, points of R^4)."""
    sol = Way(S, el, alpha, RAY, fine)
    s1 = float(sol.t[-1])
    s = np.linspace(0, s1, int(s1 / STEP) + 2)
    l, _, phi = sol.sol(s)
    return sol, s, l, phi, embed(S, l, phi, en, t)


def case(S, rng):
    """An eye, a ray and a body near a point of its way, as float32 has them, and the way (s, points)."""
    places = eye_places(S)
    while True:
        el = float(np.float32(tg.eye_at(places, rng)))
        if abs(el) < 1e-3:
            continue
        re = float(S.r(abs(el)))
        side = 1.0 if el >= 0 else -1.0
        en, t = tg.frame(rng)
        kind = rng.integers(3)
        alpha = tg.launch_rmin(S, re, rng) if kind == 0 else tg.launch(rng, kind == 1)
        if alpha is None:
            continue
        f32 = lambda v: np.asarray(v, 'f4').astype(float)
        en = f32(en)
        D = f32(np.r_[side * np.cos(alpha), np.sin(alpha) * t])
        n_ = np.linalg.norm(D)
        sa = np.linalg.norm(D[1:]) / n_
        if sa < 1e-6:
            continue
        t = D[1:] / np.linalg.norm(D[1:])
        t = tg.unit(t - (t @ en) * en)
        alpha = math.atan2(sa, side * D[0] / n_)
        # next to the photon sphere float32's launch does not say where the ray goes
        if S.u0 == 0 and abs(re * sa - S.rmin) < 2e-6 * S.rmin:
            continue
        sol, s, l, phi, X = way_of(S, el, alpha, en, t)
        s1 = float(s[-1])
        # the body near a point of the way
        at = rng.uniform(0.1, max(min(s1, 60.0), 0.2)) if rng.uniform() < 0.5 else rng.uniform(0.1, min(s1, 6.0))
        k = min(int(at / s1 * (len(s) - 1)), len(s) - 1)
        ball = rng.uniform() < 0.5
        size = float(np.float32(rng.uniform(0.04, 0.4) if ball else rng.uniform(0.05, 0.3)))
        w = 1.2 * size
        lb = float(l[k] + rng.uniform(-w, w))
        nb = np.cos(phi[k]) * en + np.sin(phi[k]) * t
        nb = tg.unit(nb + rng.uniform(-w, w, 3) / float(S.r(abs(lb))))
        C = f32(np.r_[float(S.r(abs(lb))) * nb, float(S.w(lb))])
        dr, dw = float(S.dr(lb)), float(S.dw(lb))
        a1 = tg.unit(np.cross(nb, rng.normal(size=3)))
        T = [np.r_[dr * nb, dw], np.r_[a1, 0.0], np.r_[np.cross(nb, a1), 0.0]]
        Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
        E = [f32(sum(Q[i, j] * T[j] for j in range(3))) for i in range(3)]
        E.append(tg.normal4(S, C))
        g = outside(ball, X, C, E, size)
        if g[0] < 0.01:
            continue
        row = np.r_[el, en, D, C, E[0], E[1], size, 0.0 if ball else 1.0, 0.0, 0.0]
        return row, sol, s, g, (en, t, ball, C, E, size, el, alpha)


def judge(S, sol, s, g, body, o):
    """What is wrong with the GPU's answer o, or None; whether it met; how far off its ray and its body its
    point is, and its length off that point's. The point must be on the ray and on the body within the
    slack, with no place before it where the reference's ray is deeper in the body than the two together.
    Its length only orders bodies in depth: a share of it, or of the throat (geo_G's linear part)."""
    en, t, ball, C, E, size = body[:6]
    y = sol.sol(s)
    slack = GRAZE + ULPS * S.Rout * max(math.sqrt(S.R / S.rho0), 1.0) + SEEN * s + TURN * np.abs(y[2]) * S.r(y[0])
    deep = np.nonzero(g < -2 * slack)[0]
    entry = s[deep[0]] if len(deep) else np.inf
    way = o[0, 2]
    if o[0, 0] < 0.5 or way > s[-1]:          # past the reference's end nothing is known
        return (f'missed, met at {entry:.5f} m, {-g[deep].min():.2e} m deep' if len(deep) else None), False, None
    # the ray's place nearest the point
    far = POINT + LENGTH * max(way, S.Rout)
    for _ in range(4):
        x = np.linspace(max(way - far, 0.0), min(way + far, s[-1]), 65)
        y = sol.sol(x)
        d = np.linalg.norm(o[1] - embed(S, y[0], y[2], en, t), axis=1)
        k = int(np.argmin(d))
        way, far = x[k], far / 16
    ep, el = float(d[k]), abs(float(o[0, 2]) - way)
    off = abs(float(outside(ball, o[1].astype(float), C, E, size)))
    if way > entry + STEP:
        return f'met at {way:.5f} m on {int(o[0, 3])}, should be {entry:.5f}', True, None
    near = np.interp(way, s, slack)
    if not (ep <= near and off <= near and el <= POINT + LENGTH * max(way, S.Rout)):      # nor a NaN
        return f'met at {way:.5f} m on {int(o[0, 3])}, {ep:.2e} m off the ray, {off:.2e} m off the body, {el:.2e} m in length', True, (ep, off, el)
    return None, True, (ep, off, el)


def shape_checks(i, shape, cases, seed, uploads):
    S = space(shape)
    rng = np.random.default_rng([i, seed])
    t0 = time.time()
    data = [case(S, rng) for _ in range(cases)]
    gpu = Rays(moderngl.create_standalone_context(backend='egl', require=430), uploads)
    out = gpu.ask([d[0] for d in data]).astype(float)
    wrong, met, err = [], 0, np.zeros(3)
    pieces = np.zeros(5, int)
    ill = 0
    for k, (d, o) in enumerate(zip(data, out)):
        why, m, e = judge(S, *d[1:], o)
        if why:
            # next to the photon sphere the way hangs on the last digits of the launch: the GPU's ray is
            # the one of the impact it took, if that is within a hundredth of a pixel. The reference's own
            # error grows there too, so it goes in finer steps
            en, t, ball, C, E, size, el, alpha = d[4]
            re = float(S.r(abs(el)))
            bg = min((S.rho0 + 2 * S.R * o[3, 1]) / re, 1.0)
            ag = np.arcsin(bg) if alpha < 0.5 * np.pi else np.pi - np.arcsin(bg)
            if abs(ag - alpha) <= tg.ALPHA_TOL:
                sol, s, _, _, X = way_of(S, el, ag, en, t, 8)
                again = judge(S, sol, s, outside(ball, X, C, E, size), d[4], o)
                if not again[0]:
                    ill += 1
                    why, m, e = again
        met += m
        if m:
            pieces[int(o[0, 3])] += 1
        if e:
            err = np.maximum(err, e)
        if why:
            row = d[0]
            steps_ = int(o[3, 2]) // 10
            wrong.append(f'{k} {"ball" if row[21] < 0.5 else "cube"} size {row[20]:.3f} eye l {row[0]:.4f} body l {tg.l_of(S, row[8:12]):.4f} '
                         f'first {int(o[3, 2]) % 10} steps {steps_} passes {int(o[3, 3])}: {why}')
    st = out[:, 3, 2].astype(int) // 10
    name = f'rho0 {shape[0]:g}, R {shape[1]:g}, cylinder {shape[2]:g} m'
    print(('FAIL ' if wrong else 'PASS ') + f'{name}: bodies met by rays  {cases} rays, {met} meet one, on the pieces {pieces.tolist()}, '
          f'{err[0]:.1e} m off the ray, {err[1]:.1e} m off the body, {err[2]:.1e} m in length at most; {ill} by the launch the GPU took; steps {st.mean():.1f} on average, {np.percentile(st, 99):.0f} in 99%, {st.max()} at most; {len(wrong)} wrong; {time.time() - t0:.0f} s'
          + ''.join('\n    ' + w for w in wrong[:12]), flush=True)
    return len(wrong)


def cylinder_checks(shape, cases, seed, uploads):
    """The first copy of a body a ray meets on the throat's cylinder, on many more rays than DOP853 could
    follow: there the ray is a line of the cylinder unrolled, so the reference samples each copy of
    the body across the line in float64, by the body's own definition. Eyes and whole bodies on the
    cylinder, from the first turn to thousands: near the line across the throat a ray moves along it by
    less than the body a turn and passes hundreds of copies of it, of which the first may be met by
    an edge or a corner alone."""
    S = space(shape)
    rng = np.random.default_rng([seed, 99])
    t0 = time.time()
    n, Lc, rho = cases, S.Lc, S.rho0
    norm = lambda v: v / np.linalg.norm(v, axis=-1, keepdims=True)
    cube = rng.uniform(size=n) < 0.8
    size = np.where(cube, rng.uniform(0.08, 0.4, n), rng.uniform(0.04, 0.4, n))
    reach = np.where(cube, 2.0, 1.02) * size + 1e-3
    el, way = rng.uniform(-Lc + 0.01, Lc - 0.01, n), rng.choice([-1.0, 1.0], n)
    room = Lc - way * el - 2 * reach          # along the way past the eye, the whole body before the end
    lb = el + way * (reach + rng.uniform(size=n) * np.maximum(room, 0))
    turn = np.where(rng.uniform(size=n) < 0.6, np.exp(rng.uniform(np.log(4), np.log(3000), n)), rng.uniform(1, 8 * np.pi, n))
    en = norm(rng.normal(size=(n, 3)))
    t = rng.normal(size=(n, 3))
    t = norm(t - (t * en).sum(1, keepdims=True) * en)
    # the centre near where the ray is after that turn, off its plane by up to the body's reach. A fifth
    # of the cubes straight along the throat, a fifth with a corner toward the plane, just across it:
    # there two of the faces cut the section next to parallel
    kind = rng.uniform(size=n)
    corner = cube & (kind < 0.2)
    off = np.where(corner, rng.choice([-1, 1], n) * 3 ** 0.5 * size * (1 - rng.uniform(0, 0.4, n) ** 2), rng.uniform(-1, 1, n) * reach) / rho
    across = np.cross(en, t)
    nb = norm(np.cos(off)[:, None] * (np.cos(turn)[:, None] * en + np.sin(turn)[:, None] * t) + np.sin(off)[:, None] * across)
    a1 = norm(np.cross(np.where(corner[:, None], across, nb), np.where(corner[:, None], nb, rng.normal(size=(n, 3)))))
    Q = np.linalg.qr(rng.normal(size=(n, 3, 3)))[0]
    Q[kind > 0.8] = np.eye(3)
    third = 2 * np.pi * np.arange(3) / 3
    Q[corner] = np.c_[2 ** 0.5 * np.cos(third), 2 ** 0.5 * np.sin(third), np.ones(3)] / 3 ** 0.5
    o, one = np.zeros((n, 1)), np.ones((n, 1))
    E = np.einsum('nij,njk->nik', Q, np.stack([np.hstack([0 * nb, one]), np.hstack([a1, o]), np.hstack([np.cross(nb, a1), o])], 1))
    # aimed across the body and a little past it, in the turn and along l
    lam = (way * (lb - el) + rng.uniform(-1.3, 1.3, n) * reach) / (turn + rng.uniform(-1.3, 1.3, n) * reach / rho)
    ok = (room > 0.05) & (lam > 1e-4)
    a = np.arctan2(rho, lam)
    rows = np.c_[el, en, way * np.cos(a), np.sin(a)[:, None] * t, rho * nb, lb, E[:, 0], E[:, 1], size, cube, o, o][ok].astype('f4')
    gpu = Rays(moderngl.create_standalone_context(backend='egl', require=430), uploads)
    out = gpu.ask(rows).astype(float)
    wrong, hits = [], 0
    for got, row in zip(out, rows.astype(float)):
        el, en, D, C, size, ball = row[0], row[1:4], row[4:8], row[8:12], row[20], row[21] < 0.5
        t = tg.unit(D[1:])
        sa = (rho + 2 * S.R * got[3, 1]) / rho       # the ray the GPU took, by its sigma
        lam = np.sign(D[0]) * rho * math.sqrt(max((1 - sa) * (1 + sa), 0.0)) / sa
        axes = np.array([row[12:16], row[16:20], tg.normal4(S, C)])
        axes = np.vstack([axes, np.linalg.svd(axes)[2][3]])
        psi_c = math.atan2(C[:3] @ t, C[:3] @ en)
        r = size if ball else 2 * size
        seen = lambda psi: GRAZE + SEEN * psi * math.hypot(rho, lam)
        def out_of(n, x):
            ph = psi_c + x
            X = np.c_[rho * (np.cos(ph)[:, None] * en + np.sin(ph)[:, None] * t), el + lam * (ph + ZONE_TURN * n)]
            return outside(ball, X, C, axes, size)
        def entry(n, x):
            """The way into copy n among the turns x off psi_c, and how deep the ray then goes."""
            g = np.where(psi_c + ZONE_TURN * n + x > 0, out_of(n, x), 1.0)
            inside = np.nonzero((g[:-1] > 0) & (g[1:] <= 0))[0]
            if not len(inside):
                return None
            i = inside[0]
            lo, hi = x[i], x[i + 1]
            for _ in range(4):               # to 1e-9 rad, thirty points at a time
                m = np.linspace(lo, hi, 32)
                k = np.argmax(out_of(n, m) <= 0)
                lo, hi = m[max(k - 1, 0)], m[k]
            return psi_c + ZONE_TURN * n + hi, -g[i + 1:].min()
        A = math.hypot(C[:3] @ t, C[:3] @ en)
        q2 = r * r - (C[:3] @ C[:3] - A * A)
        ref = None
        if q2 > 0:
            w = math.acos(max(1 - q2 / (2 * rho * A), -1.0)) * 1.001 + 1e-3
            x = np.linspace(-w, w, 801)
            l0, dl = el + lam * psi_c - C[3], ZONE_TURN * lam
            n0, n1 = sorted(((-r - abs(lam) * w - l0) / dl, (r + abs(lam) * w - l0) / dl))
            for n in range(max(math.ceil(n0), 0), math.floor(n1) + 1):
                ref = entry(n, x)
                if ref and ref[1] > 2 * seen(ref[0]):
                    break
                ref = None                  # grazed: this copy may be met or not
        psi = got[0, 2] * sa / rho if got[0, 0] > 0.5 else None
        if psi is not None and (ref is None or psi < ref[0] - 1e-6):
            # met before the reference's: right if the ray is that near the body there
            near = min(out_of(round((psi - psi_c) / ZONE_TURN), np.array([(psi - psi_c + math.pi) % ZONE_TURN - math.pi])))
            if near <= 2 * seen(psi):
                hits += 1
                continue
        if ref and psi is not None and abs(psi - ref[0]) * rho <= POINT + seen(ref[0]):
            hits += 1
        elif ref or psi is not None:
            wrong.append(f'{"ball" if ball else "cube"} of {size:.3f} m, eye l {el:.3f}, body l {C[3]:.3f}, {abs(lam) * ZONE_TURN:.1e} m a turn: '
                         + (f'met at the turn of {psi:.4f}' if psi is not None else 'missed') + ', the reference '
                         + (f'meets it at {ref[0]:.4f}, {ref[1]:.1e} m deep' if ref else 'misses it'))
    print(('FAIL ' if wrong else 'PASS ') + f'rho0 {shape[0]:g}, R {shape[1]:g}, cylinder {shape[2]:g} m: the first copy met along the cylinder  '
          f'{len(rows)} rays, {hits} meet one; {len(wrong)} wrong; {time.time() - t0:.0f} s'
          + ''.join('\n    ' + w for w in wrong[:12]), flush=True)
    return len(wrong)


def main(args):
    seed, cases = 0, 600
    while args[:1] in (['--seed'], ['--cases']):
        if args[0] == '--seed':
            seed = int(args[1])
        else:
            cases = int(args[1])
        args = args[2:]
    rng = np.random.default_rng(seed)
    shapes = [tuple(float(x) for x in a.split(',')) for a in args] or SHAPES + [any_shape(rng, k % 2) for k in range(ANY)]
    uploads = app.uploads([(rho0, R + 0.5 * cyl, R) for rho0, R, cyl in shapes])
    with concurrent.futures.ProcessPoolExecutor(int(os.environ.get('JOBS', len(os.sched_getaffinity(0))))) as pool:
        fails = sum(pool.map(shape_checks, range(len(shapes)), shapes, [cases] * len(shapes), [seed] * len(shapes), uploads))
        # throats no narrower than the largest body: the bodies on them whole
        long = [(x, up) for x, up in zip(shapes, uploads) if x[2] >= 2 and x[0] >= 1]
        fails += sum(pool.map(cylinder_checks, [x for x, _ in long], [10 * cases] * len(long), [seed] * len(long), [up for _, up in long]))
    print(f'FAILURES: {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main(sys.argv[1:]) else 0)
