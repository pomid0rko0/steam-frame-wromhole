// A ray's way through the curved zone in pieces, for the bodies there (zone_rays.gdshaderinc, zone_near.gdshaderinc) and
// for the floor: which rays of an eye are clear of it all through the zone, by their angle off its outward radial
// direction (docs/geometry.md, «Пол»; foveation.gdshaderinc's ZONE_FLOOR, once a frame). After geo.gdshaderinc.
// A ray keeps to its plane through the throat's centre. Its way runs in pieces, each with |l| monotone
// and in a closed form or by the sweep's table: 0 the straight approach, 1 a fillet inward, 2 the cylinder, 3 a fillet
// outward, 4 straight away. Along it the turn psi grows.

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
const uint ZONE_ANY = 31u;         // all the pieces (bits)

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
	float to1;         // metres to where piece 1 starts
	vec2 at2;          // (psi, len) where each of the others does (zone_at3), 1 and 3 extended back to their x = 0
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
	z.to1 = 0.0;
	z.at2 = z.at4 = vec2(0.0);
	if (!in_) return z;
	vec2 S = le >= L || may >> 4u != 0u ? z.g.f0 * (2.0 * z.g.xL) + geo_G_whole(sigma) : vec2(0.0);
	if (may >> 2u != 0u) z.cyl = geo_exit_cyl(b, sigma);
	if (le >= L) {
		float qR = sqrt(max((Rout - b) * (Rout + b), 0.0));
		float qe = sqrt(max(gap * (eye.x + b), 0.0));
		float dq = (eye.x - Rout) * (eye.x + Rout) / max(qR + qe, GEO_TINY20);
		z.first = 0;
		z.eye.y = z.g.xL;
		z.to1 = dq;
		z.at2 = vec2(geo_atan2(b * dq, b * b + qR * qe), dq) + S;
	} else if (le > Lc) {
		z.eye.y = min(geo_leg_x(z.g, vec2(eye.y, sqrt(gap / (2.0 * g_prof.y)))), z.g.xL);
		vec2 leg, se;
		geo_leg_at(z.g, z.eye.y, leg, se);
		z.first = inward ? 1 : 3;
		if (!inward) z.m2 = 0.0;
		z.at2 = inward ? leg : -leg;
	} else {
		z.first = 2;
		z.l2 = el;
		z.dl2 = inward ? -z.side : z.side;
		z.m2 = inward ? Lc + le : Lc - le;
	}
	z.at4 = z.at2 + z.m2 * z.cyl + S;
	return z;
}

vec2 zone_at3(ZonePath z) { return z.at2 + z.m2 * z.cyl; }

