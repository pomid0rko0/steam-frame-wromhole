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
//
// A texel is wider than a ray. Far from the gaze it spans several pixels, and a body's far images are
// rings thinner than that: one ray a texel would break them into dashes that crawl as the head turns.
// So the search asks what share of the texel's rays meet the body. They lie side by side in the plane
// (ZoneFoot), and those that meet a body are the ones between its two edges (zone_band). Which ones, not
// only how many: two rings side by side in a texel leave nothing of what is behind them.

const float ZONE_PI2 = 6.28318530717959;
const int ZONE_TRIES = 64;        // blocks of copies of a wide body tried there (1 or 2 on average)
const int ZONE_COPIES = 40;       // copies tried on the cylinder at most (one as a rule: zone_first)
const int ZONE_APART = 8;         // copies in one texel told apart
const float ZONE_SMALL = 0.6;     // rad: a body that spans less of the throat has edges to take straight, and one
const float ZONE_WIDE = 1.2;      // that spans more than this none (zone_wide)
const int ZONE_STEPS = 96;        // steps to a body on a copy of the cylinder or on a fillet (1 or 2 on average)
const float ZONE_TOL = 1e-5;      // m: a point this near a body's surface is on it, and
const float ZONE_ULPS = 6e-7;     // the last digits of its place on the way, by which it can step no nearer
const uint ZONE_ANY = 31u;        // every piece of a way (zone_may)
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
	vec2 along;        // unrolled (rho0 psi, l): the way there, unit, and square to it, toward a greater turn
	vec2 across;
	float ds;          // and what one turn more adds along it and across, and one over that
	float gap;
	float igap;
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
	z.at1 = z.at2 = z.at3 = z.at4 = z.along = z.across = vec2(0.0);
	z.ds = z.gap = z.igap = 0.0;
	if (!in_) return z;
	vec2 S = le >= L || may >> 4 != 0u ? z.g.f0 * (2.0 * z.g.xL) + geo_G_whole(sigma) : vec2(0.0);
	if (may >> 2 != 0u) z.cyl = geo_exit_cyl(b, sigma);
	if ((may & 4u) != 0u) {
		// (its slope along the cylinder: dl2, or the other way where the eye is on it)
		z.along = vec2(g_prof.x * z.cyl.x, le <= Lc && !inward ? z.side : -z.side) / max(z.cyl.y, GEO_TINY20);
		z.across = vec2(abs(z.along.y), z.along.y < 0.0 ? z.along.x : -z.along.x);
		z.ds = ZONE_PI2 * g_prof.x * z.along.x;
		z.gap = max(ZONE_PI2 * g_prof.x * z.across.x, GEO_TINY20);
		z.igap = 1.0 / z.gap;
	}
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
void zone_leg_point(ZonePath z, int k, float x, out vec3 p, out vec3 dp, out vec2 way, out vec2 se) {
	float go = k == 1 ? -1.0 : 1.0, sd = k == 1 ? z.side : z.away;
	float R = g_prof.y;
	vec2 pl;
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
// The slab along a cube's normal only cuts one as wide as the throat's bends: programs for small bodies alone
// (ZONE_FAST: zone_small) have the other three.
#ifdef ZONE_FAST
#define ZONE_SLABS vec3
#define ZONE_SLABM mat3
#define ZONE_OF(v) (v).xyz
#else
#define ZONE_SLABS vec4
#define ZONE_SLABM mat3x4
#define ZONE_OF(v) (v)
#endif
float zone_most(vec3 v) { return max(v.x, max(v.y, v.z)); }
float zone_most(vec4 v) { return max(max(v.x, v.y), max(v.z, v.w)); }
float zone_least(vec3 v) { return min(v.x, min(v.y, v.z)); }
float zone_least(vec4 v) { return min(min(v.x, v.y), min(v.z, v.w)); }

// A body as a ray's plane has it: a ball's centre there and how far it is off the plane; a cube's
// four slabs, |slab p - offset| < size.
struct ZoneBody {
	vec3 c;
	float off;
	ZONE_SLABM slab;
	ZONE_SLABS offset;
	float size;
	float reach;       // zone_reach
	bool cube;
	vec4 C;            // and in the space: the centre, the cube's axes and the normal there, and the ray's plane
	mat4 E;
	vec3 en;
	vec3 t;
};

// E3, N: the cube's axis -E1 x E2 x N and the space's normal at C. The slabs are left to zone_slabs: most bodies
// a ray is asked about are known to be out of its way before.
ZoneBody zone_body(bool cube, vec4 C, vec4 E1, vec4 E2, vec4 E3, vec4 N, float size, float reach, vec3 en, vec3 t) {
	ZoneBody q;
	q.reach = reach;
	q.cube = cube;
	q.size = size;
	q.c = vec3(dot(C.xyz, en), dot(C.xyz, t), C.w);
	q.off = dot(C.xyz, cross(en, t));
	q.slab = ZONE_SLABM(0.0);
	q.offset = ZONE_SLABS(0.0);
	q.C = C;
	q.E = mat4(E1, E2, E3, N);
	q.en = en;
	q.t = t;
	return q;
}

void zone_slabs(inout ZoneBody q) {
	if (!q.cube) return;
	q.slab = ZONE_SLABM(ZONE_OF(vec4(q.en, 0.0) * q.E), ZONE_OF(vec4(q.t, 0.0) * q.E), ZONE_OF(vec4(0.0, 0.0, 0.0, 1.0) * q.E));
	q.offset = ZONE_OF(q.C * q.E);
}

#ifndef ZONE_FAST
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

#endif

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

// Half the spread of a texel's rays: in the angle they leave the eye at, in the turn where the cylinder
// starts, in the angle they go along it at, and in the turn where they leave the zone.
struct ZoneFoot {
	float a;
	float psi2;
	float cyl;
	float past;
	float wind;        // how far the middle one is from the ray that winds round the throat for ever (zone_winding); 0: far
};

// The bundle round the ray z, half a wide, whose neighbours' turns (at the cylinder and out of the zone)
// are off its own by off
ZoneFoot zone_foot(ZonePath z, float a, vec2 off) {
	// the sine of the way's angle along the cylinder is the impact over rho0
	float along = z.first == 2 ? a : min(a * z.eye.x * abs(z.dir.x) * z.cyl.y / g_prof.x, 1e6);
	return ZoneFoot(a, 0.5 * abs(off.x), along, 0.5 * abs(off.y), 0.0);
}

// The angle off the eye's radial of the rays that wind round the throat for ever: between those that go
// through it and those that turn back, or, from the cylinder, those that leave it by either end
float zone_limit(float el, vec3 eye) {
	return abs(el) <= g_prof.z ? 0.5 * GEO_PI : GEO_PI - geo_asin(min(g_prof2.z / eye.x, 1.0));
}

// The ray at the angle a from an eye next to them, and the spread there of those within f.a of it (and no
// farther than limit, zone_limit's): by what runs away, the logarithm of how near their impacts are to
// the limit's, and the angle they go along the throat at
ZonePath zone_winding(float el, vec3 eye, float a, float limit, inout ZoneFoot f) {
	vec2 sc = geo_sincos(a), s1 = geo_sincos(a < limit ? a - f.a : max(a - f.a, limit)), s2 = geo_sincos(a < limit ? min(a + f.a, limit) : a + f.a), to;
	float b, gap, sigma, b1, gap1;
	geo_impact(eye, sc.y, sc.x, b, gap, sigma);
	geo_impact(eye, s1.y, s1.x, b1, gap1, to.x);
	geo_impact(eye, s2.y, s2.x, b1, gap1, to.y);
	ZonePath z = zone_path(el, eye, abs(el) < g_prof.w || (sc.y < 0.0 && b < g_prof2.x), sc.y, sc.x, b, gap, sigma, ZONE_ANY);
	// an end at the limit itself: a tenth of the middle's way from it
	bool past = sigma < g_prof2.y;
	vec2 off = max((to - g_prof2.y) * (past ? -1.0 : 1.0), vec2(0.1 * abs(sigma - g_prof2.y)));
	vec2 ends = g_prof2.y + (past ? -off : off);
	vec2 ul = max(ends, vec2(g_prof2.y)), Dw = sqrt(ul) + sqrt(max(ul - ends, vec2(0.0)));
	float leg = abs(z.g.f0.x * log(Dw.x / Dw.y));
	if (z.first == 2) f.cyl = f.a;
	else {
		vec2 k = sqrt(max(-2.0 * g_prof.y * ends * (g_prof.x + b), vec2(0.0))) / g_prof.x;
		f.cyl = 0.5 * abs(k.x - k.y);
	}
	f.psi2 = z.first < 2 ? leg : 0.0;
	f.past = f.psi2 + leg + (z.passes ? z.m2 * f.cyl * z.cyl.y * z.cyl.y / g_prof.x : 0.0);
	f.wind = g_prof2.y > 0.0 || z.first > 2 ? 0.0 : max(abs(a - limit), f.a);
	return z;
}

// Where a texel's rays meet a body: the way there from the eye, m (sky: farther than any), the piece, which of
// the rays meet it, a bit each of 32 from the least impact to the greatest, half their spread there, m; and of the one
// that is gone by, the point, the way along it and across the rays there (unit, zone_across), in the ray's plane.
struct ZoneHit {
	float len;
	int on;
	uint rays;
	float half_;
	vec3 p;
	vec3 dp;
	vec3 e;
};

// How the turn a ray makes on a leg between two places changes with its impact: as the turn itself, which is
// all but in proportion to it, and as geo_leg's 2 ln(s + e) between the roots of u and u - sigma there
float zone_leg_part(vec2 se) {
	return 1.0 / max(se.y * (se.x + se.y), GEO_TINY20);
}

// Half the spread in the turn of the bundle on leg k where its middle ray has turned by psi and has the roots se
float zone_leg_spread(ZonePath z, ZoneFoot f, int k, float psi, vec2 se) {
	float b = z.g.b, db = f.a * z.eye.x * abs(z.dir.x);
	float same = db * (1.0 / max(b, GEO_TINY20) - 0.5 / (g_prof.x + b)), root = db / (2.0 * g_prof.y) * z.g.f0.x;
	vec2 edge = vec2(0.70710678, sqrt(max(0.5 - z.g.sigma, 0.0)));
	if (k == 3) {
		// from the way out of the zone back
		float rest = same * (z.at4.x - psi) + root * max(zone_leg_part(se) - zone_leg_part(edge), 0.0);
		return z.first < 2 && !z.passes ? f.past + rest : max(f.past - rest, 0.0);
	}
	float ew = z.g.Dw * exp(z.eye.y), q = z.g.sigma / ew;
	vec2 from = z.first == 1 ? 0.5 * vec2(ew + q, ew - q) : edge;
	float before = z.first == 1 ? 0.0 : db * (1.0 / sqrt(max((g_prof2.x - b) * (g_prof2.x + b), GEO_TINY20))
			- 1.0 / sqrt(max((z.eye.x - b) * (z.eye.x + b), GEO_TINY20)));
	return before + same * (psi - z.at1.x) + root * max(zone_leg_part(se) - zone_leg_part(from), 0.0);
}

// Square to a ray's way dp (unit) at the angle whose cosine and sine are sc.yx, in the space, toward a
// greater turn
vec3 zone_across(vec3 dp, vec2 sc) {
	vec3 t = vec3(-sc.x, sc.y, 0.0);
	float turn = dot(dp, t);
	vec3 rest = dp - turn * t;
	float k = length(rest);
	return k > 1e-6 ? k * t - turn / k * rest : vec3(sc.yx, 0.0);
}

// The rays beside the one through p along dp that meet the body, by how far they pass to its side along
// e (dp and e unit, square to each other): from x to y, none where x > y. Taken straight, right near p.
vec2 zone_band(ZoneBody q, vec3 p, vec3 dp, vec3 e) {
	if (!q.cube) {
		vec3 d = q.c - p;
		float de = dot(d, e), dd = dot(d, dp);
		float h2 = q.size * q.size - q.off * q.off - max(dot(d, d) - de * de - dd * dd, 0.0);
		return h2 > 0.0 ? de + sqrt(h2) * vec2(-1.0, 1.0) : vec2(1e9, -1e9);
	}
	// two slabs at a time: the ray and the box apart along the axis across both
	ZONE_SLABS v = q.slab * p - q.offset, vd = q.slab * dp, ve = q.slab * e;
	vec3 r = vd.yzx * ve.xyz - vd.xyz * ve.yzx, g = vd.yzx * v.xyz - vd.xyz * v.yzx;
	vec3 w = q.size * (abs(vd.yzx) + abs(vd.xyz));
	g = mix(g, -g, lessThan(r, vec3(0.0)));
	r = max(abs(r), vec3(GEO_TINY20));
	vec3 lo = (-w - g) / r, hi = (w - g) / r;
	vec2 band = vec2(max(lo.x, max(lo.y, lo.z)), min(hi.x, min(hi.y, hi.z)));
#ifndef ZONE_FAST
	if (abs(q.c.z) + 2.0 * q.size > g_prof.z || 2.0 * q.size > g_prof2.z) {
		// Not of a small box wholly along the cylinder: the space bends away from the box's own three
		// axes by less than its size there. Else the slab along its normal cuts it too.
		r = vd.w * ve.xyz - vd.xyz * ve.w;
		g = vd.w * v.xyz - vd.xyz * v.w;
		w = q.size * (abs(vd.w) + abs(vd.xyz));
		g = mix(g, -g, lessThan(r, vec3(0.0)));
		r = max(abs(r), vec3(GEO_TINY20));
		lo = (-w - g) / r;
		hi = (w - g) / r;
		band = vec2(max(band.x, max(lo.x, max(lo.y, lo.z))), min(band.y, min(hi.x, min(hi.y, hi.z))));
	}
#endif
	return band;
}

// How far on along dp the ray side beside goes in: from p, taken straight
float zone_in(ZoneBody q, vec3 p, vec3 dp, vec3 e, float side) {
	if (!q.cube) {
		vec3 d = q.c - p - side * e;
		float dd = dot(d, dp);
		return dd - sqrt(max(q.size * q.size - q.off * q.off - max(dot(d, d) - dd * dd, 0.0), 0.0));
	}
	ZONE_SLABS v = q.slab * (p + side * e) - q.offset, vd = q.slab * dp;
	v = mix(v, -v, lessThan(vd, ZONE_SLABS(0.0)));
	return zone_most((-q.size - v) / max(abs(vd), ZONE_SLABS(1e-6)));
}

// as large a share of the texel's rays, elsewhere for each body
uint zone_share(ZoneBody q, float share) {
	uint k = uint(round(32.0 * clamp(share, 0.0, 1.0))), at = uint(abs(q.c.z) * 100.0) & 31u, bits = k >= 32u ? ~0u : (1u << k) - 1u;
	return (bits << at) | (at == 0u ? 0u : bits >> (32u - at));
}

// which of the texel's rays a band takes, itself in halves of their spread
uint zone_bits(vec2 band) {
	vec2 at = clamp(round((band + 1.0) * 16.0), 0.0, 32.0);
	uint n = uint(max(at.y - at.x, 0.0));
	return n >= 32u ? ~0u : ((1u << n) - 1u) << uint(at.x);
}

// The ray of a band to go by where the middle one is not in it: a little in from its nearer edge
float zone_beside(vec2 band) {
	float in_ = 0.1 * (band.y - band.x);
	return band.x + band.y > 0.0 ? band.x + in_ : band.y - in_;
}

// the straight pieces: from p along dp (unit) within far metres, in closed form. (Here and on the other pieces: a ray
// that starts one in the body went into it on the last one, or the eye is in it, and does not see it from within.)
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
		ZONE_SLABS v = q.slab * p - q.offset, dv = q.slab * vec3(dp, 0.0);
		dv = mix(dv, ZONE_SLABS(GEO_TINY20), lessThan(abs(dv), ZONE_SLABS(GEO_TINY20)));
		ZONE_SLABS a = (-q.size - v) / dv, c = (q.size - v) / dv;
		t0 = zone_most(min(a, c));
		t1 = zone_least(max(a, c));
	}
	if (t0 > t1 || t1 <= 0.0 || t0 > far || t0 <= (from_eye ? 0.0 : -1e-4)) return false;
	t0 = max(t0, 0.0);
	return true;
}

