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

// Those of these bodies that may be nearer than far: what is further off even straight there hides nothing
uint zone_left(int v, uint bodies, float far) {
	uint left = 0u;
	vec4 E = ZONE_EYE(v);
	for (; bodies != 0u; bodies &= bodies - 1u) {
		int i = findLSB(bodies);
		if (distance(E, ZONE_ROW(i, 0)) - abs(ZONE_ROW(i, 6).w) < far) left |= 1u << uint(i);
	}
	return left;
}

#ifdef NEAR_SEARCH
const int ZONE_TURNS = 512;     // of each body the spans asked and their stretches, at most
const int ZONE_ASKED = 3;       // spans asked for the rays beside a tile's at most, or it may be there
const int ZONE_AIMED = 6;       // spans a square may be over, for zone_aim to find a place in it

// Body i as near_past asks for it, of the ray in the plane of en and t, off of whose normal, aside, its centre is, and those turned from
// it by no more than turned; body: its ZONE_ROW 6
NearBody zone_near_body(int i, vec4 body, vec3 en, vec3 t, vec3 aside, float off, float turned) {
	NearBody q;
	float along = dot(body.xyz, en);
	q.in_plane = dot(body.xyz, t);
	q.reach = abs(body.w);
	// (not by the difference of two squares, of which float32 leaves nothing in a throat a hundred metres wide)
	q.side = length(vec2(q.in_plane, off));
	q.az = geo_atan2(abs(off), q.in_plane);
	q.fat = turned * (q.side + q.reach);
	q.slip = turned * (abs(off) + turned * q.side);
	q.to = vec2(along, q.in_plane) / max(length(vec2(along, q.in_plane)), GEO_TINY20);
	q.along_ = along;
	q.up = ZONE_ROW(i, 8).w;
	float past = max(abs(off) - q.fat, 0.0);
	q.least = sqrt(max((q.reach - past) * (q.reach + past), 0.0));
	q.size = 0.0;
	q.across = q.off = q.along = q.round_ = vec3(0.0);
	if (body.w < 0.0) {
		// the meridian at its centre and where the ways turn there, by its axes: three vectors of the space's (zone_tangent), of which the plane's
		// own direction to the centre is a little off the centre's
		vec4 E1 = ZONE_ROW(i, 7), E2 = ZONE_ROW(i, 8);
		vec3 E3 = cross(E1.xyz, E2.xyz), c = body.xyz / max(length(body.xyz), GEO_TINY20);
		vec3 out_ = q.to.x * en + q.to.y * t, turn = q.to.x * t - q.to.y * en;
		float w = E2.w, r2 = max((1.0 - w) * (1.0 + w), 0.0), side = w > 0.0 ? -1.0 : 1.0, on = dot(out_, c), gone = dot(aside, c);
		// zone_tangent of (-w out_, sqrt(r2)) and of (aside, 0)
		vec3 up = -w * (out_ - on * c) + side * (r2 + w * w * on) * c, by = aside - (1.0 + side * w) * gone * c;
		q.size = E1.w;
		q.across = vec3(dot(E1.xyz, by), dot(E2.xyz, by), dot(E3, by));
		q.off = -off * q.across;
		q.along = vec3(dot(E1.xyz, up), dot(E2.xyz, up), dot(E3, up));
		q.round_ = vec3(dot(E1.xyz, turn), dot(E2.xyz, turn), dot(E3, turn));
	}
	return q;
}

