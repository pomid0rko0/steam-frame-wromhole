// Bodies in the curved zone, met by each ray along its own way (docs/geometry.md, «Предметы в
// кривой зоне»). Plain GLSL after geo.gdshaderinc (ref/test_gpu.py takes it too).
//
// A body is the set of the space's points near its centre C in R^4: a ball by their distance, a cube
// by its 4D box (BallWorld's bodies). A ray's way is a curve in R^4, so the search asks only where
// the curve enters that set, and no shape of the throat is special: a fillet sharper than the
// body, a crease, a throat narrower than it. Every image is a way in of some ray.
//
// The way runs in pieces, each with |l| monotone and in a closed form or by the sweep's table:
//   0 the straight approach, 1 a fillet inward, 2 the cylinder, 3 a fillet outward, 4 straight away.
// Along it the turn psi grows. The body's centre is at psi_c + 2 pi n in the ray's plane: copy n.
//
// Near the limiting ray the total turn can exceed float32's angular resolution for one body. On the
// cylinder keep a small offset x from the centre within copy n and recover l from n directly.

const float ZONE_PI2 = 6.28318530717959;
const int ZONE_COPIES = 4;        // copies tried a body and piece (from the first that can be met)
const int ZONE_STEPS = 48;        // steps to a body on a copy of the cylinder or on a fillet (1 or 2 on average)
const float ZONE_TOL = 1e-5;      // m: a point this near a body's surface is on it
const float ZONE_REACH = 1.02;    // a ball's bounding ball over its radius (zone_body_of)

// w(l), the embedding's fourth coordinate (WormholeSpace.w)
float zone_w(float l) {
	float al = abs(l);
	float sg = l < 0.0 ? -1.0 : 1.0;
	float Ka = g_prof.z - g_prof.y * geo_sin(g_prof2.w);
	if (al >= g_prof.w) return sg * (Ka + g_prof.y);
	if (al <= g_prof.z) return l;
	return sg * (Ka + g_prof.y * geo_sin(g_prof2.w + (al - g_prof.z) / g_prof.y));
}

// a body: its centre C, its 4D box's axes E[0..3] (E[3] the space's normal at C), its size (a ball's
// radius, a cube's half size), the bounding ball's chord reach, cube or ball
struct ZoneBody {
	vec4 C;
	vec4 E[4];
	float size;
	float reach;
	bool cube;
};

// How far from its centre in R^4 a body reaches: the 4D box [-s, s]^4 lies within 2 s of its centre; a
// ball's bounding ball is a hair wider than itself, so that a window's edge (where the ray leaves the
// bounding ball) is never on its surface, where float32 would put the window's start inside it (no way
// in there).
float zone_reach(bool cube, float size) {
	return cube ? 2.0 * size : ZONE_REACH * size;
}

// E3 = -E1 x E2 x N, N the space's normal at C
ZoneBody zone_body_of(bool cube, vec4 C, vec4 E1, vec4 E2, vec4 E3, vec4 N, float size) {
	ZoneBody q;
	q.C = C;
	q.cube = cube;
	q.size = size;
	q.E[0] = E1;
	q.E[1] = E2;
	q.E[2] = E3;
	q.E[3] = N;
	q.reach = zone_reach(cube, size);
	return q;
}

ZoneBody zone_body(bool cube, vec4 C, vec4 E1, vec4 E2, float size) {
	vec4 N = geo_normal(C);
	return zone_body_of(cube, C, E1, E2, -geo_cross4(E1, E2, N), N, size);
}

// ---------------------------------------------------------------- a ray's way in pieces
struct ZonePath {
	vec3 en;
	vec3 t;
	float b;
	float sigma;
	bool passes;       // through the throat's narrowest place
	int first;         // the piece the eye is on
	float side;        // the side of l of pieces 0 and 1
	float away;        // and of 3 and 4
	GeoLeg g;          // both fillets, x from the origin (the turning point, or the cylinder's end)
	float x1;          // where 1 starts, going down to 0
	float x3;          // and 3, going up to g.xL
	float l2;          // the cylinder: l where it starts, the sign of dl/ds, its length
	float dl2;
	float m2;
	vec2 cyl;          // (psi, len) per metre of it
	vec2 at1;          // (psi, len) where each piece starts; 1 and 3 extended back to their x = 0
	vec2 at2;
	vec2 at3;
	vec2 at4;
	vec3 pos;          // the last straight piece's start and direction (R^4's xyz)
	vec3 dir;
};