// ---- the cylinder
// Unrolled into (rho0 psi, l) it is flat: the rays are straight lines, and the body's copies one shape
// moved by 2 pi rho0. Seen across the rays they stand evenly, so the first one a ray meets is found at
// once, however many turns it makes before, and so is the share of the texel's rays that meet any: near
// the limit, where many copies fit into a texel, it is how densely they stand.
struct ZoneRow {
	vec2 along;        // the rays' way there, unit, and square to it, toward a greater turn
	vec2 across;
	float psi_c;
	float s0;          // copy 0's centre from where the cylinder starts, along and across; what a turn adds
	float ds;
	float o0;
	float gap;
	float around;      // no point of the body farther from its centre
	vec2 half_;        // half the spread of the texel's rays at copy 0, and what a turn adds
	bool eye;          // the eye is on the cylinder
};

// The copies of the body centred at c in the plane, as a ray sees them
ZoneRow zone_row(ZonePath z, vec3 c, float psi_c) {
	float rho = g_prof.x;
	ZoneRow r;
	r.along = z.along;
	r.across = z.across;
	vec2 from = vec2(rho * (psi_c - z.at2.x), c.z - z.l2);
	r.psi_c = psi_c;
	r.s0 = dot(from, r.along);
	r.o0 = dot(from, r.across);
	r.ds = z.ds;
	r.gap = z.gap;
	r.around = 0.0;
	r.half_ = vec2(0.0);
	r.eye = false;
	return r;
}

