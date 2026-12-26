// Bodies in the curved zone, met by each ray along its own way (docs/geometry.md, «Предметы в
// кривой зоне»). Plain GLSL after geo.gdshaderinc (ref/test_bodies.py takes it too).
//
// A body is the set of the space's points near its centre C in R^4: a ball by their distance, a cube
// by its 4D box (BallWorld's bodies). A ray's way is a curve in R^4, so the search asks only where
// the curve enters that set, and no shape of the throat is special: a fillet sharper than the
// body, a crease, a throat narrower than it. Every image is a way in of some ray.
//
// A ray keeps to its plane through the throat's centre, so all of it is worked out in the
// coordinates (along en, along t, w) there: en from the centre to the eye, t across it toward the
// ray's way. The way runs in pieces, each with |l| monotone and in a closed form or by the sweep's
// table: 0 the straight approach, 1 a fillet inward, 2 the cylinder, 3 a fillet outward, 4 straight
// away. Along it the turn psi grows. The body's centre is at psi_c + 2 pi n in the plane: copy n.

const float ZONE_PI2 = 6.28318530717959;
const int ZONE_COPIES = 4;        // copies tried on the cylinder before halving
const int ZONE_TRIES = 20;        // and with the halving (a run of 2^16 copies)
const int ZONE_STEPS = 48;        // steps to a body on a copy of the cylinder or on a fillet (1 or 2 on average)
const float ZONE_TOL = 1e-5;      // m: a point this near a body's surface is on it
const float ZONE_REACH = 1.02;    // a ball's bounding ball over its radius (zone_reach)

// How far from its centre in R^4 a body reaches: the 4D box [-s, s]^4 lies within 2 s of its centre; a
// ball's bounding ball is a hair wider than itself, so that a window's edge (where the ray leaves the
// bounding ball) is never on its surface, where float32 would put the window's start inside it (no way
// in there).
float zone_reach(bool cube, float size) {
	return cube ? 2.0 * size : ZONE_REACH * size;
}

// the embedding's fourth coordinate out in the flat worlds
float zone_h() {
	return g_prof.z + g_prof.y * (1.0 - geo_sin(g_prof2.w));
}

// ---------------------------------------------------------------- a ray's way in pieces
struct ZonePath {
	GeoLeg g;          // both fillets, x from the origin (the turning point, or the cylinder's end)
	vec2 eye;          // the eye's r, and x of its place on its leg
	vec2 dir;          // the way out of the eye, along en and along t
	int first;         // the piece the eye is on
	bool passes;       // through the throat's narrowest place
	float side;        // the side of l of pieces 0 and 1
	float away;        // and of 3 and 4
	float l2;          // the cylinder: l where it starts, the sign of dl/ds, its length
	float dl2;
	float m2;
	vec2 cyl;          // (psi, len) per metre of it
	vec2 at1;          // (psi, len) where each piece starts; 1 and 3 extended back to their x = 0
	vec2 at2;
	vec2 at3;
	vec2 at4;
};

