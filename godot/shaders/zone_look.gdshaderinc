// What a ray of an eye sees of the bodies in the curved zone, by the stretches of the ways near them
// (zone_near.gdshaderinc): for the texels, and for the pixels at the bodies' outlines (zone_passes.gdshaderinc). The includer has
//   NEAR_ROW(n, row)       the rows of stretch n,
//   ZONE_SPAN_AT(v, i, k)  what span k of eye v has of body i (near_span),
//   ZONE_ROW(i, k)         a body's rows: C, E1, E2, (size, a cube's below 0; colour), E3, N,
//   ZONE_EYE(v)            eye v's point of R^4.

// How a body looks where a ray meets it: at in the ray's plane (across en by t), on the way dp there, on piece on. The
// colour; edge: a cube's look_box_edge, else -1; face: which of a cube's six, else 0
vec3 zone_shade(int i, vec3 en, vec3 t, vec3 at, vec3 dp, int on, out float edge, out int face) {
	float out_ = length(at.xy), l = at.z;
	if (on != 2) l = (at.z < 0.0 ? -1.0 : 1.0) * ((on & 1) == 0 ? g_prof.w + max(out_ - g_prof2.x, 0.0)
			: g_prof.z + g_prof.y * (2.0 * geo_asin(min(sqrt(max(out_ - g_prof.x, 0.0) / (2.0 * g_prof.y)), 1.0)) - g_prof2.w));
	vec4 P = vec4(at.x * en + at.y * t, at.z), arrive = normalize(vec4(dp.x * en + dp.y * t, dp.z));
	vec4 N = geo_normal(P), sun = look_sun4(l), up = vec4(0.0, 0.0, 1.0, 0.0) - N.z * N, sc = ZONE_ROW(i, 3);
	sun -= dot(sun, N) * N;
	vec4 o = P - ZONE_ROW(i, 0), n = o;
	edge = -1.0;
	face = 0;
	if (sc.x < 0.0) {
		vec4 E1 = ZONE_ROW(i, 1), E2 = ZONE_ROW(i, 2), E3 = ZONE_ROW(i, 4);
		vec3 box = vec3(dot(o, E1), dot(o, E2), dot(o, E3)) / -sc.x, a = abs(box);
		face = a.x >= a.y && a.x >= a.z ? 1 : (a.y >= a.z ? 2 : 3);
		n = face == 1 ? E1 : (face == 2 ? E2 : E3);
		if ((face == 1 ? box.x : (face == 2 ? box.y : box.z)) < 0.0) {
			n = -n;
			face += 3;
		}
		edge = look_box_edge(box);
	}
	n = normalize(n - dot(n, N) * N);
	sun *= inversesqrt(max(dot(sun, sun), 1e-12));
	up *= inversesqrt(max(dot(up, up), 1e-12));
	return look_body(sc.yzw, dot(n, sun), dot(n, up), -dot(n, arrive), l);
}

// Half a cube's width along a: its ball reaches up to 1.73 of the half size, and a ray whose plane passes the cube itself by
// need not look for it
float zone_width(int i, float size, vec3 a) {
	return 1.02 * size * (abs(dot(ZONE_ROW(i, 1).xyz, a)) + abs(dot(ZONE_ROW(i, 2).xyz, a)) + abs(dot(ZONE_ROW(i, 4).xyz, a)) + abs(dot(ZONE_ROW(i, 5).xyz, a)));
}

#ifdef NEAR_SEARCH
const int ZONE_TURNS = 512;      // of each body the spans asked and their stretches, at most
const int ZONE_FEW = 3;         // stretches a tile's ray looks along
const int ZONE_ASKED = 3;     // spans at most, or it may be there
struct ZoneSeen {
	int body;          // the nearest one on the ray's way, -1 none
	float way;         // the way there
	int on;            // the piece of it, and the point and the way there in the ray's plane
	vec3 at;
	vec3 dp;
	vec3 t;            // the plane's direction across en
	uint near;         // those (bits) that a ray no more than wide off this one may meet, be they behind it or not
	uint left;         // the bodies (bits) it may meet yet, past their stretches
	float off;         // how far it is off the ray that winds round the throat for ever, rad
};

