// What a ray meets past the curved zone, and its colour (after geo.gdshaderinc and look.gdshaderinc), for the passes of foveation.gdshaderinc
// that work out what the floor's quad shows: docs/geometry.md, «Как рисуется кадр». First, with FLOOR_IN_ZONE, the floor on the ray's way to the curved
// zone and in it (geo_floor); without it the includer gives lens_seen only rays clear of it there. After its way across the zone (geo_exit_ray,
// geo_xt_way, geo_exit_at) the ray is a straight line in universe A or B; along it the floor (R^4's z = -lift) and the sky. Over them come the bodies out in
// the flat universes seen through the zone (Renderer's lens list: those seen straight from an eye outside are drawn as meshes, in front of this, and those
// in the zone are meshes too) and the suns, not by a ray, but by the share of a texel they cover (lens_share): a body's far images are thinner than a
// texel, and a ray a texel makes rows of dots of them that run as the head turns. The includer declares:
//   lens_body[4 LENS_MAX]: per body, A's first then B's, in R^4's xyz of its universe:
//     (centre, kind: 0 a sphere, 1 a box, 2 a box with dark edges (a toy cube), 3 an upright
//      cylinder), (E1, s1), (E2, s2), (colour, s3): a box's axes E1, E2 (E3 = E1 x E2) and half
//      sizes; a sphere's radius s1; a cylinder's radius s1 and half height s3 along E3
//   lens_cull[LENS_MAX]: the bodies' centres and reaches (the distance from the centre within
//     which the body lies: Renderer._lens_ball) four bodies to four rows: bodies 4g .. 4g + 3's x,
//     their y, their z, their reaches. lens_bodies tests four bounding spheres at a time.
//   lens_n = (A's count, B's count)

// what a ray meets: kind 0 the sky, 1 the floor
struct LensSeen {
	int kind;
	float sheet;     // the universe: +1 A, -1 B
	float ab;        // the floor's share of universe A's colours there (look_side)
	vec4 a;          // the floor's pattern where the ray meets it or would (look_ground_at's)
	float way;       // m along the ray from the eye
	vec3 d;          // the ray's direction there
};

// the straight ray from pos along dir (unit) in universe sheet, way metres from the eye so far: the floor or the sky
LensSeen lens_trace(vec3 pos, vec3 dir, float sheet, float way) {
	LensSeen s;
	s.kind = dir.z < 0.0 ? 1 : 0;
	s.sheet = sheet;
	s.ab = sheet > 0.0 ? 1.0 : 0.0;
	s.way = way + (dir.z < 0.0 ? (-g_lift - pos.z) / dir.z : 0.0);
	s.d = dir;
	// Over the horizon the point under its haze: a texel's neighbour may see the floor there
	float tf = dir.z < -1e-6 ? (-g_lift - pos.z) / dir.z : 1e5;
	s.a = look_ground_at(pos.xy + tf * dir.xy, sheet);
	return s;
}

// Whether a ray from an eye out of the curved zone that misses its ball (geo_exit_ray false) passes so
// near it that the bodies on its straight line are looked for too, ang
// (radians) of a pixel's or texel's neighbourhood off it reaching into the ball: there the bodies
// seen straight are this quad's, not their meshes' (body.gdshaderinc drops a fragment whose line of
// sight goes through the ball), and the filtered texels or a pixel's neighbours must have them on
// both sides of its edge, or a light seam goes round the zone where a body crosses it. Seen from the
// zone's edge the ball fills half of the view, and the ray on the far side of its edge leads away from
// it: so by angles, which hold there too. el, re: the eye's l and r; D: the ray (geo_exit_ray's).
bool lens_near(float el, float re, vec4 D, float ang) {
	// off the way to the centre: the ray's cosine, then the cosine and sine of a ray that grazes the ball
	float to = (el < 0.0 ? D.x : -D.x) * inversesqrt(max(dot(D, D), 1e-12));
	float c0 = sqrt(max((re - g_prof2.x) * (re + g_prof2.x), 0.0)) / re, s0 = g_prof2.x / re;
	return to > c0 - ang * (s0 + 0.5 * ang);        // cos(a0 + ang) or a little under it
}

// The floor in the zone where geo_floor met it
LensSeen lens_floor(GeoFloor f, vec3 en, vec3 t) {
	vec2 sc = geo_sincos(f.psi);
	LensSeen s;
	s.kind = 1;
	s.sheet = f.l < 0.0 ? -1.0 : 1.0;
	s.ab = look_side(f.l);
	s.way = f.way;
	s.d = vec3(0.0);
	s.a = look_ground_in(f.r * (sc.y * en.xy + sc.x * t.xy), f.wd, f.l);
	return s;
}

