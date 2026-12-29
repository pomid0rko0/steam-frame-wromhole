// The ways of an eye's rays near a body, worked out once a frame (docs/geometry.md, «Предметы в кривой зоне»). After
// zone_rays.gdshaderinc.
//
// All the rays of an eye at the same angle chi off its radial direction go one way, each in its own plane round that
// direction. So near a body they are one surface, over chi and the metres along the way, and it is smooth: in a
// span of chi (ZONE_BINS) a polynomial, cubic across and of the fifth power along, through NEAR_D x NEAR_S points of it.
// foveation's ZONE_NEAR finds the parts of the ways that come within reach of the body, turned round the direction by any
// plane, and works out a stretch for each: a piece of the way (zone_way.gdshaderinc), on the cylinder by a copy of the
// body too. A ray then only turns the body into its plane and looks where the polynomial enters it (near_meet): no
// path and no table for each. The throat's shape is only in the stretches.
//
// The stretches are the first in turn along the way. Next to the rays that wind round the throat for ever there may be more
// than NEAR_MANY, or some where no polynomial will do. Such a span goes on past them (NEAR_MORE): a ray that meets the
// body on none of them has to look by its way itself (zone_meet).
const int NEAR_S = 6;
const int NEAR_D = 4;
const int NEAR_ROWS = 4 + NEAR_S * NEAR_D;  // a stretch's: its head (near_meet), its powers, its turn's (near_turn) and near_past's two
const int NEAR_MANY = 7;                    // stretches of a body in a span, at most
// Where a stretch's rows are in their buffer. A ray asks near_past of every stretch of a body in its span and reads the others of
// one or two: so the last two come first, side by side, for the headset's cache has several stretches' in a line then
const uint NEAR_ROOM = 16384u;              // stretches, at most
uint near_at(uint n, int row) { return row >= NEAR_ROWS - 2 ? 2u * n + uint(row - NEAR_ROWS + 2) : 2u * NEAR_ROOM + 28u * n + uint(row); }

// What a span has of a body: if the eye is in it, how many stretches (3 bits), whether it goes on past them, and which is the
// first. (Until ZONE_NEAR has worked that out, and for the wider spans, the pieces where rays may meet it: ZoneSpan's on)
const uint NEAR_IN = 1u;
const uint NEAR_MORE = 16u;
uint near_code(bool within, uint many, bool more, uint first) { return (within ? NEAR_IN : 0u) | many << 1u | (more ? NEAR_MORE : 0u) | first << 5u; }
uint near_many(uint code) { return code >> 1u & 7u; }
bool near_any(uint code) { return (code & 30u) != 0u; }
uint near_first(uint code) { return code >> 5u & 0x3fffu; }
// Over them how thick the thinnest image there is (ZoneSpan's), by powers of two from ZONE_THIN_LEAST on: at least so much
const uint NEAR_THICK = 0x7ffffu;           // all but that
uint near_thick(float thick) { return uint(clamp(floor(log2(thick / ZONE_THIN_LEAST)), 0.0, 7.0)) << 19u; }
float near_least(uint code) { return ZONE_THIN_LEAST * exp2(float(code >> 19u)); }
// A span's texel (rgba16f): the planes, and that code by 11 bits, as
// a half float has them
vec4 near_span(vec2 planes, uint code) { return vec4(planes, float(code & 0x7ffu), float(code >> 11u)); }
uint near_span_code(vec4 t) { return uint(t.z) | uint(t.w) << 11u; }