// The ray as geo_exit_ray has it (in_: its result), of the eye at l = el, eye = (r, the root of u,
// r - rho0) there.
ZonePath zone_path(float el, vec3 eye, bool in_, float ca, float sa, float b, float gap, float sigma) {
	ZonePath z;
	float Lc = g_prof.z, L = g_prof.w, Rout = g_prof2.x;
	float le = abs(el);
	bool inward = ca < 0.0;
	z.g = geo_leg(b, sigma);
	z.eye = vec2(eye.x, 0.0);
	z.dir = vec2(ca, sa);
	z.side = el < 0.0 ? -1.0 : 1.0;
	z.passes = in_ && sigma < g_prof2.y;
	z.away = inward && z.passes ? -z.side : z.side;
	z.first = 4;
	z.l2 = z.side * Lc;
	z.dl2 = -z.side;
	z.m2 = z.passes ? 2.0 * Lc : 0.0;
	z.cyl = vec2(0.0);
	z.at1 = z.at2 = z.at3 = z.at4 = vec2(0.0);
	if (!in_) return z;
	vec2 S = z.g.f0 * (2.0 * z.g.xL) + geo_G_whole(sigma);
	z.cyl = geo_exit_cyl(b, sigma);
	if (le >= L) {
		float qR = sqrt(max((Rout - b) * (Rout + b), 0.0));
		float qe = sqrt(max(gap * (eye.x + b), 0.0));
		float dq = (eye.x - Rout) * (eye.x + Rout) / max(qR + qe, GEO_TINY20);
		z.first = 0;
		z.eye.y = z.g.xL;
		z.at1 = vec2(geo_atan2(b * dq, b * b + qR * qe), dq);
		z.at2 = z.at1 + S;
	} else if (le > Lc) {
		z.eye.y = min(geo_leg_x(z.g, vec2(eye.y, sqrt(gap / (2.0 * g_prof.y)))), z.g.xL);
		vec2 E, se;
		geo_leg_at(z.g, z.eye.y, E, se);
		z.first = inward ? 1 : 3;
		z.at2 = inward ? E : -E;
	} else {
		z.first = 2;
		z.l2 = el;
		z.dl2 = inward ? -z.side : z.side;
		z.m2 = inward ? Lc + le : Lc - le;
	}
	z.at3 = z.at2;
	if (z.first < 3) z.at3 += z.m2 * z.cyl;
	z.at4 = z.at3 + S;
	return z;
}

// Where the ray is at x of its fillet k (1 or 3): the point p, its rate along the way per unit of x,
// and (psi, len) from the eye.
void zone_leg_point(ZonePath z, int k, float x, out vec3 p, out vec3 dp, out vec2 way) {
	float go = k == 1 ? -1.0 : 1.0, sd = k == 1 ? z.side : z.away;
	float R = g_prof.y;
	vec2 pl, se;
	geo_leg_at(z.g, x, pl, se);
	way = (k == 1 ? z.at2 : z.at3) + go * pl;
	float u = se.x * se.x, r = g_prof.x + 2.0 * R * u;
	float cu = sqrt(max(1.0 - u, 0.0));
	float st = 2.0 * se.x * cu, ct = 1.0 - 2.0 * u;
	vec2 sc = geo_sincos(way.x);
	p = vec3(r * sc.yx, sd * (g_prof.z + R * (st - geo_sin(g_prof2.w))));
	float turn = r * 2.0 * geo_F(z.g.b, u).x;
	dp = vec3(go * 4.0 * R * se.x * se.y * sc.yx + turn * vec2(-sc.x, sc.y), go * sd * ct * 2.0 * R * se.y / cu);
}

// metres of a leg per unit of its x (geo_F's length)
float zone_leg_speed(ZonePath z, float x) {
	float ew = z.g.Dw * exp(x);
	float se = 0.5 * (ew + z.g.sigma / ew);
	return 2.0 * geo_F(z.g.b, min(se * se, 0.5)).y;
}

// ---------------------------------------------------------------- into a body
// A body as a ray's plane has it: a ball's centre there and how far it is off the plane; a cube's
// four slabs, |slab p - offset| < size.
struct ZoneBody {
	vec3 c;
	float off;
	mat3x4 slab;
	vec4 offset;
	float size;
	bool cube;
};

// E3, N: the cube's axis -E1 x E2 x N and the space's normal at C
ZoneBody zone_body(bool cube, vec4 C, vec4 E1, vec4 E2, vec4 E3, vec4 N, float size, vec3 en, vec3 t) {
	ZoneBody q;
	q.cube = cube;
	q.size = size;
	q.c = vec3(dot(C.xyz, en), dot(C.xyz, t), C.w);
	q.off = dot(C.xyz, cross(en, t));
	q.slab = mat3x4(vec4(dot(E1.xyz, en), dot(E2.xyz, en), dot(E3.xyz, en), dot(N.xyz, en)),
			vec4(dot(E1.xyz, t), dot(E2.xyz, t), dot(E3.xyz, t), dot(N.xyz, t)), vec4(E1.w, E2.w, E3.w, N.w));
	q.offset = vec4(dot(E1, C), dot(E2, C), dot(E3, C), dot(N, C));
	return q;
}

