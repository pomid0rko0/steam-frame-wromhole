// What a ray meets past the curved zone, and its colour (after geo.gdshaderinc and look.gdshaderinc), for the passes of foveation.gdshaderinc
// that work out what the floor's quad shows: docs/geometry.md, «Как рисуется кадр». First, with FLOOR_IN_ZONE, the floor on the ray's way to the curved
// zone and in it (geo_floor); without it the includer gives lens_seen only rays clear of it there. After its way across the zone (geo_exit_ray,
// geo_xt_way, geo_exit_at) the ray is a straight line in universe A or B; along it the floor (R^4's z = -lift) and the sky. Over them come the bodies out in
// the flat universes seen through the zone (Renderer's lens list: those seen straight from an eye outside are drawn as meshes, in front of this, and those
// in the zone by passes of their own, zone_passes.gdshaderinc) and the suns, not by a ray, but by the share of a texel they cover (lens_share): a body's far images are thinner than a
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
// from metres of it and turn off it by up to wide radians, or, if many, any of the planes through the throat's centre that turn from the one across nu by up to turn
uint lens_bodies(vec3 o, vec3 d, vec3 nu, float sheet, float from, float wide, float turn, bool many) {
	int i0 = sheet > 0.0 ? 0 : int(lens_n.x), i1 = i0 + int(sheet > 0.0 ? lens_n.x : lens_n.y);
	uint mask = 0u;
	for (int g = i0 & ~3; g < i1; g += 4) {
		vec4 X = lens_cull[g], Y = lens_cull[g + 1], Z = lens_cull[g + 2], r = lens_cull[g + 3];
		vec4 x = X - o.x, y = Y - o.y, z = Z - o.z, to = max(x * d.x + y * d.y + z * d.z, vec4(0.0));
		// (what is left by components: the difference of two squares of a far body's distance has not the digits)
		x -= to * d.x;
		y -= to * d.y;
		z -= to * d.z;
		vec4 near = many ? vec4(1e9) : r + from + wide * (to + r);
		uvec4 on = uvec4(lessThanEqual(x * x + y * y + z * z, near * near))
				& uvec4(lessThanEqual(abs(X * nu.x + Y * nu.y + Z * nu.z), r + turn * sqrt(X * X + Y * Y + Z * Z)));
		mask |= (on.x | (on.y << 1) | (on.z << 2) | (on.w << 3)) << g;
	}
	return i1 > i0 ? mask & (0xffffffffu >> (32 - i1)) & (0xffffffffu << i0) : 0u;
}
#endif
// Whether rays up to wide radians off direction d (R^4's xyz, unit) may meet the disc of universe sheet's sun, or if many, those of such planes
bool lens_sun_near(vec3 d, vec3 nu, float sheet, float wide, float turn, bool many) {
	vec3 sun = lens_sun(sheet);
	return (many || dot(d, sun) > LOOK_SUN_COS - wide * (LOOK_SUN_SIN + 0.5 * wide)) && abs(dot(nu, sun)) <= LOOK_SUN_SIN + turn;
}

// How far a thing reaches from its middle along g (along its axes)
float lens_reach(int kind, vec3 size, vec3 g) { return kind == 0 ? size.x * length(g) : kind == 3 ? size.x * length(g.xy) + size.z * abs(g.z) : dot(size, abs(g)); }

