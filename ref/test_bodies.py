"""What rays meet of balls and cubes in the curved zone (godot/shaders/zone_rays.gdshaderinc) on a GPU,
float32, against rays integrated by DOP853 (ref/geo.py) in float64 and the bodies' own definition:
a ball's points by their distance from its centre in R^4, a cube's by its 4D box (BallWorld).

Each case shoots a ray from an eye anywhere, on the cylinder, on a fillet, at a join or out in a flat
world, takes a point of it, and puts a body near that point: so the body can stand on any piece of the
way or across two of them, and the image can be any the ray makes on its way. The reference samples
the whole way and takes the first way in. A ray that grazes a body (the least distance to it within
GRAZE, and a hundredth of a pixel seen from the eye) may meet it or not.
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
	ZonePath z = zone_path(a.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
	vec4 N = geo_normal(inp[I + 2]);
	ZoneBody q = zone_body(e.y > 0.5, inp[I + 2], inp[I + 3], inp[I + 4], -geo_cross4(inp[I + 3], inp[I + 4], N), N, e.x, a.yzw, t);
	ZoneHit h;
	h.len = 1e9;
	bool met = zone_meet(z, q, ZONE_ANY, h);
	vec4 P = vec4(0.0), arrive = vec4(0.0);
	float l = 0.0;
	int round_;
	if (met) zone_at(z, h, a.yzw, t, inp[I + 2], P, arrive, l, round_);
	outp[O] = vec4(met ? 1.0 : 0.0, 0.0, h.len, float(h.on));
	outp[O + 1] = P;
	outp[O + 2] = arrive;
	outp[O + 3] = vec4(l, sigma, float(z.first) + 10.0 * float(n_steps), z.passes ? 1.0 : 0.0);
}
'''


# A bundle of rays (foveation.gdshaderinc's tile): the eye, its middle ray, rad and a body. Its rays, RAYS of them all
# over it, tell of zone_span: is a body met on a piece it left out, and does each ray as near one that meets a
# body as a tile's first rays are to its others pass the body no further off than it says?
BUNDLES = '''
const int RAYS = 96;
ZonePath way(vec4 a, vec3 eye, vec4 D, out vec3 t) {
	float ca, sa, b, gap, sigma;
	bool lensed = geo_exit_ray(a.x, eye, a.yzw, D, ca, sa, t, b, gap, sigma);
	return zone_path(a.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
}
void main() {
	int i = int(gl_GlobalInvocationID.x);
	int I = in_per * i, O = out_per * i;
	vec4 a = inp[I], D = inp[I + 1], C = inp[I + 2], e = inp[I + 5], N = geo_normal(C);
	float al = abs(a.x), rad = e.z;
	bool cube = e.y > 0.5;
	vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al));
	// as foveation.gdshaderinc's ZONE_TILES has them
	float apart = 0.0, sa_ = length(D.yzw), ca_ = a.x < 0.0 ? -D.x : D.x;
	uint may = 0u, at_;
	float chi = geo_atan2(sa_, ca_);
	vec3 bins = zone_bins(chi, rad, at_), off = C.xyz - dot(C.xyz, a.yzw) * a.yzw;
	float az = geo_acos(clamp(dot(off, D.yzw) / max(length(off) * sa_, GEO_TINY20), -1.0, 1.0)), turn = geo_sin(rad) < sa_ ? geo_asin(geo_sin(rad) / sa_) : GEO_PI;
	for (float k = bins.x; k <= bins.y; k++) {
		ZoneSpan u = zone_span(a.x, eye, a.yzw, k * bins.z, (k + 1.0) * bins.z, C, zone_reach(cube, e.x));
		if (max(az - turn, 0.0) > u.az.x && min(az + turn, GEO_PI) < u.az.y) continue;
		may |= u.on;
		apart = max(apart, abs(chi - 0.5 * GEO_PI) < rad ? u.spread : u.apart);
	}
	float grow = 0.45 * rad * apart;
	// two directions across D
	vec3 p = normalize(cross(a.yzw, abs(a.y) < 0.7 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0))), q3 = cross(a.yzw, p);
	vec3 d = vec3(D.x, dot(D.yzw, p), dot(D.yzw, q3));
	vec3 x = normalize(cross(d, abs(d.x) < 0.7 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0))), y = cross(d, x);
	float left_out = 0.0, passed = 0.0, met = 0.0, on = -1.0;
	for (int k = 0; k < RAYS; k++) {
		float r = rad / 1.25 * sqrt((float(k) + 0.5) / float(RAYS)), f = 2.39996 * float(k);
		for (int n = 0; n < 2; n++) {
			// the second is 2.5 texels off the first one, the bundle's corners 5.7 off its middle: rad with a quarter more
			vec2 at = r * vec2(cos(f), sin(f)) + (n == 0 ? vec2(0.0) : 2.5 / 5.657 * rad / 1.25 * vec2(cos(f * 7.0), sin(f * 7.0)));
			vec3 g = normalize(d + at.x * x + at.y * y), t;
			ZonePath z = way(a, eye, vec4(g.x, g.y * p + g.z * q3), t);
			ZoneBody q = zone_body(cube, C, inp[I + 3], inp[I + 4], -geo_cross4(inp[I + 3], inp[I + 4], N), N, e.x, a.yzw, t);
			if (n == 1) q = zone_grown(q, grow);
			ZoneHit h;
			h.len = 1e9;
					bool hit = zone_meet(z, q, ZONE_ANY, h);
			if (n == 0) {
				if (!hit) break;
				met++;
				if ((may >> h.on & 1u) == 0u) {
					left_out++;
					on = float(h.on);
				}
			} else if (may != 0u && apart < ZONE_FAR && !hit && !zone_within(z, q)) passed++;
		}
	}
	outp[O] = vec4(met, left_out, passed, on);
	outp[O + 1] = vec4(float(may), apart, grow, 0.0);
	outp[O + 2] = outp[O + 3] = vec4(0.0);
}
'''


# A ray that foveation.gdshaderinc's first pass takes for clear of the floor all through the zone by its eye's spans
# (ZONE_FLOOR): does it meet it there?
FLOOR_BINS = 2048
FLOORS = '''
void main() {
	int i = int(gl_GlobalInvocationID.x);
	int I = in_per * i, O = out_per * i;
	vec4 a = inp[I];
	float al = abs(a.x), ca, sa, b, gap, sigma;
	vec3 eye = vec3(geo_r(al), sqrt(geo_u(al)), geo_dr(al)), t;
	vec4 r = vec4(-1.0);
	if (geo_exit_ray(a.x, eye, a.yzw, inp[I + 1], ca, sa, t, b, gap, sigma)) {
		vec3 way = geo_exit_way(al, eye, b, sigma, gap, ca >= 0.0);
		GeoFloor f;
		int met = geo_floor(a.x, eye, a.yzw, t, ca, sa, b, gap, sigma, way.x, f);
		float wide = GEO_PI / FLOOR_BINS.0, k = floor(geo_atan2(sa, ca) / wide);
		vec2 clear = zone_span_clear(zone_chi_clear(a.x, eye, a.yzw, k * wide), zone_chi_clear(a.x, eye, a.yzw, min((k + 1.0) * wide, GEO_PI)));
		r = vec4(float(met), t.z > clear.x && t.z < clear.y ? 1.0 : 0.0, f.way, t.z);
	}
	outp[O] = r;
	outp[O + 1] = outp[O + 2] = outp[O + 3] = vec4(0.0);
}
'''.replace('FLOOR_BINS', str(FLOOR_BINS))


class Rays(tg.Gpu):
    def __init__(self, ctx, uploads, kernel=KERNEL):
        self.ctx = ctx
        files = ('layout', 'geo', 'zone_rays')
        geometry = '\n'.join((tg.SHADERS / f'{name}.gdshaderinc').read_text() for name in files)
        diagnostic = (tg.Path(tg.__file__).with_name('diagnostics.glsl')).read_text()
        src = '\n'.join((tg.HEADER, diagnostic, COUNTER, tg.godot_literals(geometry), kernel))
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


def launched_to(S, el, alpha, en, t, o):
    """The launch near alpha whose ray turns as far as the GPU's point where it is as far out as that, by secants."""
    psi = math.atan2(o[1, :3] @ t, o[1, :3] @ en)

    def off(a):
        sol, s, _, _, X = way_of(S, el, a, en, t)
        x = np.linspace(max(o[0, 2] - 0.1, 0.0), min(o[0, 2] + 0.1, s[-1]), 4001)
        y = sol.sol(x)
        k = int(np.argmin(np.abs(y[0] - o[3, 0])))
        return math.remainder(float(y[2][k]) - psi, 2 * math.pi)

    a0, a1 = alpha, alpha + 1e-10
    f0, f1 = off(a0), off(a1)
    for _ in range(8):
        if f1 == f0 or abs(f1) < 1e-8:
            break
        a0, f0, a1 = a1, f1, a1 - f1 * (a1 - a0) / (f1 - f0)
        if abs(a1 - alpha) > tg.ALPHA_TOL:
            break
        f1 = off(a1)
    return a1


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
                if again[0] and o[0, 0] > 0.5:
                    # past a neck of a thousandth of its bend even the last digits of the sums on the way there are as
                    # much: then the ray is the one launched so near that comes to the GPU's point, if there is one
                    ag = launched_to(S, el, ag, en, t, o)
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