// The point at at from the centre, unrolled: in the plane, and along and across the rays there
void zone_unrolled(ZoneRow r, float l, vec2 at, out vec3 p, out vec3 dp, out vec3 e) {
	vec2 sc = geo_sincos(r.psi_c + at.x / g_prof.x);
	vec3 t = vec3(-sc.x, sc.y, 0.0), up = vec3(0.0, 0.0, 1.0);
	p = vec3(g_prof.x * sc.yx, l + at.y);
	dp = r.along.x * t + r.along.y * up;
	e = r.across.x * t + r.across.y * up;
}

#ifndef ZONE_FAST
// The body's edges seen across the rays, from its centre. The cylinder cuts a ball nearly in an ellipse:
// as long along the throat as the cut is wide in space, longer round it by the arc over the chord. A cube
// is taken straight at its centre, then at the corners that gives, where they are right.
vec2 zone_edges(ZoneRow r, ZoneBody q) {
	if (!q.cube) {
		float A = length(q.c.xy), d = g_prof.x - A;
		float h2 = q.size * q.size - q.off * q.off - d * d;
		if (h2 <= 0.0) return vec2(1.0, -1.0);
		float round_ = g_prof.x * geo_acos(max(1.0 - h2 / (2.0 * g_prof.x * A), -1.0)) * r.across.x;
		return sqrt(round_ * round_ + h2 * r.across.y * r.across.y) * vec2(-1.0, 1.0);
	}
	vec3 p, dp, e;
	zone_unrolled(r, q.c.z, vec2(0.0), p, dp, e);
	vec2 band = zone_band(q, p, dp, e);
	if (band.x >= band.y) return band;
	for (int i = 0; i < 2; i++) {
		vec2 at = band[i] * r.across;
		zone_unrolled(r, q.c.z, at, p, dp, e);
		at += zone_in(q, p, dp, e, 0.0) * r.along;
		zone_unrolled(r, q.c.z, at, p, dp, e);
		band[i] += zone_band(q, p, dp, e)[i];
	}
	return band;
}

#endif

float zone_half(ZoneRow r, float n) {
	return max(r.half_.x + n * r.half_.y, 1e-7);
}

// Copy n's band in halves of the spread there. The rays part as they go, so the copies draw together
// toward the ray that only goes round, which none of them ever leaves behind.
vec2 zone_copy_band(ZoneRow r, vec2 band, float n) {
	return (band + r.o0 + n * r.gap) / zone_half(r, n);
}

#ifndef ZONE_FAST
// Copy n, by the ray side off the middle one: the way in, by steps no longer than it is away
bool zone_copy(ZonePath z, ZoneBody q, ZoneRow r, float n, float side, inout ZoneHit h) {
	float s0 = r.s0 + n * r.ds, a = r.o0 + n * r.gap - side;
	// s from the foot of the perpendicular from the centre
	float s = -sqrt(max(r.around * r.around - a * a, 0.0)), end = min(-s, z.m2 * z.cyl.y - s0);
	bool cut = s <= -s0;
	s = max(s, -s0);
	for (int i = 0; i < ZONE_STEPS && s <= end; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		vec3 p, dp, e;
		zone_unrolled(r, q.c.z, s * r.along - a * r.across, p, dp, e);
		float step = zone_step(q, p, dp, r.along.x * r.along.x / g_prof.x, 0.0, ZONE_TOL + ZONE_ULPS * g_prof.x);
		if (step == 0.0) {
			if (i == 0 && cut) return false;
			float half_ = zone_half(r, n);
			h = ZoneHit(z.at2.y + s0 + s, 2, zone_bits((zone_band(q, p, dp, e) + side) / half_), half_, p, dp, e);
			return true;
		}
		s += step;
	}
	return false;
}

#endif

// The copies from n0 to n1 whose edges come within near.x (and near.y more a turn) of the middle ray
vec2 zone_near(ZoneRow r, vec2 band, vec2 near, float n0, float n1) {
	float more = r.gap - near.y, off = (near.x - band.x - r.o0) / more;
	return vec2(max(max(n0, ceil((-near.x - band.y - r.o0) / (r.gap + near.y))), more < 0.0 ? ceil(off) : n0),
			more > 0.0 ? min(n1, floor(off)) : n1);
}

#ifndef ZONE_FAST
// The first of the copies near a ray meets: the very first as a rule. Where they stand close and the
// edges are only known to be somewhere, a few of them, then between the last missed and the first met.
bool zone_first(ZonePath z, ZoneBody q, ZoneRow r, vec2 band, vec2 near, bool beside, inout ZoneHit h) {
	float missed = near.x - 1.0, last = near.y, met = last + 1.0;
	float stride = max(floor((last - missed) / 16.0), 1.0);
	for (int c = 0; c < ZONE_COPIES; c++) {
		float n = met <= last ? floor(0.5 * (missed + met)) : (c == 0 ? missed + 1.0 : min(missed + stride, last));
		if (n <= missed) break;
		vec2 b = band + r.o0 + n * r.gap;
		if (zone_copy(z, q, r, n, beside && (b.x > 0.0 || b.y < 0.0) ? zone_beside(b) : 0.0, h)) met = n;
		else missed = n;
	}
	return met <= last;
}

// A body that takes more of the throat's girth than that, where the throat is hardly wider than it: no two edges,
// and its copies run into one another. By the middle ray alone.
bool zone_wide(ZonePath z, ZoneBody q, float A, float q2, float psi_c, float dmax, bool eye, inout ZoneHit h) {
	// the copies whose window (the ray goes along l by lam dmax across it) reaches into the slab
	// (l within hw of the centre's), a run of whole numbers (l moves by 2 pi lam a copy)
	float c2 = q2 - (g_prof.x - A) * (g_prof.x - A);
	if (!z.passes || z.m2 <= 0.0 || c2 <= 0.0 || !(z.cyl.x > 0.0)) return false;
	float hw = sqrt(c2);
	float ya = (q.c.z - z.l2) * z.dl2;
	vec2 sl = vec2(max(ya - hw, 0.0), min(ya + hw, z.m2));
	if (sl.x > sl.y) return false;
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
				// (nor where a body all round the throat is but the copy before going on)
				in_ = block > 1.0 || j > 0 || x != x0 && !(dmax > 3.14 && x == -dmax);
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
			vec2 sc = geo_sincos(z.at2.x + y * z.cyl.x);
			vec3 t = vec3(-sc.x, sc.y, 0.0), dp = vec3(g_prof.x * z.cyl.x * t.xy, z.dl2) / z.cyl.y;
			h = ZoneHit(len, 2, ~0u, 1e-7, vec3(g_prof.x * sc.yx, z.l2 + z.dl2 * y), dp, zone_across(dp, sc));
			return true;
		}
	}
	return false;
}

bool zone_cylinder(ZonePath z, ZoneBody q, ZoneFoot f, float A, float q2, float psi_c, float dmax, bool eye, inout ZoneHit h) {
	ZoneHit g = h;
	bool wide = dmax > ZONE_SMALL;       // its edges tell shares, not whether a ray meets it
	bool middle = wide && zone_wide(z, q, A, q2, psi_c, dmax, eye, g);
	if (dmax > ZONE_WIDE) {
		if (middle) h = g;
		return middle;
	}
	float rho = g_prof.x;
	float n0 = ceil((z.at2.x - psi_c - dmax) / ZONE_PI2), n1 = floor((z.at3.x - psi_c + dmax) / ZONE_PI2);
	if (n0 > n1) return false;
	ZoneRow r = zone_row(z, q.c, psi_c);
	r.around = max(rho * dmax, zone_reach(q.cube, q.size));
	r.half_ = vec2(rho * r.across.x * f.psi2 + f.cyl * r.s0, f.cyl * r.ds);
	r.eye = eye;
	// none behind where the ray starts there
	n0 = max(n0, ceil(-(r.s0 + r.around) / max(r.ds, GEO_TINY20)));
	vec2 band = zone_edges(r, q);
	if (band.x >= band.y && !wide) return false;
	// the middle ray, else another of the texel's
	vec2 near = zone_near(r, band, r.half_, n0, n1);
	if (!wide) middle = zone_first(z, q, r, band, zone_near(r, band, vec2(0.1 * q.size * dmax * dmax, 0.0), n0, n1), false, g);
	if (!middle && (f.a == 0.0 || !zone_first(z, q, r, band, near, true, g))) return false;
	if (wide) g.rays = 0u;
	if (g.len >= h.len) return false;
	if (f.a == 0.0) g.rays = ~0u;
	else {
		float n = near.x;
		for (int c = 0; c < ZONE_APART && n <= near.y && g.rays != ~0u; c++, n += 1.0) g.rays |= zone_bits(zone_copy_band(r, band, n));
		if (n <= near.y && g.rays != ~0u) {
			// the rest: from edge to edge where they overlap, else as large a share, elsewhere for each body
			vec2 a = zone_copy_band(r, band, n), b = zone_copy_band(r, band, n + 1.0), last = zone_copy_band(r, band, near.y);
			uint rest = zone_bits(vec2(min(a.x, last.x), max(a.y, last.y)));
			float share = (a.y - a.x) / max(abs(b.x - a.x), GEO_TINY20);
			if (share < 1.0) {
				rest &= zone_share(q, share);
			}
			g.rays |= rest;
		}
	}
	if (wide && middle && (g.rays & 0x18000u) == 0u) g.rays = ~0u;
	if (g.rays == 0u) return false;
	h = g;
	return true;
}

