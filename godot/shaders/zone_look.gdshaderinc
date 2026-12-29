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
	q.over = off;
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
const float BRINK_FAR = 1.0;        // texels from an outline to a ray that has it. No place between four is further than 0.71 from one of them
#ifdef ZONE_BRINKS
// The outline nearest to a texel's ray: so many texels off, below nought if the ray meets that body, and which way on the texture that grows;
// how far on the body is there. rough: by more than the squares between the texels may be off
struct ZoneBrink {
	float off;
	vec2 to;
	float on;
	int body;           // -1: none within BRINK_FAR
	bool rough;
};
struct ZoneBrinks {
	ZoneBrink a;        // the nearest
	ZoneBrink b;        // that of another image
	float next;         // and how many texels off the next one's is
};
const float BRINK_ROUGH = 0.4;      // pixels, or a tenth of a texel, that the squares' outlines may be off
// Takes that of body i on stretch n, if nearer. turns: how chi and the angle round the
// eye's direction change with each of a texel's sides; rate: the place across the span with chi; s: how many pixels a texel is long
void zone_brink(inout ZoneBrinks k, int i, uint n, float f, float rate, float step_, float aside, NearBody q, mat2 turns, float s, float far) {
	vec4 a = NEAR_ROW(n, NEAR_ROWS - 2), b = NEAR_ROW(n, NEAR_ROWS - 1);
	int kind = int(a.w / NEAR_KIND + 0.5);
	vec2 way = unpackHalf2x16(floatBitsToUint(b.z));
	if (kind == 5 && q.az > 0.5 * GEO_PI || kind == 6 && q.az < 0.5 * GEO_PI) return;
	if (kind == 0 || kind > 7 || way.x >= NEAR_ASKEW) {
		// Nothing says where its outline is, but how near it may be: the squares on that side are for rays
		float soon = b.x, g = clamp(f, -1.0, 1.0), d = 0.0, off = 0.0;
		vec2 to = vec2(0.7);
		if (kind != int(NEAR_BAD) && near_past(n, f, 0.8 * step_, 0.0, q, soon) || soon >= 1.5 * far) return;
		if (kind > 7 && kind != int(NEAR_BAD)) {
			// (by two copies of the body: how near either may be, for a ray on either side)
			float bent = a.y + 2.0 * g * a.z, reach = sqrt(max((1.05 * q.reach - abs(aside)) * (1.05 * q.reach + abs(aside)), 0.0));
			d = a.x + g * (a.y + g * a.z) + (f - g) * bent;
			vec2 by = rate * bent * vec2(turns[0].x, turns[1].x) * (d < 0.0 ? -1.0 : 1.0);
			off = max(abs(d) - reach, 0.0) / max(length(by), 1e-6);
			if (off >= 1.0) return;
			if (off > 0.0) to = by / max(length(by), 1e-6);
		}
		k.next = min(k.next, 1.0 + off);
		if (k.a.body < 0 || !k.a.rough && k.b.body >= 0 || k.a.rough && off < abs(k.a.off)) k.a = ZoneBrink(off, to, soon, i, true);
		else if (k.b.body < 0) k.b = ZoneBrink(off, to, soon, i, true);
		return;
	}
	// (as near_past has it)
	float at = (kind & 3) == 3 ? 0.0 : ((kind & 3) == 1 ? q.side : -q.side), shift = q.in_plane - at, g_ = clamp(f, -1.0, 1.0), bent = a.y + 2.0 * g_ * a.z, d = a.x + g_ * (a.y + g_ * a.z) + (f - g_) * bent, slope = rate * bent;     // (past the span's ends a line)
	vec2 was = vec2(q.along_, at), sc = geo_sincos(way.x + f * way.y + q.up * geo_atan2(q.to.y * was.x - q.to.x * was.y, dot(q.to, was)));
	d += shift * dot(sc, vec2(-q.up * q.to.y, -q.to.x));
	// What a ray turned with its plane by an angle round the eye's direction has changed by that: its way there by as much as it is off that direction, ahead_
	// of its own direction and aside_ of the one across it; and as chi changes, its own direction
	float ahead_ = sc.x * q.to.x - sc.y * q.up * q.to.y, out_ = sc.y * q.to.x + sc.x * q.up * q.to.y, bend = rate * way.y, size = zone_size(i), off;
	vec2 to;
	if (q.size > 0.0) {
		// The light goes past a cube as past the hexagon it is seen as: |c| of a pair of its sides over wide, and that is a straight line across the picture
		vec3 aside_ = sc.y * q.round_ - sc.x * q.along, w = sc.y * q.along + sc.x * q.round_, o = q.off + d * aside_, l = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(w, vec3(0.0)));
		vec3 c = cross(o, w), w0 = bend * aside_, w1 = ahead_ * q.across, wide = size * (abs(w).yzx + abs(w).zxy), side = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(c, vec3(0.0)));
		vec3 c0 = side * (slope * cross(aside_, w) + cross(o, w0)) - size * ((l * w0).yzx + (l * w0).zxy);
		vec3 c1 = side * ((q.in_plane + d * out_) * cross(q.across, w) + cross(o, w1)) - size * ((l * w1).yzx + (l * w1).zxy);
		vec3 x = c0 * turns[0].x + c1 * turns[0].y, y = c0 * turns[1].x + c1 * turns[1].y, by = (abs(c) - wide) / max(sqrt(x * x + y * y), vec3(1e-9));
		off = max(by.x, max(by.y, by.z));
		vec3 one = off == by.x ? vec3(1.0, 0.0, 0.0) : (off == by.y ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.0, 1.0));
		to = vec2(dot(x, one), dot(y, one)) / size;
	} else {
		// (the outline is a curve: the line that touches it where it is nearest, found in three steps)
		vec2 u = vec2(d, aside) / size, x = vec2(slope * turns[0].x - aside * out_ * turns[0].y, -q.in_plane * turns[0].y) / size, at_ = vec2(0.0);
		vec2 y = vec2(slope * turns[1].x - aside * out_ * turns[1].y, -q.in_plane * turns[1].y) / size;
		for (int step = 0; step < 3; step++) {
			vec2 v = u + at_.x * x + at_.y * y;
			float g = max(length(v), 1e-6);
			to = vec2(dot(v, x), dot(v, y)) / g;
			// (from the middle of a thin image across it, not along)
			off = (g - 1.0) / max(length(to), 1e-6);
			at_ = to / max(length(to), 1e-6) * (dot(at_, to) / max(length(to), 1e-6) - off);
		}
		off = -dot(at_, to) / max(length(to), 1e-6);
	}
	float steep = length(to), on = b.x + f * b.y;
	if (!(abs(off) < BRINK_FAR) || on - 2.0 * q.reach >= 1.5 * far) return;
	ZoneBrink new_;
	new_.off = off;
	new_.to = to / steep;
	new_.on = on;
	new_.body = i;
	// (the row's bound is ten times what it is off, or more)
	float wrong = max(a.w - NEAR_KIND * float(kind) - 0.018 * q.reach, 0.0), beside = min(0.5 * shift * shift / min(g_prof.y, g_prof2.z), abs(shift));
	new_.rough = max(0.1 * wrong, beside) / (size * steep) > max(BRINK_ROUGH / s, 0.1);
	// (an image is cut in stretches: of those of one the nearest)
	if (k.a.body == i && abs(on - k.a.on) < 1.5 * q.reach) {
		if (abs(off) < abs(k.a.off)) k.a = new_;
	} else if (k.b.body == i && abs(on - k.b.on) < 1.5 * q.reach) {
		if (abs(off) < abs(k.b.off)) k.b = new_;
	} else if (abs(off) < abs(k.a.off)) {
		k.next = min(k.next, abs(k.b.off));
		k.b = k.a;
		k.a = new_;
	} else {
		k.next = min(k.next, max(abs(off), abs(k.b.off)));
		if (abs(off) < abs(k.b.off)) k.b = new_;
	}
}
// Those nearest to ray r of these bodies (bits)
void zone_brinks(int v, vec4 e, vec2 parts, vec4 places, ZoneRay r, uint bodies, float far, mat2 turns, float s, out ZoneBrinks k) {
	k.a = k.b = ZoneBrink(BRINK_FAR, vec2(1.0, 0.0), 0.0, -1, false);
	k.next = BRINK_FAR;
	float step_ = max(0.5 * length(vec2(turns[0].x, turns[1].x)), 1e-6), round_ = BRINK_FAR * length(vec2(turns[0].y, turns[1].y));
	float rate = (zone_place(r.chi + step_, parts, places) - zone_place(r.chi - step_, parts, places)) / step_;
	int bin = zone_bin(r);
	for (uint left = bodies; left != 0u; left &= left - 1u) {
		int i = int(findLSB(left));
		vec4 body = ZONE_ROW(i, 6);
		float off = dot(body.xyz, r.aside);
		NearBody q = zone_near_body(i, body, e.yzw, r.t, r.aside, off, 0.0);
		if (abs(off) >= abs(body.w) + round_ * abs(q.in_plane)) continue;
		// (a thin image may be all between two rays, on a span between theirs: then this one's has nothing)
		int low = bin, high = bin;
		vec4 span = ZONE_SPAN_AT(v, i, bin);
		if (near_many(near_span_code(span)) == 0u || q.az - round_ > span.x && q.az + round_ < span.y) {
			low = max(int(r.place - 0.8 * rate * step_), 0);
			high = min(int(r.place + 0.8 * rate * step_), int(ZONE_BINS) - 1);
		}
		for (int m = low; m <= high; m++) {
			vec4 beside = m == bin ? span : ZONE_SPAN_AT(v, i, m);
			uint code = near_span_code(beside);
			if ((code & NEAR_IN) != 0u || q.az - round_ > beside.x && q.az + round_ < beside.y) continue;
			for (uint n = near_first(code), to = n + near_many(code); n < to; n++) zone_brink(k, i, n, 2.0 * (r.place - float(m)) - 1.0, rate, 2.0 * rate * step_, off, q, turns, s, far);
		}
	}
}
#endif
#if defined(ZONE_ASK)
// near: with wide (in chi and round the eye's direction, rad) also the bodies that rays may meet that are off this one by no more
#if ZONE_OF == 0
// brink: whether an outline may pass within BRINK_FAR, texel, that far in chi and round the eye's direction (ZONE_BRINKS): cheaply, rather too often
ZoneAsk zone_ask(int v, vec4 e, vec2 parts, vec4 places, ZoneRay r, uint bodies, float far, vec2 texel, out bool brink) {
	uint near;
	const vec2 wide = vec2(0.0);
	brink = false;
	float beside = zone_place(r.chi + texel.x, parts, places) - r.place;
#else
ZoneAsk zone_ask(int v, vec4 e, vec2 parts, vec4 places, ZoneRay r, uint bodies, float far, vec2 wide, out uint near) {
#endif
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
#if ZONE_OF == 0
		float round_ = texel.y * abs(q.in_plane);
		if (abs(off) >= abs(body.w) + round_) continue;
#else
		if (abs(off) >= abs(body.w) + q.fat) continue;
#endif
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
#if ZONE_OF == 0
			uint code = near_span_code(span);
			if (near_many(code) == 0u) {
				// (a thin image may be on a span between two rays')
				int by_ = fract(r.place) + beside > 1.0 ? 1 : (fract(r.place) < beside ? -1 : 0);
				brink = brink || beside > 1.0 || by_ != 0 && near_many(near_span_code(ZONE_SPAN_AT(v, i, clamp(at_ + by_, 0, int(ZONE_BINS) - 1)))) != 0u;
			}
			if (abs(off) >= abs(body.w) || q.az > span.x && q.az < span.y) {
				brink = brink || near_many(code) != 0u && (abs(off) >= abs(body.w) || q.az - texel.y <= span.x || q.az + texel.y >= span.y);
				continue;
			}
#else
			if (q.az - wide.y > span.x && q.az + wide.y < span.y) continue;
			uint code = near_span_code(span);
#endif
			if (j == 0 && (code & NEAR_MORE) != 0u) k.more |= 1u << uint(i);
			bool within = (code & NEAR_IN) != 0u;
			if (within || (code & NEAR_MORE) != 0u) near |= 1u << uint(i);
			float at = clamp(r.place, float(at_), float(at_ + 1)), f = 2.0 * (at - float(at_)) - 1.0;
			float by = 2.0 * max(min(to, float(at_ + 1)) - at, at - max(from, float(at_)));
			uint begin = near_first(code), end = begin + near_many(code), n = begin;
			for (; n < end; n++) {
				float soon = 0.0;
				bool past = near_past(n, f, by, wide.y, q, soon);
#if ZONE_OF == 0
				// (what the row's bound leaves loose there too)
				vec4 a = NEAR_ROW(n, NEAR_ROWS - 2);
				brink = brink || !within && abs(near_brink) < length(vec2(2.0 * beside * (a.y + 2.0 * f * a.z), round_)) + 0.02 * q.reach;
#endif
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

#endif
