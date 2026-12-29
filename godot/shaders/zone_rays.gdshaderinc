// Bodies in the curved zone, met by a ray along its own way (docs/geometry.md, «Предметы в
// кривой зоне»). Plain GLSL after geo.gdshaderinc and zone_way.gdshaderinc (ref/test_bodies.py takes it too).
//
// A body is the set of the space's points near its centre C in R^4: a ball by their distance, a cube
// by its 4D box (BallWorld's bodies). A ray's way is a curve in R^4, so the search asks only where
// the curve enters that set, and no shape of the throat is special: a fillet sharper than the
// body, a crease, a throat narrower than it. Every image is a way in of some ray.
//
// A ray keeps to its plane through the throat's centre, so all of it is worked out in the
// coordinates (along en, along t, w) there: en from the centre to the eye, t across it toward the
// ray's way, which runs in pieces (zone_way.gdshaderinc). Along it the turn psi grows. The body's centre is at
// psi_c + 2 pi n in the plane: copy n.

const float ZONE_PI2 = 6.28318530717959;
const int ZONE_TRIES = 64;        // blocks of copies tried on the cylinder (1 or 2 on average)
const int ZONE_STEPS = 96;        // steps to a body on a copy of the cylinder or on a fillet (1 or 2 on average)
const float ZONE_TOL = 1e-5;      // m: a point this near a body's surface is on it, and
const float ZONE_ULPS = 6e-7;     // the last digits of its place on the way, by which it can step no nearer, or
const float ZONE_SEEN = 2e-5;     // so many radians from the eye, a fortieth of the headset's pixel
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

// Where the ray is at x of its fillet k (1 or 3): the point p, its rate along the way per unit of x,
// and (psi, len) from the eye.
void zone_leg_point(ZonePath z, int k, float x, out vec3 p, out vec3 dp, out vec2 way) {
	float go = k == 1 ? -1.0 : 1.0, sd = k == 1 ? z.side : z.away;
	float R = g_prof.y;
	vec2 pl, se;
	geo_leg_at(z.g, x, pl, se);
	way = (k == 1 ? z.at2 : zone_at3(z)) + go * pl;
	float u = se.x * se.x, r = g_prof.x + 2.0 * R * u;
	float cu = sqrt(max(1.0 - u, 0.0));
	float st = 2.0 * se.x * cu, ct = 1.0 - 2.0 * u;
	vec2 sc = geo_sincos(way.x);
	p = vec3(r * sc.yx, sd * (g_prof.z + R * (st - geo_sin(g_prof2.w))));
	float turn = r * 2.0 * geo_F(z.g.b, u).x;
	dp = vec3(go * 4.0 * R * se.x * se.y * sc.yx + turn * vec2(-sc.x, sc.y), go * sd * ct * 2.0 * R * se.y / cu);
}

// The ray at s of piece k, s as ZoneHit has it: the point, its rate along the way per unit of s, and how long the way is
void zone_point(ZonePath z, int k, float s, out vec3 p, out vec3 dp, out float len) {
	if (k == 1 || k == 3) {
		vec2 way;
		zone_leg_point(z, k, s, p, dp, way);
		len = way.y;
	} else if (k == 2) {
		vec2 sc = geo_sincos(z.at2.x + s * z.cyl.x);
		p = vec3(g_prof.x * sc.yx, z.l2 + z.dl2 * s);
		dp = vec3(g_prof.x * z.cyl.x * vec2(-sc.x, sc.y), z.dl2);
		len = z.at2.y + s * z.cyl.y;
	} else {
		// from the eye, or out of the zone for good
		vec2 o = vec2(z.eye.x, 0.0), d = z.dir;
		if (k != z.first) {
			vec2 sc = geo_sincos(z.at4.x);
			float c = z.g.b / g_prof2.x;
			o = g_prof2.x * sc.yx;
			d = sqrt(max(1.0 - c * c, 0.0)) * sc.yx + c * vec2(-sc.x, sc.y);
		}
		p = vec3(o + s * d, (k == 0 ? z.side : z.away) * zone_h());
		dp = vec3(d, 0.0);
		len = (k == z.first ? 0.0 : z.at4.y) + s;
	}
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
	float ball;        // the radius of a ball round it (a ball's own)
	bool cube;
};

