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
const int ZONE_TRIES = 64;        // blocks of copies tried on the cylinder (1 or 2 on average)
const int ZONE_STEPS = 96;        // steps to a body on a copy of the cylinder or on a fillet (1 or 2 on average)
const float ZONE_TOL = 1e-5;      // m: a point this near a body's surface is on it, and
const float ZONE_ULPS = 6e-7;     // the last digits of its place on the way, by which it can step no nearer
const float ZONE_REACH = 1.02;    // a ball's bounding ball over its radius (zone_reach)

// How far from its centre in R^4 a body reaches: of a cube's 4D box [-s, s]^4 the space's points along the
// normal are no further off than it bends over the corners' sqrt(3) s; a ball's bounding ball is a hair wider than itself, so that a window's edge (where the ray leaves the
// bounding ball) is never on its surface, where float32 would put the window's start inside it (no way
// in there).
float zone_reach(bool cube, float size) {
	if (!cube) return ZONE_REACH * size;
	float R = min(g_prof.y, g_prof2.z), d = 1.7320508 * size;
	float t = min(d < R ? d * d / (R + sqrt((R - d) * (R + d))) : size, size);
	return 1.0001 * sqrt(d * d + t * t);
}

// the embedding's fourth coordinate out in the flat worlds
float zone_h() {
	return g_prof.z + g_prof.y * (1.0 - geo_sin(g_prof2.w));
}

// and an eye's at l = el, whose root of u is su
float zone_eye_w(float el, float su) {
	float le = abs(el);
	if (le <= g_prof.z) return el;
	return (el < 0.0 ? -1.0 : 1.0) * (le < g_prof.w ? g_prof.z + g_prof.y * (2.0 * su * sqrt(max(1.0 - su * su, 0.0)) - geo_sin(g_prof2.w)) : zone_h());
}