#ifdef ZONE_NEAR
// (a loop unrolled may leave a program no room in the GPU's cache)
#ifdef GL_EXT_control_flow_attributes
#define NEAR_LOOP [[dont_unroll]]
#else
#define NEAR_LOOP
#endif
const float NEAR_TURN = 1.0;        // rad: what turns by more within reach of the body goes copy by copy,
const float NEAR_BEND = 0.9;        // and what bends by more, round the throat or by the fillet, in parts
// The points' places are Lobatto's. (Elements of small arrays are picked by comparing here: the headset's compiler may
// take another one by an index under so many branches, tools/ir3_wrong_index.patch.)
float near_t(int i) { return i == 0 ? -1.0 : (i == 1 ? -0.809016994 : (i == 2 ? -0.309016994 : (i == 3 ? 0.309016994 : (i == 4 ? 0.809016994 : 1.0)))); }
float near_f(int j) { return j == 0 ? -1.0 : (j == 1 ? -0.447213595 : (j == 2 ? 0.447213595 : 1.0)); }
// The powers of the polynomial that goes through values there: each power's share of value i along, and power a's of the
// four values across. Of value 5 - i the odd powers have the same with the other sign.
void near_powers(int i, out vec3 even, out vec3 odd) {
	int k = min(i, 5 - i);
	even = k == 0 ? vec3(0.1, -1.2, 1.6) : (k == 1 ? vec3(-0.247213595, 2.836067977, -2.588854382) : vec3(0.647213595, -1.636067977, 0.988854382));
	odd = (i < 3 ? 1.0 : -1.0) * (k == 0 ? vec3(-0.1, 1.2, -1.6) : (k == 1 ? vec3(0.305572809, -3.505572809, 3.2) : vec3(-2.094427191, 5.294427191, -3.2)));
}
float near_min(vec4 a) { return min(min(a.x, a.y), min(a.z, a.w)); }
float near_max(vec4 a) { return max(max(a.x, a.y), max(a.z, a.w)); }
vec4 near_across(int a) {
	return a == 0 ? vec4(-0.125, 0.625, 0.625, -0.125) : (a == 1 ? vec4(0.125, -1.397542486, 1.397542486, -0.125)
			: (a == 2 ? vec4(0.625, -0.625, -0.625, 0.625) : vec4(-0.625, 1.397542486, -1.397542486, 0.625)));
}

// A piece's part from s.x to s.y (ZoneHit's s; on the way in x falls): the place at the share t (-1..1) of its metres, and the
// point there and the length of the way to it
float near_place(ZonePath z, int k, vec2 s, float t) {
	float at = mix(s.x, s.y, 0.5 * (t + 1.0));
	if (k == 1 || k == 3) {
		vec2 pl0, pl1, pl, se;
		zone_leg_at(z.g, s.x, pl0, se);
		zone_leg_at(z.g, s.y, pl1, se);
		float want = mix(pl0.y, pl1.y, 0.5 * (t + 1.0));
		NEAR_LOOP for (int i = 0; i < 5; i++) {
			zone_leg_at(z.g, at, pl, se);
			at = clamp(at - (pl.y - want) / zone_leg_speed(z, at), min(s.x, s.y), max(s.x, s.y));
		}
	}
	return at;
}
vec4 near_point(ZonePath z, int k, vec2 s, float t) {
	vec3 p, dp;
	float len;
	zone_point(z, k, near_place(z, k, s, t), p, dp, len);
	return vec4(p, len);
}

// The place on fillet k where the way has turned by psi, between its end and least: its start, or past that if it goes on
// there (zone_leg_at)
float near_turned(ZonePath z, int k, float psi, float least) {
	float to = k == 1 ? z.at2.x - psi : psi - zone_at3(z).x, x = to / (2.0 * z.g.f0.x);
	vec2 pl, se;
	NEAR_LOOP for (int i = 0; i < 6; i++) {
		x = clamp(x, least, z.g.xL);
		zone_leg_at(z.g, x, pl, se);
		x -= (pl.x - to) / (2.0 * geo_F(z.g.b, min(se.x * se.x, 0.5)).x);
	}
	return clamp(x, least, z.g.xL);
}

// What a ray of a span has of a piece: ends, where it comes to it and leaves it, and reach, the places between which it
// is within reach of the body. Its stretch is between the bounds of the reach, or from or to the piece's own end where that
// of any of the four rays is past it (whole): so each end is as smooth over the rays as the ways are.
bvec4 near_whole(vec2 ends, vec2 reach) {
	float go = ends.y < ends.x ? -1.0 : 1.0;
	vec2 r = go * reach, e = go * ends;
	return bvec4(r.x <= e.x || r.x >= e.y, r.y >= e.y || r.y <= e.x, r.y <= e.x || r.x >= e.y, false);     // z: none of it is
}
#endif

