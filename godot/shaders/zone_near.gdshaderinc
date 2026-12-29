// The ways of an eye's rays near a body, worked out once a frame (docs/geometry.md, «Предметы в кривой зоне»). After
// zone_rays.gdshaderinc.
//
// All the rays of an eye at the same angle chi off its radial direction go one way, each in its own plane round that
// direction. So near a body they are one surface, over chi and the metres along the way, and it is smooth: in a
// span of chi (ZONE_BINS) a polynomial, cubic across and of the fifth power along, through NEAR_D x NEAR_S points of it.
// foveation's ZONE_NEAR finds the parts of the ways that come within reach of the body, turned round the direction by any
// plane, and works out a stretch for each: a piece of the way (zone_way.gdshaderinc), on the cylinder by a copy of the
// body too. A texel then only turns the body into its ray's plane and looks where the polynomial enters it (near_meet): no
// path and no table for each. The throat's shape is only in the stretches.
//
// Next to the rays that wind round the throat for ever no polynomial will do, and a body may have more copies in a span
// than NEAR_MANY. Those spans are hard: their tiles search by the ways themselves (zone_meet).
const int NEAR_S = 6;
const int NEAR_D = 4;
const int NEAR_ROWS = 1 + NEAR_S * NEAR_D;  // a stretch's: its head (near_meet), then its powers
const int NEAR_MANY = 4;                    // stretches of a body in a span

// What a span has of a body: the pieces where rays may meet it (ZoneSpan's on, 5 bits), how many stretches (3 bits), whether
// it is hard, and which is the first
const uint NEAR_HARD = 1u << 8;
uint near_code(uint on, uint many, uint first) { return on | many << 5 | first << 9; }
uint near_many(uint code) { return code >> 5 & 7u; }
uint near_first(uint code) { return code >> 9; }

#ifdef ZONE_NEAR
const float NEAR_TURN = 2.0;        // rad: a stretch of a fillet turns by no more
const float near_t[6] = float[6](-1.0, -0.809016994, -0.309016994, 0.309016994, 0.809016994, 1.0);     // the points' places,
const float near_f[4] = float[4](-1.0, -0.447213595, 0.447213595, 1.0);                               // Lobatto's
// the powers of the polynomial that goes through values there: power a's share of value i
const float near_mt[36] = float[36](
		0.1, -0.247213595, 0.647213595, 0.647213595, -0.247213595, 0.1,
		-0.1, 0.305572809, -2.094427191, 2.094427191, -0.305572809, 0.1,
		-1.2, 2.836067977, -1.636067977, -1.636067977, 2.836067977, -1.2,
		1.2, -3.505572809, 5.294427191, -5.294427191, 3.505572809, -1.2,
		1.6, -2.588854382, 0.988854382, 0.988854382, -2.588854382, 1.6,
		-1.6, 3.2, -3.2, 3.2, -3.2, 1.6);
const float near_mf[16] = float[16](
		-0.125, 0.625, 0.625, -0.125,
		0.125, -1.397542486, 1.397542486, -0.125,
		0.625, -0.625, -0.625, 0.625,
		-0.625, 1.397542486, -1.397542486, 0.625);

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

// What four rays of a span have of a piece: where each comes to it and leaves it, and the places between which it is
// within reach of the body. The stretch of ray j: between the bounds of the reach, or from or to the piece's own end where
// that of any ray is past it. So each end is as smooth over the rays as the ways are.
struct NearPiece {
	vec2 ends[4];
	vec2 reach[4];
};
vec2 near_part(NearPiece b, int j) {
	bvec2 whole = bvec2(false);
	for (int i = 0; i < 4; i++) {
		float go = b.ends[i].y < b.ends[i].x ? -1.0 : 1.0;
		vec2 r = go * b.reach[i], e = go * b.ends[i];
		whole = bvec2(whole.x || r.x <= e.x || r.x >= e.y, whole.y || r.y >= e.y || r.y <= e.x);
	}
	return mix(b.reach[j], b.ends[j], whole);
}
bool near_none(NearPiece b) {
	bool none = true;
	for (int i = 0; i < 4; i++) {
		float go = b.ends[i].y < b.ends[i].x ? -1.0 : 1.0;
		none = none && (go * b.reach[i].y <= go * b.ends[i].x || go * b.reach[i].x >= go * b.ends[i].y);
	}
	return none;
}
#endif

#ifdef NEAR_SEARCH
struct NearHit {
	float len;
	int on;
	vec3 p;
	vec3 dp;
};

// The first way into the body along the stretch in rows at.. , f (-1..1) across its span, if nearer than h.len
bool near_meet(uint at, float f, ZoneBody q, inout NearHit h) {
	vec4 head = nears[at], c[6];    // the way's bend there at most, half its metres, the piece
	for (int i = 0; i < 6; i++) {
		uint k = at + 1u + 4u * uint(i);
		c[i] = nears[k] + f * (nears[k + 1u] + f * (nears[k + 2u] + f * nears[k + 3u]));
	}
	float t = -1.0;
	for (int i = 0; i < ZONE_STEPS; i++) {
#ifdef COUNT_STEPS
		count_step();
#endif
		vec4 p = c[0] + t * (c[1] + t * (c[2] + t * (c[3] + t * (c[4] + t * c[5]))));
		if (p.w >= h.len) return false;
		vec3 d = normalize(c[1].xyz + t * (2.0 * c[2].xyz + t * (3.0 * c[3].xyz + t * (4.0 * c[4].xyz + t * 5.0 * c[5].xyz))));
		float step = zone_step(q, p.xyz, d, head.x, 0.0, ZONE_TOL + ZONE_SEEN * p.w);
		if (step == 0.0) {
			h = NearHit(p.w, int(head.z), p.xyz, d);
			return true;
		}
		t += step / head.y;
		if (t > 1.0) return false;
	}
	return false;
}
#endif