#if defined(BODIES) || defined(WINDOWS)
// Rays past the zone lie in planes through the throat's centre and the eye: en, from there to the eye, and t; nu across them. A ray leaves in the direction w radians
// round the centre from en, all the turns of its way with it, and passes the centre at b metres, as it passed it at the eye: it is the line of the points p of its
// plane with p x d = b nu, d = cos w en + sin w t. With u = -sin w en + cos w t these are a frame, d x u = nu.
#ifdef WINDOWS
// The farthest place of a thing from its middle along g, all along its axes
vec3 lens_farthest(int kind, vec3 s, vec3 g) {
	if (kind == 0) return s.x * normalize(g);
	return kind == 3 ? vec3(s.x * g.xy / max(length(g.xy), 1e-9), s.z * sign(g.z)) : s * sign(g);
}
#define LENS_ROUND 1.75     // radians: half of all the planes there are and a little more, so that where they end they go on
// Which of those planes meet a thing: those turned round en by turn off a, up to half_ either way; if the line through the centre and the eye goes through the thing, all. An end is the plane
// that touches it: from the middle's on, each guess goes through the place that is farthest past the last one. There is none past the last, so no guess goes too far, and each is off by the
// square of the one before
void lens_turns(int kind, vec3 c, mat3 E, vec3 s, vec3 en, vec3 a, out float turn, out float half_) {
	vec3 a_ = cross(en, a);
	float ends[2] = float[2](0.0, 0.0), hair = 1e-4 * lens_reach(kind, s, vec3(1.0));
	bool all_ = false;
	turn = geo_atan2(dot(c, a_), dot(c, a));
	LOOP for (int k = 0; k < 2; k++) {
		float way = k == 0 ? -1.0 : 1.0, at = turn, past = 0.0;
		LOOP for (int j = 0; j < 9; j++) {
			vec2 sc = geo_sincos(at);
			vec3 t = sc.y * a + sc.x * a_, nu = way * (sc.y * a_ - sc.x * a), P = c + E * lens_farthest(kind, s, nu * E);
			past = dot(P, nu);
			// (no farther once it touches: with the line right in a face the next place is behind the line, half a turn on)
			if (past <= hair) break;
			at += way * geo_atan2(past, dot(P, t));
		}
		all_ = all_ || past > hair;
		ends[k] = at;
	}
	half_ = LENS_ROUND;
	if (all_) return;
	turn = 0.5 * (ends[0] + ends[1]);
	// (a hair inside: what just touches a corner may as well miss it)
	half_ = 0.9995 * 0.5 * min(ends[1] - ends[0], GEO_PI);
}
// The way (cos w, sin w) of the line through p that passes the centre at b, as long as p is off by its square
vec2 lens_through(vec2 p, float b) { return p * sqrt(max(dot(p, p) - b * b, 0.0)) + b * vec2(-p.y, p.x); }
// By how much that is turned from the way w0 (unit): the tangent of half of it, which grows with it all the way round
float lens_turned(vec2 w0, vec2 p, float b) {
	vec2 d = lens_through(p, b);
	return (w0.x * d.y - w0.y * d.x) / max(length(d) + dot(w0, d), 1e-9);
}
// Between which w the rays that pass the centre at b meet a thing: the middle and half of it. All along the thing's axes. The plane cuts a convex piece out of it, and the first and the last
// ray go through one of that piece's corners, or touch the round side of a cylinder: so these places are found, and the way through each
void lens_window(int kind, vec3 c, vec3 s, vec3 en, vec3 t, vec3 nu, float b, out float w, out float half_) {
	vec2 mid = vec2(dot(c, en), dot(c, t));
	float y = -dot(c, nu), on = max(length(mid), 1e-3), its = geo_atan2(clamp(b, -on, on), sqrt(max((on - b) * (on + b), 0.0)));
	// (the thing is in t's half of the plane, or by the line through the centre and the eye just past it: there w goes on, and does not jump by a turn from this plane to the next)
	w = geo_atan2(mid.y, mid.x) + its + (mid.x < 0.0 && mid.y < 0.0 ? 2.0 * GEO_PI : 0.0);
	if (kind == 0) {
		float x = sqrt(max((s.x - y) * (s.x + y), 0.0));
		vec2 sines = clamp((b + vec2(-x, x)) / on, vec2(-1.0), vec2(1.0)), ends = vec2(geo_asin(sines.x), geo_asin(sines.y)) - its;
		w += 0.5 * (ends.x + ends.y);
		half_ = 0.5 * (ends.y - ends.x);
		return;
	}
	vec2 w0 = normalize(lens_through(mid, b));
	float least = 1e9, most = -1e9;
	if (kind == 3) {
		float M = max(length(nu.xy), 1e-9);
		vec2 n = nu.xy / M;
		LOOP for (int k = 0; k < 6; k++) {
			float way = (k & 1) == 0 ? 1.0 : -1.0;
			vec3 P;
			bool on_;
			if (k < 4) {
				// across the rim of an end
				float end = k < 2 ? s.z : -s.z, off = (y - end * nu.z) / M;
				P = vec3(off * n + way * sqrt(max((s.x - off) * (s.x + off), 0.0)) * vec2(-n.y, n.x), end);
				on_ = abs(off) <= s.x;
			} else {
				// it touches the side: there its normal is across the ray
				vec2 d = w0;
				LOOP for (int j = 0; j < 3; j++) {
					vec2 g = d.x * en.xy + d.y * t.xy;
					P.xy = way * s.x * vec2(-g.y, g.x) / max(length(g), 1e-9);
					P.z = y - dot(P.xy, nu.xy);
					on_ = abs(P.z) < s.z * abs(nu.z);
					P.z /= abs(nu.z) > 1e-6 ? nu.z : 1e-6;
					d = lens_through(mid + vec2(dot(P, en), dot(P, t)), b);
				}
			}
			if (!on_) continue;
			float turned = lens_turned(w0, mid + vec2(dot(P, en), dot(P, t)), b);
			least = min(least, turned);
			most = max(most, turned);
		}
	} else {
		// the twelve edges, one along each axis at a time (a hair longer: through a corner the plane crosses one of the three there, whatever the last digits)
		LOOP for (int k = 0; k < 4; k++) {
			// where on them: S and L along the other two axes, those after it and after that, and P along it
			vec3 S = (k & 1) == 0 ? s.yzx : -s.yzx, L = (k & 2) == 0 ? s.zxy : -s.zxy, P = y - nu.yzx * S - nu.zxy * L;
			bvec3 on_ = lessThanEqual(abs(P), 1.00001 * s * abs(nu));
			P /= mix(nu, vec3(1.0), equal(nu, vec3(0.0)));
			vec3 pe = mid.x + P * en + S * en.yzx + L * en.zxy, pt = mid.y + P * t + S * t.yzx + L * t.zxy;
			for (int i = 0; i < 3; i++) {
				if (!on_[i]) continue;
				float turned = lens_turned(w0, vec2(pe[i], pt[i]), b);
				least = min(least, turned);
				most = max(most, turned);
			}
		}
	}
	if (least > most) least = most = 0.0;
	least = geo_atan2(least, 1.0);
	most = geo_atan2(most, 1.0);
	w += least + most;
	half_ = most - least;
}
#endif