// D: the ray of eye v at l = e.x, n = e.yzw, a tangent vector there; parts, places: that eye's zone_parts and zone_places; bodies: those to look for (bits), if nearer than far
// metres; wide: radians
ZoneSeen zone_seen(int v, vec4 e, vec2 parts, vec4 places, vec4 D, uint bodies, float far, float wide) {
	ZoneSeen s;
	s.body = -1;
	s.near = 0u;
	s.left = 0u;
	float sa = length(D.yzw);
	s.t = sa > 1e-7 ? D.yzw / sa : normalize(cross(e.yzw, abs(e.w) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	vec3 aside = cross(e.yzw, s.t);
	float chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x), place = zone_place(chi, parts, places), from = place, to = place;
	if (wide > 0.0) {
		from = zone_place(max(chi - wide, 0.0), parts, places);
		to = zone_place(min(chi + wide, GEO_PI), parts, places);
	}
	int bin = int(place), first = int(from), last = int(to);
	// how far round the eye's direction such a ray's plane may be turned
	s.off = abs(chi - parts.x);
	float turned = wide > 0.0 ? min(wide * length(D) / max(sa, 1e-6 * length(D)), GEO_PI) : 0.0;
	NearHit h;
	h.len = far;
	// Each round looks along one stretch, every ray along its own next one. The GPU takes 64 rays through a program together: by a loop
	// over the bodies, one over the spans and one over the stretches all would go through what any one of them needs, and next to
	// the ray that winds for ever no two need the same.
	uint left = bodies, n = 0u, end = 0u, code = 0u;
	int i = -1, j = 0, met = 0;     // the body (-1, the next is to be taken), which of its spans, and what is known of it: near_meet's
	float az = 0.0, round_ = 0.0, f = 0.0, side = 0.0, reach = 0.0, least = 0.0;
	vec2 by = vec2(0.0);
	bool plane = false;             // the ray's own plane passes it
	for (int turn = 0; turn < ZONE_TURNS; turn++) {
		for (int k = 0; n < end || left != 0u || i >= 0; k++) {
			if (n < end) {
				if ((code & NEAR_IN) != 0u || !near_past(n, f, by.x, side, az, turned, least, reach)) break;
				n++;
				continue;
			}
			if (i >= 0) {
				// that was a span of it: its own first, then the others of the rays no more than wide off it, by theirs that is the
				// nearest to it. Next to the ray that winds for ever there are so many that few are asked
				uint bit = 1u << uint(i);
				if (met != 0 || (code & NEAR_MORE) != 0u) s.near |= bit;
				if ((code & NEAR_MORE) != 0u && met < 2 && j == 0 && plane) s.left |= bit;
				j++;
				// (an eye in the body: its other spans are it too)
				bool done = met != 0 || (code & (NEAR_MORE | NEAR_IN)) != 0u || j > last - first;
				if (!done && j > ZONE_ASKED) s.near |= bit;
				if (done || j > ZONE_ASKED) {
					i = -1;
					continue;
				}
			} else {
				i = int(findLSB(left));
				left &= left - 1u;
				vec4 C = ZONE_ROW(i, 0), sc = ZONE_ROW(i, 3);
				bool cube = sc.x < 0.0;
				float along = dot(C.xyz, e.yzw), off = abs(dot(C.xyz, aside));
				reach = zone_reach(cube, abs(sc.x));
				side = sqrt(max(dot(C.xyz, C.xyz) - along * along, 0.0));
				round_ = wide > 0.0 ? turned * (side + reach) : 0.0;
				plane = off < reach;
				float past = max(off - round_, 0.0);
				least = sqrt(max((reach - past) * (reach + past), 0.0)) + round_;
				// (nor one whose colour a GPU got wrong)
				if (off >= reach + round_ || !(min(sc.y, min(sc.z, sc.w)) >= 0.0) || (cube && off >= round_ + zone_width(i, abs(sc.x), aside))) {
					i = -1;
					continue;
				}
				// how far this ray's plane is turned from that of the body's centre, for the span's bounds
				az = geo_acos(clamp(dot(C.xyz - along * e.yzw, s.t) / max(side, GEO_TINY20), -1.0, 1.0));
				j = 0;
				met = 0;
			}
			int k_ = j == 0 ? bin : first + j - int(first + j <= bin);
			vec4 span = ZONE_SPAN_AT(v, i, k_);
			code = near_span_code(span);
			if (az - turned > span.x && az + turned < span.y || !near_any(code)) code = 0u;
			n = near_first(code);
			end = n + near_many(code);
			float at = clamp(place, float(k_), float(k_ + 1));
			by = (code & NEAR_IN) != 0u ? vec2(0.0) : vec2(2.0 * max(min(to, float(k_ + 1)) - at, at - max(from, float(k_))), round_);
			f = 2.0 * (at - float(k_)) - 1.0;
		}
		if (n == end) break;
		// (such a tile is one to be searched by its texels: what else may be there is not asked)
		if (wide > 0.0 && turn == ZONE_FEW) {
			s.near |= left | 1u << uint(i);
			s.left |= left | (j == 0 || met == 0 ? 1u << uint(i) : 0u);
			break;
		}
		vec2 there;
		int got = near_meet(n, f, i, e.yzw, s.t, by, (code & NEAR_IN) != 0u, vec2(far, h.len), there);
		if (got == 2 && j == 0) {
			h = NearHit(there.x, n, vec2(f, there.y));
			s.body = i;
		}
		met = max(met, got);
		n = met == 2 ? end : n + 1u;
	}
	// what is further off than the body it met, even straight there, does not hide it
	vec4 E = ZONE_EYE(v);
	for (uint b = s.left; b != 0u; b &= b - 1u) {
		int i = findLSB(b);
		if (distance(E, ZONE_ROW(i, 0)) - zone_reach(ZONE_ROW(i, 3).x < 0.0, abs(ZONE_ROW(i, 3).x)) >= h.len) s.left &= ~(1u << uint(i));
	}
	s.way = h.len;
	if (s.body >= 0) near_point_of(h, s.at, s.dp, s.on);
	return s;
}
#endif
