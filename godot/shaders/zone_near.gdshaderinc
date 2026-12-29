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
const int NEAR_ROWS = 1 + NEAR_S * NEAR_D;  // a stretch's: its head (near_meet), then its powers
const int NEAR_MANY = 4;                    // stretches of a body in a span, at most
const uint NEAR_ACROSS = 64u;               // stretches in a row of their texture
ivec2 near_texel(uint n, int row) { return ivec2(NEAR_ROWS * int(n % NEAR_ACROSS) + row, int(n / NEAR_ACROSS)); }

// What a span has of a body: the pieces where rays may meet it (ZoneSpan's on, 5 bits; after ZONE_NEAR instead NEAR_IN if the
// eye is in it), how many stretches (3 bits), whether it goes on past them, and which is the first
const uint NEAR_IN = 1u;
const uint NEAR_MORE = 1u << 8u;
uint near_code(uint on, uint many, uint first) { return on | many << 5u | first << 9u; }
uint near_many(uint code) { return code >> 5u & 7u; }
uint near_first(uint code) { return code >> 9u; }
// A span's texel (rgba16f: Godot makes no texture of whole numbers for a material): the planes, and that code by 11 bits, as
// a half float has them
vec4 near_span(vec2 planes, uint code) { return vec4(planes, float(code & 0x7ffu), float(code >> 11u)); }
uint near_span_code(vec4 t) { return uint(t.z) | uint(t.w) << 11u; }

#ifdef ZONE_NEAR
const float NEAR_TURN = 2.0;        // rad: a stretch of a fillet turns by no more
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
vec4 near_across(int a) {
	return a == 0 ? vec4(-0.125, 0.625, 0.625, -0.125) : (a == 1 ? vec4(0.125, -1.397542486, 1.397542486, -0.125)
			: (a == 2 ? vec4(0.625, -0.625, -0.625, 0.625) : vec4(-0.625, 1.397542486, -1.397542486, 0.625)));
}

// A piece's part from s.x to s.y (ZoneHit's s; on the way in x falls): the point at the share t of its metres, and the
// length of the way there
vec4 near_point(ZonePath z, int k, vec2 s, float t) {
	float at = mix(s.x, s.y, 0.5 * (t + 1.0)), len;
	if (k == 1 || k == 3) {
		vec2 pl0, pl1, pl, se;
		geo_leg_at(z.g, s.x, pl0, se);
		geo_leg_at(z.g, s.y, pl1, se);
		float want = mix(pl0.y, pl1.y, 0.5 * (t + 1.0));
		for (int i = 0; i < 5; i++) {
			geo_leg_at(z.g, at, pl, se);
			at = clamp(at - (pl.y - want) / zone_leg_speed(z, at), min(s.x, s.y), max(s.x, s.y));
		}
	}
	vec3 p, dp;
	zone_point(z, k, at, p, dp, len);
	return vec4(p, len);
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

#ifdef NEAR_SEARCH
struct NearHit {
	float len;
	int on;
	vec3 p;
	vec3 dp;
};

// The way in to the body along stretch n, f (-1..1) across its span: 2 if it is nearer than h.len, then h is that. Else 1 if
// a ray may be in there that is off this one by no more than wide.x (halves of the span) across it, or wide.y metres round
// the eye's direction; 0 none is.
int near_meet(uint n, float f, ZoneBody q, vec2 wide, inout NearHit h) {
	// the way's bend there at most, half its metres, the piece, and how many metres apart rays half a span apart are
	vec4 head = NEAR_ROW(n, 0), c[6];
	for (int i = 0; i < 6; i++) c[i] = NEAR_ROW(n, 1 + 4 * i) + f * (NEAR_ROW(n, 2 + 4 * i) + f * (NEAR_ROW(n, 3 + 4 * i) + f * NEAR_ROW(n, 4 + 4 * i)));
	// first a body that much bigger
	float size = q.size, ball = q.ball, by = wide.x * head.w + wide.y, t = -1.0;
	q.size += by;
	q.ball += 2.0 * by;
	int met = by > 0.0 ? 0 : 1;
	for (int i = 0; i < ZONE_STEPS; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		vec4 p = c[0] + t * (c[1] + t * (c[2] + t * (c[3] + t * (c[4] + t * c[5]))));
		if (p.w >= h.len) return met;
		vec3 d = normalize(c[1].xyz + t * (2.0 * c[2].xyz + t * (3.0 * c[3].xyz + t * (4.0 * c[4].xyz + t * 5.0 * c[5].xyz))));
		float step = zone_step(q, p.xyz, d, head.x, 0.0, ZONE_TOL + ZONE_SEEN * p.w);
		if (step == 0.0) {
			if (met == 1) {
				h = NearHit(p.w, int(head.z), p.xyz, d);
				return 2;
			}
			met = 1;
			q.size = size;
			q.ball = ball;
			continue;
		}
		t += step / head.y;
		if (t > 1.0) return met;
	}
	return met;
}

// The way out of a body the eye is in along stretch n, one of those from the eye on: true if it ends on it nearer than
// h.len, then h is that
bool near_leave(uint n, float f, ZoneBody q, inout NearHit h) {
	vec4 head = NEAR_ROW(n, 0), c[6];
	for (int i = 0; i < 6; i++) c[i] = NEAR_ROW(n, 1 + 4 * i) + f * (NEAR_ROW(n, 2 + 4 * i) + f * (NEAR_ROW(n, 3 + 4 * i) + f * NEAR_ROW(n, 4 + 4 * i)));
	float t = -1.0;
	for (int i = 0; i < ZONE_STEPS && t <= 1.0; i++) {
		vec4 p = c[0] + t * (c[1] + t * (c[2] + t * (c[3] + t * (c[4] + t * c[5]))));
		if (p.w >= h.len) return false;
		vec3 d = normalize(c[1].xyz + t * (2.0 * c[2].xyz + t * (3.0 * c[3].xyz + t * (4.0 * c[4].xyz + t * 5.0 * c[5].xyz))));
		float step = zone_step_out(q, p.xyz, d, head.x);
		if (step < ZONE_OUT * q.size) {
			h = NearHit(p.w, int(head.z), p.xyz, d);
			return true;
		}
		t += step / head.y;
	}
	return false;
}
#endif