#ifndef WINDOWS
// Which of a texel's rays meet a thing. The one at p, -0.5 .. 0.5 along the texel's plane and across it, passes the thing's middle by x in its plane (x nu its moment about that) and by y
// across it: x, y = at + wide p; and it goes along Ed + g.x Eu + g.y En, g = slope + turn p. (Ed, Eu, En: d, u and nu along the thing's axes. All by p, and nothing over x or y: the rays may
// come together right in the thing.) Of two planes at once, apart of p.y to either side of the middle; from and upto are between which p.x. Each stands for a half of the texel: a box's
// edge that crosses that aslant ends the chord where it does on the average (it may run nearly along the planes: by the two of them alone it would jump from none to half and to all).
// from > upto: none
void lens_chords(int kind, vec3 s, vec3 Ed, vec3 Eu, vec3 En, vec2 at, vec2 wide, vec2 slope, vec2 turn, float apart, out vec2 from, out vec2 upto) {
	vec2 y = at.y + wide.y * vec2(-apart, apart);
	if (kind == 0) {
		upto = sqrt(max((s.x - y) * (s.x + y), vec2(0.0)));
		from = (-upto - at.x) / wide.x;
		upto = (upto - at.x) / wide.x;
		return;
	}
	if (kind != 3) {
		// Its outline is three pairs of edges: a line meets the box where along each axis its moment is no more than what the half sizes across that make of its way. The moment is
		// y Eu + x En - (y g.x + x g.y) Ed, here by its value and its slopes in the middle. What the sizes make of the way is taken at the four corners, where the texel ends on either plane,
		// and is linear between them. (By the signs the way has in the middle it is wrong where one of them turns among these rays, as with the eye in a face's plane they do all along that
		// face: texels there lost up to all they had of the box. Linear it is no less than it is: whatever is met at two corners is between them.) The box is a hair larger: with the eye right
		// on an edge's way on all the rays past that touch it, and by which side would be a matter of the last digit; the other pairs of edges tell which miss
		s *= 1.000002;
		#define LENS_ACROSS(v) (s.yzx * abs(v).zxy + s.zxy * abs(v).yzx)
		vec3 moment = at.y * Eu + at.x * En - dot(at.yx, slope) * Ed, X = wide.x * En - (wide.x * slope.y + at.y * turn.x) * Ed, Y = 2.0 * apart * (wide.y * Eu - (wide.y * slope.x + at.x * turn.y) * Ed),
				g = Ed + slope.x * Eu + slope.y * En, ex = 0.5 * turn.x * Eu, ey = apart * turn.y * En, a = g - ex, b = g + ex,
				a0 = LENS_ACROSS(a - ey), a1 = LENS_ACROSS(a + ey), b0 = LENS_ACROSS(b - ey), b1 = LENS_ACROSS(b + ey), size0 = 0.5 * (a0 + b0), size1 = 0.5 * (a1 + b1), sizex = 0.5 * (b0 + b1 - a0 - a1);
		from = vec2(-1e9);
		upto = vec2(1e9);
		for (int k = 0; k < 2; k++) {
			// A line at p is by it within the pair of edges if at + p by >= 0: from the edge on or up to it, as by's sign says, and if by is nothing all of them or none.
			// The mean over half the texel of where the edge is, while it moves over c / by of its height: about as if it moved over so much more (off by less than a
			// twentieth; the exact one took a sixth of all the bodies' time on the headset). (All over by, so that an edge that runs along x is only very far)
			vec3 by = sizex - X, c = size1 - size0 - Y, less = inversesqrt(by * by + c * c + GEO_TINY);
			bvec3 up = greaterThan(by, vec3(0.0));
			for (int j = 0; j < 2; j++) {
				vec3 far = ((j == 0 ? size0 + 0.5 * Y : size1 - 0.5 * Y) - moment) * less, lo = mix(vec3(-1e9), -far, up), hi = mix(far, vec3(1e9), up);
				from[j] = max(from[j], max(max(lo.x, lo.y), lo.z));
				upto[j] = min(upto[j], min(min(hi.x, hi.y), hi.z));
			}
			X = -X;
			Y = -Y;
			moment = -moment;
		}
		return;
	}
	// A cylinder: the plane these rays lie in cuts a convex piece out of it, and the chord ends at the rays through two of that piece's corners, where the plane crosses the rim of an end, or at
	// one that touches the side between the ends. So these places are found, and of each at which p its ray passes. (Not by a square of p whose roots they are: seen edge on an end is the
	// difference of two such squares almost alike, and by float32's last digits it was there in one texel and not in the next: a pillar seen from the level of its top fell to dots.)
	// A place P of the plane: P En - g.y P Ed = y; the ray through it: p = -(P Ex + at.x) / (wide.x - turn.x P Ed), or, past where they all come together, very far
	vec3 Ex = Eu - slope.x * Ed;
	vec2 lo = vec2(1e9), hi = vec2(-1e9);
	#define LENS_AT(Px, Pd) (-((Px) + at.x) / max(wide.x - turn.x * (Pd), 1e-3 * wide.x))
	LOOP for (int j = 0; j < 2; j++) {
		float gy = slope.y + (j == 0 ? -apart : apart) * turn.y;
		vec3 N = En - gy * Ed;
		// the corners: off the axis by off along n, and half_ to either side
		float M = max(length(N.xy), 1e-9);
		vec2 n = N.xy / M, ends = vec2(s.z, -s.z), off = (y[j] - ends * N.z) / M, half_ = sqrt(max((s.x - off) * (s.x + off), vec2(0.0))),
				Pd = off * dot(n, Ed.xy) + ends * Ed.z, Pd_ = half_ * (n.x * Ed.y - n.y * Ed.x), Px = off * dot(n, Ex.xy) + ends * Ex.z, Px_ = half_ * (n.x * Ex.y - n.y * Ex.x),
				one = LENS_AT(Px - Px_, Pd - Pd_), two = LENS_AT(Px + Px_, Pd + Pd_);
		bvec2 on = lessThan(abs(off), vec2(s.x));
		vec2 least = mix(vec2(1e9), min(one, two), on), most = mix(vec2(-1e9), max(one, two), on);
		// where the side is touched: there its normal is across the ray, seen from where they all come together, F / turn.x (if that is in the cylinder they all meet it)
		vec3 F_ = wide.x * Ed + (wide.x * slope.x - at.x * turn.x) * Eu + (wide.x * gy + y[j] * turn.x) * En;
		vec2 F = F_.xy;
		float far2 = max(dot(F, F), GEO_TINY), w = s.x * turn.x, root = sqrt(max(far2 - w * w, 0.0));
		if (root <= 0.0 && abs(F_.z) < s.z * abs(turn.x)) {
			least.x = -1e9;
			most.x = 1e9;
		}
		if (root > 0.0) LOOP for (int k = -1; k <= 1; k += 2) {
			vec2 t = (w * F + float(k) * root * vec2(-F.y, F.x)) / far2;
			float up = y[j] - s.x * dot(N.xy, t);
			if (abs(up) >= s.z * abs(N.z)) continue;
			vec3 P = vec3(s.x * t, up / N.z);
			float p = LENS_AT(dot(P, Ex), dot(P, Ed));
			least.x = min(least.x, p);
			most.x = max(most.x, p);
		}
		lo[j] = min(least.x, least.y);
		hi[j] = max(most.x, most.y);
	}
	from = lo;
	upto = hi;
}