// How far off the body's centre the rays of a stretch pass, by the last two of its rows. All in the plane of the eye's direction and
// the centre. The first: there a ray at f across the span passes it at x + f (y + f z), give or take the rest of w, and never nearer.
// w has before that, by thousands, how that is meant: 0 it is not known; 1 on the centre's side of the eye's direction; 2 on the
// other; 3 on that direction itself; 4 more, the ways have turned so far there that no ray whose plane is nearer the other side is
// near; and 8 more, it may be nearer than that, for a stretch by two copies of the body (good enough for zone_aim).
// The second: that nearest place is x + f y metres on, or a little further; z, two half floats, at what angle the way goes there, from the space's
// meridian round to where the ways turn, at the middle of the span and per f (NEAR_ASKEW, it is not known); w, between which
// metres from that place on its stretch is, at most.
const float NEAR_KIND = 1e3;
const float NEAR_ASKEW = 100.0;
const float NEAR_BAD = 15.0;        // a kind: no polynomial will do for the stretch, and a ray goes on past it and all after it by its way itself

// A vector X at the space's point C, where its normal is N, as one of R^3 round C.xyz's direction: turned so that the space's own
// directions there lose nothing by it, and what is along the normal is left out. The meridian goes over to that direction
vec4 zone_tangent(vec4 C, vec4 N, vec4 X) {
	vec3 c = C.xyz / length(C.xyz);
	float on = dot(X.xyz, c), up = length(N.xyz) * X.w - N.w * on;
	return vec4(X.xyz + ((N.w > 0.0 ? -up : up) - on) * c, 0.0);
}

#ifdef NEAR_SEARCH
// A body as near_past asks for it
struct NearBody {
	float reach;
	float side;         // its centre is so far from the eye's direction, in_plane of that in the ray's plane, which is az round from it
	float in_plane;
	float az;
	float out_;         // and its plane so far from the centre
	float least;        // within that of the centre's projection a ray may be in it, one turned round by as much as asked too:
	float fat;          // they are off this one by so many metres there, across its plane, and along it
	float slip;
	float along_;       // its centre so far along the eye's direction
	vec2 to;            // the direction to it in the ray's plane, along the eye's and across
	float up;           // the space's normal's w there
	float size;         // a cube's half size, 0 a ball or a cube that is not to be looked at closer
	vec3 across;        // the plane's normal by the cube's axes, and how far the plane is off the centre; those along the meridian there, and round
	vec3 off;
	vec3 along;
	vec3 round_;
};
// Whether near_past, if it is false, as good as knows that the ray meets the body on this stretch. (In a narrow throat it may be wrong once in
// some hundred: enough for a square of an outline)
bool near_sure;
// and whether the ray has to go by its way itself from here on (NEAR_BAD)
bool near_bad;
// Whether by that all the rays pass the body, or are not on the stretch by it, which are off the one at f by no more than wide
// across the span and turned round the eye's direction. Else soon: it is in there no sooner than so many metres on
bool near_past(uint n, float f, float wide, float turned, NearBody q, out float soon) {
	vec4 a = NEAR_ROW(n, NEAR_ROWS - 2);
	int kind = int(a.w / NEAR_KIND + 0.5);
	soon = 0.0;
	near_sure = false;
	near_bad = kind == int(NEAR_BAD);
	if (kind == 0 || near_bad) return near_bad;
	if (kind == 5 && q.az - turned > 0.5 * GEO_PI || kind == 6 && q.az + turned < 0.5 * GEO_PI) return true;
	float at = (kind & 3) == 3 ? 0.0 : ((kind & 3) == 1 ? q.side : -q.side);
	float shift = q.in_plane - at, loose = a.w - NEAR_KIND * float(kind) + q.slip, by = abs(shift) + loose;
	float spread = wide * (abs(a.y) + 2.0 * abs(a.z)), d = a.x + f * (a.y + f * a.z), least = q.least + by + spread;
	bool sure = kind < 8 && least < 2.0 * q.reach;
	if (sure && abs(d) > least) return true;
	vec4 b = NEAR_ROW(n, NEAR_ROWS - 1);
	vec2 ends = unpackHalf2x16(floatBitsToUint(b.w)), way = unpackHalf2x16(floatBitsToUint(b.z)), sc = vec2(0.0, 1.0);
	float on = b.x + f * b.y;
	if (kind < 8 && way.x < NEAR_ASKEW) {
		// So far the centre is where the ray's plane would have it if it went through it. In this one it is off that by shift, all of it along the
		// way or across it: but for how the space bends over so far. And the meridian there is another one, turned as much as the space's
		// normal leans off the plane
		vec2 was = vec2(q.along_, at);
		sc = geo_sincos(way.x + f * way.y + q.up * geo_atan2(q.to.y * was.x - q.to.x * was.y, dot(q.to, was)));
		vec2 off = vec2(-q.up * q.to.y, q.to.x);
		float along = shift * dot(sc.yx, off);
		d += shift * dot(sc, vec2(off.x, -off.y));
		on += along;
		ends -= along;
		by = loose + min(0.5 * shift * shift / min(g_prof.y, g_prof2.z), abs(shift));
		least = q.least + by + spread;
		sure = least < 2.0 * q.reach;
		if (sure && abs(d) > least) return true;
	}
	float half_ = (sure ? sqrt(max((least - d) * (least + d), 0.0)) : least) + wide * abs(b.y);
	vec2 in_ = vec2(-half_, half_);
	float deep = sqrt(max((q.reach - q.out_) * (q.reach + q.out_), 0.0)) - 2.0 * by - 0.02 * q.reach;     // (a ball's reach is a hair past it)
	near_sure = sure && q.size == 0.0 && abs(d) < deep;
	if (q.size > 0.0 && sure && way.x < NEAR_ASKEW) {
		// a cube is half its ball across: between its own sides, along a straight line
		vec3 o = q.off + d * (sc.y * q.round_ - sc.x * q.along), g = sc.y * q.along + sc.x * q.round_;
		g = mix(vec3(-1.0), vec3(1.0), greaterThanEqual(g, vec3(0.0))) / max(abs(g), vec3(1e-6));
		vec3 far = (q.size + by + wide * abs(way.y) * q.reach + q.fat * abs(q.across) + spread * abs(sc.y * q.round_ - sc.x * q.along)) * abs(g), t0 = -o * g - far, t1 = -o * g + far;
		in_ = vec2(max(in_.x, max(t0.x, max(t0.y, t0.z))), min(in_.y, min(t1.x, min(t1.y, t1.z))));
		if (in_.x > in_.y) return true;
		vec3 less = max(q.size - by, 0.0) * abs(g), l0 = -o * g - less, l1 = -o * g + less;
		near_sure = max(l0.x, max(l0.y, l0.z)) < min(l1.x, min(l1.y, l1.z));
	}
	soon = on + in_.x;
	// (at a crease the way bends all at once)
	near_sure = near_sure && g_prof2.w == 0.0 && in_.x > ends.x + half_ && in_.x + half_ < ends.y;
	return in_.x > ends.y || in_.y < ends.x;
}