#endif

// ---------------------------------------------------------------- a body small beside the throat's bends
// Near such a body (zone_small) a ray bends little, so where it comes nearest to it is found from the place it
// passes the body's own distance from the throat at, and the way in from there, each worked out again at the
// place that gives: no steps along the way, and the table is read once for a body.
// A place on a fillet is X here: GeoLeg's x, below nought on the way in to its start, above it on the way out.

// ZONE_PROBE's rays, a few a tile, also tell which bodies come within so many texels' spread of them (zone_close)
#ifdef ZONE_PROBE
const float ZONE_LOOSE = 8.0;
int zone_close;                   // 0 none, 1 behind what the ray has met already, 2
#define ZONE_CLOSE(behind) zone_close = max(zone_close, (behind) ? 1 : 2)
#else
const float ZONE_LOOSE = 1.0;
#define ZONE_CLOSE(behind)
#endif
const float ZONE_BEND = 0.6;      // of the fillets' radius: the farthest a small body reaches,
const float ZONE_SPAN = 0.3;      // and rad of the throat: the most it spans each way

bool zone_small(float reach, float dmax) {
	return dmax <= ZONE_SPAN && reach <= ZONE_BEND * min(g_prof.y, g_prof2.z);
}

struct ZoneAt {
	vec3 p;            // the point, its rate along the way (unit), and square to that toward a greater turn (zone_across)
	vec3 dp;
	vec3 e;
	float speed;       // metres a unit of X
	float turn;        // radians a metre
	vec2 se;
};

// (turn, length) from X0 to X1 on a leg: three nodes of Gauss's
vec2 zone_leg_between(GeoLeg g, float X0, float X1) {
	float h = 0.5 * (X1 - X0), m = 0.5 * (X0 + X1);
	vec3 ew = g.Dw * exp(abs(m + h * vec3(-0.774596669, 0.0, 0.774596669)));
	vec3 s = 0.5 * (ew + g.sigma / ew), u = min(s * s, vec3(0.5)), r = g_prof.x + 2.0 * g_prof.y * u;
	vec3 c = vec3(0.555555556, 0.888888889, 0.555555556) * sqrt(0.5 * g_prof.y) * inversesqrt((1.0 - u) * (r + g.b));
	return 2.0 * h * vec2(g.b * dot(c, 1.0 / r), dot(c, r));
}

// (turn from a leg's start to x). From the nearer end of the leg, by a few nodes: near its start a ray turns evenly
// in x however long it winds, and the table read for every body took most of ZONE_TILES' time on the headset.
float zone_leg_turn(ZonePath z, float x) {
	return x < z.g.xL - 2.0 ? zone_leg_between(z.g, 0.0, x).x : z.at4.x - z.at3.x - zone_leg_between(z.g, x, z.g.xL).x;
}

// Next to the rays that wind for ever one goes round within reach of a body by the throat's end again and again.
// How far it turns there: the nearest copy to where it passes the body's own distance from the throat is the only one
// if that is less than half a turn (ZONE_LINGER).
const float ZONE_LINGER = 2.9;
vec2 zone_within(ZonePath z, float A, float w, float reach) {
	float th = geo_atan2(w - (g_prof.z - g_prof.y * geo_sin(g_prof2.w)), g_prof2.x - A), half_ = reach / g_prof.y;
	if (z.g.span <= 0.0 || th + half_ < g_prof2.w) return vec2(1.0, 0.0);
	return vec2(zone_leg_turn(z, zone_leg_theta(z.g, max(th - half_, g_prof2.w))), zone_leg_turn(z, zone_leg_theta(z.g, clamp(th + half_, g_prof2.w, 0.5 * GEO_PI))));
}

// The ray at X, where it has turned by psi, on the side sd of l
ZoneAt zone_leg_near(GeoLeg g, float sd, float X, float psi) {
	ZoneAt a;
	float x = abs(X), ex = exp(x), ew = g.Dw * ex, q = g.sigma / ew, x2 = x * x;
	a.se = 0.5 * vec2(ew + q, ew - q);
	float sh = g.Dw * (x < 0.3 ? x * (1.0 + x2 * (0.166666667 + x2 * 0.00833333333)) : 0.5 * (ex - 1.0 / ex));
	if (g.ul == g.sigma) a.se.y = sh;
	else if (g.ul == 0.0) a.se.x = sh;
	float R2 = 2.0 * g_prof.y, u = a.se.x * a.se.x, r = g_prof.x + R2 * u, cu = sqrt(max(1.0 - u, 0.0)), way = X < 0.0 ? -1.0 : 1.0;
	vec2 sc = geo_sincos(psi), F = 2.0 * geo_F(g.b, u);
	vec3 t = vec3(-sc.x, sc.y, 0.0);
	a.p = vec3(r * sc.yx, sd * (g_prof.z + g_prof.y * (2.0 * a.se.x * cu - geo_sin(g_prof2.w))));
	// along the profile and round the throat
	vec3 m = way * vec3(2.0 * a.se.x * sc.yx, sd * (1.0 - 2.0 * u) / cu);
	a.speed = F.y;
	a.turn = F.x / F.y;
	a.dp = (m * (R2 * a.se.y) + t * (r * F.x)) / F.y;
	float c = r * a.turn;
	a.e = normalize(cross(cross(t, m), a.dp));
	if (dot(a.e, t) < 0.0) a.e = -a.e;
	return a;
}

// (turn, length) from the eye to X on fillet k
vec2 zone_leg_way(ZonePath z, int k, float X) {
	vec2 way, se;
	geo_leg_at(z.g, abs(X), way, se);
	return (k == 1 ? z.at2 : z.at3) + (X < 0.0 ? -way : way);
}

#if !defined(ZONE_FAST) || defined(ZONE_LIMIT)
// How many e-folds nearer the limit than the texel's middle ray one is that has turned by more than it: on the
// fillets the turn grows as their number, by legs each, on the cylinder as a power of the nearness
float zone_unwind(float more, float legs, float cyl, float power) {
	float u = more > 0.0 ? min(more / legs, log(1.0 + more / max(cyl, 1e-6)) / power) : more / (legs + cyl * power);
	for (int i = 0; i < 3; i++) {
		float c = cyl * exp(power * u);
		u -= (legs * u + c - cyl - more) / (legs + power * c);
	}
	return u;
}

// A body clear of the throat's end that the ray next to the limit passes on its way out: the texel's rays pass it all
// round, those nearer the limit further on. Each copy takes those that come by at its angle.
bool zone_wound(ZonePath z, inout ZoneBody q, ZoneFoot f, float X, float psi_c, inout ZoneHit h) {
	if (abs(q.off) >= q.size) return false;
	ZoneAt a = zone_leg_near(z.g, z.away, X, psi_c);
	zone_slabs(q);
	vec2 band = zone_band(q, a.p, a.dp, a.e);
	if (band.x >= band.y) return false;
	vec2 way = zone_leg_way(z, 3, X), to = band / max(abs(a.p.x * a.e.y - a.p.y * a.e.x), GEO_TINY20);
	if (way.y >= h.len) return false;
	float d = f.wind, c = max(abs(z.dir.x) + (z.passes ? -d : d), 0.0), power = z.first == 2 ? 1.0 : 0.5 * (c + d) / (c + 0.5 * d);
	float legs = 2.0 * power * z.g.f0.x * (z.first < 2 ? 2.0 : 1.0), cyl = z.passes ? z.m2 * z.cyl.x : 0.0;
	float u = log(d / (d + f.a)), first = way.x + legs * u + cyl * (exp(power * u) - 1.0);
	float n = ceil((first - to.y - psi_c) / ZONE_PI2);
	uint rays = 0u;
	vec2 t = vec2(1.0);
	for (int i = 0; i < 3; i++, n += 1.0) {
		float mid = psi_c + ZONE_PI2 * n - way.x;
		t = vec2(exp(-zone_unwind(mid + to.y, legs, cyl, power)), exp(-zone_unwind(mid + to.x, legs, cyl, power))) - 1.0;
		rays |= zone_bits(t * d / f.a);
	}
	// the rest of them as large a share of the rest of the rays
	rays |= zone_bits(vec2(-1.0, t.x * d / f.a)) & zone_share(q, (to.y - to.x) / ZONE_PI2);
	if (rays == 0u) return false;
	float mid = 0.5 * (band.x + band.y), s = zone_in(q, a.p, a.dp, a.e, mid);
	h = ZoneHit(max(way.y + s, 0.0), 3, z.passes ? bitfieldReverse(rays) : rays, g_prof2.x, a.p + s * a.dp + mid * a.e, a.dp, a.e);
	return true;
}
#endif