// What the ray of the eye at (el, en) meets: the ray as geo_exit_ray gives it (lensed: its result;
// ca, sa, t, b, gap, sigma), eye as geo_exit_ray has it, w its way across the zone if lensed (geo_xt_way's). First the floor before the ray leaves the
// zone (geo_floor): on its straight way to the zone it is the flat floor's (the ray as one that misses the zone).
LensSeen lens_seen(float el, vec3 eye, vec3 en, vec3 t, float ca, float sa, float b, float gap, float sigma, bool lensed, vec3 w) {
	float sheet = el < 0.0 ? -1.0 : 1.0, way = 0.0;
	vec3 pos = eye.x * en, dir = ca * en + sa * t;
#ifdef FLOOR_IN_ZONE
	if (lensed) {
		GeoFloor f;
		int met = geo_floor(el, eye, en, t, ca, sa, b, gap, sigma, w.x, f);
		if (met == 1) return lens_floor(f, en, t);
		lensed = met == 0;
	}
#endif
	if (lensed) {
		if (w.z > 0.5) sheet = -sheet;
		geo_exit_at(en, t, b, w.x, pos, dir);
		way = w.y;
	}
	return lens_trace(pos, dir, sheet, way);
}

// The colour of the sky or the floor (dx, dy: its pattern's differences to the neighbours', s.a's)
vec3 lens_ground(LensSeen s, vec4 dx, vec4 dy, float px) {
	if (s.kind == 1) return look_ground(s.a, dx, dy, px, s.ab, s.way);
	vec3 d = normalize(s.d);
	return look_sky(vec3(s.sheet * d.x, d.yz), s.sheet);
}

// ---------------------------------------------------------------- the bodies past the zone and the suns
// A sun is a ball so far that where it is seen from does not matter
#define LENS_FAR 1e6
vec3 lens_sun(float sheet) { return sheet > 0.0 ? LOOK_SUN_A : vec3(-LOOK_SUN_B.x, LOOK_SUN_B.yz); }

#ifdef NEAR
// The bodies that some rays past the zone may meet, a bit a body: the rays are those near the straight one from o along d (unit) in universe sheet, which start within
// from metres of it and turn off it by up to wide radians, or, if many, any between the ways of fan (all: round the centre) in the planes through the throat's centre that turn
// from the one across nu by up to turn
struct LensFan {
	vec3 mid, u;     // the middle of the ways its rays leave by, and across it in their plane
	vec2 part;       // the sine and cosine of how far to either side they go, up to 2.4 radians
	float b;         // so far from the centre they pass
	bool all;
};
uint lens_bodies(vec3 o, vec3 d, vec3 nu, float sheet, float from, float wide, float turn, bool many, LensFan fan) {
	int i0 = sheet > 0.0 ? 0 : int(lens_n.x), i1 = i0 + int(sheet > 0.0 ? lens_n.x : lens_n.y);
	uint mask = 0u;
	for (int g = i0 & ~3; g < i1; g += 4) {
		vec4 X = lens_cull[g], Y = lens_cull[g + 1], Z = lens_cull[g + 2], r = lens_cull[g + 3];
		vec4 x = X - o.x, y = Y - o.y, z = Z - o.z, to = max(x * d.x + y * d.y + z * d.z, vec4(0.0));
		// (what is left by components: the difference of two squares of a far body's distance has not the digits)
		x -= to * d.x;
		y -= to * d.y;
		z -= to * d.z;
		vec4 near = many ? vec4(1e9) : r + from + wide * (to + r), D2 = X * X + Y * Y + Z * Z;
		uvec4 on = uvec4(lessThanEqual(x * x + y * y + z * z, near * near))
				& uvec4(lessThanEqual(abs(X * nu.x + Y * nu.y + Z * nu.z), r + turn * sqrt(D2)));
		if (many && !fan.all) {
			// A ray that leaves at w and passes b from the centre meets a ball D from it, r round its middle, if that is seen from there between w - asin((b + r) / D) and
			// w - asin((b - r) / D). On which side of either end it is a sine tells, but only half way round: where the fan and that may be wider together, to be on
			// the right side of one end is enough. (One so near that a ray may turn back past it: always)
			vec4 A = X * fan.mid.x + Y * fan.mid.y + Z * fan.mid.z, S = X * fan.u.x + Y * fan.u.y + Z * fan.u.z, hi = fan.b + from + r, lo = fan.b - from - r;
			D2 = A * A + S * S;
			uvec4 after = uvec4(greaterThan((S * fan.part.y + A * fan.part.x) * sqrt(max(D2 - hi * hi, vec4(0.0))), (S * fan.part.x - A * fan.part.y) * hi)),
				before = uvec4(lessThan((S * fan.part.y - A * fan.part.x) * sqrt(max(D2 - lo * lo, vec4(0.0))), -(A * fan.part.y + S * fan.part.x) * lo));
			on &= uvec4(lessThan(D2, 1.2 * hi * hi)) | (fan.part.y > 0.58 ? after & before : after | before);
		}
		mask |= (on.x | (on.y << 1) | (on.z << 2) | (on.w << 3)) << g;
	}
	return i1 > i0 ? mask & (0xffffffffu >> (32 - i1)) & (0xffffffffu << i0) : 0u;
}
// Whether rays up to wide radians off direction d (R^4's xyz, unit) may meet the disc of universe sheet's sun, or if many, those of such planes and fan
bool lens_sun_near(vec3 d, vec3 nu, float sheet, float wide, float turn, bool many, LensFan fan) {
	vec3 sun = lens_sun(sheet);
	float off = dot(nu, sun);
	return (many ? fan.all || dot(fan.mid, sun) >= (fan.part.y * LOOK_SUN_COS - fan.part.x * LOOK_SUN_SIN) * sqrt(max(1.0 - off * off, 0.0))
			: dot(d, sun) > LOOK_SUN_COS - wide * (LOOK_SUN_SIN + 0.5 * wide)) && abs(off) <= LOOK_SUN_SIN + turn;
}
#endif