def bundle_checks(i, shape, cases, seed, uploads):
    S = space(shape)
    rng = np.random.default_rng([i, seed, 1])
    t0 = time.time()
    units = lambda v: v / np.linalg.norm(v, axis=1, keepdims=True)
    f32 = lambda v: np.asarray(v, 'f4').astype(float)
    n = cases
    places = eye_places(S)
    el = f32([tg.eye_at(places, rng) for _ in range(n)])
    en = f32(units(rng.normal(size=(n, 3))))
    d = units(rng.normal(size=(n, 3)))
    # half of them look within some degrees of the radial direction, where the throat is
    d[::2] = units(np.c_[rng.choice([-1.0, 1.0], n), 0.5 * rng.normal(size=(n, 2))])[::2]
    p = units(np.cross(en, rng.normal(size=(n, 3))))
    D = np.c_[d[:, :1], d[:, 1:2] * p + d[:, 2:] * np.cross(en, p)]
    rad = np.exp(rng.uniform(np.log(2e-3), np.log(0.15), n))
    size = np.exp(rng.uniform(np.log(0.01), np.log(0.6), n))
    # the body anywhere in the zone, or near the eye
    lb = rng.uniform(-1, 1, n) * (S.L + 0.3)
    nb = units(rng.normal(size=(n, 3)))
    by = rng.uniform(size=n) < 0.6
    off = np.exp(rng.uniform(np.log(0.05), np.log(4.0), n))
    lb[by] = (el + off * rng.uniform(-1, 1, n))[by]
    nb[by] = units(en + (off / S.r(np.abs(el)))[:, None] * rng.normal(size=(n, 3)))[by]
    # and most of the bundles look about where a body near the eye is
    to = nb - np.sum(nb * en, 1, keepdims=True) * en
    at = units(np.c_[lb - el, S.r(np.abs(el))[:, None] * to] + 1e-9)
    at = np.c_[at[:, :1], at[:, 1:]] + (0.7 * size / np.maximum(off, size))[:, None] * np.c_[rng.normal(size=n), rng.normal(size=(n, 1)) * p + rng.normal(size=(n, 1)) * np.cross(en, p)]
    look = by & (rng.uniform(size=n) < 0.8)
    D[look] = units(at)[look]
    rows = []
    for k in range(n):
        l, m = float(lb[k]), nb[k]
        C = f32(np.r_[float(S.r(abs(l))) * m, float(S.w(l))])
        dr, dw = float(S.dr(l)), float(S.dw(l))
        a1 = tg.unit(np.cross(m, rng.normal(size=3)))
        T = np.array([np.r_[dr * m, dw], np.r_[a1, 0.0], np.r_[np.cross(m, a1), 0.0]])
        Q = np.linalg.qr(rng.normal(size=(3, 3)))[0]
        rows.append(np.r_[el[k], en[k], D[k], C, Q[0] @ T, Q[1] @ T, size[k], float(k % 2), rad[k], 0.0])
    out = Rays(moderngl.create_standalone_context(backend='egl', require=430), uploads, BUNDLES).ask(rows).astype(float)
    met, left, passed, on = out[:, 0].T
    wrong = np.nonzero((left > 0) | (passed > 0))[0]
    empty = met == 0
    name = f'rho0 {shape[0]:g}, R {shape[1]:g}, cylinder {shape[2]:g} m'
    print(('FAIL ' if len(wrong) else 'PASS ') + f'{name}: bundles of rays  {n}, {(~empty).sum()} with a body met; of the others {np.mean(out[empty, 1, 0] == 0):.0%} told so; '
          f'how far apart known of {np.mean(out[~empty, 1, 1] < 6e4):.0%}; {len(wrong)} wrong; {time.time() - t0:.0f} s'
          + ''.join(f'\n    {k} {"cube" if k % 2 else "ball"} size {size[k]:.3f} at l {lb[k]:.4f} eye l {el[k]:.4f} outward {D[k, 0]:.4f} rad {rad[k]:.4f}: met by {met[k]:.0f}, on a piece left out {left[k]:.0f} (piece {on[k]:.0f} of {int(out[k, 1, 0]):05b}), '
                    f'passed further off {passed[k]:.0f} (apart {out[k, 1, 1]:.3g}, grown {out[k, 1, 2]:.3g} m)' for k in wrong[:12]), flush=True)
    return len(wrong)