// The ray as geo_exit_ray has it (in_: its result), of the eye at (el, en), eye = (r, the root of u,
// r - rho0) there.
ZonePath zone_path(float el, vec3 eye, vec3 en, bool in_, float ca, float sa, vec3 t, float b, float gap, float sigma) {
	ZonePath z;
	float Lc = g_prof.z, L = g_prof.w, Rout = g_prof2.x;
	float le = abs(el);
	z.en = en;
	z.t = t;
	z.b = b;
	z.sigma = sigma;
	z.side = el < 0.0 ? -1.0 : 1.0;
	z.away = z.side;
	z.passes = in_ && sigma < g_prof2.y;
	z.first = 4;
	z.x1 = 0.0;
	z.x3 = 0.0;
	z.l2 = el;
	z.dl2 = -z.side;
	z.m2 = 0.0;
	z.cyl = vec2(0.0);
	z.at1 = vec2(0.0);
	z.at2 = vec2(0.0);
	z.at3 = vec2(0.0);
	z.at4 = vec2(0.0);
	z.pos = eye.x * en;
	z.dir = ca * en + sa * t;
	z.g = geo_leg(b, sigma);
	if (!in_) return z;
	bool inward = ca < 0.0;
	vec2 S = z.g.f0 * (2.0 * z.g.xL) + geo_G_whole(sigma);
	if (inward && z.passes) z.away = -z.side;
	if (le >= L) {
		float qR = sqrt(max((Rout - b) * (Rout + b), 0.0));
		float qe = sqrt(max(gap * (eye.x + b), 0.0));
		float dq = (eye.x - Rout) * (eye.x + Rout) / max(qR + qe, GEO_TINY20);
		z.first = 0;
		z.x1 = z.g.xL;
		z.at1 = vec2(geo_atan2(b * dq, b * b + qR * qe), dq);
		z.at2 = z.at1 + S;
	} else if (le > Lc) {
		float xe = min(geo_leg_x(z.g, vec2(eye.y, sqrt(gap / (2.0 * g_prof.y)))), z.g.xL);
		vec2 E, se;
		geo_leg_at(z.g, xe, E, se);
		if (inward) {
			z.first = 1;
			z.x1 = xe;
			z.at2 = E;
		} else {
			z.first = 3;
			z.x3 = xe;
			z.at3 = -E;
		}
	} else {
		z.first = 2;
		z.dl2 = inward ? -z.side : z.side;
		z.m2 = inward ? Lc + le : Lc - le;
	}
	if (z.first < 3) {
		z.at3 = z.at2;
		if (z.passes) {
			if (z.first < 2) {
				z.l2 = z.side * Lc;
				z.m2 = 2.0 * Lc;
			}
			z.cyl = geo_exit_cyl(b, sigma);
			z.at3 += z.m2 * z.cyl;
		}
	}
	z.at4 = z.at3 + S;
	geo_exit_at(en, t, b, z.at4.x, z.pos, z.dir);
	return z;
}

// metres of a leg per unit of its x (geo_F's length)
float zone_leg_speed(ZonePath z, float x) {
	float ew = z.g.Dw * exp(x);
	float se = 0.5 * (ew + z.g.sigma / ew);
	return 2.0 * geo_F(z.b, min(se * se, 0.5)).y;
}