// A ray as the search takes it: its plane's direction across the eye's and that plane's normal, and its place among the spans
struct ZoneRay {
	vec3 t;
	vec3 aside;
	float place;
	float chi;
};
ZoneRay zone_ray_of(vec4 e, vec2 parts, vec4 places, vec4 D) {
	ZoneRay r;
	float sa = length(D.yzw);
	r.chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x);
	r.place = zone_place(r.chi, parts, places);
	r.t = sa > 1e-7 ? D.yzw / sa : normalize(cross(e.yzw, abs(e.w) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	r.aside = cross(e.yzw, r.t);
	return r;
}
// its span and its place across that, -1..1
int zone_bin(ZoneRay r) { return int(r.place); }
float zone_across(ZoneRay r) { return 2.0 * (r.place - floor(r.place)) - 1.0; }

// What near_past leaves of the stretches of these bodies (bits) for a ray: the two that may show the soonest, the least the
// others may be on, and the bodies (bits) it may meet past their stretches
const uint ZONE_NONE = 0xffffffffu;
struct ZoneAsk {
	uint first;         // stretch | body << 14 | whether the eye is in it << 18, or ZONE_NONE
	uint second;
	vec3 soon;
	float other;        // the least any may be on but the first one's own body after that
	uint more;
	float past;         // ZONE_OF 1: the least any of those may be on past its stretches
};
#if defined(ZONE_ASK) || defined(ZONE_THIN)
// near: with wide (in chi and round the eye's direction, rad) also the bodies that rays may meet that are off this one by no more
ZoneAsk zone_ask(int v, vec4 e, vec2 parts, vec4 places, ZoneRay r, uint bodies, float far, vec2 wide, out uint near) {
	ZoneAsk k = ZoneAsk(ZONE_NONE, ZONE_NONE, vec3(1e9), 1e9, 0u, 1e9);
	near = 0u;
	int bin = zone_bin(r), first = bin, last = bin;
	float from = r.place, to = r.place;
#if ZONE_OF == 2
	from = zone_place(max(r.chi - wide.x, 0.0), parts, places);
	to = zone_place(min(r.chi + wide.x, GEO_PI), parts, places);
	first = int(from);
	last = int(to);
#endif
	// (a loop in a loop: a workgroup's rays are of one or two tiles, which have the same bodies)
	for (uint left = bodies; left != 0u; left &= left - 1u) {
		int i = int(findLSB(left));
		vec4 body = ZONE_ROW(i, 6);
		float off = dot(body.xyz, r.aside);
		NearBody q = zone_near_body(i, body, e.yzw, r.t, r.aside, off, wide.y);
		if (abs(off) >= abs(body.w) + q.fat) continue;
#if ZONE_OF == 2
		// its own span first, then the others of the rays within wide of it, by theirs that is the nearest to it. Next to the ray that winds
		// for ever there are so many that few are asked
		for (int j = 0; j <= last - first; j++) {
			if ((near >> uint(i) & 1u) != 0u && j > 0) break;
			if (j > ZONE_ASKED) {
				near |= 1u << uint(i);
				break;
			}
			int at_ = j == 0 ? bin : first + j - int(first + j <= bin);
#else
		{
			const int j = 0;
			int at_ = bin;
#endif
			vec4 span = ZONE_SPAN_AT(v, i, at_);
			if (q.az - wide.y > span.x && q.az + wide.y < span.y) continue;
			uint code = near_span_code(span);
			if (j == 0 && (code & NEAR_MORE) != 0u) k.more |= 1u << uint(i);
			bool within = (code & NEAR_IN) != 0u;
			if (within || (code & NEAR_MORE) != 0u) near |= 1u << uint(i);
			float at = clamp(r.place, float(at_), float(at_ + 1)), f = 2.0 * (at - float(at_)) - 1.0;
			float by = 2.0 * max(min(to, float(at_ + 1)) - at, at - max(from, float(at_)));
			uint begin = near_first(code), end = begin + near_many(code), n = begin;
			for (; n < end; n++) {
				float soon = 0.0;
				bool past = near_past(n, f, by, wide.y, q, soon);
				if (near_bad) {
					if (j == 0) k.more |= 1u << uint(i);
					near |= 1u << uint(i);
					break;
				}
				if (!within && (past || soon >= far)) continue;
				near |= 1u << uint(i);
				if (j > 0) break;
				uint one = n | uint(i) << 14 | uint(within) << 18;
				soon = max(soon, 0.0);
				// A body's stretches are in turn along the way: once it is met by one the later ones are of no use. So they never go before it
				bool same = k.first != ZONE_NONE && (k.first >> 14 & 15u) == uint(i);
				if (same) k.soon.x = min(k.soon.x, soon);
				else if (k.first != ZONE_NONE) k.other = min(k.other, max(soon, k.soon.x));
				if (!same && soon < k.soon.x) {
					k.soon = vec3(soon, k.soon.xy);
					k.second = k.first;
					k.first = one;
				} else if (soon < k.soon.y) {
					k.soon.yz = vec2(soon, k.soon.y);
					k.second = one;
				} else k.soon.z = min(k.soon.z, soon);
			}
#if ZONE_OF == 1
			// (they are in turn along the way: no sooner than the last of them known, as near its end as the ray's plane may put it)
			if ((k.more >> uint(i) & 1u) != 0u) {
				vec4 b = n > begin ? NEAR_ROW(n - 1u, NEAR_ROWS - 1) : vec4(0.0);
				k.past = min(k.past, max(b.x + f * b.y + unpackHalf2x16(floatBitsToUint(b.w)).x - abs(body.w), 0.0));
			}
#endif
		}
	}
	return k;
}
#endif

#ifdef ZONE_AGAIN
// What a ray sees of these bodies (bits), if nearer than far metres: the nearest (-1 none), and left, those it may meet yet past their stretches
struct ZoneSeen {
	int body;
	NearHit h;
	uint left;
};
// The nearest point so far of each of a workgroup's rays, and the way there: kept in registers through the search they would leave
// the headset room for fewer rays at once
shared vec4 s_best[128];
ZoneSeen zone_seen(int v, vec4 e, ZoneRay r, uint bodies, float far) {
	ZoneSeen s;
	s.body = -1;
	s.left = 0u;
	s.h.len = far;
	s.h.on = 0;
	uint me = gl_LocalInvocationIndex, left = bodies, n = 0u, end = 0u, met = 0u;
	float f = zone_across(r);
	int i = -1;
	bool within = false;
	NearBody q;
	// Each round looks along one stretch, every ray along its own next one. The GPU takes 64 rays through a program together: by a loop
	// over the bodies and one over the stretches all would go through what any one of them needs, and next to the ray that winds for
	// ever no two need the same.
	for (int turn = 0; turn < ZONE_TURNS; turn++) {
		for (int k = 0; n < end || left != 0u; k++) {
			if (n < end) {
				float soon = 0.0;
				bool past = near_past(n, f, 0.0, 0.0, q, soon);
				if (near_bad) {
					s.left |= 1u << uint(i);
					n = end;
					continue;
				}
				if (within || (!past && soon < s.h.len)) break;
				n++;
				continue;
			}
			i = int(findLSB(left));
			left &= left - 1u;
			vec4 body = ZONE_ROW(i, 6);
			float off = dot(body.xyz, r.aside);
			if (abs(off) >= abs(body.w)) continue;
			q = zone_near_body(i, body, e.yzw, r.t, r.aside, off, 0.0);
			vec4 span = ZONE_SPAN_AT(v, i, zone_bin(r));
			if (q.az > span.x && q.az < span.y) continue;
			uint code = near_span_code(span);
			within = (code & NEAR_IN) != 0u;
			if ((code & NEAR_MORE) != 0u) s.left |= 1u << uint(i);
			n = near_first(code);
			end = n + near_many(code);
		}
		if (n == end) break;
		NearHit h;
		if (near_meet(n, f, i, e.yzw, r.t, within, s.h.len, h)) {
			s.h.len = h.len;
			s.h.on = h.on;
			s.body = i;
			s_best[me] = h.at;
			s_best[64u + me] = h.dp;
			met |= 1u << uint(i);
			n = end;        // (a body's stretches are in turn along the way)
		} else n++;
	}
	s.left = zone_left(v, s.left & ~met, s.h.len);
	s.h.at = s_best[me];
	s.h.dp = s_best[64u + me];
	return s;
}
#endif

#ifdef ZONE_THIN
// Where in a square of texels an image of one of these bodies (bits), nearer than most, is, for one too thin for its corners to show. D: the ray of its
// middle, at: how chi and the angle round the eye's direction change across it and down. The stretches' last rows say how far off
// the bodies' centres the rays pass, and that changes evenly over a square: so the place in it that is nearest to an image's middle
// is that of the least squares. x and y, -0.5..0.5, and how far off it is there still by the body's reach; over 1, none is in it.
// Next to the ray that winds for ever a square is over dozens of spans, each a tenth narrower than the one before, and nothing changes evenly
// over it: there below nought if in one of them an image passes the square, by the pixel then, and 1e9 if none does. Below nought too if one passes
// it by a stretch of two copies of the body, whose parabola is no closer than how near either may be
vec3 zone_aim(int v, vec4 e, vec2 parts, vec4 places, vec4 D, mat2 at, uint bodies, float most) {
	vec3 best = vec3(0.0, 0.0, 1e9);
	float sa = length(D.yzw), chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x), wide = 0.5 * (abs(at[0].x) + abs(at[1].x));
	vec3 t = D.yzw / max(sa, 1e-9), aside = cross(e.yzw, t);
	float place = zone_place(chi, parts, places), from = zone_place(max(chi - wide, 0.0), parts, places), to = zone_place(min(chi + wide, GEO_PI), parts, places);
	float rate = (to - from) / max(2.0 * wide, 1e-9);
	int first = int(from), last = int(to), i = -1, k = last;
	bool winds = last - first >= ZONE_AIMED;
	float half_turn = 0.5 * (abs(at[0].y) + abs(at[1].y));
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
			// (its thinnest image is none, or thicker than a square is long)
			bool none = (code & NEAR_IN) != 0u || winds && near_least(code) > 100.0 * ZONE_THIN_LEAST;
			end = n + (none ? 0u : near_many(code));
			continue;
		}
		vec4 a = NEAR_ROW(n, NEAR_ROWS - 2);
		n++;
		int kind = int(a.w / NEAR_KIND + 0.5);
		if (kind == 0 || kind == int(NEAR_BAD)) {
			if (winds) return vec3(0.0, 0.0, -1.0);
			continue;
		}
		if (winds) {
			// how near any ray of the span passes it, by that parabola, and how far aside of the square's planes it is
			float lo = a.x - a.y + a.z, hi = a.x + a.y + a.z, gap = lo * hi <= 0.0 ? 0.0 : min(abs(lo), abs(hi));
			if (abs(a.y) < 2.0 * abs(a.z)) {
				float mid = a.x - 0.25 * a.y * a.y / a.z;
				gap = mid * lo <= 0.0 ? 0.0 : min(gap, abs(mid));
			}
			float away = (kind & 3) == 3 ? 0.0 : (kind & 3) == 1 ? abs(turn) : GEO_PI - abs(turn);
			float off = side * max((kind > 7 ? min(away, GEO_PI - away) : away) - half_turn, 0.0);
			if (gap * gap + off * off < 1.5 * reach * reach && NEAR_ROW(n - 1u, NEAR_ROWS - 1).x < most + 2.0 * reach) return vec3(0.0, 0.0, -1.0);
			continue;
		}
		float other = turn > 0.0 ? turn - GEO_PI : turn + GEO_PI, round_ = (kind & 3) == 3 ? 0.0 : ((kind & 3) == 1 ? turn : other), far = 1e9;
		if (kind > 7) round_ = abs(turn) < abs(other) ? turn : other;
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
			vec2 to_ = vec2(slope * to_chi - off, side * round_), size_ = max(vec2(dot(m_[0], m_[0]), dot(m_[1], m_[1])), vec2(GEO_TINY20));
			float det = m_[0].x * m_[1].y - m_[1].x * m_[0].y;
			if (abs(det) > 1e-6 * sqrt(size_.x * size_.y)) o = clamp(vec2(m_[1].y * to_.x - m_[1].x * to_.y, m_[0].x * to_.y - m_[0].y * to_.x) / det, -0.5, 0.5);
			for (int j = 0; j < 2; j++) {
				o.x = clamp(dot(to_ - m_[1] * o.y, m_[0]) / size_.x, -0.5, 0.5);
				o.y = clamp(dot(to_ - m_[0] * o.x, m_[1]) / size_.y, -0.5, 0.5);
			}
			far = length(m_ * o - to_) / reach;
		}
		// (how far on its middle is there)
		if (far >= min(best.z, 1.5) || NEAR_ROW(n - 1u, NEAR_ROWS - 1).x >= most + 2.0 * reach) continue;
		if (kind > 7) return vec3(0.0, 0.0, -1.0);
		best = vec3(o, far);
	}
	return best;
}
#endif
#endif