// A texel's middle ray: its frame and b, and a texel on, by how much more d goes along u and along nu, and b nu along nu and along u. A texel is taken for a rectangle
// along the ray's plane and across it: how it really lies in them changes an edge's blur by a twelfth
struct LensRay {
	vec3 d, u, nu;
	float b, du, dn, bn, bu;
};
// How much of a texel a thing covers. c: its middle, along d, u and nu; Ed, Eu, En: those along its axes. By two chords, where the thing is in the texel across the ray's
// plane: there a texel sees the less of it. part: about where in the texel that is, a rectangle as large (from and upto along the plane, then across it, of -0.5 .. 0.5); and
// middle: the mean of the chords' own, a place in the thing, that being convex.
// All is in the ray's own frame, where most of it is nought: written in R^4's xyz it took twice the headset's registers, and half as many texels at a time
float lens_share(LensRay q, int kind, vec3 c, vec3 Ed, vec3 Eu, vec3 En, vec3 size, out vec4 part, out vec2 middle) {
	// (by turned about so that the thing goes by along p)
	vec2 at = vec2(c.y + q.b, -c.z), by = vec2(q.bn - q.du * c.x, q.bu + q.dn * c.x), way = mix(vec2(-1.0), vec2(1.0), greaterThanEqual(by, vec2(0.0))), size_ = max(abs(by), vec2(1e-9));
	// The part of the texel where the thing may be: before and behind its middle the rays pass nearer or farther by what they turn. (By the texel's own size: where its rays come together
	// that is less than the last digit of how far off they pass)
	vec2 reach = vec2(lens_reach(kind, size, Eu), lens_reach(kind, size, En)) + 0.5 * abs(vec2(q.du, q.dn)) * lens_reach(kind, size, Ed),
			lo = max((-reach - at) / size_, vec2(-0.5)), hi = min((reach - at) / size_, vec2(0.5)), wide = hi - lo, mid = 0.5 * (lo + hi),
			turn = way * vec2(q.du, q.dn);
	part = vec4(0.0);
	middle = vec2(0.0);
	if (any(lessThanEqual(wide, vec2(0.0)))) return 0.0;
	// (a round one's chords where two tell the most, a box's in the middle of its halves)
	float apart = kind == 0 || kind == 3 ? 0.2887 : 0.25;
	vec2 from, upto;
	lens_chords(kind, size, Ed, Eu, En, at + size_ * mid, size_ * wide, turn * mid, turn * wide, apart, from, upto);
	from = clamp(from, vec2(-0.5), vec2(0.5));
	upto = max(clamp(upto, vec2(-0.5), vec2(0.5)), from);
	vec2 many = upto - from;
	float all_ = max(many.x + many.y, 1e-12);
	middle = way * (mid + wide * vec2(0.5 * dot(many, from + upto), apart * (many.y - many.x)) / all_);
	part = way.xxyy * vec4(mid.x + 0.5 * wide.x * vec2(from.x + from.y, upto.x + upto.y), lo.y, hi.y);
	part = vec4(min(part.xz, part.yw), max(part.xz, part.yw)).xzyw;
	return 0.5 * (many.x + many.y) * wide.x * wide.y;
}
// The texel's ray at at, from o along d (hardly longer than q.d). What a texel sees of a body is told by the one through its middle there: the texel's own middle ray may miss
// it, or run along a face and by a last digit meet that or the one it comes in by
void lens_ray(LensRay q, vec2 at, out vec3 o, out vec3 d) {
	o = -(q.b + at.x * q.bn) * q.u + at.y * q.bu * q.nu;
	d = q.d + at.x * q.du * q.u + at.y * q.dn * q.nu;
}
#endif