def floor_checks(i, shape, cases, seed, uploads):
    S = space(shape)
    rng = np.random.default_rng([i, seed, 2])
    t0 = time.time()
    places = eye_places(S)
    n, lifts, wrong, clear, none = cases // 4, [], 0, 0, 0
    gpu = Rays(moderngl.create_standalone_context(backend='egl', require=430), uploads, FLOORS)
    for lift in S.Rout * rng.uniform(-0.98, 0.98, 4):
        lift = float(np.float32(lift))
        rows = []
        while len(rows) < n:
            el, en = float(np.float32(tg.eye_at(places, rng))), np.asarray(tg.unit(rng.normal(size=3)), 'f4').astype(float)
            if float(S.r(abs(el))) * en[2] <= -lift + 1e-3:
                continue        # under the floor
            d = tg.unit(rng.normal(size=3))
            if rng.uniform() < 0.5:
                d = tg.unit(np.r_[-np.sign(el) or 1.0, 0.4 * rng.normal(size=2)])
            p = tg.unit(np.cross(en, rng.normal(size=3)))
            rows.append(np.r_[el, en, d[0], d[1] * p + d[2] * np.cross(en, p), np.zeros(16)])
        gpu.prog['g_lift'] = lift
        met, by = gpu.ask(rows)[:, 0, :2].astype(float).T
        lifts.append(lift)
        wrong += int(((met == 1) & (by == 1)).sum())
        clear += int((by == 1).sum())
        none += int((met == 0).sum())
    print(('FAIL ' if wrong else 'PASS ') + f'rho0 {shape[0]:g}, R {shape[1]:g}, cylinder {shape[2]:g} m: rays clear of the floor by their angles  {4 * n} rays over floors {", ".join(f"{x:.2f}" for x in lifts)} m '
          f'below the throat, {none} do not meet it in the zone, {clear} told so, {wrong} of them wrongly; {time.time() - t0:.0f} s', flush=True)
    return wrong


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
        n = len(shapes)
        fails = sum(pool.map(shape_checks, range(n), shapes, [cases] * n, [seed] * n, uploads))
        fails += sum(pool.map(floor_checks, range(n), shapes, [40 * cases] * n, [seed] * n, uploads))
        fails += sum(pool.map(bundle_checks, range(n), shapes, [20 * cases] * n, [seed] * n, uploads))
    print(f'FAILURES: {fails}')
    return fails


if __name__ == '__main__':
    sys.exit(1 if main(sys.argv[1:]) else 0)