// Where the ray is at x of its fillet k (1 or 3): the point P (R^4), its rate along the way per unit
// of x, and (psi, len) from the eye.
void zone_leg_point(ZonePath z, int k, float x, out vec4 P, out vec4 dP, out vec2 way) {
	float go = k == 1 ? -1.0 : 1.0, sd = k == 1 ? z.side : z.away;
	float R = g_prof.y;
	vec2 pl, se;
	geo_leg_at(z.g, x, pl, se);
	way = (k == 1 ? z.at2 : z.at3) + go * pl;
	float u = se.x * se.x, r = g_prof.x + 2.0 * R * u;
	float cu = sqrt(max(1.0 - u, 0.0));
	float st = 2.0 * se.x * cu, ct = 1.0 - 2.0 * u;
	vec2 sc = geo_sincos(way.x);
	vec3 n = sc.y * z.en + sc.x * z.t, nt = sc.y * z.t - sc.x * z.en;
	P = vec4(r * n, sd * (g_prof.z + R * (st - geo_sin(g_prof2.w))));
	dP = vec4(go * 4.0 * R * se.x * se.y * n + r * 2.0 * geo_F(z.b, u).x * nt, go * sd * ct * 2.0 * R * se.y / cu);
}

// ---------------------------------------------------------------- into a body
// How far the point P is out of the body and that distance's rate along the way (dP per unit of it):
// a ball's one part, a cube's four slabs (> 0 out, its others' -1).
void zone_parts(ZoneBody q, vec4 P, vec4 dP, out vec4 g, out vec4 dg) {
	vec4 d = P - q.C;
	if (!q.cube) {
		float D = length(d);
		g = vec4(D - q.size, -1.0, -1.0, -1.0);
		dg = vec4(dot(d, dP) / max(D, GEO_TINY20), 0.0, 0.0, 0.0);
		return;
	}
	vec4 v = vec4(dot(d, q.E[0]), dot(d, q.E[1]), dot(d, q.E[2]), dot(d, q.E[3]));
	vec4 dv = vec4(dot(dP, q.E[0]), dot(dP, q.E[1]), dot(dP, q.E[2]), dot(dP, q.E[3]));
	g = abs(v) - q.size;
	dg = mix(dv, -dv, lessThan(v, vec4(0.0)));
}

// The body a step on. Along the way a part's distance g changes at the rate dg, and that rate by no
// more than bend per unit (the way's curvature: a slab is flat and a ball's distance only curves
// up), so the part is not reached before g + dg s - bend s^2 / 2 = 0: the furthest of the parts'
// roots. No shape of the throat or the body lets a step pass a way in, and near one the steps are
// Newton's.
float zone_step(vec4 g, vec4 dg, float bend) {
	vec4 a = max(g, vec4(0.0));
	vec4 r = sqrt(dg * dg + 2.0 * bend * a);
	vec4 s = mix((dg + r) / max(bend, GEO_TINY20), 2.0 * a / max(r - dg, vec4(GEO_TINY20)), lessThan(dg, vec4(0.0)));
	s = mix(vec4(0.0), s, greaterThan(g, vec4(0.0)));
	return max(max(s.x, s.y), max(s.z, s.w));
}

// The stretch of the angle theta of a fillet's profile (its circle's round (rho0 + R, Ka), from th0 at
// the cylinder to pi / 2 at the flat world) whose points are within sqrt(q2) of (A, w), w on the
// fillet's side: the cosine rule. Empty with its start past its end.
vec2 zone_slab_theta(float A, float w, float q2) {
	float R = g_prof.y, th0 = g_prof2.w;
	float dx = g_prof2.x - A, dw = w - (g_prof.z - R * geo_sin(th0));
	float d = sqrt(dx * dx + dw * dw);
	float c = (R * R + d * d - q2) / max(2.0 * R * d, GEO_TINY20);
	if (c >= 1.0) return vec2(1.0, 0.0);
	if (c <= -1.0) return vec2(th0, 0.5 * GEO_PI);
	float at = geo_atan2(dw, dx), al = geo_acos(c);
	vec2 s = vec2(1e9, -1e9);
	for (int k = -1; k <= 1; k++) {
		float a1 = max(at - al + ZONE_PI2 * float(k), th0), a2 = min(at + al + ZONE_PI2 * float(k), 0.5 * GEO_PI);
		if (a1 <= a2) s = vec2(min(s.x, a1), max(s.y, a2));
	}
	return s;
}