bool zone_fillet(ZonePath z, inout ZoneBody q, ZoneFoot f, int k, float A, float reach, float over, float psi_c, bool nearest, inout ZoneHit h) {
	if (z.g.span <= 0.0) return false;
	bool eye = k == z.first;
	float sd = k == 1 ? z.side : z.away;
	float dx = g_prof2.x - A, dw = sd * q.c.z - (g_prof.z - g_prof.y * geo_sin(g_prof2.w));
	float wider = over + max(ZONE_LOOSE * f.a * ((k == 1 ? z.at2.y : z.at4.y) + reach), k == 1 ? 0.0 : g_prof2.x * min(ZONE_LOOSE * f.past, GEO_PI));
	if (abs(sqrt(dx * dx + dw * dw) - g_prof.y) > reach + wider) return false;
	// (short of nought on the way in: which way it goes is in the sign)
	float X0 = k == 1 ? -z.eye.y : (eye ? z.eye.y : 0.0), X1 = k == 1 ? -1e-6 : z.g.xL;
	// it passes the body's place on the profile, or turns back before that
	float X = clamp((k == 1 ? -1.0 : 1.0) * zone_leg_theta(z.g, clamp(geo_atan2(dw, dx), g_prof2.w, 0.5 * GEO_PI)), X0, X1);
	float known = X;
	vec2 way = zone_leg_way(z, k, X);
	float psi = psi_c + (nearest ? ZONE_PI2 * round((way.x - psi_c) / ZONE_PI2) : 0.0);
	// a ray that turns back goes on past its turn
	float lo = k == 3 && !eye && !z.passes ? -z.g.xL : X0, hi = k == 1 && !z.passes ? z.g.xL : X1;
	ZoneAt a;
	float s = 0.0;
	for (int i = 0; i < 4; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		a = zone_leg_near(z.g, sd, X, way.x);
		float far = psi - way.x;
		s = abs(far) < 0.5 ? dot(q.c - a.p, a.dp) : far * a.turn * dot(a.p.xy, a.p.xy);
		if (i == 0) {
			// far off it, by more than the bend on the way there may bring it nearer, or behind what is met already
			vec3 m = q.c - a.p - s * a.dp;
			if (abs(s) < 1.0 && sqrt(dot(m, m) + q.off * q.off) > reach + wider + s * s / min(g_prof.y, g_prof2.z)) return false;
			if (way.y + s - reach >= h.len) {
				ZONE_CLOSE(true);
				return false;
			}
		}
		float to = clamp(X + s / a.speed, lo, hi);
		// (a ball's edges are taken here, a cube's at the way in)
		if (i == 3 || abs(to - X) * a.speed < (q.cube ? 0.03 : 0.04) * reach) break;
		way += zone_leg_between(z.g, X, to);
		X = to;
	}
	float half_ = f.a == 0.0 ? 1e-7 : max(way.y * f.a, min(zone_leg_spread(z, f, k, way.x, a.se), GEO_PI) * abs(a.p.x * a.e.y - a.p.y * a.e.x));
	// how near it comes to the body
	vec3 m = q.c - a.p - s * a.dp;
	float out_ = reach + ZONE_LOOSE * half_ + over;
	if (dot(m, m) + q.off * q.off > 1.05 * out_ * out_ || abs(psi - way.x) > 1.5) return false;
	bool behind = way.y + s - reach >= h.len;
	if (!q.cube) ZONE_CLOSE(behind);
	vec2 band = vec2(0.0);
	float to;
	zone_slabs(q);
	if (q.cube) {
		// the way into a box as much wider as the rays spread, and the bend may be off
		ZONE_SLABS v = q.slab * a.p - q.offset, vd = q.slab * a.dp;
		v = mix(v, -v, lessThan(vd, ZONE_SLABS(0.0)));
		ZONE_SLABS w = 1.0 / max(abs(vd), ZONE_SLABS(1e-6));
#ifdef ZONE_PROBE
		float loose = 1.15 * q.size + ZONE_LOOSE * half_ + over;
		if (zone_most((-loose - v) * w) > zone_least((loose - v) * w)) return false;
		ZONE_CLOSE(behind);
#endif
		float wide = 1.15 * q.size + half_;
		to = zone_most((-wide - v) * w);
		if (to > zone_least((wide - v) * w) || abs(q.off) >= reach) return false;
	} else {
		if (abs(q.off) >= reach) return false;
		band = zone_band(q, a.p, a.dp, a.e);
		if (band.x > band.y) return false;
		to = zone_in(q, a.p, a.dp, a.e, band.x < 0.0 && band.y > 0.0 ? 0.0 : zone_beside(band));
	}
	bool middle = false, corner = false;
	float side = 0.0;
	uint rays = 0u;
	vec2 between = vec2(lo, hi);         // where the way in is, as far as known
	for (int i = 0; i < 12 && (i < 1 || abs(to) > 0.02 * reach); i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		// (along a side of a cube it would go to and fro between two places)
		if (i > 0) between = to > 0.0 ? vec2(X, between.y) : vec2(between.x, X);
		to = clamp(X + to / a.speed, lo, hi);
		if (i > 0 && (i > 3 || to < between.x || to > between.y)) to = 0.5 * (between.x + between.y);
		// (the nodes are few for a long way from where the table was read)
		if (abs(to - known) > 0.4) {
			known = to;
			way = zone_leg_way(z, k, to);
		} else way += zone_leg_between(z.g, X, to);
		X = to;
		a = zone_leg_near(z.g, sd, X, way.x);
		if (q.cube) band = zone_band(q, a.p, a.dp, a.e);
		middle = band.x < 0.0 && band.y > 0.0;
		if (q.cube && !middle && !corner) {
			// past a corner: whether by it or through it is seen where the ray is nearest to the box, bent on its way there
			corner = true;
			ZONE_SLABS v = q.slab * a.p - q.offset, vd = q.slab * a.dp;
			v = mix(v, -v, lessThan(vd, ZONE_SLABS(0.0)));
			ZONE_SLABS w = 1.0 / max(abs(vd), ZONE_SLABS(1e-6));
			float wide = 1.2 * q.size + half_, in_ = zone_most((-wide - v) * w), out_ = zone_least((wide - v) * w);
			if (in_ < out_ && abs(in_ + out_) > 0.1 * reach) {
				to = 0.5 * (in_ + out_);
				continue;
			}
		}
		side = middle ? 0.0 : zone_beside(band);
		if (band.x > band.y) return false;
		to = zone_in(q, a.p, a.dp, a.e, side);
	}
	if (abs(to) > 0.03 * reach) return false;
	rays = f.a == 0.0 ? (middle ? ~0u : 0u) : zone_bits(band / half_);
	X += to / a.speed;
	if (rays == 0u || X < X0 - (eye ? 0.0 : 1e-4 / a.speed) || X > X1 + 1e-4 / a.speed) return false;
	if (way.y + to >= h.len) return false;
	bool turned = X > 0.0 && z.first < 2 && !z.passes;
	h = ZoneHit(way.y + to, k, turned ? bitfieldReverse(rays) : rays, half_, a.p + to * a.dp + side * a.e, a.dp, a.e);
	return true;
}