// How far on from the point p the body may be reached at the soonest, by the way's own measure (dp
// per unit of it): 0 on it or in it. Along the way a part's distance (a ball's, each of a cube's
// four slabs') changes at some rate, and that rate by no more than bend per unit (the way's
// curvature: a slab is flat and a ball's distance only curves up), so the part is not reached
// before g + dg s - bend s^2 / 2 = 0: the furthest of the parts' roots. No shape of the throat or the
// body lets a step pass a way in, and near one the steps are Newton's.
float zone_step(ZoneBody q, vec3 p, vec3 dp, float bend) {
	vec4 g, dg;
	if (q.cube) {
		vec4 v = q.slab * p - q.offset;
		dg = q.slab * dp;
		dg = mix(dg, -dg, lessThan(v, vec4(0.0)));
		g = abs(v) - q.size;
	} else {
		vec3 d = p - q.c;
		float D = sqrt(dot(d, d) + q.off * q.off);
		g = vec4(D - q.size, -1.0, -1.0, -1.0);
		dg = vec4(dot(d, dp) / max(D, GEO_TINY20), 0.0, 0.0, 0.0);
	}
	vec4 r = sqrt(dg * dg + 2.0 * bend * max(g, vec4(0.0)));
	vec4 s = mix((dg + r) / max(bend, GEO_TINY20), 2.0 * g / max(r - dg, vec4(GEO_TINY20)), lessThan(dg, vec4(0.0)));
	s = mix(vec4(0.0), s, greaterThan(g, vec4(ZONE_TOL)));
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

// where a ray meets a body: the way there from the eye, m (sky: farther than any), the piece, and
// the place on it: metres (0, 2, 4) or x (1, 3)
struct ZoneHit {
	float len;
	int on;
	float s;
};

// the straight pieces: from p along dp (unit) within far metres, in closed form
bool zone_straight(ZoneBody q, vec3 p, vec2 dp, float far, bool from_eye, out float t0) {
	float t1;
	if (!q.cube) {
		// by the centre's offset from the line: the difference of two squares of a far way keeps none of
		// a small ball's digits
		vec3 o = p - q.c;
		float bb = dot(o.xy, dp);
		vec3 m = vec3(o.xy - bb * dp, o.z);
		float disc = q.size * q.size - q.off * q.off - dot(m, m);
		t0 = 0.0;
		if (disc < 0.0) return false;
		t0 = -bb - sqrt(disc);
		t1 = -bb + sqrt(disc);
	} else {
		vec4 v = q.slab * p - q.offset, dv = q.slab * vec3(dp, 0.0);
		dv = mix(dv, vec4(GEO_TINY20), lessThan(abs(dv), vec4(GEO_TINY20)));
		vec4 a = (-q.size - v) / dv, c = (q.size - v) / dv;
		vec4 lo = min(a, c), hi = max(a, c);
		t0 = max(max(lo.x, lo.y), max(lo.z, lo.w));
		t1 = min(min(hi.x, hi.y), min(hi.z, hi.w));
	}
	if (t0 > t1 || t1 <= 0.0 || t0 > far || (t0 <= 0.0 && from_eye)) return false;
	t0 = max(t0, 0.0);
	return true;
}

// The first way into the body, along the pieces in turn: true if nearer than h.len, then h is that. A
// ray that starts in the body does not see it from within.
bool zone_meet(ZonePath z, ZoneBody q, inout ZoneHit h) {
	float A = length(q.c.xy);
	float reach = zone_reach(q.cube, q.size);
	float q2 = reach * reach - q.off * q.off;
	if (q2 <= 0.0) return false;
	float psi_c = geo_atan2(q.c.y, q.c.x);
	// the angle the bounding ball spans from the axis: 1 - cos dmax = q^2 / (2 r A), r >= r_min
	float cd = 1.0 - q2 / max(2.0 * g_prof2.z * A, GEO_TINY20);
	float dmax = cd > -1.0 ? geo_acos(cd) : GEO_PI;
	float R = g_prof.y;
	for (int k = z.first; k <= 4; k++) {
		bool eye = k == z.first;
		if (k == 1 || k == 3) {
			// the stretch of the leg within the bounding ball, in the direction of the way
			vec2 th = zone_slab_theta(A, (k == 1 ? z.side : z.away) * q.c.z, q2);
			if (th.x > th.y || z.g.span <= 0.0) continue;
			vec2 xx = vec2(zone_leg_theta(z.g, th.x), zone_leg_theta(z.g, th.y));
			float go = k == 1 ? -1.0 : 1.0;
			float x = k == 1 ? min(xx.y, z.eye.y) : max(xx.x, eye ? z.eye.y : 0.0), xb = k == 1 ? xx.x : xx.y;
			eye = eye && x == z.eye.y;
			float c = z.g.b / g_prof2.x;
			float bend = max((1.0 - c * c) / R, 1.0 / g_prof2.z);
			for (int i = 0; i < ZONE_STEPS && go * (xb - x) > 0.0; i++) {
#ifdef COUNT_STEPS
				count_step();
#endif
				vec3 p, dp;
				vec2 way;
				zone_leg_point(z, k, x, p, dp, way);
				float speed = length(dp);
				float step = zone_step(q, p, dp / speed, bend);
				if (step == 0.0) {
					if (i == 0 && eye) break;
					if (way.y >= h.len) return false;
					h = ZoneHit(way.y, k, x);
					return true;
				}
				// the way per x grows with x (geo_F): outward no faster than at the step's far end
				float dx = step / (k == 1 ? speed : zone_leg_speed(z, min(x + step / speed, xb)));
				// and the body's angle again no sooner than the turn's rate allows, at most sqrt(2) times
				// this one from here on (geo_F's 1 - u, a half at the edge)
				float rel = way.x - psi_c + dmax;
				rel -= ZONE_PI2 * floor(rel / ZONE_PI2);
				if (rel > 2.0 * dmax) dx = max(dx, 0.7 * (ZONE_PI2 - rel) * dot(p.xy, p.xy) / (z.g.b * speed));
				x += go * dx;
			}
		} else if (k == 2) {
			// the copies whose window (the ray goes along l by lam dmax across it) reaches into the slab
			// (l within hw of the centre's), a run of whole numbers (l moves by 2 pi lam a copy)
			float c2 = q2 - (g_prof.x - A) * (g_prof.x - A);
			if (!z.passes || z.m2 <= 0.0 || c2 <= 0.0 || !(z.cyl.x > 0.0)) continue;
			float hw = sqrt(c2);
			float ya = (q.c.z - z.l2) * z.dl2;
			vec2 sl = vec2(max(ya - hw, 0.0), min(ya + hw, z.m2));
			if (sl.x > sl.y) continue;
			float lam = z.dl2 / z.cyl.x;       // dl / dpsi
			float s2 = ZONE_PI2 * lam;
			float D0 = z.l2 + lam * (psi_c - z.at2.x) - q.c.z;
			float lo = z.l2 + z.dl2 * sl.x - q.c.z, hi = z.l2 + z.dl2 * sl.y - q.c.z;
			if (lo > hi) { float s = lo; lo = hi; hi = s; }
			lo -= abs(lam) * dmax;
			hi += abs(lam) * dmax;
			if (q.cube && hi - lo > float(ZONE_COPIES - 1) * abs(s2)) {
				// A long run narrowed to its box's l on the cylinder across the window: slab i's at angle
				// psi_c + x is within (+-s - m_i) / e_i, m_i a sinusoid in x, whose least and greatest over
				// |x| <= dmax are its ends' or, where its crest is within, +- its amplitude (cos dmax =
				// cd): l is within each slab's widest over the window, however the slabs bind
				float sd = sqrt(max(1.0 - cd * cd, 0.0));
				vec2 u = q.c.xy / max(A, GEO_TINY20);
				vec4 P = g_prof.x * (q.slab[0] * u.x + q.slab[1] * u.y), Q = g_prof.x * abs(q.slab[1] * u.x - q.slab[0] * u.y);
				vec4 amp = sqrt(P * P + Q * Q), c = q.slab[2] * q.c.z - q.offset;
				vec4 mhi = c + mix(P * cd + Q * sd, amp, greaterThanEqual(P, amp * cd)) + 1e-5;
				vec4 mlo = c + mix(P * cd - Q * sd, -amp, greaterThanEqual(-P, amp * cd)) - 1e-5;
				vec4 e = q.slab[2];
				bvec4 flat_ = lessThan(abs(e), vec4(1e-6));
				if (any(greaterThan(mix(vec4(0.0), max(mlo, -mhi), flat_), vec4(q.size)))) continue;
				e = mix(e, vec4(1.0), flat_);
				vec4 a = -(mhi + q.size) / e, d = (q.size - mlo) / e;
				vec4 l0 = mix(min(a, d), vec4(-1e9), flat_), l1 = mix(max(a, d), vec4(1e9), flat_);
				lo = max(lo, max(max(l0.x, l0.y), max(l0.z, l0.w)) - abs(lam) * dmax);
				hi = min(hi, min(min(l1.x, l1.y), min(l1.z, l1.w)) + abs(lam) * dmax);
			}
			if (!q.cube && dmax < 0.5 * GEO_PI) {
				// a ball's copies the ray goes into, exactly: copy n's line in the window, l = Cw + d + lam
				// x (d its l at psi_c off the centre's), is in the ball's section of the cylinder where
				// rho0^2 + |C|^2 - s^2 - k cos x + (d + lam x)^2 <= 0 (k = 2 rho0 A), which it meets where
				// |d| <= the most of sqrt(k cos x + e - k) + |lam x| over x (e = s^2 - off^2 - (A - rho0)^2),
				// at cos x = 1 - delta; a hair wider than float32 works it out
				float e = q.size * q.size - q.off * q.off - (A - g_prof.x) * (A - g_prof.x);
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
				float tol = 1e-3 + 1e-6 * (abs(z.l2) + z.m2 + abs(q.c.z) + 1.0) / abs(s2);
				n0 = max(n0, ceil(min(na, nb) - tol));
				n1 = min(n1, floor(max(na, nb) + tol));
			} else if (D0 < lo || D0 > hi) {
				continue;
			}
			if (lo > hi) continue;
			// the first copy the ray goes into: each of a short run, else ZONE_COPIES spread over it (a
			// ball's run is exact: its first ones, then its last) and halving back from the first of
			// them it goes into
			float missed = n0 - 1.0, met = n1 + 1.0, y = 0.0;
			int c = 0;
			for (int i = 0; i < ZONE_TRIES; i++) {
				float n;
				if (met > n1) {
					if (c == ZONE_COPIES) break;
					n = n1 - n0 < float(ZONE_COPIES) || (!q.cube && c < ZONE_COPIES - 1) ? n0 + float(c) : n0 + floor((n1 - n0) * float(c) / float(ZONE_COPIES - 1) + 0.5);
					c++;
					if (n > n1) break;
				} else {
					if (met - missed <= 1.0) break;
					n = floor(0.5 * (missed + met));
				}
				// Copy n by the angle x off psi_c, where the point is a closed form and keeps its digits
				// however fast the ray winds: where it passes psi_c, in metres of the cylinder from its
				// start, and the window: dmax, and the slab's and the cylinder's ends
				float yc = (ZONE_PI2 * n + (psi_c - z.at2.x)) / z.cyl.x;
				float lc = z.l2 + z.dl2 * yc;
				float x0 = -yc * z.cyl.x;
				float x = max(-dmax, max((sl.x - yc) * z.cyl.x, x0)), xb = min(dmax, (min(sl.y, z.m2) - yc) * z.cyl.x);
				bool in_ = false;
				for (int j = 0; j < ZONE_STEPS && x <= xb; j++) {
#ifdef COUNT_STEPS
					count_step();
#endif
					vec2 sc = geo_sincos(psi_c + x);
					float step = zone_step(q, vec3(g_prof.x * sc.yx, lc + lam * x), vec3(g_prof.x * vec2(-sc.x, sc.y), lam), g_prof.x);
					if (step == 0.0) {
						in_ = j > 0 || !eye || x != x0;
						break;
					}
					x += step;
				}
				if (in_) {
					met = n;
					y = yc + x / z.cyl.x;
				} else {
					missed = n;
				}
			}
			if (met <= n1) {
				float len = z.at2.y + y * z.cyl.y;
				if (len >= h.len) return false;
				h = ZoneHit(len, 2, y);
				return true;
			}
		} else {
			// straight: from the eye, or out of the zone for good
			vec2 p = vec2(z.eye.x, 0.0), dp = z.dir;
			if (!eye) {
				vec2 sc = geo_sincos(z.at4.x);
				float c = z.g.b / g_prof2.x;
				p = g_prof2.x * sc.yx;
				dp = sqrt(max(1.0 - c * c, 0.0)) * sc.yx + c * vec2(-sc.x, sc.y);
			}
			float t0;
			if (zone_straight(q, vec3(p, (k == 0 ? z.side : z.away) * zone_h()), dp, k == 0 ? z.at1.y : 1e9, eye, t0)) {
				float len = (eye ? 0.0 : z.at4.y) + t0;
				if (len >= h.len) return false;
				h = ZoneHit(len, k, t0);
				return true;
			}
		}
	}
	return false;
}

// The point of a hit (R^4), the light's way in there (R^4, unit) and l there
void zone_at(ZonePath z, ZoneHit h, vec3 en, vec3 t, out vec4 P, out vec4 arrive, out float l) {
	vec3 p, dp;
	if (h.on == 1 || h.on == 3) {
		vec2 way;
		zone_leg_point(z, h.on, h.s, p, dp, way);
		float ru = sqrt(max(length(p.xy) - g_prof.x, 0.0) / (2.0 * g_prof.y));
		l = (h.on == 1 ? z.side : z.away) * (g_prof.z + g_prof.y * (2.0 * geo_asin(min(ru, 1.0)) - g_prof2.w));
	} else if (h.on == 2) {
		vec2 sc = geo_sincos(z.at2.x + h.s * z.cyl.x);
		l = z.l2 + z.dl2 * h.s;
		p = vec3(g_prof.x * sc.yx, l);
		dp = vec3(g_prof.x * z.cyl.x * vec2(-sc.x, sc.y), z.dl2);
	} else {
		float sd = h.on == 0 ? z.side : z.away;
		vec2 o = vec2(z.eye.x, 0.0), d = z.dir;
		if (h.on != z.first) {
			vec2 sc = geo_sincos(z.at4.x);
			float c = z.g.b / g_prof2.x;
			o = g_prof2.x * sc.yx;
			d = sqrt(max(1.0 - c * c, 0.0)) * sc.yx + c * vec2(-sc.x, sc.y);
		}
		p = vec3(o + h.s * d, sd * zone_h());
		dp = vec3(d, 0.0);
		l = sd * (g_prof.w + max(length(p.xy) - g_prof2.x, 0.0));
	}
	P = vec4(p.x * en + p.y * t, p.z);
	arrive = vec4(dp.x * en + dp.y * t, dp.z);
	arrive *= inversesqrt(max(dot(arrive, arrive), GEO_TINY20));
}