// Where a line through o along d first meets a body: how far along it from o; the outward normal; and a box's point there in its own [-1, 1]^3
float lens_first(int kind, vec3 c, mat3 E, vec3 s, vec3 o, vec3 d, out vec3 n, out vec3 box) {
	vec3 q = c - o;
	float to = dot(q, d) / dot(d, d);
	box = vec3(0.0);
	if (kind == 0) {
		q -= to * d;
		q *= min(s.x / max(length(q), 1e-9), 1.0);
		float deep = sqrt(max(s.x * s.x - dot(q, q), 0.0));
		n = -(q + deep * d) / s.x;
		return to - deep;
	}
	vec3 lo = -q * E, g = d * E, look = vec3(greaterThanEqual(g, vec3(0.0))) * 2.0 - 1.0, in_ = (-s - look * lo) / max(abs(g), vec3(1e-6));
	if (kind == 3) {
		float flat_ = max(length(g.xy), 1e-6), x = clamp((lo.x * g.y - lo.y * g.x) / (flat_ * s.x), -1.0, 1.0), y = sqrt(1.0 - x * x), side = -(dot(lo.xy, g.xy) / flat_ + s.x * y) / flat_;
		vec2 at = (x * vec2(g.y, -g.x) - y * g.xy) / flat_;
		n = in_.z > side ? -look.z * E[2] : at.x * E[0] + at.y * E[1];
		return max(side, in_.z);
	}
	float at = max(max(in_.x, in_.y), in_.z);
	vec3 on = at == in_.x ? vec3(1.0, 0.0, 0.0) : at == in_.y ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0);
	n = -(E * (look * on));
	// (no farther from the middle than the box goes: a chord's end is where an edge aslant is on the average, so a line along a face may pass the box by a hair and come to that face's plane
	// metres on)
	float deep = dot(s, abs(g));
	at = clamp(at, to - deep, to + deep);
	box = clamp((lo + at * g) / s, -1.0, 1.0);
	return at;
}

// How much of what a texel sees of a body is over the floor, which hides what of it light would come to under it. The ray through the middle of that, along d, meets the body high over the floor
// where its outward normal is n; u and nu: the texel's sides, wide: how much of either what it sees takes, there
float lens_over(float high, vec3 d, vec3 n, vec3 u, vec3 nu, vec2 wide) {
	float slant = d.z / min(dot(d, n), -0.02), rise = dot(abs(wide), abs(vec2(u.z - slant * dot(u, n), nu.z - slant * dot(nu, n))));
	return clamp(0.5 + high / max(rise, 1e-6), 0.0, 1.0);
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