// How far a thing reaches from its middle along g (along its axes)
float lens_reach(int kind, vec3 size, vec3 g) { return kind == 0 ? size.x * length(g) : kind == 3 ? size.x * length(g.xy) + size.z * abs(g.z) : dot(size, abs(g)); }

#if defined(BODIES) || defined(WINDOWS)
// Rays past the zone lie in planes through the throat's centre and the eye: en, from there to the eye, and t; nu across them. A ray leaves in the direction w radians
// round the centre from en, all the turns of its way with it, and passes the centre at b metres, as it passed it at the eye: it is the line of the points p of its
// plane with p x d = b nu, d = cos w en + sin w t. With u = -sin w en + cos w t these are a frame, d x u = nu.
//
// Which lines of a plane meet a thing is a chord of its outline: from one x to another, x metres being how far the line passes the thing's middle in the plane (x nu its
// moment about that), y how far across the plane. e: the way of the line to the middle; Eu, En: u and nu, all along the thing's axes. A line at x, y goes along
// e + kx x Eu + ky y En. Of two planes at once, by y. seen: between which x they are asked for; each y stands for a strip tall of it: an edge that crosses the strip aslant ends
// the chord where it does on the average (a box's may run nearly along the planes: by the two of them alone it would jump from none to half and to all). from > upto: none
void lens_chords(int kind, vec3 s, vec3 e, vec3 Eu, vec3 En, vec2 y, float tall, float kx, float ky, vec2 seen, out vec2 from, out vec2 upto) {
	if (kind == 0) {
		vec2 d2 = (s.x - y) * (s.x + y);
		upto = sign(d2) * sqrt(abs(d2));
		from = -upto;
		return;
	}
	// The moment of the line at x, y about the middle is y C - x D (D is of y too, but hardly another from one of the planes to the other)
	float mid = 0.5 * (y.x + y.y);
	vec3 C = cross(En, e), D = cross(Eu, e) + mid * (kx + ky) * cross(Eu, En), ex = kx * Eu, ey = ky * En;
	from = vec2(-1e9);
	upto = vec2(1e9);
	if (kind != 3) {
		// Its outline is three pairs of edges: a line meets the box where along each axis its moment is no more than what the half sizes across that make of its way
		#define LENS_ROLL(v) (s.yzx * (v).zxy + s.zxy * (v).yzx)
		float middle = 0.5 * (seen.x + seen.y), wide = max(seen.y - seen.x, 1e-9);
		vec3 look = mix(vec3(-1.0), vec3(1.0), greaterThan(e + middle * ex + mid * ey, vec3(0.0))), r = LENS_ROLL(look * e), rx = LENS_ROLL(look * ex), ry = LENS_ROLL(look * ey);
		for (int k = 0; k < 2; k++) {
			vec3 m = k == 0 ? D : -D, c = k == 0 ? ry - C : ry + C, by = rx + m;
			bvec3 up = greaterThan(by, vec3(0.0));
			by = -1.0 / mix(by, vec3(1e-9), lessThan(abs(by), vec3(1e-9)));
			// the mean over the strip of where in seen the edge is, while it moves over slant of that: about as if it moved over so much more (off by less than a
			// twentieth; the exact one took a sixth of all the bodies' time on the headset)
			vec3 slant = c * by * (tall / wide), less = inversesqrt(1.0 + slant * slant);
			for (int j = 0; j < 2; j++) {
				vec3 at = middle + less * ((r + y[j] * c) * by - middle);
				vec3 lo = mix(vec3(-1e9), at, up), hi = mix(at, vec3(1e9), up);
				from[j] = max(from[j], max(max(lo.x, lo.y), lo.z));
				upto[j] = min(upto[j], min(min(hi.x, hi.y), hi.z));
			}
		}
		return;
	}
	// A cylinder where it meets one of its ends, a disc, or its side between them. Each is a square of x. (Such squares have roots for lines that look away from it too, far
	// past where it can be: two of those on its two sides would take it for all between them)
	float r2 = s.x * s.x, wide = 1.5 * lens_reach(kind, s, Eu);
	vec2 ez = e.z + y * ey.z, lo = vec2(1e9), hi = vec2(-1e9);
	LOOP for (int k = 0; k < 2; k++) {
		float h = k == 0 ? s.z : -s.z;
		vec2 v0 = h * e.xy, vy = vec2(-C.y, C.x) + h * ey.xy, v1 = vec2(D.y, -D.x) + h * ex.xy, vx_ = v0.x + y * vy.x, vy_ = v0.y + y * vy.y;
		float a = dot(v1, v1) - r2 * ex.z * ex.z;
		vec2 b = vx_ * v1.x + vy_ * v1.y - r2 * ez * ex.z, d2 = b * b - a * (vx_ * vx_ + vy_ * vy_ - r2 * ez * ez), root = sqrt(max(d2, vec2(0.0)));
		bool some = a > 1e-9;
		a = 1.0 / max(a, 1e-9);
		vec2 one = (-b - root) * a, two = (-b + root) * a;
		bvec2 on = lessThan(some ? max(-d2, max(one, -two) - wide) : vec2(1.0), vec2(0.0));
		lo = mix(lo, min(lo, one), on);
		hi = mix(hi, max(hi, two), on);
	}
	float a = D.z * D.z - r2 * dot(ex.xy, ex.xy);
	if (a > 1e-9) LOOP for (int j = 0; j < 2; j++) {
		vec3 e_ = e + y[j] * ey;
		float m = y[j] * C.z, b = -m * D.z - r2 * dot(e_.xy, ex.xy), d2 = b * b - a * (m * m - r2 * dot(e_.xy, e_.xy));
		if (d2 <= 0.0) continue;
		for (int k = -1; k <= 1; k += 2) {
			float x = (-b + float(k) * sqrt(d2)) / a;
			vec3 p = y[j] * En - x * Eu, g = e_ + x * ex;
			if (abs(x) < wide && abs(p.z - g.z * dot(p.xy, g.xy) / max(dot(g.xy, g.xy), 1e-12)) < s.z) {
				lo[j] = min(lo[j], x);
				hi[j] = max(hi[j], x);
			}
		}
	}
	// (none of them: as far past it as the ball round its outline would say)
	float reach = lens_reach(kind, s, En);
	vec2 miss = sqrt(max((abs(y) - reach) * (abs(y) + reach), vec2(1e-8)));
	bvec2 none = greaterThan(lo, hi);
	from = mix(lo, miss, none);
	upto = mix(hi, -miss, none);
}