// x on a leg of the ray at the profile's angle theta (0 where the ray never gets that near the throat)
float zone_leg_theta(GeoLeg g, float th) {
	float s = geo_sin(0.5 * th);
	float u = s * s;
	return u <= g.ul ? 0.0 : min(geo_leg_x(g, vec2(s, sqrt(max(u - g.sigma, 0.0)))), g.xL);
}

// what a ray meets of a body: the point (R^4), the light's way in there (R^4, unit), l there, the
// turn and the length of the way from the eye, the piece it is on
struct ZoneHit {
	vec4 P;
	vec4 arrive;
	float l;
	float psi;
	float len;
	int on;
};

// copy n on the cylinder (sl: the slab's metres of it): true if the ray goes into the body there.
// By the angle x off psi_c, where the point is a closed form and keeps its digits however fast the
// ray winds.
bool zone_copy(ZonePath z, ZoneBody q, float n, float psi_c, float dmax, vec2 sl, out ZoneHit h) {
	float lam = z.dl2 / z.cyl.x;
	// where copy n passes the body's angle psi_c, in metres of the cylinder from its start
	float yc = (ZONE_PI2 * n + (psi_c - z.at2.x)) / z.cyl.x;
	float lc = z.l2 + z.dl2 * yc;
	// the window in the angle off psi_c: dmax, and the slab's and the cylinder's ends
	float x0 = -yc * z.cyl.x;
	float x = max(-dmax, max((sl.x - yc) * z.cyl.x, x0)), xb = min(dmax, (min(sl.y, z.m2) - yc) * z.cyl.x);
	if (!(x <= xb)) return false;
	bool eye = x == x0 && z.first == 2;
	for (int i = 0; i < ZONE_STEPS; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		vec2 sc = geo_sincos(psi_c + x);
		vec3 n3 = sc.y * z.en + sc.x * z.t, t3 = sc.y * z.t - sc.x * z.en;
		h.P = vec4(g_prof.x * n3, lc + lam * x);
		vec4 dP = vec4(g_prof.x * t3, lam), g, dg;
		zone_parts(q, h.P, dP, g, dg);
		float m = max(max(g.x, g.y), max(g.z, g.w));
		if (m <= ZONE_TOL) {
			if (i == 0 && eye) return false;
			h.l = h.P.w;
			h.arrive = dP / length(dP);
			h.psi = ZONE_PI2 * n + psi_c + x;
			h.len = z.at2.y + (yc + x / z.cyl.x) * z.cyl.y;
			h.on = 2;
			return true;
		}
		x += zone_step(g, dg, g_prof.x);
		if (x > xb) return false;
	}
	return false;
}

// a fillet's piece k from xa to xb: true if the ray goes into the body there
bool zone_fillet(ZonePath z, ZoneBody q, int k, float xa, float xb, float psi_c, float dmax, bool eye, out ZoneHit h) {
	float R = g_prof.y, x = xa;
	float c = z.b / g_prof2.x;
	float bend = max((1.0 - c * c) / R, 1.0 / g_prof2.z);
	for (int i = 0; i < ZONE_STEPS; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		vec4 dP, g, dg;
		vec2 way;
		zone_leg_point(z, k, x, h.P, dP, way);
		zone_parts(q, h.P, dP, g, dg);
		float m = max(max(g.x, g.y), max(g.z, g.w));
		if (m <= ZONE_TOL) {
			if (i == 0 && eye) return false;
			float ru = sqrt(max(length(h.P.xyz) - g_prof.x, 0.0) / (2.0 * R));
			h.l = (k == 1 ? z.side : z.away) * (g_prof.z + R * (2.0 * geo_asin(min(ru, 1.0)) - g_prof2.w));
			h.arrive = dP / max(length(dP), GEO_TINY20);
			h.psi = way.x;
			h.len = way.y;
			h.on = k;
			return true;
		}
		float speed = length(dP);
		float step = zone_step(g, dg / speed, bend);
		// the way per x grows with x (geo_F): outward no faster than at the step's far end
		float dx = step / speed;
		if (k == 3) dx = step / zone_leg_speed(z, min(x + dx, xb));
		// and the body's angle again no sooner than the turn's rate allows, at most sqrt(2) times
		// this one from here on (geo_F's 1 - u, a half at the edge)
		float rel = way.x - psi_c + dmax;
		rel -= ZONE_PI2 * floor(rel / ZONE_PI2);
		if (rel > 2.0 * dmax) {
			float r = length(h.P.xyz);
			dx = max(dx, 0.7 * (ZONE_PI2 - rel) * r * r / (z.b * speed));
		}
		x += k == 1 ? -dx : dx;
		if (k == 1 ? x < xb : x > xb) return false;
	}
	return false;
}