// Where a ray meets a body: how far on, the point and the way there, and the piece of the way
struct NearHit {
	float len;
	vec4 at;
	vec4 dp;
	int on;
};

// Where along a stretch, by its polynomial at a ray, that ray is on the stretch's piece, piece as its head has it: a turn at a
// mouth of the cylinder is on it for one ray and past it for the next, so there the piece is carried on past its end
vec2 near_real(vec4 c[6], float piece) {
	float mouth = g_prof.z, side = piece < 0.0 ? -1.0 : 1.0;
	bool tube = abs(piece) == 2.0;
	// both ends at once
	vec2 t = vec2(-1.0, 1.0), w = c[0].z + t * (c[1].z + t * (c[2].z + t * (c[3].z + t * (c[4].z + t * c[5].z))));
	if (tube ? min(w.x, w.y) > mouth || max(w.x, w.y) < -mouth : max(side * w.x, side * w.y) < mouth) return vec2(1.0, -1.0);
	bvec2 out_ = tube ? greaterThan(abs(w), vec2(mouth)) : lessThan(side * w, vec2(mouth));
	vec2 edge = mouth * (tube ? mix(vec2(1.0), vec2(-1.0), lessThan(w, vec2(0.0))) : vec2(side));
	vec2 at0 = vec2(-1.0), at1 = vec2(1.0), off0 = w.x - edge, off1 = w.y - edge, to = t;
	for (int i = 0; i < 4; i++) {
		to = at0 - off0 * (at1 - at0) / (off1 - off0);
		vec2 off = c[0].z + to * (c[1].z + to * (c[2].z + to * (c[3].z + to * (c[4].z + to * c[5].z)))) - edge;
		bvec2 low = greaterThan(off * off0, vec2(0.0));
		at0 = mix(at0, to, low);
		off0 = mix(off0, off, low);
		at1 = mix(to, at1, low);
		off1 = mix(off, off1, low);
	}
	return mix(t, to, out_);
}

