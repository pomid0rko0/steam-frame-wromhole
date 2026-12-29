// The ways of an eye's rays near a body, worked out once a frame. After zone_rays.gdshaderinc.
//
// All the rays of an eye at the same angle chi off its radial direction go one way, each in its own plane round that
// direction. So near a body they are one surface, over chi and the metres along the way, and that is smooth: in
// a span of chi (ZONE_BINS) a polynomial, cubic across and of the fifth power along (WAY_D and WAY_S nodes). ZONE_WAYS
// finds the parts of the ways that come within reach of the body, turned round the direction in every plane, and works
// out a stretch for each: a piece of the way (zone_path) by a copy. A texel then only turns the body into its ray's plane
// and looks where the polynomial enters it (way_meet): no path, no table. The throat's shape is only in the stretches.
//
// Next to the rays that wind round the throat for ever no polynomial will do, and where the stretches would be more than
// WAY_MANY they are not worked out. Those spans are hard: their tiles search by the ways themselves (zone_meet).
const int WAY_S = 6;
const int WAY_D = 4;
const int WAY_ROWS = 1 + WAY_S * WAY_D;     // a stretch's: its head, then its powers
const int WAY_MANY = 4;            // stretches of a body in a span
const uint WAY_HARD = 8u;          // in ways_at: 1 bit; below it how many, above it the first
const float WAY_TURN = 2.0;        // rad: a stretch of a fillet turns by no more

// The stretch's place t (-1..1) metres: way_point's measure p, metres on the straight pieces and the cylinder, x of
// a fillet, below nought on the way in: the point in the ray's plane, and how long the way there is
vec4 way_point(ZonePath z, int k, float p) {
	if (k == 1 || k == 3) {
		vec3 q, dq;
		vec2 way;
		zone_leg_point(z, k, abs(p), q, dq, way);
		return vec4(q, way.y);
	}
	if (k == 2) {
		float along = p / z.cyl.y;
		vec2 sc = geo_sincos(z.at2.x + along * z.cyl.x);
		return vec4(g_prof.x * sc.yx, z.l2 + z.dl2 * along, z.at2.y + p);
	}
	vec2 o = vec2(z.eye.x, 0.0), d = z.dir;
	if (k != z.first) {
		vec2 sc = geo_sincos(z.at4.x);
		float c = z.g.b / g_prof2.x;
		o = g_prof2.x * sc.yx;
		d = sqrt(max(1.0 - c * c, 0.0)) * sc.yx + c * vec2(-sc.x, sc.y);
	}
	return vec4(o + p * d, (k == 0 ? z.side : z.away) * zone_h(), (k == z.first ? 0.0 : z.at4.y) + p);
}

// p at t of the stretch from p0 to p1, even in metres
float way_place(ZonePath z, int k, float p0, float p1, float t) {
	float s = 0.5 * (t + 1.0), p = mix(p0, p1, s);
	if (k != 1 && k != 3) return p;
	vec2 pl0, pl1, pl, se;
	geo_leg_at(z.g, abs(p0), pl0, se);
	geo_leg_at(z.g, abs(p1), pl1, se);
	float want = mix(pl0.y, pl1.y, s), x = abs(p), lo = min(abs(p0), abs(p1)), hi = max(abs(p0), abs(p1));
	for (int i = 0; i < 5; i++) {
		geo_leg_at(z.g, x, pl, se);
		x = clamp(x - (pl.y - want) / zone_leg_speed(z, x), lo, hi);
	}
	return k == 1 ? -x : x;
}

#ifdef ZONE_WAYS
const float way_t[6] = float[6](-1.0, -0.809016994, -0.309016994, 0.309016994, 0.809016994, 1.0);
const float way_f[4] = float[4](-1.0, -0.447213595, 0.447213595, 1.0);
// the powers of the polynomial through values at those places
const float way_mt[36] = float[36](
		0.1, -0.247213595, 0.647213595, 0.647213595, -0.247213595, 0.1,
		-0.1, 0.305572809, -2.094427191, 2.094427191, -0.305572809, 0.1,
		-1.2, 2.836067977, -1.636067977, -1.636067977, 2.836067977, -1.2,
		1.2, -3.505572809, 5.294427191, -5.294427191, 3.505572809, -1.2,
		1.6, -2.588854382, 0.988854382, 0.988854382, -2.588854382, 1.6,
		-1.6, 3.2, -3.2, 3.2, -3.2, 1.6);
