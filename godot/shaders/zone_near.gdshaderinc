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
const int NEAR_ROWS = 2 + NEAR_S * NEAR_D;  // a stretch's: its head (near_meet), its powers and its turn's (near_turn)
const int NEAR_MANY = 7;                    // stretches of a body in a span, at most
const uint NEAR_ACROSS = 64u;               // stretches in a row of their texture
ivec2 near_texel(uint n, int row) { return ivec2(NEAR_ROWS * int(n % NEAR_ACROSS) + row, int(n / NEAR_ACROSS)); }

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
// A span's texel (rgba16f: Godot makes no texture of whole numbers for a material): the planes, and that code by 11 bits, as
// a half float has them
vec4 near_span(vec2 planes, uint code) { return vec4(planes, float(code & 0x7ffu), float(code >> 11u)); }
uint near_span_code(vec4 t) { return uint(t.z) | uint(t.w) << 11u; }

#ifdef ZONE_NEAR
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
		for (int i = 0; i < 5; i++) {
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
	for (int i = 0; i < 6; i++) {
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

#ifdef NEAR_SEARCH
struct NearHit {
	float len;
	int on;
	vec3 p;
	vec3 dp;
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
// winds for ever. So a stretch's points are turned back by that, by a polynomial of its own, and here the body is as far
vec2 near_turn(uint n, float f, inout ZoneBody q) {
	vec4 a = NEAR_ROW(n, NEAR_ROWS - 1);
	if (a == vec4(0.0)) return vec2(0.0, 1.0);
	vec2 sc = geo_sincos(a.x + f * (a.y + f * (a.z + f * a.w)));
	q.c.xy = vec2(sc.y * q.c.x + sc.x * q.c.y, sc.y * q.c.y - sc.x * q.c.x);
	vec4 across = q.slab[0];
	q.slab[0] = sc.y * across + sc.x * q.slab[1];
	q.slab[1] = sc.y * q.slab[1] - sc.x * across;
	return sc;
}

// The way in to the body along stretch n, f (-1..1) across its span, or if the eye is in it (within) the way out: 2 if it is
// nearer than h.len, then h is that. Else 1 if a ray may be in there that is off this one by no more than wide.x (halves of
// the span) across it, or wide.y metres round the eye's direction; 0 none is.
int near_meet(uint n, float f, ZoneBody q, vec2 wide, bool within, inout NearHit h) {
	// the way's bend there at most, half its metres, the piece (and 8, or if some of it is past a mouth, the sign of the fillet's
	// side), and how many metres apart rays half a span apart are
	vec4 head = NEAR_ROW(n, 0), c[6];
	for (int i = 0; i < 6; i++) c[i] = NEAR_ROW(n, 1 + 4 * i) + f * (NEAR_ROW(n, 2 + 4 * i) + f * (NEAR_ROW(n, 3 + 4 * i) + f * NEAR_ROW(n, 4 + 4 * i)));
	vec2 ends = head.z < 7.5 ? near_real(c, head.z) : vec2(-1.0, 1.0), sc = near_turn(n, f, q);
	// first a body that much bigger
	float by = length(vec2(wide.x * head.w, wide.y)), t = by > 0.0 ? -1.0 : ends.x;
	vec2 last = by > 0.0 ? vec2(1.0, ends.y) : ends.yy;
	q.size += by;
	q.ball += 2.0 * by;
	int met = by > 0.0 ? 0 : 1;
	for (int i = 0; i < (within ? 4 : 1) * ZONE_STEPS && t <= last.x; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		vec4 p = c[0] + t * (c[1] + t * (c[2] + t * (c[3] + t * (c[4] + t * c[5]))));
		if (p.w >= h.len) break;
		vec3 d = normalize(c[1].xyz + t * (2.0 * c[2].xyz + t * (3.0 * c[3].xyz + t * (4.0 * c[4].xyz + t * 5.0 * c[5].xyz))));
		float step = within ? zone_step_out(q, p.xyz, d, head.x) : zone_step(q, p.xyz, d, head.x, 0.0, ZONE_TOL + ZONE_SEEN * p.w);
		if (within ? step < ZONE_OUT * q.size : step == 0.0) {
			if (met == 1) {
				// (a GPU that got a stretch wrong shows none of it: issue 77)
				if (p.w < 0.0 || !geo_finite(dot(p, p) + dot(d, d) + sc.x)) return 0;
				h = NearHit(p.w, int(abs(head.z)) & 7, vec3(sc.y * p.x - sc.x * p.y, sc.y * p.y + sc.x * p.x, p.z), vec3(sc.y * d.x - sc.x * d.y, sc.y * d.y + sc.x * d.x, d.z));
				return 2;
			}
			met = 1;
			q.size -= by;
			q.ball -= 2.0 * by;
			t = max(t, ends.x);
			last.x = last.y;
			continue;
		}
		t += step / head.y;
	}
	return by > 0.0 ? met : 0;
}
#endif