// On the cylinder: the first of the copies a ray meets is known by its edges, taken straight at its centre, and
// its way in by one more look there.
bool zone_along(ZonePath z, inout ZoneBody q, ZoneFoot f, float A, float over, float psi_c, bool eye, inout ZoneHit h) {
	ZoneRow r = zone_row(z, q.c, psi_c);
	r.around = 1.02 * q.reach + over;      // (and by the arc over its chord more)
	r.half_ = vec2(g_prof.x * r.across.x * f.psi2 + f.cyl * r.s0, f.cyl * r.ds);
	// the copy nearest to the ray's line: the only one it may come near as a rule
	float only = round(-r.o0 * z.igap), wide = r.around + ZONE_LOOSE * zone_half(r, only);
	bool one = z.gap > 2.0 * wide;
	vec2 near = vec2(only);
	if (one) {
		if (abs(r.o0 + only * r.gap) > wide || r.s0 + only * r.ds < -r.around) return false;
	} else {
		// (the further on a copy, the nearer the limit are the rays that meet it: they go round more than the middle
		// one before the throat's end)
		near = zone_near(r, r.around * vec2(-1.0, 1.0), ZONE_LOOSE * r.half_, ceil((-r.around - r.s0) / max(r.ds, GEO_TINY20)), 1e6);
		if (near.x > near.y) return false;
	}
	// or the first that does is behind what is met already
	bool behind = z.at2.y + r.s0 + near.x * r.ds - r.around >= h.len;
#ifndef ZONE_PROBE
	if (abs(q.off) >= q.reach || behind) return false;
#endif
	zone_slabs(q);
	vec3 p, dp, e;
	zone_unrolled(r, q.c.z, vec2(0.0), p, dp, e);
	vec2 band;
#ifdef ZONE_PROBE
	if (q.cube) {
		// (within its box, not only the ball round that)
		q.size += over;
		band = zone_band(q, p, dp, e);
		q.size -= over;
		if (band.x >= band.y) return false;
		band += vec2(-0.1, 0.1) * q.size;
		vec2 to = zone_near(r, band, ZONE_LOOSE * r.half_, near.x, near.y);
		if (to.x > to.y) return false;
	}
	ZONE_CLOSE(behind);
	if (abs(q.off) >= q.reach || behind) return false;
#endif
	if (q.cube) band = zone_band(q, p, dp, e);
	else {
		float d = g_prof.x - A, h2 = q.size * q.size - q.off * q.off - d * d;
		if (h2 <= 0.0) return false;
		float round_ = g_prof.x * geo_acos(max(1.0 - h2 / (2.0 * g_prof.x * A), -1.0)) * r.across.x;
		band = sqrt(round_ * round_ + h2 * r.across.y * r.across.y) * vec2(-1.0, 1.0);
	}
	if (band.x >= band.y) return false;
	// straight edges are off by some of a cube's corners' way round
	float loose = q.cube ? 0.2 * q.size * r.around * r.around / (g_prof.x * g_prof.x) : 0.0;
	vec2 mid = near;
	if (one) {
		vec2 b = band + r.o0 + only * r.gap;
		float half_ = loose + (f.a == 0.0 ? 0.0 : zone_half(r, only));
		if (b.x > half_ || b.y < -half_) return false;
		if (b.x > loose || b.y < -loose) mid.y -= 1.0;
	} else {
		near = zone_near(r, band, f.a == 0.0 ? vec2(loose, 0.0) : r.half_ + vec2(loose, 0.0), near.x, near.y);
		mid = zone_near(r, band, vec2(loose, 0.0), near.x, near.y);
	}
	uint rays = 0u;
	float len = 0.0, side = 0.0, s = 0.0, half_ = 1.0;
	bool met = false;
	for (int c = 0; c < 3; c++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		// the middle ray's first, else another's
		float n = c == 0 && mid.x <= mid.y ? mid.x : near.x + float(mid.x <= mid.y ? c - 1 : c);
		if (n > near.y) break;
		float a = r.o0 + n * r.gap;
		half_ = zone_half(r, n);
		vec2 b = band + a;
		side = b.x < 0.0 && b.y > 0.0 ? 0.0 : zone_beside(b);
		vec2 at = zone_in(q, p, dp, e, side - a) * r.along + (side - a) * r.across;
		// (looked at again where the last look moved it far, and not at all where the straight edges are off by less
		// than a tenth of a texel)
		float to = half_ > 10.0 * loose + 0.004 ? 0.0 : 1.0;
		for (int i = 0; i < 4 && abs(to) > 0.01; i++) {
			vec3 p1, dp1, e1;
			zone_unrolled(r, q.c.z, at, p1, dp1, e1);
			if (q.cube) {
				// its edges there
				b = zone_band(q, p1, dp1, e1) + side;
				if (b.x >= b.y) break;
				side = b.x < 0.0 && b.y > 0.0 ? 0.0 : zone_beside(b);
			}
			float beside = side - (dot(at, r.across) + a);
			to = zone_in(q, p1, dp1, e1, beside);
			at += to * r.along + beside * r.across;
		}
		if (b.x >= b.y || (f.a == 0.0 && side != 0.0)) continue;
		s = r.s0 + n * r.ds + dot(at, r.along);
		if (s < (eye ? 0.0 : -1e-4) || abs(q.c.z + at.y) > g_prof.z + 1e-4) continue;
		rays = f.a == 0.0 ? ~0u : zone_bits(b / half_);
		if (rays == 0u) continue;
		met = true;
		zone_unrolled(r, q.c.z, at, p, dp, e);
		break;
	}
	if (!met || z.at2.y + s >= h.len) return false;
	if (f.a > 0.0 && near.y > near.x) {
		float n = near.x;
		for (int c = 0; c < ZONE_APART && n <= near.y && rays != ~0u; c++, n += 1.0) rays |= zone_bits(zone_copy_band(r, band, n));
		if (n <= near.y && rays != ~0u) {
			vec2 a = zone_copy_band(r, band, n), b = zone_copy_band(r, band, n + 1.0), last = zone_copy_band(r, band, near.y);
			uint rest = zone_bits(vec2(min(a.x, last.x), max(a.y, last.y)));
			float share = (a.y - a.x) / max(abs(b.x - a.x), GEO_TINY20);
			if (share < 1.0) {
				rest &= zone_share(q, share);
			}
			rays |= rest;
		}
	}
	h = ZoneHit(z.at2.y + s, 2, rays, half_, p, dp, e);
	return true;
}