// ---------------------------------------------------------------- a ray's way in pieces
struct ZonePath {
	GeoLeg g;          // both fillets, x from the origin (the turning point, or the cylinder's end)
	vec3 eye;          // the eye's r, x of its place on its leg, and w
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
// r - rho0) there. Only the pieces in may (bits) have their starts worked out, and those before them.
ZonePath zone_path(float el, vec3 eye, bool in_, float ca, float sa, float b, float gap, float sigma, uint may) {
	ZonePath z;
	float Lc = g_prof.z, L = g_prof.w, Rout = g_prof2.x;
	float le = abs(el);
	bool inward = ca < 0.0;
	z.g = geo_leg(b, sigma);
	z.eye = vec3(eye.x, 0.0, zone_eye_w(el, eye.y));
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
	vec2 S = le >= L || may >> 4 != 0u ? z.g.f0 * (2.0 * z.g.xL) + geo_G_whole(sigma) : vec2(0.0);
	if (may >> 2 != 0u) z.cyl = geo_exit_cyl(b, sigma);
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
// body lets a step pass a way in, and near one the steps are Newton's. along: the body and all it
// covers moved by up to that much along w either way. tol: a point so near a surface is on it.
float zone_step(ZoneBody q, vec3 p, vec3 dp, float bend, float along, float tol) {
	vec4 g, dg;
	if (q.cube) {
		vec4 v = q.slab * p - q.offset;
		dg = q.slab * dp;
		dg = mix(dg, -dg, lessThan(v, vec4(0.0)));
		g = abs(v) - q.size - along * abs(q.slab[2]);
	} else {
		vec3 d = p - q.c;
		float D = sqrt(dot(d, d) + q.off * q.off);
		g = vec4(D - q.size - along, -1.0, -1.0, -1.0);
		dg = vec4(dot(d, dp) / max(D, GEO_TINY20), 0.0, 0.0, 0.0);
	}
	vec4 r = sqrt(dg * dg + 2.0 * bend * max(g, vec4(0.0)));
	vec4 s = mix((dg + r) / max(bend, GEO_TINY20), 2.0 * g / max(r - dg, vec4(GEO_TINY20)), lessThan(dg, vec4(0.0)));
	s = mix(vec4(0.0), s, greaterThan(g, vec4(tol)));
	return max(max(s.x, s.y), max(s.z, s.w));
}

// The stretch of the angle theta of a fillet's profile (its circle's round (rho0 + R, Ka), from th0 at
// the cylinder to pi / 2 at the flat world) whose points are within sqrt(q2) of (A, w), w on the
// fillet's side: the cosine rule. Empty with its start past its end.
vec2 zone_slab_theta(float A, float w, float q2) {
	float R = g_prof.y, th0 = g_prof2.w;
	float dx = g_prof2.x - A, dw = w - (g_prof.z - R * geo_sin(th0));
	float d = sqrt(dx * dx + dw * dw);
	// by the half angle: the cosine of a body's on a wide bend is 1 in float32
	float s2 = (q2 - (R - d) * (R - d)) / max(4.0 * R * d, GEO_TINY20);
	if (s2 <= 0.0) return vec2(1.0, 0.0);
	if (s2 >= 1.0) return vec2(th0, 0.5 * GEO_PI);
	float at = geo_atan2(dw, dx), al = 2.0 * geo_asin(sqrt(s2));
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

// The first way into the body, along the pieces in turn (those in may, bits): true if nearer than h.len, then h
// is that. A ray that starts in the body does not see it from within.
bool zone_meet(ZonePath z, ZoneBody q, uint may, inout ZoneHit h) {
	float A = length(q.c.xy);
	float reach = zone_reach(q.cube, q.size);
	float q2 = reach * reach - q.off * q.off;
	if (q2 <= 0.0) return false;
	// no way there is shorter than the chord
	vec3 o = q.c - vec3(z.eye.x, 0.0, z.eye.z);
	if (sqrt(dot(o, o) + q.off * q.off) - reach >= h.len) return false;
	float psi_c = geo_atan2(q.c.y, q.c.x);
	// the angle the bounding ball spans from the axis: sin^2(dmax / 2) = q^2 / (4 r A), r >= r_min
	float dmax = 2.0 * geo_asin(min(sqrt(q2 / max(4.0 * g_prof2.z * A, GEO_TINY20)), 1.0));
	float R = g_prof.y;
	for (int k = z.first; k <= 4; k++) {
		if ((may >> k & 1u) == 0u) continue;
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
			float turn = 2.0 * geo_F(z.g.b, z.g.ul).x;
			for (int i = 0; i < ZONE_STEPS && go * (xb - x) > 0.0; i++) {
#ifdef COUNT_STEPS
				count_step();
#endif
				vec3 p, dp;
				vec2 way;
				zone_leg_point(z, k, x, p, dp, way);
				float speed = length(dp);
				float step = zone_step(q, p, dp / speed, bend, 0.0, ZONE_TOL + ZONE_ULPS * speed * max(x, 1.0));
				if (step == 0.0) {
					if (i == 0 && eye) break;
					if (way.y >= h.len) return false;
					h = ZoneHit(way.y, k, x);
					return true;
				}
				// the way per x grows with x (geo_F): outward no faster than at the step's far end
				float dx = step / (k == 1 ? speed : zone_leg_speed(z, min(x + step / speed, xb)));
				// and the body's angle again no sooner than the turn's rate allows: from here on at most sqrt(2)
				// times (geo_F's 1 - u, a half at the edge) this one outward and the leg's innermost inward
				float rel = way.x - psi_c + dmax;
				rel -= ZONE_PI2 * floor(rel / ZONE_PI2);
				if (rel > 2.0 * dmax) dx = max(dx, 0.7 * (ZONE_PI2 - rel) / (k == 1 ? turn : z.g.b * speed / dot(p.xy, p.xy)));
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
			// copy n's window: from the angle dmax before the body's, psi_c, to dmax past it, where the
			// ray is in the slab. x: the angle off psi_c. It passes that at yc metres of the cylinder
			// from its start, at l = lc
			float lam = z.dl2 / z.cyl.x;       // dl / dpsi
			float n0 = ceil((z.at2.x + max(sl.x * z.cyl.x, 0.0) - psi_c - dmax) / ZONE_PI2);
			float n1 = floor((z.at2.x + min(sl.y, z.m2) * z.cyl.x - psi_c + dmax) / ZONE_PI2);
			// The first copy the ray goes into. A ray that hardly moves along l has as many to try as
			// turns, so they are tried in blocks: the middle one of a block against the body and all it
			// covers moved along by the block's reach. What misses that has none. What meets it is halved,
			// down to a copy.
			float block = 1.0;
			for (int i = 0; i < ZONE_TRIES && n0 <= n1; i++) {
				float half_ = 0.5 * (block - 1.0);
				float y1 = ZONE_PI2 / z.cyl.x;     // metres of the cylinder a turn
				float yc = (ZONE_PI2 * n0 + (psi_c - z.at2.x)) / z.cyl.x + half_ * y1;
				float lc = z.l2 + z.dl2 * yc;
				float x0 = -yc * z.cyl.x;
				float x = max(-dmax, max((sl.x - yc - half_ * y1) * z.cyl.x, x0 - half_ * ZONE_PI2));
				float xb = min(dmax, (min(sl.y, z.m2) - yc + half_ * y1) * z.cyl.x);
				bool in_ = false;
				for (int j = 0; j < ZONE_STEPS && x <= xb; j++) {
#ifdef COUNT_STEPS
					count_step();
#endif
					vec2 sc = geo_sincos(psi_c + x);
					float step = zone_step(q, vec3(g_prof.x * sc.yx, lc + lam * x), vec3(g_prof.x * vec2(-sc.x, sc.y), lam), g_prof.x, half_ * y1, ZONE_TOL + ZONE_ULPS * g_prof.x);
					if (step == 0.0) {
						in_ = block > 1.0 || j > 0 || !eye || x != x0;
						break;
					}
					x += step;
				}
				if (!in_) {
					n0 += block;
					block *= 2.0;
				} else if (block > 1.0) {
					block *= 0.5;
				} else {
					float y = yc + x / z.cyl.x;
					float len = z.at2.y + y * z.cyl.y;
					if (len >= h.len) return false;
					h = ZoneHit(len, 2, y);
					return true;
				}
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

// ---------------------------------------------------------------- a bundle of rays and a body
// A piece's stretch within reach of (c, w), a centre's |C_xyz| and w: on a fillet by the angle theta of its
// profile, on the cylinder by l, out in the flat world by r. x > y: none.
vec2 zone_stretch(ZonePath z, int k, float c, float w, float reach) {
	float q2 = reach * reach;
	if (k == 2) {
		float h2 = q2 - (g_prof.x - c) * (g_prof.x - c);
		if (!z.passes || h2 <= 0.0) return vec2(1.0, 0.0);
		return clamp(w + vec2(-1.0, 1.0) * sqrt(h2), -g_prof.z, g_prof.z);
	}
	if (k == 4) {
		float h2 = q2 - (z.away * zone_h() - w) * (z.away * zone_h() - w);
		return h2 <= 0.0 ? vec2(1.0, 0.0) : vec2(max(g_prof2.x, c - sqrt(h2)), c + sqrt(h2));
	}
	return z.g.span <= 0.0 ? vec2(1.0, 0.0) : zone_slab_theta(c, (k == 1 ? z.side : z.away) * w, q2);
}

// at s of that stretch: a ray's turn from the eye, or where it turns back or starts if that is before s; and
// (z) whether it comes there
vec2 zone_turn_at(ZonePath z, int k, float s) {
	if (k == 2) {
		float y = (s - z.l2) * z.dl2;
		return vec2(z.at2.x + clamp(y, 0.0, z.m2) * z.cyl.x, y >= 0.0 && y <= z.m2);
	}
	if (k == 4) return vec2(z.at4.x + geo_acos(z.g.b / s) - geo_acos(min(z.g.b / g_prof2.x, 1.0)), 1.0);
	float x = zone_leg_theta(z.g, s);
	bool there = z.passes || x > 0.0;
	if (z.first == k) {
		there = there && (k == 1 ? x <= z.eye.y : x >= z.eye.y);
		x = k == 1 ? min(x, z.eye.y) : max(x, z.eye.y);
	}
	vec2 pl, se;
	geo_leg_at(z.g, x, pl, se);
	return vec2(k == 1 ? z.at2.x - pl.x : z.at3.x + pl.x, there);
}

// the profile's (r, w) there
vec2 zone_profile(ZonePath z, int k, float s) {
	if (k == 2) return vec2(g_prof.x, s);
	if (k == 4) return vec2(s, z.away * zone_h());
	return vec2(g_prof2.x - g_prof.y * geo_cos(s), (k == 1 ? z.side : z.away) * (g_prof.z + g_prof.y * (geo_sin(s) - geo_sin(g_prof2.w))));
}

// On which pieces (bits) a ray between z0 and z1, in a plane round the axis of the eye where the centre C
// (c = |C_xyz|, w) stands at a turn between psi.x and psi.y, may meet a body within reach of it. By parts of each
// piece's stretch: how far a ray has turned where it comes to a given place only grows with its impact, or only
// falls. The straight approach is left to the caller.
const uint ZONE_ANY = 31u;
const int ZONE_PARTS = 4;
uint zone_may(ZonePath z0, ZonePath z1, float c, float w, float reach, vec2 psi) {
	if (z0.first != z1.first || z0.passes != z1.passes) return ZONE_ANY;
	uint may = 0u;
	for (int k = max(z0.first, 1); k <= 4; k++) {
		vec2 st = zone_stretch(z0, k, c, w, reach);
		if (st.x > st.y) continue;
		vec2 a0 = zone_turn_at(z0, k, st.x), a1 = zone_turn_at(z1, k, st.x);
		vec2 at = zone_profile(z0, k, st.x) - vec2(c, w);
		float da = length(at);
		for (int j = 1; j <= ZONE_PARTS; j++) {
			float s = mix(st.x, st.y, float(j) / float(ZONE_PARTS));
			vec2 b0 = zone_turn_at(z0, k, s), b1 = zone_turn_at(z1, k, s);
			vec2 bt = zone_profile(z0, k, s) - vec2(c, w);
			float db = length(bt);
			float come = a0.y + a1.y + b0.y + b1.y;
			if (come > 0.0) {
				// where the last of them that comes there turns back is not known
				if (come < 4.0 && (a0.y != a1.y || b0.y != b1.y)) may |= 1u << k;
				// the body's width there, by how near this part comes to its centre
				float near = dot(at, bt) < 0.0 || da > reach || db > reach ? 0.0 : min(da, db);
				float r = max(min(at.x, bt.x) + c, g_prof2.z);
				float half_ = 2.0 * geo_asin(min(sqrt(max(reach * reach - near * near, 0.0) / (4.0 * r * c)), 1.0)) + 1e-3;
				float lo = min(min(a0.x, a1.x), min(b0.x, b1.x)), hi = max(max(a0.x, a1.x), max(b0.x, b1.x));
				if (psi.x - half_ + ZONE_PI2 * ceil((lo - psi.y - half_) / ZONE_PI2) <= hi) may |= 1u << k;
			}
			a0 = b0;
			a1 = b1;
			at = bt;
			da = db;
		}
	}
	return may;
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