#ifndef WINDOWS
// A texel's middle ray: its frame and b, and a texel on, by how much more d goes along u and along nu, and b nu along nu and along u. A texel is taken for a rectangle
// along the ray's plane and across it: how it really lies in them changes an edge's blur by a twelfth
struct LensRay {
	vec3 d, u, nu;
	float b, du, dn, bn, bu;
};
// How much of a texel a thing covers. c: its middle, along d, u and nu; Ed, Eu, En: those along its axes. By two chords, where the thing is in the texel across the ray's
// plane: there a texel sees the less of it. part: about where in the texel that is, a rectangle as large (from and upto along the plane, then across it, of -0.5 .. 0.5).
// All is in the ray's own frame, where most of it is nought: written in R^4's xyz it took twice the headset's registers, and half as many texels at a time
float lens_share(LensRay q, int kind, vec3 c, vec3 Ed, vec3 Eu, vec3 En, vec3 size, out vec4 part) {
	vec2 at = vec2(c.y + q.b, -c.z), by = vec2(q.bn - q.du * c.x, q.bu + q.dn * c.x);
	by = mix(by, vec2(1e-9), lessThan(abs(by), vec2(1e-9)));
	vec2 half_ = 0.5 * abs(by), reach = vec2(lens_reach(kind, size, Eu), lens_reach(kind, size, En));
	vec2 lo = max(at - half_, -reach), hi = min(at + half_, reach);
	part = vec4(0.0);
	if (any(greaterThanEqual(lo, hi))) return 0.0;
	// (a round one's chords where two tell the most, a box's in the middle of its halves)
	vec2 y = 0.5 * (lo.y + hi.y) + (hi.y - lo.y) * (kind == 0 || kind == 3 ? 0.2887 : 0.25) * vec2(-1.0, 1.0), k = vec2(q.du, q.dn) * by / (by * by + vec2(q.du * q.du, q.dn * q.dn) * dot(size, size) + 1e-12), from, upto;
	lens_chords(kind, size, Ed - at.x * k.x * Eu - at.y * k.y * En, Eu, En, y, 0.5 * (hi.y - lo.y), k.x, k.y, vec2(lo.x, hi.x), from, upto);
	from = clamp(from, vec2(lo.x), vec2(hi.x));
	upto = max(clamp(upto, vec2(lo.x), vec2(hi.x)), from);
	part = (vec4(0.5 * (from.x + from.y), 0.5 * (upto.x + upto.y), lo.y, hi.y) - at.xxyy) / by.xxyy;
	part = vec4(min(part.xz, part.yw), max(part.xz, part.yw)).xzyw;
	return (part.y - part.x) * (part.w - part.z);
}
#endif