// A straight piece in a flat world (w = pw): from pos along dir for up to far, at the way at from the
// eye. Where the ray goes into the body, in closed form.
bool zone_straight(ZonePath z, ZoneBody q, vec3 pos, vec3 dir, float pw, float far, vec2 at, bool inside, out float t0) {
	vec4 o = vec4(pos, pw) - q.C;
	vec4 dv = vec4(dir, 0.0);
	float t1;
	if (!q.cube) {
		// by the centre's offset from the line: the difference of two squares of a far way keeps none of
		// a small ball's digits
		float bb = dot(o, dv);
		vec4 m = o - bb * dv;
		float disc = q.size * q.size - dot(m, m);
		t0 = 0.0;
		if (disc < 0.0) return false;
		t0 = -bb - sqrt(disc);
		t1 = -bb + sqrt(disc);
	} else {
		t0 = -1e9;
		t1 = 1e9;
		for (int i = 0; i < 4; i++) {
			float m = dot(o, q.E[i]), e = dot(dv, q.E[i]);
			if (abs(e) < GEO_TINY20) {
				if (abs(m) > q.size) return false;
				continue;
			}
			float u1 = (-q.size - m) / e, u2 = (q.size - m) / e;
			t0 = max(t0, min(u1, u2));
			t1 = min(t1, max(u1, u2));
		}
	}
	if (t0 > t1 || t1 <= 0.0 || t0 > far) return false;
	if (t0 <= 0.0) {
		if (!inside) return false;
		t0 = 0.0;
	}
	return true;
}

