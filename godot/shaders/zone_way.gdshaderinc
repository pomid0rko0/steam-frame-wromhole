// A ray's way through the curved zone in pieces, for the bodies there (zone_passes.gdshaderinc) and
// for the floor: which rays of an eye are clear of it all through the zone, by their angle off its outward radial
// direction (docs/geometry.md, «Пол»; foveation.gdshaderinc's CLEAR, once a frame). After geo.gdshaderinc.
// A ray keeps to its plane through the throat's centre. Its way runs in pieces, each with |l| monotone
// and in a closed form or by the sweep's table: 0 the straight approach, 1 a fillet inward, 2 the cylinder, 3 a fillet
// outward, 4 straight away. Along it the turn psi grows.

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
	float to1;         // metres to where piece 1 starts
	vec2 whole;        // (psi, len) of a whole fillet
	vec2 at2;          // (psi, len) where each of the others does (zone_at3), 1 and 3 extended back to their x = 0
	vec2 at4;
};

// The ray as geo_exit_ray has it (in_: its result), of the eye at l = el, eye = (r, the root of u,
// r - rho0) there.
ZonePath zone_path(float el, vec3 eye, bool in_, float ca, float sa, float b, float gap, float sigma) {
	ZonePath z;
	float Lc = g_prof.z, L = g_prof.w;
	float le = abs(el);
	bool inward = ca < 0.0;
	z.g = geo_leg(b, sigma, le >= g_prof.w ? geo_under(le, b, gap) / (2.0 * g_prof.y) : 0.5 - sigma);
	z.eye = vec3(eye.x, 0.0, geo_eye_w(el, eye.y));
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
	z.whole = z.g.f0 * (2.0 * z.g.xL) + geo_G_whole(sigma);
	if (!in_) return z;
	z.cyl = geo_exit_cyl(b, sigma);
	if (le >= L) {
		vec3 to = geo_to_zone(le, eye, b, gap);
		z.first = 0;
		z.eye.y = z.g.xL;
		z.to1 = to.x;
		z.at2 = vec2(geo_atan2(b * to.x, b * b + to.y * to.z), to.x) + z.whole;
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
	z.at4 = z.at2 + z.m2 * z.cyl + z.whole;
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
	return zone_path(el, eye, lensed, ca, sa, b, gap, sigma);
}

// From how high up w the places on a fillet and on the cylinder are told (nought, or how high up that begins: ZONE_WAYS). Tens of metres along a cylinder the last digit of a place is two thousandths of a millimetre, and the powers of a part of the way
// of a centimetre made twenty times as much of that
float zone_up = 0.0;
// Where the ray is at x of its fillet k (1 or 3): the point p, its rate along the way per unit of x,
// and (psi, len) from the eye.
void zone_leg_point(ZonePath z, int k, float x, out vec3 p, out vec3 dp, out vec2 way) {
	float go = k == 1 ? -1.0 : 1.0, sd = k == 1 ? z.side : z.away;
	float R = g_prof.y;
	vec2 pl, se;
	// (past its turning point, x < 0, a leg goes on as it came: the same turned over. And one that comes from the cylinder, or through where the throat is narrowest,
	// so goes on round the fillet's circle: the root that is nought there changes its sign)
	bool edge = z.g.ul != z.g.sigma && z.g.ul != 0.0 && x < 0.0;
	// And past its outer end too, on round the circle: the table (geo_G) ends there, and so what it lacks from there on is by the weight at Gauss' two places. So it is before an edge: straight on
	// from there the way had a corner in how it bends, and through that the polynomials of what is next to it (ZONE_WAYS) were half a pixel off. But only to where it would turn back:
	// from there on round the throat, or it would come to the edge once more, and what is there was shown metres too soon
	float to = edge ? max(x, z.g.sigma > 0.0 ? log(sqrt(z.g.sigma) / z.g.Dw) : -1e9) : 0.0, over = edge ? to : abs(x) - z.g.xL;
	geo_leg_at(z.g, edge ? 0.0 : abs(x), pl, se);
	if (edge || over > 0.0) {
		vec2 e = z.g.Dw * exp((edge ? 0.0 : z.g.xL) + over * vec2(0.211324865, 0.788675135)), s = 0.5 * (e + z.g.sigma / e);
		pl += over * (geo_F(z.g.b, s.x * s.x) + geo_F(z.g.b, s.y * s.y) - (edge ? vec2(0.0) : 2.0 * z.g.f0));
	}
	if (edge) {
		float e = z.g.Dw * exp(to);
		se = 0.5 * (e + vec2(1.0, -1.0) * z.g.sigma / e);
		pl += (x - to) * 2.0 * geo_F(z.g.b, se.x * se.x);
	} else if (x < 0.0) {
		pl = -pl;
		if (z.g.ul == z.g.sigma) se.y = -se.y;
		else se.x = -se.x;
	}
	way = (k == 1 ? z.at2 : zone_at3(z)) + go * pl;
	float u = se.x * se.x, r = g_prof.x + 2.0 * R * u;
	float cu = sqrt(max(1.0 - u, 0.0));
	float st = 2.0 * se.x * cu, ct = 1.0 - 2.0 * u;
	vec2 sc = geo_sincos(way.x);
	p = vec3(r * sc.yx, sd * g_prof.z - zone_up + sd * R * (st - geo_sin(g_prof2.w)));
	float turn = r * 2.0 * geo_F(z.g.b, u).x;
	dp = vec3(go * 4.0 * R * se.x * se.y * sc.yx + turn * vec2(-sc.x, sc.y), go * sd * ct * 2.0 * R * se.y / cu);
}

// The ray at s of piece k, metres of the way (0, 4) or of the cylinder (2), or x (1, 3): the point (along en, along t, w),
// its rate per unit of s, and how long the way is; and of a fillet's how far it has turned there
float zone_turned;
void zone_point(ZonePath z, int k, float s, out vec3 p, out vec3 dp, out float len) {
	if (k == 1 || k == 3) {
		vec2 way;
		zone_leg_point(z, k, s, p, dp, way);
		len = way.y;
		zone_turned = way.x;
	} else if (k == 2) {
		vec2 sc = geo_sincos(z.at2.x + s * z.cyl.x);
		p = vec3(g_prof.x * sc.yx, z.l2 - zone_up + z.dl2 * s);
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
		p = vec3(o + s * d, (k == 0 ? z.side : z.away) * geo_h());
		dp = vec3(d, 0.0);
		len = (k == z.first ? 0.0 : z.at4.y) + s;
	}
}

// metres of a leg per unit of its x (geo_F's length)
float zone_leg_speed(ZonePath z, float x) {
	float ew = z.g.Dw * exp(x);
	float se = 0.5 * (ew + z.g.sigma / ew);
	return 2.0 * geo_F(z.g.b, min(se * se, 0.9)).y;
}

// ---------------------------------------------------------------- a piece near a body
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
		float a1 = max(at - al + 2.0 * GEO_PI * float(k), th0), a2 = min(at + al + 2.0 * GEO_PI * float(k), 0.5 * GEO_PI);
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

// A piece's stretch within reach of (c, w), a centre's |C_xyz| and w: on a fillet by the angle theta of its
// profile, on the cylinder by l, out in the flat world by r. x > y: none.
vec2 zone_stretch(ZonePath z, int k, float c, float w, float reach) {
	float q2 = reach * reach;
	if (k == 2) {
		float h2 = q2 - (g_prof.x - c) * (g_prof.x - c);
		if (!z.passes || h2 <= 0.0 || g_prof.z <= 0.0) return vec2(1.0, 0.0);
		return clamp(w + vec2(-1.0, 1.0) * sqrt(h2), -g_prof.z, g_prof.z);
	}
	if (k == 4) {
		float h2 = q2 - (z.away * geo_h() - w) * (z.away * geo_h() - w);
		return h2 <= 0.0 ? vec2(1.0, 0.0) : vec2(max(g_prof2.x, c - sqrt(h2)), c + sqrt(h2));
	}
	return z.g.span <= 0.0 ? vec2(1.0, 0.0) : zone_slab_theta(c, (k == 1 ? z.side : z.away) * w, q2);
}

// at s of that stretch: a ray's turn from the eye, or where it turns back, starts or ends if it never comes there;
// then on which side of s all its way on the piece is, -1 or 1, else 0; and of a fillet how many metres on that is
vec3 zone_turn_at(ZonePath z, int k, float s) {
	if (k == 2) {
		float y = (s - z.l2) * z.dl2;
		return vec3(z.at2.x + clamp(y, 0.0, z.m2) * z.cyl.x, float(y > z.m2) - float(y < 0.0), 0.0);
	}
	if (k == 4) return vec3(z.at4.x + geo_acos(z.g.b / s) - geo_acos(min(z.g.b / g_prof2.x, 1.0)), 0.0, 0.0);
	float x = zone_leg_theta(z.g, s);
	float off = z.passes || x > 0.0 ? 0.0 : -1.0;
	if (z.first == k) {
		if (k == 1 && x > z.eye.y) off = 1.0;
		if (k == 3 && x < z.eye.y) off = -1.0;
		x = k == 1 ? min(x, z.eye.y) : max(x, z.eye.y);
	}
	vec2 pl, se;
	geo_leg_at(z.g, x, pl, se);
	pl = k == 1 ? z.at2 - pl : zone_at3(z) + pl;
	return vec3(pl.x, off, pl.y);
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

// Those that no turn brings to the floor at r or nearer to the middle: the circle of r in the ray's plane stays above it,
// t.z^2 + en.z^2 < (lift / r)^2
vec2 zone_round_clear(float r, float up) {
	float over = g_lift / r;
	return over > abs(up) ? sqrt((over - up) * (over + up)) * vec2(-1.0, 1.0) : vec2(1e9, -1e9);
}

// Those of the part of a way with a, m and b (each psi, r) at its start, half way and end, by the least of lift / r +
// en.z cos(psi) and the sines there; each by the three, a parabola's height over the line of its ends further.
vec2 zone_part_clear(vec2 a, vec2 m, vec2 b, float up) {
	if (abs(b.x - a.x) > 1.5) return zone_round_clear(max(max(a.y, b.y), m.y), up);
	vec3 over = g_lift / vec3(a.y, m.y, b.y) + up * vec3(geo_cos(a.x), geo_cos(m.x), geo_cos(b.x)), sn = vec3(geo_sin(a.x), geo_sin(m.x), geo_sin(b.x));
	float least = min(min(over.x, over.y), over.z) - 0.5 * abs(over.x + over.z - 2.0 * over.y), bow = 0.5 * abs(sn.x + sn.z - 2.0 * sn.y);
	float hi = max(max(sn.x, sn.y), sn.z) + bow, lo = min(min(sn.x, sn.y), sn.z) - bow;
	// above the floor at such a turn, the nearer to straight across the closer; below it, the other way round
	return vec2(hi <= 0.0 ? -1e9 : (least > 0.0 ? -least / hi : (lo > 0.0 ? -least / lo : 1e9)), lo >= 0.0 ? 1e9 : (least > 0.0 ? -least / lo : (hi < 0.0 ? -least / hi : -1e9)));
}

// The two for the rays of an eye chi off its outward radial direction, by parts of their way; and how far they turn in
// all, and on which side of the photon sphere they are and where the eye is on the way. Of the parts every step-th from `from` on: those of the
// others may be worked out side by side (foveation.gdshaderinc's CLEAR), the rest of the four numbers is the same
const int ZONE_FLOOR_PARTS = 16;
vec4 zone_chi_clear(float el, vec3 eye, vec3 en, float chi, int from, int step_) {
	if (g_lift >= g_prof2.x) return vec4(-1e9, 1e9, 0.0, 0.0);     // the whole zone is over the floor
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
		for (int j = from; j < ZONE_FLOOR_PARTS; j += step_) {
			vec2 a = zone_floor_at(z, k, mix(st.x, st.y, float(j) / float(ZONE_FLOOR_PARTS)));
			vec2 m = zone_floor_at(z, k, mix(st.x, st.y, (float(j) + 0.5) / float(ZONE_FLOOR_PARTS)));
			vec2 b = zone_floor_at(z, k, mix(st.x, st.y, float(j + 1) / float(ZONE_FLOOR_PARTS)));
			if (g_lift < max(max(a.y, b.y), m.y)) {
				vec2 c = zone_part_clear(a, m, b, en.z);
				clear = vec2(max(clear.x, c.x), min(clear.y, c.y));
			}
		}
	}
	return vec4(clear, z.at4.x, float(z.first) + (z.passes ? 8.0 : 0.0));
}

// And for all the rays between two such, a and b: past both by a quarter of what they are apart, and as they turn
// apart by d by its square (next to the photon sphere, down a long throat, between two rays 0.2 apart both bend 3 d^2 / 8
// past them: twice that). Closer to the photon sphere the turns of the two tell nothing of those between them, so that
// only those are clear for sure that no turn brings to the floor (x > y: none)
vec2 zone_span_clear(vec4 a, vec4 b, float up) {
	float d = abs(a.z - b.z);
	if (a.w != b.w || d > 0.3) return zone_round_clear(g_prof2.x, up);
	vec2 c = vec2(max(a.x, b.x), min(a.y, b.y));
	// (a plane's t.z is 1 at most: past 10 or so the number bounds none, however far off it is)
	return c + (0.25 * abs(a.xy - b.xy) + 0.75 * d * d * (1.0 + min(c * c, vec2(100.0))) + 1e-4) * vec2(1.0, -1.0);
}