// E3, N: the cube's axis -E1 x E2 x N and the space's normal at C
ZoneBody zone_body(bool cube, vec4 C, vec4 E1, vec4 E2, vec4 E3, vec4 N, float size, vec3 en, vec3 t) {
	ZoneBody q;
	q.cube = cube;
	q.size = size;
	q.ball = cube ? zone_reach(true, size) : size;
	q.c = vec3(dot(C.xyz, en), dot(C.xyz, t), C.w);
	q.off = dot(C.xyz, cross(en, t));
	q.slab = mat3x4(vec4(dot(E1.xyz, en), dot(E2.xyz, en), dot(E3.xyz, en), dot(N.xyz, en)),
			vec4(dot(E1.xyz, t), dot(E2.xyz, t), dot(E3.xyz, t), dot(N.xyz, t)), vec4(E1.w, E2.w, E3.w, N.w));
	q.offset = vec4(dot(E1, C), dot(E2, C), dot(E3, C), dot(N, C));
	return q;
}

// How far on from the point p the body may be reached at the soonest, the way going along dp (unit): 0 on it or in
// it. No shape of the throat or the body lets a step pass a way in, and near one the steps are Newton's. The way is a
// geodesic, so it bends along the space's normal, by no more than bend; that lies across a point d away by at most
// d / near_ of itself, near_ the space's reach (the smaller of the fillet's and the throat's radii: Federer), and no
// further off in d's own direction than half as much. Hence, while d < near_,
// - the square of the distance from the body's centre changes as s^2 along it, or by a share of bend d^2 / (2 near_)
//   less. That is where it comes into a ball, or that it passes it, and that having passed it does not come back;
// - of a cube's four slabs |v| - size, linear in the point, those of its own axes change at a rate that changes by no
//   more than bend d / near_, and the normal's by bend: a root of g + dg s - b s^2 / 2, the furthest of the slabs'.
// Further off, and by a crease, whose reach is nought, all of that is bend. along: the body and all it covers moved
// by up to that much along w either way. tol: a point so near a surface is on it.
float zone_step(ZoneBody q, vec3 p, vec3 dp, float bend, float along, float tol) {
	vec3 d = p - q.c;
	float D = sqrt(dot(d, d) + q.off * q.off), dD = dot(d, dp) / max(D, GEO_TINY20), ball = q.ball + along, far = max(D, ball);
	float near_ = g_prof2.w > 0.0 ? 0.0 : min(g_prof.y, g_prof2.z);
	bool by = along == 0.0 && far < 0.7 * near_;
	float s = 0.0;
	if (D - ball > (q.cube ? 0.0 : tol)) {
		float c = (D - ball) * (D + ball), h = -D * dD;
		if (by) {
			float e = 0.5 * bend * D * D / near_, disc = h * h - (1.0 - e) * c;
			s = h <= 0.0 || disc < 0.0 ? max(2.0 * h / (1.0 + e), 0.0) + near_ - D : c / (h + sqrt(disc));
		} else {
			float r = sqrt(dD * dD + 2.0 * bend * (D - ball));
			s = dD < 0.0 ? 2.0 * (D - ball) / max(r - dD, GEO_TINY20) : (dD + r) / max(bend, GEO_TINY20);
		}
	}
	if (!q.cube) return s;
	vec4 v = q.slab * p - q.offset, dg = q.slab * dp, b = vec4(vec3(by ? 1.1 * bend * far / near_ : bend), bend);
	dg = mix(dg, -dg, lessThan(v, vec4(0.0)));
	vec4 g = abs(v) - q.size - along * abs(q.slab[2]);
	vec4 r = sqrt(dg * dg + 2.0 * b * max(g, vec4(0.0)));
	vec4 t = mix((dg + r) / max(b, vec4(GEO_TINY20)), 2.0 * g / max(r - dg, vec4(GEO_TINY20)), lessThan(dg, vec4(0.0)));
	t = mix(vec4(0.0), t, greaterThan(g, vec4(tol)));
	float slabs = max(max(t.x, t.y), max(t.z, t.w));
	return max(s, by ? min(slabs, near_ - far) : slabs);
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

// where a ray meets a body: the way there from the eye, m (sky: farther than any), the piece, and the place on it: metres
// of the way (0, 4), of the cylinder (2) or x (1, 3). The point is worked out again from that (zone_point): kept through the
// search it would cost the headset's waves a third of their number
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

// Is the eye in the body, or as good as on it? eye: from the body's centre (R^4); axes: a cube's three and the normal.
bool zone_within(vec4 eye, mat4 axes, bool cube, float size) {
	float in_ = size + 10.0 * (ZONE_TOL + ZONE_ULPS * g_prof2.x);
	return cube ? all(lessThan(abs(eye * axes), vec4(in_))) : dot(eye, eye) < in_ * in_;
}

// The way out of a body an eye is in (zone_within): that eye sees it from within. By steps as zone_step's, no longer
// than to where the way may leave it at the soonest.
bool zone_leave(ZonePath z, ZoneBody q, inout ZoneHit h) {
	for (int k = z.first; k <= 4; k++) {
		if (((k == 1 || k == 3) && z.g.span <= 0.0) || (k == 2 && (!z.passes || z.m2 <= 0.0))) continue;
		bool leg = k == 1 || k == 3;
		float s = k == 1 ? z.eye.y : (k == 3 && k == z.first ? z.eye.y : 0.0), end = k == 0 ? z.to1 : (k == 1 ? 0.0 : (k == 2 ? z.m2 : (k == 3 ? z.g.xL : 1e9)));
		float bend = leg ? max(1.0 / g_prof.y, 1.0 / g_prof2.z) : (k == 2 ? 1.0 / g_prof.x : 0.0);
		for (int i = 0; i < ZONE_STEPS; i++) {
			vec3 p, dp;
			float len;
			zone_point(z, k, s, p, dp, len);
			float speed = length(dp), step;
			dp /= speed;
			if (q.cube) {
				vec4 v = q.slab * p - q.offset, g = q.size - abs(v), dg = q.slab * dp;
				dg = mix(dg, -dg, lessThan(v, vec4(0.0)));
				vec4 t = 2.0 * max(g, vec4(0.0)) / max(dg + sqrt(dg * dg + 2.0 * bend * max(g, vec4(0.0))), vec4(1e-6));
				step = min(min(t.x, t.y), min(t.z, t.w));
			} else {
				vec3 d = p - q.c;
				float left = max(q.size * q.size - dot(d, d) - q.off * q.off, 0.0), on = dot(d, dp);
				step = left / max(on + sqrt(on * on + (1.0 + q.size * bend) * left), 1e-6 * q.size);
			}
			if (step < 1e-4 * q.size) {
				if (len >= h.len) return false;
				h = ZoneHit(len, k, s);
				return true;
			}
			s += (k == 1 ? -1.0 : 1.0) * step / (k == 3 ? zone_leg_speed(z, min(s + step / speed, end)) : speed);
			if (k == 1 ? s <= end : s >= end) break;
		}
	}
	return false;
}

// The first way into the body, along the pieces in turn (those in may, bits): true if nearer than h.len, then h
// is that. Not of a body the eye is in (zone_leave).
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
			for (int i = 0; i < ZONE_STEPS && go * (xb - x) > 0.0; i++) {
#ifdef COUNT_STEPS
				count_step();
#endif
				vec3 p, dp;
				vec2 way;
				zone_leg_point(z, k, x, p, dp, way);
				float speed = length(dp);
				float step = zone_step(q, p, dp / speed, bend, 0.0, ZONE_TOL + max(ZONE_SEEN * way.y, ZONE_ULPS * speed * max(x, 1.0)));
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
				if (rel > 2.0 * dmax) dx = max(dx, 0.7 * (ZONE_PI2 - rel) / (k == 1 ? 2.0 * geo_F(z.g.b, z.g.ul).x : z.g.b * speed / dot(p.xy, p.xy)));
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
			float unit = length(vec2(g_prof.x, lam));      // metres of the way a radian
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
					float step = zone_step(q, vec3(g_prof.x * sc.yx, lc + lam * x), vec3(g_prof.x * vec2(-sc.x, sc.y), lam) / unit, g_prof.x / (unit * unit), half_ * y1, ZONE_TOL + ZONE_ULPS * g_prof.x) / unit;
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
			vec3 p, dp;
			float t0, far = k == 0 ? z.to1 : 1e9, len;
			zone_point(z, k, 0.0, p, dp, len);
			if (zone_straight(q, p, dp.xy, far, eye, t0)) {
				len += t0;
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

// at s of that stretch: a ray's turn from the eye, or where it turns back, starts or ends if it never comes there;
// then on which side of s all its way on the piece is, -1 or 1, else 0
vec2 zone_turn_at(ZonePath z, int k, float s) {
	if (k == 2) {
		float y = (s - z.l2) * z.dl2;
		return vec2(z.at2.x + clamp(y, 0.0, z.m2) * z.cyl.x, float(y > z.m2) - float(y < 0.0));
	}
	if (k == 4) return vec2(z.at4.x + geo_acos(z.g.b / s) - geo_acos(min(z.g.b / g_prof2.x, 1.0)), 0.0);
	float x = zone_leg_theta(z.g, s);
	float off = z.passes || x > 0.0 ? 0.0 : -1.0;
	if (z.first == k) {
		if (k == 1 && x > z.eye.y) off = 1.0;
		if (k == 3 && x < z.eye.y) off = -1.0;
		x = k == 1 ? min(x, z.eye.y) : max(x, z.eye.y);
	}
	vec2 pl, se;
	geo_leg_at(z.g, x, pl, se);
	return vec2(k == 1 ? z.at2.x - pl.x : zone_at3(z).x + pl.x, off);
}

// the profile's (r, w) there
vec2 zone_profile(ZonePath z, int k, float s) {
	if (k == 2) return vec2(g_prof.x, s);
	if (k == 4) return vec2(s, z.away * zone_h());
	return vec2(g_prof2.x - g_prof.y * geo_cos(s), (k == 1 ? z.side : z.away) * (g_prof.z + g_prof.y * (geo_sin(s) - geo_sin(g_prof2.w))));
}

// On a sphere, how far round its pole (0..pi) from a point th off it another one a to b off it (0..pi) may be, if no
// further from it than w: sin2 = sin^2(w / 2). Below 0: none is that near.
float zone_round(float a, float b, float th, float sin2) {
	float d0 = geo_sin(0.5 * (a - th)), d1 = geo_sin(0.5 * (b - th)), st = geo_sin(th);
	float v = max((sin2 - d0 * d0) / max(geo_sin(a) * st, GEO_TINY20), (sin2 - d1 * d1) / max(geo_sin(b) * st, GEO_TINY20));
	// the furthest round is where a meridian touches the cap, if no pole is in it
	float ht = geo_sin(0.5 * th), up = ht * ht - sin2;
	if (up > 0.0 && 1.0 - ht * ht > sin2) {
		float at = 2.0 * geo_asin(min(sqrt(up / (1.0 - 2.0 * sin2)), 1.0)), sz = min(2.0 * sqrt(sin2 * (1.0 - sin2)) / st, 1.0);
		if (at > a && at < b) v = max(v, 0.5 * sz * sz / (1.0 + sqrt(1.0 - sz * sz)));
	}
	return v < 0.0 ? -1.0 : 2.0 * geo_asin(sqrt(min(v, 1.0)));
}

// The rays of an eye differ round its radial direction only by the plane they keep to. So what they meet of a body
// hangs on two angles: chi, the ray's off the outward radial direction, and its plane's off the plane of the body's
// centre. A span is all the rays between two chi, no right angle between them (there is the largest impact).
struct ZoneSpan {
	uint on;           // the pieces of their ways (bits) where some of them may meet the body,
	vec2 az;           // in planes no further than x from the centre's, and from y on (0..pi): -1 and 4, none
};

// The span between chi0 and chi1 of the eye's (l = el, eye as zone_path has it, en) for a body within reach of C (R^4),
// by parts of each piece's stretch near it: how far a ray has turned where it comes to a given place only grows with
// its impact, or only falls
const int ZONE_PARTS = 4;
ZoneSpan zone_span(float el, vec3 eye, vec3 en, float chi0, float chi1, vec4 C, float reach) {
	ZoneSpan u = ZoneSpan(0u, vec2(-1.0, 4.0));
	ZonePath z0 = zone_way(el, eye, en, chi0), z1 = zone_way(el, eye, en, chi1);
	float c = length(C.xyz), w = C.w, along = dot(C.xyz, en), side = length(C.xyz - along * en), th = geo_atan2(side, along);
	const vec2 every = vec2(GEO_PI, 0.0);
	if (z0.first != z1.first || z0.passes != z1.passes) u = ZoneSpan(ZONE_ANY, every);
	else for (int k = max(z0.first, 1); k <= (z0.first == 4 ? 0 : 4); k++) {
		vec2 st = zone_stretch(z0, k, c, w, reach);
		if (st.x > st.y) continue;
		vec2 a0 = zone_turn_at(z0, k, st.x), a1 = zone_turn_at(z1, k, st.x);
		vec2 at = zone_profile(z0, k, st.x) - vec2(c, w);
		for (int j = 1; j <= ZONE_PARTS; j++) {
			float s = mix(st.x, st.y, float(j) / float(ZONE_PARTS));
			vec2 b0 = zone_turn_at(z0, k, s), b1 = zone_turn_at(z1, k, s);
			vec2 bt = zone_profile(z0, k, s) - vec2(c, w);
			// none of a piece's part, only if all of both their ways on it is to one side of the part
			if (abs(a0.y + a1.y + b0.y + b1.y) < 4.0) {
				// the body's width there, by how near this part comes to its centre: the chord's distance, less the arc's
				// bulge
				vec2 e = bt - at;
				float ee = dot(e, e);
				float near = length(at + clamp(-dot(at, e) / max(ee, GEO_TINY20), 0.0, 1.0) * e) - (k == 1 || k == 3 ? ee / (7.0 * g_prof.y) : 0.0);
				float r = max(min(at.x, bt.x) + c, g_prof2.z);
				float q = max(near, 0.0);
				q = max((reach - q) * (reach + q), 0.0) / (4.0 * r * c);
				q += 1e-3 * sqrt(q) + 1e-6;
				float lo = min(min(a0.x, a1.x), min(b0.x, b1.x)), hi = max(max(a0.x, a1.x), max(b0.x, b1.x));
				// where the last of them that comes to a place turns back is not known
				vec2 az = a0.y != a1.y || b0.y != b1.y || hi - lo >= ZONE_PI2 ? every : vec2(-1.0, 4.0);
				// on this side of the radial direction the turns of a whole round are the plane's 0..pi, on the other -pi..0
				float n = ZONE_PI2 * floor(lo / ZONE_PI2);
				for (int m = 0; m < 2 && az.y > 0.0; m++) {
					vec2 near_ = clamp(vec2(lo, hi) - n, vec2(0.0), vec2(GEO_PI)), far_ = clamp(ZONE_PI2 + n - vec2(hi, lo), vec2(0.0), vec2(GEO_PI));
					if (hi - n >= 0.0 && lo - n <= GEO_PI) az.x = max(az.x, zone_round(near_.x, near_.y, th, q));
					if (lo - n <= ZONE_PI2 && hi - n >= GEO_PI) az.y = min(az.y, GEO_PI - zone_round(far_.x, far_.y, th, q));
					n += ZONE_PI2;
				}
				if (az.x >= 0.0 || az.y <= GEO_PI) {
					u.on |= 1u << k;
					u.az = vec2(max(u.az.x, az.x), min(u.az.y, az.y));
				}
			}
			a0 = b0;
			a1 = b1;
			at = bt;
		}
	}
	if (z0.first == 0 || z0.first == 4) {
		// on the eye's own straight piece: the cone round the centre
		float far = length(vec2(along - eye.x, side)), cen = geo_atan2(side, along - eye.x);
		if (abs(z0.side * zone_h() - w) <= reach) {
			float h = geo_sin(0.5 * (geo_asin(min(reach / far, 1.0)) + 1e-4)), az = far <= reach ? GEO_PI : zone_round(chi0, chi1, cen, h * h);
			if (az >= 0.0) {
				u.on |= 1u << z0.first;
				u.az.x = max(u.az.x, az);
			}
		}
	}
	// and in no plane that passes the body
	if (side > reach) {
		float r = geo_asin(reach / side);
		u.az = vec2(min(u.az.x, r), max(u.az.y, GEO_PI - r));
	}
	return u;
}

// The spans of an eye: ZONE_BINS equal ones of 0..pi, then half as many twice as wide and so on, ZONE_LEVELS times.
const uint ZONE_BINS = 512u;
const uint ZONE_LEVELS = 7u;
const uint ZONE_SPANS = 2u * ZONE_BINS;    // room for them all

// Those the rays within rad of chi are in, from .x to .y, of the bin .z radians wide; a few of a fitting width. at: the
// place of their width's first
vec3 zone_bins(float chi, float rad, out uint at) {
	float level = clamp(ceil(log2(2.0 * rad * float(ZONE_BINS) / (3.0 * GEO_PI))), 0.0, float(ZONE_LEVELS - 1u));
	uint n = ZONE_BINS >> uint(level);
	at = ZONE_SPANS - 2u * n;
	float bin = GEO_PI / float(n);
	return vec3(floor(max(chi - rad, 0.0) / bin), min(floor((chi + rad) / bin), float(n - 1u)), bin);
}