// The rays of a span differ the most in how far they have turned round the throat on the way: by radians, next to the ray that
// winds for ever. So a stretch's points are turned back by that, by a polynomial of its own: here its sine and cosine
vec2 near_turn(uint n, float f) {
	vec4 a = NEAR_ROW(n, NEAR_ROWS - 3);
	return a == vec4(0.0) ? vec2(0.0, 1.0) : geo_sincos(a.x + f * (a.y + f * (a.z + f * a.w)));
}

// The powers of a stretch's polynomial for the ray f across its span
void near_curve(uint n, float f, out vec4 c[6]) {
	int row = 0;
	for (int i = 0; i < 6; i++) {
		c[i] = NEAR_ROW(n, 1 + row) + f * (NEAR_ROW(n, 2 + row) + f * (NEAR_ROW(n, 3 + row) + f * NEAR_ROW(n, 4 + row)));
		row = 4 * i + 4 + (floatBitsToInt(c[i].x) & NEAR_ZERO);
	}
}

#ifdef NEAR_MEET
// The way in to body i, of the ray in the plane of en and t, along stretch n, f (-1..1) across its span, or if the eye is in it
// (within) the way out, if it is nearer than far.
// The polynomial is of the point from the body's centre by the body's own axes: so the steps need neither them nor the plane.
bool near_meet(uint n, float f, int i, vec3 en, vec3 t, bool within, float far, out NearHit h) {
	h.len = far;
	h.on = 0;
	h.at = h.dp = vec4(0.0);
	// the way's bend there at most, half its metres, the piece (and 8, or if some of it is past a mouth, the sign of the fillet's side)
	vec4 head = NEAR_ROW(n, 0), c[6];
	near_curve(n, f, c);
	vec2 ends = head.z < 7.5 ? near_real(c, head.z) : vec2(-1.0, 1.0);
	// (the places along a stretch are by the metres: near_point)
	vec2 len = vec2(c[0].w + c[2].w + c[4].w, c[1].w + c[3].w + c[5].w);
	float size = ZONE_ROW(i, 3).x;
	bool cube = size < 0.0;
	size = abs(size);
	// the turned plane's two axes and the way's own, by the body's; a ball's are the plane's and the one across it
	vec2 sc = near_turn(n, f);
	vec3 a0 = sc.y * en + sc.x * t, a1 = sc.y * t - sc.x * en;
	vec4 C = ZONE_ROW(i, 0), o = vec4(dot(C.xyz, a0), dot(C.xyz, a1), C.w, dot(C.xyz, cross(a0, a1)));
	mat4 axes, m = mat4(1.0);
	if (cube) {
		axes = mat4(ZONE_ROW(i, 1), ZONE_ROW(i, 2), ZONE_ROW(i, 4), ZONE_ROW(i, 5));
		m = transpose(axes) * mat4(vec4(a0, 0.0), vec4(a1, 0.0), vec4(0.0, 0.0, 0.0, 1.0), vec4(0.0));
		o = C * axes;
	}
	for (int k = 0; k < 6; k++) c[k] = m * vec4(c[k].xyz, 0.0);
	c[0] -= o;
	float ball = cube ? zone_reach(true, size) : size, at = ends.x;
	for (int k = 0; k < (within ? 4 : 1) * ZONE_STEPS && at <= ends.y; k++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		float way = len.x + at * len.y;
		if (way >= far) return false;
		vec4 v = c[0] + at * (c[1] + at * (c[2] + at * (c[3] + at * (c[4] + at * c[5]))));
		vec4 dv = normalize(c[1] + at * (2.0 * c[2] + at * (3.0 * c[3] + at * (4.0 * c[4] + at * 5.0 * c[5]))));
		float step = within ? zone_step_out_by(cube, size, v, dv, head.x) : zone_step_by(cube, size, ball, v, dv, head.x, 0.0, vec4(0.0), ZONE_TOL + ZONE_SEEN * way);
		if (within ? step < ZONE_OUT * size : step == 0.0) {
			// (a GPU that got a stretch wrong shows none of it: issue 77)
			if (way < 0.0 || !geo_finite(way + dot(v, v) + dot(dv, dv))) return false;
			h.len = way;
			h.on = int(abs(head.z)) & 7;
			h.at = cube ? C + axes * v : vec4((v.x + o.x) * a0 + (v.y + o.y) * a1, v.z + C.w);
			h.dp = cube ? axes * dv : vec4(dv.x * a0 + dv.y * a1, dv.z);
			return true;
		}
		at += step / head.y;
	}
	return false;
}
#endif
#endif