// The first way into the body, along the pieces in turn. A ray that starts in the body does not see it
// from within.
bool zone_meet(ZonePath z, ZoneBody q, out ZoneHit h) {
	h.P = vec4(0.0);
	h.arrive = vec4(0.0);
	h.l = 0.0;
	h.psi = 0.0;
	h.len = 0.0;
	h.on = -1;
	float ae = dot(q.C.xyz, z.en), at = dot(q.C.xyz, z.t);
	float A = sqrt(ae * ae + at * at);
	float q2 = q.reach * q.reach - max(dot(q.C.xyz, q.C.xyz) - A * A, 0.0);
	if (q2 <= 0.0) return false;
	float psi_c = geo_atan2(at, ae);
	// the angle the bounding ball spans from the axis: 1 - cos dmax = q^2 / (2 r A), r >= r_min
	float cd = 1.0 - q2 / max(2.0 * g_prof2.z * A, GEO_TINY20);
	float dmax = cd > -1.0 ? geo_acos(cd) : GEO_PI;
	float Lc = g_prof.z, R = g_prof.y, h_ = Lc + R * (1.0 - geo_sin(g_prof2.w));
	for (int k = z.first; k <= 4; k++) {
		if (k == 1 || k == 3) {
			// the stretch of the leg within the bounding ball, in the direction of the way
			vec2 th = zone_slab_theta(A, (k == 1 ? z.side : z.away) * q.C.w, q2);
			if (th.x > th.y || z.g.span <= 0.0) continue;
			vec2 xx = vec2(zone_leg_theta(z.g, th.x), zone_leg_theta(z.g, th.y));
			float start = k == 1 ? z.x1 : z.x3, end = k == 1 ? 0.0 : z.g.xL;
			float xa = k == 1 ? min(xx.y, start) : max(xx.x, start), xb = k == 1 ? xx.x : xx.y;
			if (k == 1 ? xa <= xb : xa >= xb) continue;
			if (zone_fillet(z, q, k, xa, xb, psi_c, dmax, k == z.first && xa == start, h)) return true;
		} else if (k == 2) {
			// the copies whose window (zone_copy's: the ray goes along l by lam dmax across it) reaches
			// into the slab (l within hw of the centre's), a run of whole numbers (l moves by 2 pi
			// lam a copy); a cube's narrowed to its box's l across the window (its slabs across l
			// there), but only where the run is longer than ZONE_COPIES tries one by one: off the
			// limit it is a copy or two, and a copy the ray misses costs less than the narrowing; a
			// ball's to those whose line meets its section of the cylinder
			float c2 = q2 - (g_prof.x - A) * (g_prof.x - A);
			if (!z.passes || z.m2 <= 0.0 || c2 <= 0.0 || !(z.cyl.x > 0.0)) continue;
			float hw = sqrt(c2);
			float ya = (q.C.w - z.l2) * z.dl2;
			vec2 sl = vec2(max(ya - hw, 0.0), min(ya + hw, z.m2));
			if (sl.x > sl.y) continue;
			float lam = z.dl2 / z.cyl.x;       // dl / dpsi
			float s2 = ZONE_PI2 * lam;
			float D0 = z.l2 + lam * (psi_c - z.at2.x) - q.C.w;
			float lo = z.l2 + z.dl2 * sl.x - q.C.w, hi = z.l2 + z.dl2 * sl.y - q.C.w;
			if (lo > hi) { float s = lo; lo = hi; hi = s; }
			lo -= abs(lam) * dmax;
			hi += abs(lam) * dmax;
			if (q.cube && hi - lo > float(ZONE_COPIES - 1) * abs(s2)) {
				// its box's l on the cylinder across the window: slab i's at angle psi_c + x is within
				// (+-s - m_i) / e_i, m_i = E_i . (rho0 n(x), Cw) - E_i . C a sinusoid in x, whose least and
				// greatest over |x| <= dmax are its ends' or, where its crest is within, P +- R (P, Q its
				// parts along and across C's way, R = |(P, Q)|; cos dmax = cd): l is within each slab's
				// widest over the window, so within the narrowest of those, however the slabs bind
				float sd = sqrt(max(1.0 - cd * cd, 0.0));
				vec3 u = (ae * z.en + at * z.t) / max(A, GEO_TINY20), w = (ae * z.t - at * z.en) / max(A, GEO_TINY20);
				float clo = -1e9, chi = 1e9;
				for (int i = 0; i < 4; i++) {
					float P = g_prof.x * dot(u, q.E[i].xyz), Q = g_prof.x * dot(w, q.E[i].xyz), c = -dot(q.C.xyz, q.E[i].xyz);
					float Rq = sqrt(P * P + Q * Q), e = q.E[i].w;
					float mhi = c + (P >= Rq * cd ? Rq : P * cd + abs(Q) * sd) + 1e-5;
					float mlo = c + (-P >= Rq * cd ? -Rq : P * cd - abs(Q) * sd) - 1e-5;
					if (abs(e) > 1e-6) {
						clo = max(clo, e > 0.0 ? -(mhi + q.size) / e : (mlo - q.size) / -e);
						chi = min(chi, e > 0.0 ? (q.size - mlo) / e : (mhi + q.size) / -e);
					} else if (mlo > q.size || mhi < -q.size) {
						clo = 1e9;
					}
				}
				lo = max(lo, clo - abs(lam) * dmax);
				hi = min(hi, chi + abs(lam) * dmax);
			}
			if (!q.cube && dmax < 0.5 * GEO_PI) {
				// a ball's copies the ray goes into, exactly: copy n's line in the window, l = Cw + d + lam
				// x (d its l at psi_c off the centre's), is in the ball's section of the cylinder where
				// rho0^2 + |C|^2 - s^2 - k cos x + (d + lam x)^2 <= 0 (k = 2 rho0 A), which it meets where
				// |d| <= the most of sqrt(k cos x + e - k) + |lam x| over x (e = s^2 - h^2 - (A - rho0)^2,
				// h: C off the ray's plane), at cos x = 1 - delta; a hair wider than float32 works it out
				float hp = dot(q.C.xyz, cross(z.en, z.t));
				float e = q.size * q.size - hp * hp - (A - g_prof.x) * (A - g_prof.x);
				float kk = 2.0 * g_prof.x * A, l2 = lam * lam;
				float B = 2.0 * kk * kk + 4.0 * l2 * kk;
				float del = 8.0 * l2 * max(e, 0.0) / max(B + sqrt(max(B * B - 16.0 * kk * kk * l2 * max(e, 0.0), 0.0)), GEO_TINY20);
				float ds = e > 0.0 ? (sqrt(max(e - kk * del, 0.0)) + 2.0 * abs(lam) * geo_asin(sqrt(min(0.5 * del, 1.0)))) * 1.001 + 1e-6 : -1.0;
				lo = max(lo, -ds);
				hi = min(hi, ds);
			}
			float n0 = ceil((z.at2.x - psi_c - dmax) / ZONE_PI2);
			float n1 = floor((z.at3.x - psi_c + dmax) / ZONE_PI2);
			if (abs(s2) > GEO_TINY20) {
				// a hair wider than float32 works out where copy n passes psi_c
				float na = (lo - D0) / s2, nb = (hi - D0) / s2;
				float tol = 1e-3 + 1e-6 * (abs(z.l2) + z.m2 + abs(q.C.w) + 1.0) / abs(s2);
				n0 = max(n0, ceil(min(na, nb) - tol));
				n1 = min(n1, floor(max(na, nb) + tol));
			} else if (D0 < lo || D0 > hi) {
				n1 = n0 - 1.0;
			}
			if (lo > hi) n1 = n0 - 1.0;
			// the first copy the ray goes into: each of a short run, else ZONE_COPIES spread over it
			// (a ball's run is exact: its first ones, then its last) and halving back from the first
			// of them it goes into
			ZoneHit hc;
			bool met = false;
			float runs = n1 - n0;
			float prev = n0 - 1.0;
			for (int c = 0; c < ZONE_COPIES; c++) {
				float n = runs < float(ZONE_COPIES) || (!q.cube && c < ZONE_COPIES - 1) ? n0 + float(c) : n0 + floor(runs * float(c) / float(ZONE_COPIES - 1) + 0.5);
				if (n > n1) break;
				if (zone_copy(z, q, n, psi_c, dmax, sl, hc)) {
					met = true;
					h = hc;
					for (int i = 0; i < 16; i++) {
						if (n - prev <= 1.0) break;
						float mid = floor(0.5 * (prev + n));
						if (zone_copy(z, q, mid, psi_c, dmax, sl, hc)) {
							n = mid;
							h = hc;
						} else {
							prev = mid;
						}
					}
					break;
				}
				prev = n;
			}
			if (met) return true;
		} else {
			// straight: before the zone or away from it for good
			vec3 pos = z.pos, dir = z.dir;
			float far = 1e9;
			if (k == 0) {
				// the first piece again from the eye: its direction from the way it turns by
				far = z.at1.y;
				float Rout = g_prof2.x;
				vec2 sc = geo_sincos(z.at1.x);
				float qR = sqrt(max((Rout - z.b) * (Rout + z.b), 0.0));
				vec3 nx = sc.y * z.en + sc.x * z.t, tx = sc.y * z.t - sc.x * z.en;
				dir = (z.b * tx - qR * nx) / Rout;
				pos = Rout * nx - far * dir;
			}
			vec2 from = k == 0 ? vec2(0.0) : z.at4;
			float sd = k == 0 ? z.side : z.away;
			float t0;
			if (!zone_straight(z, q, pos, dir, sd * h_, far, from, k == 4 && z.first < 4, t0)) continue;
			vec3 hp = pos + t0 * dir;
			float turn = geo_atan2(length(cross(pos, hp)), dot(pos, hp));
			h.P = vec4(hp, sd * h_);
			h.arrive = vec4(dir, 0.0);
			h.l = sd * (g_prof.w + max(length(hp) - g_prof2.x, 0.0));
			h.psi = from.x + turn;
			h.len = from.y + t0;
			h.on = k;
			return true;
		}
	}
	return false;
}
