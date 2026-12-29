// What a ray of an eye sees of the bodies in the curved zone, by the stretches of the ways near them
// (zone_near.gdshaderinc): for the texels, and for the pixels at the bodies' outlines (zone_passes.gdshaderinc). The includer has
//   NEAR_ROW(n, row)       the rows of stretch n,
//   ZONE_SPAN_AT(v, i, k)  what span k of eye v has of body i (near_span),
//   ZONE_ROW(i, k)         a body's rows: C, E1, E2, (size, a cube's below 0; colour), E3, N.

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
const int ZONE_ASKED = 20;
struct ZoneSeen {
	int body;          // the nearest one on the ray's way, -1 none
	float way;         // the way there
	int on;            // the piece of it, and the point and the way there in the ray's plane
	vec3 at;
	vec3 dp;
	vec3 t;            // the plane's direction across en
	bool near;         // a ray no more than wide off this one may see another by the stretches
	bool more;         // or past them
	uint left;         // the bodies (bits) it may meet yet, past their stretches
	float off;         // how far it is off the ray that winds round the throat for ever, rad
};

// D: the ray of eye v at l = e.x, n = e.yzw, a tangent vector there; parts, places: that eye's zone_parts and zone_places; bodies: those to look for (bits), if nearer than far
// metres; wide: radians
ZoneSeen zone_seen(int v, vec4 e, vec2 parts, vec4 places, vec4 D, uint bodies, float far, float wide) {
	ZoneSeen s;
	s.body = -1;
	s.near = false;
	s.more = false;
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
	for (uint left = bodies; left != 0u; left &= left - 1u) {
		int i = int(findLSB(left));
		vec4 C = ZONE_ROW(i, 0), sc = ZONE_ROW(i, 3);
		bool cube = sc.x < 0.0;
		float along = dot(C.xyz, e.yzw), off = abs(dot(C.xyz, aside)), reach = zone_reach(cube, abs(sc.x));
		float round_ = wide > 0.0 ? turned * (sqrt(max(dot(C.xyz, C.xyz) - along * along, 0.0)) + reach) : 0.0;
		// (nor one whose colour a GPU got wrong)
		if (off >= reach + round_ || !(min(sc.y, min(sc.z, sc.w)) >= 0.0)) continue;
		if (cube && off >= round_ + zone_width(i, abs(sc.x), aside)) continue;
		ZoneBody q = zone_body(cube, C, ZONE_ROW(i, 1), ZONE_ROW(i, 2), ZONE_ROW(i, 4), ZONE_ROW(i, 5), abs(sc.x), e.yzw, s.t);
		// how far this ray's plane is turned from that of the body's centre, for the span's bounds
		float az = geo_acos(clamp(dot(C.xyz - along * e.yzw, s.t) / sqrt(max(dot(C.xyz, C.xyz) - along * along, GEO_TINY20)), -1.0, 1.0));
		// Its own span first, then the others of the rays no more than wide off it, by theirs that is the nearest to it. Next to
		// the ray that winds for ever there are so many that none is asked
		int met = 0;
		for (int j = 0; j <= last - first && met == 0; j++) {
			if (j > ZONE_ASKED) {
				met = 1;
				break;
			}
			int k = j == 0 ? bin : first + j - int(first + j <= bin);
			vec4 span = ZONE_SPAN_AT(v, i, k);
			uint code = near_span_code(span);
			if (az - turned > span.x && az + turned < span.y || !near_any(code)) continue;
			bool within = (code & NEAR_IN) != 0u;
			float at = clamp(place, float(k), float(k + 1));
			vec2 round2 = within ? vec2(0.0) : vec2(2.0 * max(min(to, float(k + 1)) - at, at - max(from, float(k))), round_);
			NearHit g = h;
			for (uint n = near_first(code), end = n + near_many(code); n < end && met < 2; n++) met = max(met, near_meet(n, 2.0 * (at - float(k)) - 1.0, q, round2, within, g));
			if (j > 0) met = min(met, 1);
			else if (met == 2) h = g;
			if ((code & NEAR_MORE) != 0u && met < 2) {
				s.more = true;
				if (j == 0 && off < reach) s.left |= 1u << uint(i);
			}
			// (an eye in the body: its other spans are it too)
			if (within) break;
		}
		if (met == 2) {
			s.body = i;
			continue;
		}
		s.near = s.near || met != 0;
	}
	s.way = h.len;
	s.on = h.on;
	s.at = h.p;
	s.dp = h.dp;
	return s;
}
#endif