const float way_mf[16] = float[16](
		-0.125, 0.625, 0.625, -0.125,
		0.125, -1.397542486, 1.397542486, -0.125,
		0.625, -0.625, -0.625, 0.625,
		-0.625, 1.397542486, -1.397542486, 0.625);

layout(local_size_x = 16, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_b[20];        // each piece's, of each of the four rays: where it starts and ends, and between what places it is within reach
shared vec2 s_turn[20];     // the turns at the stretch's ends; on the cylinder at its start and per metre
shared uint s_kind[4];
shared vec4 s_p[96];
shared vec2 s_head[16];     // a stretch's bend and metres
shared uint s_bad;

// the stretch from the four rays' bounds: a bound of the reach, or the piece's own end where any of them is past that.
// So each is as smooth over the rays as the ways are.
vec2 way_ends(vec4 b[4], int j) {
	bool from_start = false, to_end = false;
	for (int i = 0; i < 4; i++) {
		from_start = from_start || b[i].z <= b[i].x || b[i].z >= b[i].y;
		to_end = to_end || b[i].w >= b[i].y || b[i].w <= b[i].x;
	}
	return vec2(from_start ? b[j].x : b[j].z, to_end ? b[j].y : b[j].w);
}
bool way_none(vec4 b[4]) {
	bool none = true;
	for (int i = 0; i < 4; i++) none = none && (b[i].w <= b[i].x || b[i].z >= b[i].y);
	return none;
}

void main() {
	uint listed = LIST_GROUP, idx = gl_LocalInvocationIndex;
	int j = int(idx & 3u), w = int(idx >> 2);
	if (listed >= wa.list[3]) return;
	uint todo = wa.at[WAY_TODO + listed], v = todo >> 31, body = todo >> 16 & 15u, bin = todo & 0xffffu;
	uint slot = ZONE_BINS * (BODY_SLOTS * v + body) + bin, on = todo >> 20 & 31u;
	vec4 e = EYE(0, v), C = zb.body[4u * body];
	vec3 eye = EYE(4, v).xyz;
	float wide = GEO_PI / float(ZONE_BINS), mid = (float(bin) + 0.5) * wide;
	ZonePath z = zone_way(e.x, eye, e.yzw, mid + 0.5 * wide * way_f[j]);
	bool cube = zone_cube(int(body));
	float size = zone_size(int(body)), reach = 1.02 * zone_reach(cube, size), c = length(C.xyz), W = C.w;
	float along = dot(C.xyz, e.yzw), theta = geo_atan2(length(C.xyz - along * e.yzw), along);
	// how far off the body reaches round the centre, where the throat is narrowest
	float round_ = 2.0 * geo_asin(min(0.5 * reach / sqrt(max(g_prof2.z * c, GEO_TINY20)), 1.0));
	// nor from within it: the eye may be on any piece
	vec4 from = vec4(eye.x * e.yzw, zone_eye_w(e.x, eye.y)) - C;
	float inside = 1.01 * size + 1e-4;
	bool within = cube ? all(lessThan(abs(from * mat4(zb.body[4u * body + 1u], zb.body[4u * body + 2u], zt.axes[2u * body], zt.axes[2u * body + 1u])), vec4(inside))) : length(from) < inside;
	if (idx == 0u) s_bad = 0u;
	if (w == 0) {
		s_kind[j] = uint(z.first) | (z.passes ? 8u : 0u);
		for (int k = z.first; k <= 4; k++) {
			vec4 b = vec4(0.0, -1.0, 0.0, -1.0);
			if (k == 0 || k == 4) {
				float h = (k == 0 ? z.side : z.away) * zone_h() - W;
				float q0 = k == z.first ? z.eye.x * z.dir.x : sqrt(max((g_prof2.x - z.g.b) * (g_prof2.x + z.g.b), 0.0));
				float b0 = z.eye.x * z.dir.y, Q = sqrt(max((c + reach - b0) * (c + reach + b0), 0.0));
				if (abs(h) < reach) b = vec4(0.0, k == 0 ? z.to1 : 1e9, -Q - q0, Q - q0);
			} else if (k == 2) {
				float h2 = reach * reach - (g_prof.x - c) * (g_prof.x - c);
				if (z.passes && z.m2 > 0.0 && h2 > 0.0) b = vec4(0.0, z.m2, (W - z.l2) * z.dl2 + vec2(-1.0, 1.0) * sqrt(h2)) * z.cyl.y;
				s_turn[4 * k + j] = vec2(z.at2.x, z.cyl.x / z.cyl.y);
			} else {
				vec2 th = zone_slab_theta(c, (k == 1 ? z.side : z.away) * W, reach * reach);
				if (th.x <= th.y && z.g.span > 0.0) {
					vec2 x = vec2(zone_leg_theta(z.g, th.x), zone_leg_theta(z.g, th.y));
					b = k == 1 ? vec4(-z.eye.y, 0.0, -x.yx) : vec4(z.first == 3 ? z.eye.y : 0.0, z.g.xL, x);
				}
			}
			s_b[4 * k + j] = b;
		}
	}
	barrier();
	bool even = s_kind[0] == s_kind[1] && s_kind[1] == s_kind[2] && s_kind[2] == s_kind[3];
	if (even && w == 0) for (int k = max(z.first, 1); k <= 3; k += 2) {
		if (k == 2) k = 3;
		vec4 b[4] = vec4[4](s_b[4 * k], s_b[4 * k + 1], s_b[4 * k + 2], s_b[4 * k + 3]);
		vec2 p = way_ends(b, j), pl0, pl1, se;
		geo_leg_at(z.g, abs(p.x), pl0, se);
		geo_leg_at(z.g, abs(p.y), pl1, se);
		s_turn[4 * k + j] = k == 1 ? z.at2.x - vec2(pl0.x, pl1.x) : zone_at3(z).x + vec2(pl0.x, pl1.x);
	}
	barrier();
	// The stretches in turn, which is this one's, and its ends: on the cylinder one for each copy, where its ways turn by
	// the body's angle off the eye's direction, or a whole turn less that
	vec2 seen[3] = vec2[3](vec2(theta, round_), vec2(ZONE_PI2 - theta, round_), vec2(0.0));
	int many = 2;
	if (theta < round_ || theta > GEO_PI - round_) {
		seen[0] = theta < round_ ? vec2(0.0, theta + round_) : vec2(GEO_PI, GEO_PI - theta + round_);
		many = 1;
	}
	int found = 0, mine = -1;
	vec2 p = vec2(0.0);
	bool bad = !even || within;
	if (even) for (int k = z.first; k <= 4; k++) {
		if ((on >> k & 1u) == 0u) continue;
		vec4 b[4] = vec4[4](s_b[4 * k], s_b[4 * k + 1], s_b[4 * k + 2], s_b[4 * k + 3]);
		if (way_none(b)) continue;
		if (k == 0 || k == 4) {
			// straight: the same metres for all four
			float lo = min(min(b[0].z, b[1].z), min(b[2].z, b[3].z)), hi = max(max(b[0].w, b[1].w), max(b[2].w, b[3].w));
			if (found == w) {
				mine = k;
				p = vec2(min(max(lo, 0.0), min(min(b[0].y, b[1].y), min(b[2].y, b[3].y))), hi);
				if (k == 0 && (hi >= b[0].y || hi >= b[1].y || hi >= b[2].y || hi >= b[3].y)) p.y = b[j].y;
			}
			found++;
			continue;
		}
		vec2 lim = vec2(1e9, -1e9);
		for (int i = 0; i < 4; i++) {
			vec2 t = s_turn[4 * k + i], q = way_ends(b, i);
			vec2 at = k == 2 ? t.x + t.y * q : t;
			lim = vec2(min(lim.x, at.x), max(lim.y, at.y));
		}
		if (k != 2 && lim.y - lim.x > WAY_TURN) bad = true;
		if (!(lim.y - lim.x < 200.0)) {
			bad = true;
			continue;
		}
		float n = floor(lim.x / ZONE_PI2) - 1.0;
		bool any_ = false;
		for (int m = 0; m < 80 && found <= WAY_MANY; m++) {
			vec2 s = seen[m % many] + vec2(ZONE_PI2 * (n + float(m / many)), 0.0);
			if (s.x - s.y >= lim.y) break;
			if (s.x + s.y <= lim.x) continue;
			any_ = true;
			if (k != 2) break;
			if (found == w) {
				mine = 2;
				// within reach along the throat and round it
				vec2 a[4], less = vec2(0.0);
				for (int i = 0; i < 4; i++) {
					vec2 t = s_turn[4 * k + i];
					a[i] = (s.x + vec2(-s.y, s.y) - t.x) / t.y;
					less += a[i] - b[i].zw;
				}
				// (the nearer of the two bounds, the same for all four rays)
				for (int i = 0; i < 4; i++) b[i].zw = vec2(less.x > 0.0 ? a[i].x : b[i].z, less.y < 0.0 ? a[i].y : b[i].w);
				p = way_ends(b, j);
			}
			found++;
		}
		if (k != 2 && any_) {
			if (found == w) {
				mine = k;
				p = way_ends(b, j);
			}
			found++;
		}
	}
	if (found > WAY_MANY) bad = true;
	if (bad) {
		if (idx == 0u) wa.at[slot] = WAY_HARD;
		return;
	}
	if (found == 0) return;
	if (mine >= 0) {
		for (int i = 0; i < WAY_S; i++) s_p[24 * w + 6 * j + i] = way_point(z, mine, way_place(z, mine, p.x, p.y, way_t[i]));
		float s = z.g.b / g_prof2.x;
		s_head[4 * w + j] = vec2(mine == 2 ? pow(z.g.b / g_prof.x, 2.0) / g_prof.x : ((mine & 1) == 1 ? max((1.0 - s * s) / g_prof.y, 1.0 / g_prof2.z) : 0.0),
				0.5 * (s_p[24 * w + 6 * j + 5].w - s_p[24 * w + 6 * j].w));
	}
	barrier();
	if (mine >= 0) {
		// the polynomial against a way between its nodes, half of the time on their line of chi
		// (of the four rays each looks at another place)
		float t = j == 0 ? -0.58 : (j == 1 ? 0.0 : (j == 2 ? 0.58 : 0.93));
		vec4 at = vec4(0.0);
		for (int i = 0; i < WAY_S; i++) {
			float u = 0.0;
			for (int a = WAY_S - 1; a >= 0; a--) u = u * t + way_mt[6 * a + i];
			at += u * s_p[24 * w + 6 * j + i];
		}
		vec4 off = at - way_point(z, mine, way_place(z, mine, p.x, p.y, t));
		if (!(length(off.xyz) <= 2e-5 + 2e-5 * at.w)) atomicOr(s_bad, 1u);
		// and across: how much the cubic's last power is, by the nodes
		vec4 third = vec4(0.0);
		for (int i = 0; i < 4; i++) third += way_mf[12 + i] * s_p[24 * w + 6 * i + j + 1];
		if (!(length(third.xyz) <= 2e-3 + 2e-3 * at.w)) atomicOr(s_bad, 2u);
	}
	barrier();
	if (s_bad != 0u) {
		if (idx == 0u) wa.at[slot] = WAY_HARD;
		return;
	}
	if (idx == 0u) {
		uint first = atomicAdd(wa.n, uint(found));
		if (first + uint(found) > WAY_ROOM) {
			wa.at[slot] = WAY_HARD;
			s_bad = 1u;
		} else {
			wa.at[slot] = first << 4 | uint(found);
			s_kind[0] = first;
		}
	}
	barrier();
	if (s_bad != 0u || mine < 0) return;
	uint to = uint(WAY_ROWS) * (s_kind[0] + uint(w));
	if (j == 0) {
		vec2 a = s_head[4 * w], b = s_head[4 * w + 1], c1 = s_head[4 * w + 2], d = s_head[4 * w + 3];
		ways[to] = vec4(max(max(a.x, b.x), max(c1.x, d.x)), max(max(a.y, b.y), max(c1.y, d.y)), float(mine), 0.0);
	}
	for (int a = 0; a < WAY_S; a++) {
		vec4 sum = vec4(0.0);
		for (int i = 0; i < WAY_S; i++) for (int m = 0; m < 4; m++) sum += way_mt[6 * a + i] * way_mf[4 * j + m] * s_p[24 * w + 6 * m + i];
		ways[to + 1u + uint(4 * a + j)] = sum;
	}
}
#endif

#ifdef WAY_SEARCH
struct WayHit {
	float len;
	int on;
	vec3 p;
	vec3 dp;
};

// The first way into the body along stretch at, f (-1..1) across its span
bool way_meet(uint at, float f, ZoneBody q, inout WayHit h) {
	vec4 head = ways[at], c[6];
	for (int i = 0; i < 6; i++) {
		uint k = at + 1u + 4u * uint(i);
		c[i] = ways[k] + f * (ways[k + 1u] + f * (ways[k + 2u] + f * ways[k + 3u]));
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
			h = WayHit(p.w, int(head.z), p.xyz, d);
			return true;
		}
		t += step / head.y;
		if (t > 1.0) return false;
	}
	return false;
}
#endif
