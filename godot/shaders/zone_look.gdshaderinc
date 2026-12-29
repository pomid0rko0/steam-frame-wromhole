// What a ray of an eye sees of the bodies in the curved zone, by the stretches of the ways near them
// (zone_near.gdshaderinc): for the texels, and for the pixels at the bodies' outlines (zone_passes.gdshaderinc). The includer has
//   NEAR_ROW(n, row)       the rows of stretch n,
//   ZONE_SPAN_AT(v, i, k)  what span k of eye v has of body i (near_span),
//   ZONE_ROW(i, k)         a body's rows: C, E1, E2, (size, a cube's below 0; colour), E3, N,
//   ZONE_EYE(v)            eye v's point of R^4.

// How a body looks where a ray meets it: at P, on the way arrive there, on piece on. The colour; edge: a cube's look_box_edge, else -1; face: which of a cube's six, else 0
vec3 zone_shade(int i, vec4 P, vec4 arrive, int on, out float edge, out int face) {
	float out_ = length(P.xyz), l = P.w;
	if (on != 2) l = (P.w < 0.0 ? -1.0 : 1.0) * ((on & 1) == 0 ? g_prof.w + max(out_ - g_prof2.x, 0.0)
			: g_prof.z + g_prof.y * (2.0 * geo_asin(min(sqrt(max(out_ - g_prof.x, 0.0) / (2.0 * g_prof.y)), 1.0)) - g_prof2.w));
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
const int ZONE_TURNS = 512;     // of each body the spans asked and their stretches, at most
const int ZONE_FEW = 4;         // stretches a tile's ray looks along
const int ZONE_ASKED = 3;       // spans at most, or it may be there
const int ZONE_AIMED = 6;       // spans at most, for a thin image
// Body i as near_past asks for it, of the ray in the plane of en and t, off of whose normal, aside, its centre is; body: its ZONE_ROW 6.
// closer: a cube is looked at by its own sides
NearBody zone_near_body(int i, vec4 body, vec3 en, vec3 t, vec3 aside, float off, bool closer) {
	NearBody q;
	float along = dot(body.xyz, en);
	q.in_plane = dot(body.xyz, t);
	q.reach = abs(body.w);
	// (not by the difference of two squares, of which float32 leaves nothing in a throat a hundred metres wide)
	q.side = length(vec2(q.in_plane, off));
	q.az = geo_atan2(abs(off), q.in_plane);
	q.least = sqrt(max((q.reach - abs(off)) * (q.reach + abs(off)), 0.0));
	q.size = 0.0;
	q.off = q.along = q.round_ = vec3(0.0);
	if (body.w < 0.0 && closer) {
		// the meridian at its centre and where the ways turn there, by its axes: three vectors of the space's (zone_tangent), of which the plane's
		// own direction to the centre is a little off the centre's
		vec4 E1 = ZONE_ROW(i, 7), E2 = ZONE_ROW(i, 8);
		vec3 E3 = cross(E1.xyz, E2.xyz), c = body.xyz / max(length(body.xyz), GEO_TINY20);
		vec2 to = vec2(along, q.in_plane) / max(length(vec2(along, q.in_plane)), GEO_TINY20);
		vec3 out_ = to.x * en + to.y * t, turn = to.x * t - to.y * en;
		float w = E2.w, r2 = max((1.0 - w) * (1.0 + w), 0.0), side = w > 0.0 ? -1.0 : 1.0, on = dot(out_, c), gone = dot(aside, c);
		// zone_tangent of (-w out_, sqrt(r2)) and of (aside, 0)
		vec3 up = -w * (out_ - on * c) + side * (r2 + w * w * on) * c, by = aside - (1.0 + side * w) * gone * c;
		q.size = E1.w;
		q.off = -off * vec3(dot(E1.xyz, by), dot(E2.xyz, by), dot(E3, by));
		q.along = vec3(dot(E1.xyz, up), dot(E2.xyz, up), dot(E3, up));
		q.round_ = vec3(dot(E1.xyz, turn), dot(E2.xyz, turn), dot(E3, turn));
	}
	return q;
}

struct ZoneSeen {
	int body;          // the nearest one on the ray's way, -1 none
	float way;         // the way there
	int on;            // the piece of it, and the point and the way there
	vec4 at;
	vec4 dp;
	uint near;         // those (bits) that a ray within wide of this one may meet, be they behind it or not
	uint left;         // the bodies (bits) it may meet yet, past their stretches
	float off;         // how far it is off the ray that winds round the throat for ever, rad
};

// Those of these bodies that may be nearer than far: what is further off even straight there hides nothing
uint zone_left(int v, uint bodies, float far) {
	uint left = 0u;
	vec4 E = ZONE_EYE(v);
	for (; bodies != 0u; bodies &= bodies - 1u) {
		int i = findLSB(bodies);
		if (distance(E, ZONE_ROW(i, 0)) - zone_reach(ZONE_ROW(i, 3).x < 0.0, abs(ZONE_ROW(i, 3).x)) < far) left |= 1u << uint(i);
	}
	return left;
}

// The nearest point so far of each of a workgroup's rays, and the way there: kept in registers through the search they would leave
// the headset room for fewer rays at once
shared vec4 s_best[128];

// D: the ray of eye v at l = e.x, n = e.yzw, a tangent vector there; parts, places: that eye's zone_parts and zone_places;
// bodies: those to look for (bits), if nearer than far metres; wide: how far from it the rays near it are that are asked about
// too (near), in chi and round the eye's direction, rad; few: stretches it looks along at most
ZoneSeen zone_seen(int v, vec4 e, vec2 parts, vec4 places, vec4 D, uint bodies, float far, vec2 wide, int few) {
	ZoneSeen s;
	s.body = -1;
	s.near = 0u;
	s.left = 0u;
	float sa = length(D.yzw);
	vec3 t = sa > 1e-7 ? D.yzw / sa : normalize(cross(e.yzw, abs(e.w) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), aside = cross(e.yzw, t);
	float chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x), place = zone_place(chi, parts, places), from = place, to = place;
	if (wide.x > 0.0) {
		from = zone_place(max(chi - wide.x, 0.0), parts, places);
		to = zone_place(min(chi + wide.x, GEO_PI), parts, places);
	}
	int bin = int(place), first = int(from), last = int(to);
	s.off = abs(chi - parts.x);
	float turned = wide.y;
	s.way = far;
	uint me = gl_LocalInvocationIndex;
	// Each round looks along one stretch, every ray along its own next one. The GPU takes 64 rays through a program together: by a loop
	// over the bodies, one over the spans and one over the stretches all would go through what any one of them needs, and next to
	// the ray that winds for ever no two need the same.
	uint left = bodies, n = 0u, end = 0u, code = 0u;
	int i = -1, j = 0, met = 0;     // the body (-1, the next is to be taken), which of its spans, and what is known of it: near_meet's
	float round_ = 0.0, f = 0.0, soon = 0.0;
	NearBody q;
	vec2 by = vec2(0.0);
	bool plane = false;             // the ray's own plane passes it
	for (int turn = 0; turn < ZONE_TURNS; turn++) {
		for (int k = 0; n < end || left != 0u || i >= 0; k++) {
			if (n < end) {
				if ((code & NEAR_IN) != 0u || (!near_past(n, f, by.x, turned, q, soon) && soon < far)) break;
				n++;
				continue;
			}
			if (i >= 0) {
				// that was a span of it: its own first, then the others of the rays within wide of it, by theirs that is the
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
				vec4 body = ZONE_ROW(i, 6);
				float off = dot(body.xyz, aside);
				q = zone_near_body(i, body, e.yzw, t, aside, off, false);
				off = abs(off);
				round_ = turned * (q.side + q.reach);
				plane = off < q.reach;
				float past = max(off - round_, 0.0);
				q.least = sqrt(max((q.reach - past) * (q.reach + past), 0.0)) + round_;
				if (off >= q.reach + round_) {
					i = -1;
					continue;
				}
				j = 0;
				met = 0;
			}
			int k_ = j == 0 ? bin : first + j - int(first + j <= bin);
			vec4 span = ZONE_SPAN_AT(v, i, k_);
			code = near_span_code(span);
			if (q.az - turned > span.x && q.az + turned < span.y || !near_any(code)) code = 0u;
			n = near_first(code);
			end = n + near_many(code);
			float at = clamp(place, float(k_), float(k_ + 1));
			by = (code & NEAR_IN) != 0u ? vec2(0.0) : vec2(2.0 * max(min(to, float(k_ + 1)) - at, at - max(from, float(k_))), round_);
			f = 2.0 * (at - float(k_)) - 1.0;
		}
		if (n == end) break;
		if (turn == few) {
			s.near |= left | 1u << uint(i);
			s.left |= left | (j == 0 || met == 0 ? 1u << uint(i) : 0u);
			break;
		}
		NearHit one;
		int got = near_meet(n, f, i, e.yzw, t, by, (code & NEAR_IN) != 0u, vec2(far, s.way), one);
		if (got == 2 && j == 0) {
			s.way = one.len;
			s.on = one.on;
			s.body = i;
			s_best[me] = one.at;
			s_best[64u + me] = one.dp;
		}
		met = max(met, got);
		n = met == 2 ? end : n + 1u;
	}
	s.left = zone_left(v, s.left, s.way);
	s.at = s_best[me];
	s.dp = s_best[64u + me];
	return s;
}

#ifdef ZONE_QUEUE
// The same for the 64 rays of a workgroup together, each on its own (no wide). Of the stretches its bodies have for it a ray looks
// along one or two that near_past leaves, another along seven, and the GPU takes them all through as many as the last needs. So
// they put theirs on one list (zone_ask) and go through that whosever each is (zone_answer). A barrier between the two.
// The first 64 are each ray's own nearest by near_past: of the rest most turn out to be further on than what is there.
const uint ZONE_QUEUE_ROOM = 384u;
shared uvec2 s_ask[ZONE_QUEUE_ROOM];    // stretch | ray << 14 | body << 20 | whether the eye is in it << 24, or ZONE_NONE; no nearer than so far on (a float's bits)
const uint ZONE_NONE = 0xffffffffu;
shared uint s_again[ZONE_QUEUE_ROOM];   // those of the rest that may yet be nearer than what the first show
shared uint s_agains;
shared float s_place[64];               // each ray's place across its span
shared uint s_asked;
shared vec4 s_plane[64];                // each ray's plane's direction across the eye's, and which eye
shared uint s_far[64];                  // how far on the nearest is (a float's bits)
shared uint s_met[64];                  // the bodies (bits) met
shared uint s_hit[64];                  // that nearest: its body | the piece of the way << 5; the point and the way there
shared vec4 s_at[64];
shared vec4 s_dp[64];

void zone_queue(uint ray) {
	if (ray == 0u) {
		s_asked = 64u;
		s_agains = 0u;
	}
	s_ask[ray] = uvec2(ZONE_NONE, 0u);
	s_met[ray] = 0u;
	s_far[ray] = 0u;
}

// Returns the bodies (bits) it may meet past their stretches, and from bit 16 on those that had no room on the list; off: ZoneSeen's
uint zone_ask(uint ray, int v, vec4 e, vec2 parts, vec4 places, vec4 D, uint bodies, float far, out float off_limit) {
	float sa = length(D.yzw), chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x), place = zone_place(chi, parts, places);
	vec3 t = sa > 1e-7 ? D.yzw / sa : normalize(cross(e.yzw, abs(e.w) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), aside = cross(e.yzw, t);
	int bin = int(place);
	float f = 2.0 * (place - float(bin)) - 1.0;
	off_limit = abs(chi - parts.x);
	s_plane[ray] = vec4(t, float(v));
	s_place[ray] = f;
	s_far[ray] = floatBitsToUint(max(far, 0.0));
	uint more = 0u;
	uvec2 first = uvec2(ZONE_NONE, floatBitsToUint(1e9));
	// (a loop in a loop: a workgroup's rays are of one or two tiles, which have the same bodies)
	for (uint left = bodies; left != 0u; left &= left - 1u) {
		int i = int(findLSB(left));
		vec4 body = ZONE_ROW(i, 6);
		float off = dot(body.xyz, aside);
		if (abs(off) >= abs(body.w)) continue;
		NearBody q = zone_near_body(i, body, e.yzw, t, aside, off, true);
		vec4 span = ZONE_SPAN_AT(v, i, bin);
		if (q.az > span.x && q.az < span.y) continue;
		uint code = near_span_code(span);
		if ((code & NEAR_MORE) != 0u) more |= 1u << uint(i);
		bool within = (code & NEAR_IN) != 0u;
		uint n = near_first(code), end = n + near_many(code);
		for (; n < end; n++) {
			float soon = 0.0;
			if (!within && (near_past(n, f, 0.0, 0.0, q, soon) || soon >= far)) continue;
			uvec2 one = uvec2(n | ray << 14 | uint(i) << 20 | uint(within) << 24, floatBitsToUint(max(soon, 0.0)));
			if (one.y < first.y) {
				uvec2 was = first;
				first = one;
				one = was;
			}
			if (one.x == ZONE_NONE) continue;
			uint at = atomicAdd(s_asked, 1u);
			if (at < ZONE_QUEUE_ROOM) s_ask[at] = one;
			else more |= 65536u << (one.x >> 20 & 15u);
		}
	}
	s_ask[ray] = first;
	return more;
}

void zone_answer(uint me) {
	// (one loop, so that the search is in the program once: past some two thousand instructions the headset waits for them)
	for (uint a = me;; a += 64u) {
		uint at = a < 64u ? a : (a - 64u < s_agains ? s_again[a - 64u] : ZONE_NONE), ray = 64u;
		uvec2 q = at == ZONE_NONE ? uvec2(ZONE_NONE) : s_ask[at];
		int i = int(q.x >> 20 & 15u);
		NearHit h;
		if (q.x != ZONE_NONE) {
			ray = q.x >> 14 & 63u;
			vec4 plane = s_plane[ray];
			if (near_meet(q.x & 0x3fffu, s_place[ray], i, EYE(0, uint(plane.w)).yzw, plane.xyz, vec2(0.0), (q.x >> 24) != 0u, vec2(uintBitsToFloat(s_far[ray])), h) == 2) {
				atomicMin(s_far[ray], floatBitsToUint(h.len));
				atomicOr(s_met[ray], 1u << uint(i));
			} else ray = 64u;
		}
		barrier();
		if (ray < 64u && floatBitsToUint(h.len) == s_far[ray]) {
			s_hit[ray] = uint(i) | uint(h.on) << 5;
			s_at[ray] = h.at;
			s_dp[ray] = h.dp;
		}
		if (a < 64u) for (uint k = 64u + me; k < min(s_asked, ZONE_QUEUE_ROOM); k += 64u) if (s_ask[k].y < s_far[s_ask[k].x >> 14 & 63u]) s_again[atomicAdd(s_agains, 1u)] = k;
		barrier();
		if (a - me >= s_agains) break;
	}
}

// What the ray sees then; more and off: zone_ask's
ZoneSeen zone_seen_of(uint ray, int v, uint more, float off) {
	ZoneSeen s;
	s.near = 0u;
	s.off = off;
	s.way = uintBitsToFloat(s_far[ray]);
	// (of one without room the nearest stretch may be missing, met or not)
	s.left = more & 0xffffu & ~s_met[ray] | more >> 16;
	s.body = -1;
	if (s_met[ray] != 0u) {
		s.body = int(s_hit[ray] & 31u);
		s.at = s_at[ray];
		s.dp = s_dp[ray];
		s.on = int(s_hit[ray] >> 5);
	}
	s.left = zone_left(v, s.left, s.way);
	return s;
}
#endif

#ifdef ZONE_THIN
// Where in a square of texels an image of one of these bodies (bits) is, for one too thin for its corners to show. D: the ray of its
// middle, at: how chi and the angle round the eye's direction change across it and down. The stretches' last rows say how far off
// the bodies' centres the rays pass, and that changes evenly over a square: so the place in it that is nearest to an image's middle
// is that of the least squares. x and y, -0.5..0.5, and how far off it is there still by the body's reach; over 1, none is in it
vec3 zone_aim(int v, vec4 e, vec2 parts, vec4 places, vec4 D, mat2 at, uint bodies) {
	vec3 best = vec3(0.0, 0.0, 1e9);
	float sa = length(D.yzw), chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x), wide = 0.5 * (abs(at[0].x) + abs(at[1].x));
	vec3 t = D.yzw / max(sa, 1e-9), aside = cross(e.yzw, t);
	float place = zone_place(chi, parts, places), from = zone_place(max(chi - wide, 0.0), parts, places), to = zone_place(min(chi + wide, GEO_PI), parts, places);
	float rate = (to - from) / max(2.0 * wide, 1e-9);
	int first = int(from), last = min(int(to), int(from) + ZONE_AIMED - 1), i = -1, k = last;
	vec4 C = vec4(0.0);
	float side = 0.0, reach = 1.0, turn = 0.0;
	uint left = bodies, n = 0u, end = 0u;
	for (int m = 0; m < ZONE_TURNS; m++) {
		if (n == end) {
			// the next span of the body, or the next body's first
			if (k == last) {
				if (left == 0u) break;
				i = int(findLSB(left));
				left &= left - 1u;
				C = ZONE_ROW(i, 0);
				float size = ZONE_ROW(i, 3).x;
				vec2 beside = vec2(dot(C.xyz, t), dot(C.xyz, aside));
				side = length(beside);
				reach = zone_reach(size < 0.0, abs(size));
				turn = geo_atan2(beside.y, beside.x);
				k = first - 1;
			}
			k++;
			uint code = near_span_code(ZONE_SPAN_AT(v, i, k));
			n = near_first(code);
			end = n + ((code & NEAR_IN) != 0u ? 0u : near_many(code));
			continue;
		}
		vec4 a = NEAR_ROW(n, NEAR_ROWS - 2);
		n++;
		int kind = int(a.w / NEAR_KIND + 0.5);
		if (kind == 0) continue;
		float round_ = (kind & 3) == 3 ? 0.0 : ((kind & 3) == 1 ? turn : (turn > 0.0 ? turn - GEO_PI : turn + GEO_PI)), far = 1e9;
		vec2 o = vec2(0.0);
		// by how that changes at the middle, then at the place that gives
		for (int step = 0; step < 2; step++) {
			float to_chi = at[0].x * o.x + at[1].x * o.y, f = 2.0 * (zone_place(clamp(chi + to_chi, 0.0, GEO_PI), parts, places) - float(k)) - 1.0;
			// (past the span's ends a line)
			float g = clamp(f, -1.0, 1.0), slope = a.y + 2.0 * g * a.z, off = a.x + g * (a.y + g * a.z) + (f - g) * slope;
			slope *= 2.0 * rate;
			// (thinner than that no image is looked for)
			if (2.0 * reach < ZONE_THIN_LEAST * abs(slope)) break;
			// |m o - to_| least for o in the square
			mat2 m_ = mat2(slope * at[0].x, side * at[0].y, slope * at[1].x, side * at[1].y);
			vec2 to_ = vec2(slope * to_chi - off, side * round_), size_ = max(vec2(dot(m_[0], m_[0]), dot(m_[1], m_[1])), vec2(1e-18));
			float det = m_[0].x * m_[1].y - m_[1].x * m_[0].y;
			if (abs(det) > 1e-6 * sqrt(size_.x * size_.y)) o = clamp(vec2(m_[1].y * to_.x - m_[1].x * to_.y, m_[0].x * to_.y - m_[0].y * to_.x) / det, -0.5, 0.5);
			for (int j = 0; j < 2; j++) {
				o.x = clamp(dot(to_ - m_[1] * o.y, m_[0]) / size_.x, -0.5, 0.5);
				o.y = clamp(dot(to_ - m_[0] * o.x, m_[1]) / size_.y, -0.5, 0.5);
			}
			far = length(m_ * o - to_) / reach;
		}
		if (far < best.z) best = vec3(o, far);
	}
	return best;
}
#endif
#endif