// The first way into the body, along the pieces in turn (those in may, bits): true if nearer than h.len, then h
// is that. A ray that starts in the body does not see it from within.
bool zone_meet(ZonePath z, ZoneBody q, ZoneFoot f, uint may, inout ZoneHit h) {
	float A = length(q.c.xy);
	float reach = q.reach;
	float over = 0.0;
#ifdef ZONE_PROBE
	// (from one plane to the next they part round the axis)
	over = ZONE_LOOSE * f.a * (abs(q.c.y) + reach) / max(abs(z.dir.y), ZONE_LOOSE * f.a);
#endif
	float q2 = (reach + over) * (reach + over) - q.off * q.off;
	if (q2 <= 0.0) return false;
#ifndef ZONE_CYLINDER
	// no way there is shorter than the chord
	vec3 o = q.c - vec3(z.eye.x, 0.0, z.eye.z);
	if (sqrt(dot(o, o) + q.off * q.off) - reach >= h.len) {
		ZONE_CLOSE(true);
		return false;
	}
#endif
	float psi_c = geo_atan2(q.c.y, q.c.x);
	// the angle the bounding ball spans from the axis: sin^2(dmax / 2) = q^2 / (4 r A), r >= r_min
	float dmax = 2.0 * geo_asin(min(sqrt(q2 / max(4.0 * g_prof2.z * A, GEO_TINY20)), 1.0));
#ifdef ZONE_CYLINDER
	// the bodies wholly along the cylinder (foveation.gdshaderinc's tiles)
	return z.passes && z.m2 > 0.0 && zone_along(z, q, f, A, over, psi_c, z.first == 2, h);
#else
	float R = g_prof.y;
	// past the throat they part by its turns too, up to a whole one
	float winds = min(f.past, GEO_PI);
#if defined(ZONE_FAST)
	const bool small = true;
#elif defined(ZONE_STEPPED)
	// (a tile with one such takes the small ones by steps too: with both searches the program has no registers left)
	const bool small = false;
#else
	bool small = zone_small(reach, dmax);
#endif
	for (int k = z.first; k <= 4; k++) {
		if ((may >> k & 1u) == 0u) continue;
		bool eye = k == z.first;
		if (small && k > 0 && k < 4) {
			if (k == 2) {
				if (z.passes && z.m2 > 0.0 && q2 > (g_prof.x - A) * (g_prof.x - A) && zone_along(z, q, f, A, over, psi_c, eye, h)) return true;
			} else {
				float n0 = 0.0, n1 = 0.0;
				bool nearest = true;
#if !defined(ZONE_FAST) || defined(ZONE_LIMIT)
				float w = (k == 1 ? z.side : z.away) * q.c.z;
				if (f.wind > 0.0) {
					float th = geo_atan2(w - (g_prof.z - g_prof.y * geo_sin(g_prof2.w)), g_prof2.x - A);
					// (and that they all pass, rather than turn back by it)
					float s = geo_sin(0.5 * th), X = k == 3 && th - 1.2 * reach / R > g_prof2.w && th < 0.5 * GEO_PI && 4.0 * z.g.sigma < s * s ? zone_leg_theta(z.g, th) : 0.0;
					if (X > 0.0) {
						if (zone_wound(z, q, f, X, psi_c, h)) return true;
						continue;
					}
				} else {
					vec2 in_ = zone_within(z, A, w, reach);
					nearest = in_.y - in_.x < ZONE_LINGER;
					if (!nearest) {
						vec2 psi = k == 1 ? z.at2.x - in_.yx : z.at3.x + in_;
						float wide = dmax + min(f.past, GEO_PI) + 0.1;
						n0 = ceil((max(psi.x, 0.0) - wide - psi_c) / ZONE_PI2);
						n1 = min(floor((psi.y + wide - psi_c) / ZONE_PI2), n0 + 5.0);
					}
				}
#endif
				for (float n = n0; n <= n1; n += 1.0) {
					if (zone_fillet(z, q, f, k, A, reach, over, psi_c + ZONE_PI2 * n, nearest, h)) return true;
				}
			}
			continue;
		}
		// the greater a ray's impact the further round it is, but where it turned back before the throat; and
		// zone_across's way is the other one on the straight way in
		bool turned = k == 0 || (k >= 3 && z.first < 2 && !z.passes);
		zone_slabs(q);
#ifndef ZONE_FAST
		if (k == 1 || k == 3) {
			// the stretch of the leg where the texel's rays come near the bounding ball, in the direction of the way
			float wider = max(f.a * ((k == 1 ? z.at2.y : z.at4.y) + reach), k == 1 ? 0.0 : g_prof2.x * winds);
			vec2 th = zone_slab_theta(A, (k == 1 ? z.side : z.away) * q.c.z, (sqrt(q2) + wider) * (sqrt(q2) + wider));
			if (th.x > th.y || z.g.span <= 0.0) continue;
			vec2 xx = vec2(zone_leg_theta(z.g, th.x), zone_leg_theta(z.g, th.y));
			float go = k == 1 ? -1.0 : 1.0;
			float x = k == 1 ? min(xx.y, z.eye.y) : max(xx.x, eye ? z.eye.y : 0.0), xb = k == 1 ? xx.x : xx.y;
			bool start = x == (k == 1 || eye ? z.eye.y : 0.0);
			float c = z.g.b / g_prof2.x;
			float bend = max((1.0 - c * c) / R, 1.0 / g_prof2.z);
			float turn = 2.0 * geo_F(z.g.b, z.g.ul).x;
			// the middle ray alone: a body as wide as the throat where it is (zone_wide, by its own r there)
			bool one = f.a == 0.0 || q2 > 4.0 * sqrt(A * A + q.off * q.off) * A * pow(sin(0.5 * ZONE_SMALL), 2.0);
			bool middle = one;              // on its own way in
			for (int i = 0; i < ZONE_STEPS && go * (xb - x) > 0.0; i++) {
#ifdef COUNT_STEPS
				count_step();
#endif
				vec3 p, dp;
				vec2 way, se;
				zone_leg_point(z, k, x, p, dp, way, se);
				float speed = length(dp);
				dp /= speed;
				vec2 sc = geo_sincos(way.x);
				vec3 e = zone_across(dp, sc);
				// (no less than on a plane: the space's rays part faster)
				float half_ = one ? 1e-7 : max(way.y * f.a, min(zone_leg_spread(z, f, k, way.x, se), GEO_PI) * abs(p.x * e.y - p.y * e.x));
				ZoneBody near = q;
				if (!middle) near.size += half_;
				float step = zone_step(near, p, dp, bend, 0.0, ZONE_TOL + ZONE_ULPS * speed * max(x, 1.0));
				// the body's angle again no sooner than the turn's rate allows: from here on at most sqrt(2)
				// times (geo_F's 1 - u, a half at the edge) this one outward and the leg's innermost inward
				float window = min(dmax + wider / g_prof2.z, GEO_PI);
				float rel = way.x - psi_c + window;
				float ahead = rel < 0.0 ? -rel : 0.0;
				if (rel >= 0.0) {
					rel -= ZONE_PI2 * floor(rel / ZONE_PI2);
					if (rel > 2.0 * window) ahead = ZONE_PI2 - rel;
				}
				if (step == 0.0 && ahead == 0.0) {
					if (i == 0 && start && (eye || zone_step(q, p, dp, bend, 0.0, ZONE_TOL) == 0.0)) break;
					vec2 band = zone_band(q, p, dp, e);
					uint rays = one ? ~0u : zone_bits(band / half_);
					if (rays != 0u) {
						if (!middle && band.x < 0.0 && band.y > 0.0) {
							middle = true;
							continue;
						}
						float side = middle ? 0.0 : zone_beside(band);
						float on = middle ? 0.0 : zone_in(q, p, dp, e, side);
						if (way.y + on >= h.len) return false;
						h = ZoneHit(way.y + on, k, turned ? bitfieldReverse(rays) : rays, half_, p + on * dp + side * e, dp, e);
						return true;
					}
					// past the corner it only came near
					step = max(q.size, half_);
				}
				// the way per x grows with x (geo_F): outward no faster than at the step's far end
				float dx = step / (k == 1 ? speed : zone_leg_speed(z, min(x + step / speed, xb)));
				if (ahead > 0.0) dx = max(dx, 0.7 * ahead / (k == 1 ? turn : z.g.b * speed / dot(p.xy, p.xy)));
				x += go * dx;
			}
		} else if (k == 2) {
			if (z.passes && z.m2 > 0.0 && q2 > (g_prof.x - A) * (g_prof.x - A)
					&& zone_cylinder(z, q, f, A, q2, psi_c, dmax, eye, h)) return true;
		} else
#endif
		{
			// straight: from the eye, or out of the zone for good
			vec2 p = vec2(z.eye.x, 0.0), dp = z.dir, sc = vec2(0.0, 1.0);
			if (!eye) {
				sc = geo_sincos(z.at4.x);
				float c = z.g.b / g_prof2.x;
				p = g_prof2.x * sc.yx;
				dp = sqrt(max(1.0 - c * c, 0.0)) * sc.yx + c * vec2(-sc.x, sc.y);
			}
			vec3 p3 = vec3(p, (k == 0 ? z.side : z.away) * zone_h()), d3 = vec3(dp, 0.0), e = vec3(-dp.y, dp.x, 0.0);
			// (the slabs are the space's three: a body across the throat may lie within them)
			if (abs(p3.z - q.c.z) >= reach) continue;
			float far = k == 0 ? z.at1.y : 1e9, behind = eye ? 0.0 : z.at4.y;
			float foot = dot(q.c.xy - p, dp);
			if (foot < -reach || foot > far + reach) continue;
			float half_ = max((behind + max(foot, 0.0)) * f.a, 1e-7), side = 0.0, t0;
			if (!eye) {
				// from where they leave the zone apart, on at the angles they leave it at: by its own turn and
				// its impact's, which take from each other where the ray turned back
				float out_ = dot(p, dp), c = f.a * z.eye.x * abs(z.dir.x) / max(out_, GEO_TINY20);
				half_ = max(winds * out_ + max(foot, 0.0) * abs(winds + (turned ? -c : c)), 1e-7);
			}
#ifdef ZONE_PROBE
			vec3 m = q.c - p3 - foot * d3;
			if (sqrt(dot(m, m) + q.off * q.off) > reach + over + ZONE_LOOSE * half_) continue;
			if (q.cube) {
				q.size += over;
				vec2 b = zone_band(q, p3 + foot * d3, d3, e);
				q.size -= over;
				if (b.x >= b.y || b.x > ZONE_LOOSE * half_ || b.y < -ZONE_LOOSE * half_) continue;
			}
			ZONE_CLOSE(behind + foot - reach >= h.len);
			if (abs(q.off) >= reach) return false;
#endif
			vec2 band = zone_band(q, p3 + foot * d3, d3, e);
			uint rays = f.a > 0.0 ? zone_bits(band / half_) : ~0u;
			bool met = zone_straight(q, p3, dp, far, eye, t0);
			if (!met && f.a > 0.0 && rays != 0u) {
				side = zone_beside(band);
				t0 = foot + zone_in(q, p3 + foot * d3, d3, e, side);
				met = t0 > 0.0 && t0 < far;
			}
			if (met && rays != 0u) {
				if (behind + t0 >= h.len) return false;
				h = ZoneHit(behind + t0, k, turned ? bitfieldReverse(rays) : rays, half_, p3 + t0 * d3 + side * e, d3, e);
				return true;
			}
		}
	}
	return false;
#endif
}

// ---------------------------------------------------------------- a bundle of rays and a body
// How far round the axis a body reaches from its centre at r there. A point at r and the turn a from the centre
// C (c = |C_xyz|), in a plane round the axis that passes the centre at beside, is off it by the root of
// d^2 + 2 r (c - c_) + 2 r c_ (1 - cos a), where c_^2 = c^2 - beside^2 and d is the distance along the profile: in the
// plane the body reaches only as far as the root of reach^2 - 2 r (c - c_).
float zone_round(float reach, float r, float c_) { return 2.04 * geo_asin(min(0.5 * reach / sqrt(max(r * c_, GEO_TINY20)), 1.0)); }