// The middle of what of a body from -1 to 1 a texel sees that is so wide round x
float lens_middle(float x, float wide) { return clamp(0.5 * (max(x - 0.5 * wide, -1.0) + min(x + 0.5 * wide, 1.0)), -0.9995, 0.9995); }

// Where a line first meets a body, in the middle of what a texel sees of it, whose sides there are U and V, metres (none: 0): how far along it from o; the outward normal; and a box's point there
// in its own [-1, 1]^3
float lens_first(int kind, vec3 c, mat3 E, vec3 s, vec3 o, vec3 d, vec3 U, vec3 V, out vec3 n, out vec3 box) {
	vec3 q = c - o;
	box = vec3(0.0);
	if (kind == 0) {
		float to = dot(q, d);
		q -= to * d;
		float far = max(length(q), 1e-9), in_ = lens_middle(far / s.x, (abs(dot(q, U)) + abs(dot(q, V))) / (far * s.x)) * s.x, deep = sqrt((s.x - in_) * (s.x + in_));
		n = -(in_ / far * q + deep * d) / s.x;
		return to - deep;
	}
	vec3 lo = -q * E, g = d * E, look = vec3(greaterThanEqual(g, vec3(0.0))) * 2.0 - 1.0, ag = max(abs(g), vec3(1e-6)), in_ = (-s - look * lo) / ag;
	if (kind == 3) {
		vec3 aside = g.y * E[0] - g.x * E[1];
		float flat_ = max(length(g.xy), 1e-6), x = lens_middle((lo.x * g.y - lo.y * g.x) / (flat_ * s.x), (abs(dot(aside, U)) + abs(dot(aside, V))) / (flat_ * s.x)), y = sqrt(1.0 - x * x);
		float side = -(dot(lo.xy, g.xy) / flat_ + s.x * y) / flat_;
		vec2 at = (x * vec2(g.y, -g.x) - y * g.xy) / flat_;
		n = in_.z > side ? -look.z * E[2] : at.x * E[0] + at.y * E[1];
		return max(side, in_.z);
	}
	float at = max(max(in_.x, in_.y), in_.z);
	vec3 on = at == in_.x ? vec3(1.0, 0.0, 0.0) : at == in_.y ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0);
	n = -(E * (look * on));
	box = clamp((lo + at * g) / s, -1.0, 1.0);
	return at;
}

// The light of a body's point with normal n, seen along d; a toy cube's dark edges over wide of its half size round the point (box, else 0)
vec3 lens_body_colour(vec3 albedo, vec3 n, vec3 d, float sheet, vec3 box, float wide) {
	vec4 sun = look_sun4(100.0 * sheet);
	vec3 col = look_body(albedo, dot(n, sun.xyz), n.z, -dot(n, d), 100.0 * sheet);
	if (dot(box, box) > 0.0) {
		float e = look_box_edge(box), from = max(e - 0.5 * wide, 0.0), upto = min(e + 0.5 * wide, 1.0);
		col *= mix(1.0, 0.45, clamp((0.04 - from) / max(upto - from, 1e-5), 0.0, 1.0));
	}
	return col;
}
#endif