// The ray of an eye (as zone_path has it, en) chi off its outward radial direction
ZonePath zone_way(float el, vec3 eye, vec3 en, float chi) {
	vec2 sc = geo_sincos(chi);
	float ca, sa, b, gap, sigma;
	vec3 tr;
	vec3 t = normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	bool lensed = geo_exit_ray(el, eye, en, vec4((el < 0.0 ? -1.0 : 1.0) * sc.y, sc.x * t), ca, sa, tr, b, gap, sigma);
	return zone_path(el, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
}

// ---------------------------------------------------------------- a span and the floor
// At a place of its way, r from the throat's middle and turned by psi from the eye, a ray is above the floor if
//   sin(psi) t.z > -(lift / r + en.z cos(psi)),
// t its plane's direction across en. So of the rays that differ only by their plane those are clear of the floor all
// through the zone that have t.z between two numbers, whatever the shape: the highest that the right side over sin(psi)
// comes where sin(psi) > 0, and the lowest where it is below.

// (psi, r) of the ray at s of piece k: x of a fillet, l of the cylinder
vec2 zone_floor_at(ZonePath z, int k, float s) {
	if (k == 2) return vec2(z.at2.x + (s - z.l2) * z.dl2 * z.cyl.x, g_prof.x);
	vec2 pl, se;
	geo_leg_at(z.g, s, pl, se);
	return vec2(k == 1 ? z.at2.x - pl.x : zone_at3(z).x + pl.x, g_prof.x + 2.0 * g_prof.y * se.x * se.x);
}

// Those of the part of a way with a, m and b (each psi, r) at its start, half way and end, by the least of lift / r +
// en.z cos(psi) and the sines there; each by the three, a parabola's height over the line of its ends further.
vec2 zone_part_clear(vec2 a, vec2 m, vec2 b, float up) {
	if (abs(b.x - a.x) > 1.5) return vec2(1e9, -1e9);
	vec3 over = g_lift / vec3(a.y, m.y, b.y) + up * vec3(geo_cos(a.x), geo_cos(m.x), geo_cos(b.x)), sn = vec3(geo_sin(a.x), geo_sin(m.x), geo_sin(b.x));
	float least = min(min(over.x, over.y), over.z) - 0.5 * abs(over.x + over.z - 2.0 * over.y), bow = 0.5 * abs(sn.x + sn.z - 2.0 * sn.y);
	float hi = max(max(sn.x, sn.y), sn.z) + bow, lo = min(min(sn.x, sn.y), sn.z) - bow;
	// above the floor at such a turn, the nearer to straight across the closer; below it, the other way round
	return vec2(hi <= 0.0 ? -1e9 : (least > 0.0 ? -least / hi : (lo > 0.0 ? -least / lo : 1e9)), lo >= 0.0 ? 1e9 : (least > 0.0 ? -least / lo : (hi < 0.0 ? -least / hi : -1e9)));
}

// The two for the rays of an eye chi off its outward radial direction, by parts of their way; and how far they turn in
// all, and on which side of the photon sphere they are and where the eye is on the way
const int ZONE_FLOOR_PARTS = 16;
vec4 zone_chi_clear(float el, vec3 eye, vec3 en, float chi) {
	ZonePath z = zone_way(el, eye, en, chi);
	vec2 clear = vec2(-1e9, 1e9);
	if (z.first != 4) for (int k = max(z.first, 1); k <= 3; k++) {
		if (k == 2 && !z.passes) continue;
		// from the way's start on the piece to its end: a turn back, the cylinder's end or the zone's
		bool eye_on = k == z.first;
		vec2 st = k == 2 ? vec2(-g_prof.z, g_prof.z) : vec2(0.0, z.g.xL);
		if (eye_on && k == 1) st.y = z.eye.y;
		if (eye_on && k == 3) st.x = z.eye.y;
		if (eye_on && k == 2) st = z.dl2 > 0.0 ? vec2(z.l2, st.y) : vec2(st.x, z.l2);
		vec2 a = zone_floor_at(z, k, st.x);
		for (int j = 0; j < ZONE_FLOOR_PARTS; j++) {
			vec2 m = zone_floor_at(z, k, mix(st.x, st.y, (float(j) + 0.5) / float(ZONE_FLOOR_PARTS)));
			vec2 b = zone_floor_at(z, k, mix(st.x, st.y, float(j + 1) / float(ZONE_FLOOR_PARTS)));
			if (g_lift < max(max(a.y, b.y), m.y)) {
				vec2 c = zone_part_clear(a, m, b, en.z);
				clear = vec2(max(clear.x, c.x), min(clear.y, c.y));
			}
			a = b;
		}
	}
	return vec4(clear, z.at4.x, float(z.first) + (z.passes ? 8.0 : 0.0));
}

// And for all the rays between two such, a and b: past both by a quarter of what they are apart, and as they turn
// apart by d by its square (next to the photon sphere, down a long throat, between two rays 0.2 apart both bend 3 d^2 / 8
// past them: twice that). Closer to the photon sphere the turns of the two tell nothing of those between them, so that
// none is clear for sure (x > y)
vec2 zone_span_clear(vec4 a, vec4 b) {
	float d = abs(a.z - b.z);
	if (a.w != b.w || d > 0.3) return vec2(1e9, -1e9);
	vec2 c = vec2(max(a.x, b.x), min(a.y, b.y));
	// (a plane's t.z is 1 at most: past 10 or so the number bounds none, however far off it is)
	return c + (0.25 * abs(a.xy - b.xy) + 0.75 * d * d * (1.0 + min(c * c, vec2(100.0))) + 1e-4) * vec2(1.0, -1.0);
}