// How far the ray z has turned from the start of its fillets where it passes a body's place on the profile, the angle
// th (a ray that turns back before that: where it turns), and how much more, x, and less, y, where the body still
// reaches it, half of the profile's angle away and round it. reach and c_ as zone_round's.
vec3 zone_leg_window(ZonePath z, float th, float half_, float reach, float c_) {
	float at = zone_leg_theta(z.g, clamp(th, g_prof2.w, 0.5 * GEO_PI));
	vec2 x = vec2(zone_leg_theta(z.g, min(th + half_, 0.5 * GEO_PI)), zone_leg_theta(z.g, max(th - half_, g_prof2.w)));
	float turn = zone_leg_turn(z, at), r = g_prof2.x - g_prof.y * geo_cos(max(th - half_, g_prof2.w)), c = min(z.g.b / r, 1.0);
	// a straight way past it (where the space is nearly flat within reach), or as long as it is within reach along the profile
	float past = reach < 0.3 * min(g_prof.y, g_prof2.z) ? 1.1 * reach / (r * max(sqrt((1.0 - c) * (1.0 + c)), 1e-3)) : 1e9, round_ = zone_round(reach, r, c_);
	return vec3(turn, min(zone_leg_turn(z, x.x) - turn + round_, past), min(turn - zone_leg_turn(z, x.y) + round_, past));
}

// On which pieces (bits) a ray between z0 and z1, in a plane round the axis of the eye where the centre C
// (c = |C_xyz|, w) stands at a turn between psi.x and psi.y, and no nearer it than beside, may meet a body within reach
// of it: how far a ray has
// turned where it passes the body's place along the throat only grows with its impact, or only falls. The straight
// approach is left to the caller. gone: not before they have gone round the throat.
bool zone_covers;                  // and if they pass no further apart there than inner: it may be all there is to see
bool zone_fits(vec2 m, vec2 psi, float in_) { return abs(m.x - m.y) + psi.y - psi.x < in_; }
uint zone_may(ZonePath z0, ZonePath z1, float c, float w, float reach, float beside, float inner, vec2 psi, bool gone) {
	zone_covers = false;
	if (z0.first != z1.first || (z0.first < 3 && z0.passes != z1.passes)) return ZONE_ANY;
	uint may = 0u;
	float near_ = max(c - reach, g_prof2.z), far_ = c + reach, c_ = sqrt(max((c - beside) * (c + beside), 0.0));
	reach = sqrt(max(reach * reach - 2.0 * near_ * beside * beside / (c + c_), 0.0));
	// (none before the eye itself)
	float eye = gone ? psi.y + 1e-3 : -zone_round(reach, near_, c_);
#define ZONE_COPY(lo, hi) (psi.x + ZONE_PI2 * ceil((max(lo, eye) - psi.y) / ZONE_PI2) <= hi)
	int first = z0.first;
	// the fillets, inward and outward: on either side of the throat, or one a ray turns back on
	float half_ = 2.0 * geo_asin(min(0.5 * reach / g_prof.y, 1.0));
	vec3 a = vec3(0.0), b = vec3(0.0);
	bool near = false;
	for (int j = 0; j < 2; j++) {
		if (j == 0 ? first > 1 : first > 3) continue;
		if (j == 0 || first > 1 || z0.passes) {
			float th = geo_atan2((j == 0 ? z0.side : z0.away) * w - (g_prof.z - g_prof.y * geo_sin(g_prof2.w)), g_prof2.x - c);
			near = z0.g.span > 0.0 && z1.g.span > 0.0 && th > g_prof2.w - half_ && th < 0.5 * GEO_PI + half_;
			if (near) {
				a = zone_leg_window(z0, th, half_, reach, c_);
				b = zone_leg_window(z1, th, half_, reach, c_);
			}
		}
		if (!near) continue;
		if (j == 0) {
			if (ZONE_COPY(min(z0.at2.x - a.x - a.y, z1.at2.x - b.x - b.y), max(z0.at2.x - a.x + a.z, z1.at2.x - b.x + b.z))) may |= 2u;
			zone_covers = zone_covers || zone_fits(vec2(z0.at2.x - a.x, z1.at2.x - b.x), psi, inner / c);
		} else {
			if (ZONE_COPY(min(z0.at3.x + a.x - a.z, z1.at3.x + b.x - b.z), max(z0.at3.x + a.x + a.y, z1.at3.x + b.x + b.y))) may |= 8u;
			zone_covers = zone_covers || zone_fits(vec2(z0.at3.x + a.x, z1.at3.x + b.x), psi, inner / c);
		}
	}
	// the cylinder: straight lines past copies that stand evenly
	float h2 = reach * reach - (g_prof.x - c) * (g_prof.x - c), y = (w - z0.l2) * z0.dl2;
	if (first < 3 && z0.passes && z0.m2 > 0.0 && h2 > 0.0 && y > -reach && y < z0.m2 + reach) {
		vec2 at = vec2(z0.at2.x + y * z0.cyl.x, z1.at2.x + y * z1.cyl.x);
		float wide = zone_round(sqrt(h2), g_prof.x, c_) * max(z0.cyl.y, z1.cyl.y) + 1e-3;
		if (ZONE_COPY(min(at.x, at.y) - wide, max(at.x, at.y) + wide)) may |= 4u;
		zone_covers = zone_covers || zone_fits(at, psi, inner * min(z0.cyl.y, z1.cyl.y) / g_prof.x);
	}
	// out in the flat world past the zone: from where they come nearest to its edge on (not where the eye is there
	// and they never enter it: their straight way starts at the eye, and is the caller's)
	h2 = reach * reach - (z0.away * zone_h() - w) * (z0.away * zone_h() - w);
	if (first < 4 && h2 > 0.0 && far_ > g_prof2.x) {
		float r1 = far_, r0 = max(near_, g_prof2.x);
		vec2 lo = vec2(1e9, -1e9);
		for (int j = 0; j < 2; j++) {
			float b = j == 0 ? z0.g.b : z1.g.b, from = (j == 0 ? z0.at4.x : z1.at4.x) - geo_acos(min(b / g_prof2.x, 1.0));
			lo = vec2(min(lo.x, from + geo_acos(min(b / r0, 1.0))), max(lo.y, from + geo_acos(min(b / r1, 1.0))));
		}
		float round_ = zone_round(reach, r0, c_);
		if (ZONE_COPY(lo.x - round_, lo.y + round_)) may |= 16u;
	}
	return may;
}

// Whether a hit's ray goes outward there (up along the cylinder), all that is to be kept besides its point to have its
// ways again
bool zone_outward(ZoneHit h) { return h.on == 2 ? h.dp.z > 0.0 : dot(h.dp.xy, h.p.xy) > 0.0; }
void zone_ways(float b, bool outward, inout ZoneHit h) {
	float r = length(h.p.xy), s = min(b / r, 1.0), c = (outward ? 1.0 : -1.0) * sqrt((1.0 - s) * (1.0 + s));
	vec3 n = vec3(h.p.xy / r, 0.0), t = vec3(-n.y, n.x, 0.0), m = n;
	if (h.on == 2) m = vec3(0.0, 0.0, 1.0);
	else if ((h.on & 1) == 1) m = ((g_prof2.x - r) * vec3(0.0, 0.0, h.p.z < 0.0 ? -1.0 : 1.0) + (abs(h.p.z) - g_prof.z + g_prof.y * geo_sin(g_prof2.w)) * n) / g_prof.y;
	h.dp = s * t + c * m;
	h.e = abs(c) * t - (c < 0.0 ? -s : s) * m;
}

// A hit's point (R^4), the space's normal there (geo_normal), the light's way in and square to it across the texel's
// rays (R^4, unit), and l there
void zone_at(ZoneHit h, vec3 en, vec3 t, out vec4 P, out vec4 N, out vec4 arrive, out vec4 across, out float l) {
	float sd = h.p.z < 0.0 ? -1.0 : 1.0, out_ = length(h.p.xy);
	vec2 n = vec2(1.0, 0.0);
	if (h.on == 2) l = h.p.z;
	else if (h.on == 0 || h.on == 4) {
		l = sd * (g_prof.w + max(out_ - g_prof2.x, 0.0));
		n = vec2(0.0, -sd);
	} else {
		l = sd * (g_prof.z + g_prof.y * (2.0 * geo_asin(min(sqrt(max(out_ - g_prof.x, 0.0) / (2.0 * g_prof.y)), 1.0)) - g_prof2.w));
		n = vec2(g_prof2.x - out_, sd * (g_prof.z - g_prof.y * geo_sin(g_prof2.w)) - h.p.z) / g_prof.y;
	}
	P = vec4(h.p.x * en + h.p.y * t, h.p.z);
	N = vec4(n.x / out_ * P.xyz, n.y);
	arrive = vec4(h.dp.x * en + h.dp.y * t, h.dp.z);
	across = vec4(h.e.x * en + h.e.y * t, h.e.z);
}
