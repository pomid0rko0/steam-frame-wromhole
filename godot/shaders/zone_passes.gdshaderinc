// The bodies in the curved zone, over the texture's floor, sky and lens: more of foveation.gdshaderinc's passes, which
// takes this in after its own buffers. docs/geometry.md, «Предметы в кривой зоне».
//
// What a ray meets of a body hangs on two angles (zone_span). ZONE_ANGLES works out for every body and span of the rays'
// angle off the eye's radial direction in what planes they may meet it, ZONE_NEAR their ways there (zone_near.gdshaderinc),
// for the spans it listed. ZONE_TILES lists the tiles of 8 x 8 texels that may show a body, blocks of them first.
// ZONE_BODIES looks along a ray for each of their texels: over the nearest of the bodies that is nearer than what the texel
// shows, it takes that colour and, below nought, the way there (behind.gdshaderinc). ZONE_EDGES: more rays for the
// texels wider than a pixel at an outline. Both twice: by the stretches (NEAR_SEARCH), and in the tiles with a hard
// span by the ways themselves.

// the bodies (Renderer.set_objects), per slot: C, E1, E2, (size, a cube's below 0; colour); the nearest first. No uniform
// buffer: the headset's compiler may take another body's row from one (tools/ir3_wrong_index.patch)
layout(set = 0, binding = 9, std430) readonly buffer ZoneBodies {
	vec4 body[4 * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
bool zone_cube(int i) { return zb.body[4 * i + 3].x < 0.0; }
float zone_size(int i) { return abs(zb.body[4 * i + 3].x); }
// Their other axes E3 and N, and the tiles that may show them: x | y << 12 | eye << 24, the bodies (bits), then of each
// the pieces of the ways where its rays may meet it, but the straight one to the zone, 4 bits. In tiles the soft tiles'
// places come first, then the hard ones', then the blocks' of ZONE_BLOCK x ZONE_BLOCK, room.x of each.
#define ZONE_BLOCK 4u
layout(set = 0, binding = 10, std430) buffer ZoneTiles {
	vec4 axes[2 * BODY_SLOTS];
	uint blocks[4];     // the list for ZONE_TILES 1,
	uint soft_[4];      // ZONE_BODIES
	uint hard[4];       // and its other program
	uvec4 tiles[];
} zt;
#define ZONE_HARD uint(fovp.room.x)
#define ZONE_BLOCKS (2u * uint(fovp.room.x))
// The texels ZONE_BODIES leaves to ZONE_EDGES, in four lists, room.z places each: one side of them along the rays' line is to
// be looked at, or both, by the stretches and then by the ways. Each one's place in its tile, 6 bits, the side, 2 bits (1 on
// the way from the gaze, 2 back), and the tile's place in its list; the bodies met there (bits); and the colour its own ray
// sees (four half floats)
layout(set = 0, binding = 11, std430) buffer ZoneEdges {
	uint lists[16];
	uvec4 texels[];
} ze;
// What an eye's rays may meet of each body by their angle off its radial direction (zone_span): ZONE_SPANS a body, eye 0's
// bodies and then eye 1's: the planes (two half floats), and near_code
layout(set = 0, binding = 12, std430) buffer ZoneSpans {
	uvec2 spans[];
};
#define ZONE_SPAN(eye, i, k) (ZONE_SPANS * (uint(BODY_SLOTS) * (eye) + uint(i)) + (k))
// The spans to work out (bin | body << 16 | eye << 20), and how many stretches there are; then the stretches, NEAR_ROWS
// rows each, room.w of them at most
layout(set = 0, binding = 13, std430) buffer ZoneTodo {
	uint list[4];
	uint many, many1, many2, many3;
	uint spans[];
} td;
layout(set = 0, binding = 14, std430) buffer ZoneNears {
	vec4 nears[];
};

#include_zone

#if defined(ZONE_ANGLES)
// A workgroup for ZONE_BINS / 8 bins of body y's and eye z's, and what they make of the wider ones
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared ZoneSpan s_u[64];
void main() {
	uint k = gl_LocalInvocationIndex, v = gl_WorkGroupID.z, i = gl_WorkGroupID.y;
	if (int(i) >= zb.n.x + zb.n.y) return;
	if (gl_GlobalInvocationID.x == 0u && v == 0u) {
		vec4 N = geo_normal(zb.body[4u * i]);
		zt.axes[2u * i] = -geo_cross4(zb.body[4u * i + 1u], zb.body[4u * i + 2u], N);
		zt.axes[2u * i + 1u] = N;
	}
	uint n = ZONE_BINS, bin = gl_GlobalInvocationID.x;
	float wide = GEO_PI / float(n);
	vec4 e = EYE(0, v);
	ZoneSpan u = zone_span(e.x, EYE(4, v).xyz, e.yzw, float(bin) * wide, float(bin + 1u) * wide, zb.body[4u * i], zone_reach(zone_cube(int(i)), zone_size(int(i))));
	if (u.az.x < 0.0 && u.az.y > GEO_PI) u.on = 0u;
	if (u.on != 0u) {
		LIST_ADD(td.list, 1u, listed);
		td.spans[listed] = bin | i << 16 | v << 20;
	}
	for (uint m = 64u; m > 0u; m /= 2u) {
		if (k < m) {
			s_u[k] = u;
			// a hair more than the half floats lose
			spans[ZONE_SPAN(v, i, 2u * (ZONE_BINS - n) + gl_WorkGroupID.x * m + k)] = uvec2(packHalf2x16(u.az + vec2(3e-3, -3e-3)), near_code(u.on, 0u, 0u));
		}
		barrier();
		if (2u * k + 1u < m) {
			ZoneSpan a = s_u[2u * k], b = s_u[2u * k + 1u];
			u = ZoneSpan(a.on | b.on, vec2(max(a.az.x, b.az.x), min(a.az.y, b.az.y)));
		}
		barrier();
		n /= 2u;
	}
}
#elif defined(ZONE_NEAR)
// A workgroup a listed span: four rays of it by the stretches of the body there
layout(local_size_x = 16, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_piece[20];    // each piece's, of each ray: where it comes to it and leaves it, and its bounds of the reach
shared vec2 s_all[8];
shared vec2 s_turn[20];     // the turns at the stretch's ends; on the cylinder at its start and per metre of it
shared uint s_kind[4];
shared vec4 s_p[96];        // each stretch's, of each ray: the points along it
shared vec2 s_head[16];
shared uint s_bad;

bvec3 near_whole(int k) {
	uvec2 any_ = uvec2(0u);
	bool none = true;
	for (int i = 0; i < 4; i++) {
		vec4 b = s_piece[4 * k + i];
		bvec4 one = near_whole(b.xy, b.zw);
		any_ |= uvec2(one.xy);
		none = none && one.z;
	}
	return bvec3(any_.x != 0u, any_.y != 0u, none);
}
// the stretch of piece k for ray j
vec2 near_part(int k, int j, bvec2 whole) {
	vec4 b = s_piece[4 * k + j];
	return mix(b.zw, b.xy, whole);
}

void main() {
	uint listed = LIST_GROUP, idx = gl_LocalInvocationIndex;
	int j = int(idx & 3u), w = int(idx >> 2);
	if (listed >= td.list[3]) return;
	uint todo = td.spans[listed], v = todo >> 20, i0 = todo >> 16 & 15u, bin = todo & 0xffffu, slot = ZONE_SPAN(v, i0, bin);
	uint on = spans[slot].y & ZONE_ANY;
	vec4 e = EYE(0, v), C = zb.body[4u * i0];
	vec3 eye = EYE(4, v).xyz;
	float wide = GEO_PI / float(ZONE_BINS), mid = (float(bin) + 0.5) * wide;
	ZonePath z = zone_way(e.x, eye, e.yzw, mid + 0.5 * wide * near_f(j));
	bool cube = zone_cube(int(i0));
	float size = zone_size(int(i0)), reach = 1.02 * zone_reach(cube, size), c = length(C.xyz);
	float along = dot(C.xyz, e.yzw), theta = geo_atan2(length(C.xyz - along * e.yzw), along);
	// how far off the body reaches round the centre, where the throat is narrowest
	float round_ = 2.0 * geo_asin(min(0.5 * reach / sqrt(max(g_prof2.z * c, GEO_TINY20)), 1.0));
	// each piece's part in reach, turned round the eye's direction by any angle: by the profile alone
	if (idx == 0u) s_bad = 0u;
	if (w == 0) {
		s_kind[j] = uint(z.first) | (z.passes ? 8u : 0u);
		for (int k = z.first; k <= 4; k++) {
			vec4 b = vec4(0.0, 1.0, -2.0, -1.0);        // none
			if (k == 0 || k == 4) {
				float q0 = k == z.first ? z.eye.x * z.dir.x : sqrt(max((g_prof2.x - z.g.b) * (g_prof2.x + z.g.b), 0.0));
				float b0 = z.eye.x * z.dir.y, Q = sqrt(max((c + reach - b0) * (c + reach + b0), 0.0));
				if (abs((k == 0 ? z.side : z.away) * zone_h() - C.w) < reach) b = vec4(0.0, k == 0 ? z.to1 : 1e9, vec2(-Q, Q) - q0);
			} else if (k == 2) {
				float h2 = reach * reach - (g_prof.x - c) * (g_prof.x - c);
				if (z.passes && z.m2 > 0.0 && h2 > 0.0) b = vec4(0.0, z.m2, (C.w - z.l2) * z.dl2 + vec2(-1.0, 1.0) * sqrt(h2));
				s_turn[4 * k + j] = vec2(z.at2.x, z.cyl.x);
			} else if (z.g.span > 0.0) {
				vec2 th = zone_slab_theta(c, (k == 1 ? z.side : z.away) * C.w, reach * reach);
				vec2 x = vec2(zone_leg_theta(z.g, th.x), zone_leg_theta(z.g, th.y));
				if (th.x <= th.y) b = k == 1 ? vec4(z.eye.y, 0.0, x.yx) : vec4(z.first == 3 ? z.eye.y : 0.0, z.g.xL, x);
			}
			s_piece[4 * k + j] = b;
		}
	}
	barrier();
	if (w == 0) for (int k = 0; k <= 4; k += 4) {
		// the straight ones by the same metres for all four
		vec2 a = s_piece[4 * k].zw, b = s_piece[4 * k + 1].zw, c1 = s_piece[4 * k + 2].zw, d = s_piece[4 * k + 3].zw;
		if (k >= z.first) s_all[4 * (k >> 2) + j] = vec2(min(min(a.x, b.x), min(c1.x, d.x)), max(max(a.y, b.y), max(c1.y, d.y)));
	}
	barrier();
	if (w == 0) for (int k = 0; k <= 4; k += 4) if (k >= z.first) s_piece[4 * k + j].zw = s_all[4 * (k >> 2) + j];
	barrier();
	// not of rays that part on the way, nor from within the body
	bool bad = s_kind[0] != s_kind[1] || s_kind[1] != s_kind[2] || s_kind[2] != s_kind[3]
			|| zone_within(vec4(eye.x * e.yzw, zone_eye_w(e.x, eye.y)) - C, mat4(zb.body[4u * i0 + 1u], zb.body[4u * i0 + 2u], zt.axes[2u * i0], zt.axes[2u * i0 + 1u]), cube, size);
	if (!bad && w == 0) for (int k = 1; k <= 3; k += 2) {
		if (k < z.first) continue;
		bvec3 whole = near_whole(k);
		vec2 s = near_part(k, j, whole.xy), pl0, pl1, se;
		geo_leg_at(z.g, s.x, pl0, se);
		geo_leg_at(z.g, s.y, pl1, se);
		s_turn[4 * k + j] = k == 1 ? z.at2.x - vec2(pl0.x, pl1.x) : zone_at3(z).x + vec2(pl0.x, pl1.x);
	}
	barrier();
	// The stretches in turn, which of them is this one's, and its ends. On the cylinder one for each copy: where the ways have
	// turned by the body's angle off the eye's direction, or by a whole turn less that. Round the direction itself the two are one
	bool one = min(theta, GEO_PI - theta) < round_;
	vec2 copy = one ? (theta < round_ ? vec2(0.0, theta + round_) : vec2(GEO_PI, GEO_PI - theta + round_)) : vec2(theta, round_);
	int found = 0, mine = -1;
	vec2 s = vec2(0.0);
	for (int k = z.first; k <= 4 && !bad; k++) {
		bvec3 whole = near_whole(k);
		if ((on >> k & 1u) == 0u || whole.z) continue;
		vec4 b = s_piece[4 * k + j];
		if (k != 0 && k != 4) {
			vec2 turns = vec2(1e9, -1e9);
			for (int i = 0; i < 4; i++) {
				vec2 t = s_turn[4 * k + i], at = k == 2 ? t.x + t.y * near_part(k, i, whole.xy) : t;
				turns = vec2(min(turns.x, at.x), max(turns.y, at.y));
			}
			// (nor any that is not a number)
			bad = !(turns.y - turns.x < (k == 2 ? 100.0 : NEAR_TURN));
			bool any_ = false;
			float from = ZONE_PI2 * (floor(turns.x / ZONE_PI2) - 1.0);
			for (int m = 0; m < 64 && !bad && found <= NEAR_MANY; m++) {
				float round_m = from + ZONE_PI2 * float(one ? m : m >> 1);
				vec2 a = vec2(round_m + (one || (m & 1) == 0 ? copy.x : ZONE_PI2 - copy.x), copy.y);
				if (a.x - a.y >= turns.y) break;
				if (a.x + a.y <= turns.x) continue;
				any_ = true;
				if (k != 2) break;
				if (found == w) {
					// within reach along the throat and round it, each end by the bound that is the nearer for the four together
					vec2 less = vec2(0.0);
					for (int i = 0; i < 4; i++) less += (a.x + vec2(-a.y, a.y) - s_turn[8 + i].x) / s_turn[8 + i].y - s_piece[8 + i].zw;
					bvec2 turned = bvec2(less.x > 0.0, less.y < 0.0), ends = bvec2(false);
					for (int i = 0; i < 4; i++) {
						vec4 c = s_piece[8 + i];
						ends = bvec2(uvec2(ends) | uvec2(near_whole(c.xy, mix(c.zw, (a.x + vec2(-a.y, a.y) - s_turn[8 + i].x) / s_turn[8 + i].y, turned)).xy));
					}
					mine = 2;
					s = mix(mix(b.zw, (a.x + vec2(-a.y, a.y) - s_turn[8 + j].x) / s_turn[8 + j].y, turned), b.xy, ends);
				}
				found++;
			}
			if (k == 2 || !any_) continue;
		}
		if (found == w) {
			mine = k;
			s = mix(b.zw, b.xy, whole.xy);
		}
		found++;
	}
	if (bad || found > NEAR_MANY) {
		if (idx == 0u) spans[slot].y = on | NEAR_HARD;
		return;
	}
	if (mine >= 0) {
		for (int i = 0; i < NEAR_S; i++) s_p[24 * w + 6 * j + i] = near_point(z, mine, s, near_t(i));
		float sn = z.g.b / g_prof2.x, sc = z.g.b / g_prof.x;
		s_head[4 * w + j] = vec2(mine == 2 ? sc * sc / g_prof.x : ((mine & 1) == 1 ? max((1.0 - sn * sn) / g_prof.y, 1.0 / g_prof2.z) : 0.0),
				0.5 * (s_p[24 * w + 6 * j + 5].w - s_p[24 * w + 6 * j].w));
	}
	barrier();
	if (mine >= 0) {
		// The polynomial against the way between its points, at another place for each ray; and across, by what its last power
		// is: the next is less by about as much again
		float t = j == 0 ? -0.58 : (j == 1 ? 0.0 : (j == 2 ? 0.58 : 0.93));
		vec4 at = vec4(0.0), third = vec4(0.0);
		for (int i = 0; i < NEAR_S; i++) {
			vec3 even, odd;
			near_powers(i, even, odd);
			float t2 = t * t;
			at += (even.x + t2 * (even.y + t2 * even.z) + t * (odd.x + t2 * (odd.y + t2 * odd.z))) * s_p[24 * w + 6 * j + i];
		}
		vec4 cube_ = near_across(3);
		third = mat4(s_p[24 * w + j + 1], s_p[24 * w + j + 7], s_p[24 * w + j + 13], s_p[24 * w + j + 19]) * cube_;
		vec3 off = at.xyz - near_point(z, mine, s, t).xyz;
		if (!(length(off) <= 2e-5 + 2e-5 * at.w && length(third.xyz) <= 2e-3 + 2e-3 * at.w)) atomicOr(s_bad, 1u);
	}
	barrier();
	if (idx == 0u) {
		uint first = 0u;
		if (s_bad == 0u && found > 0) {
			first = atomicAdd(td.many, uint(found));
			if (first + uint(found) > uint(fovp.room.w)) s_bad = 1u;
		}
		spans[slot].y = s_bad != 0u ? on | NEAR_HARD : near_code(on, uint(found), first);
		s_kind[0] = first;
	}
	barrier();
	if (s_bad != 0u || mine < 0) return;
	uint to = uint(NEAR_ROWS) * (s_kind[0] + uint(w));
	if (j == 0) {
		vec2 most = max(max(s_head[4 * w], s_head[4 * w + 1]), max(s_head[4 * w + 2], s_head[4 * w + 3]));
		nears[to] = vec4(most, float(mine), 0.0);
	}
	vec4 e0 = vec4(0.0), e1 = vec4(0.0), e2 = vec4(0.0), o0 = vec4(0.0), o1 = vec4(0.0), o2 = vec4(0.0), across = near_across(j);
	for (int i = 0; i < NEAR_S; i++) {
		vec3 even, odd;
		near_powers(i, even, odd);
		vec4 p = mat4(s_p[24 * w + i], s_p[24 * w + 6 + i], s_p[24 * w + 12 + i], s_p[24 * w + 18 + i]) * across;
		e0 += even.x * p;
		o0 += odd.x * p;
		e1 += even.y * p;
		o1 += odd.y * p;
		e2 += even.z * p;
		o2 += odd.z * p;
	}
	to += 1u + uint(j);
	nears[to] = e0;
	nears[to + 4u] = o0;
	nears[to + 8u] = e1;
	nears[to + 12u] = o1;
	nears[to + 16u] = e2;
	nears[to + 20u] = o2;
}
#elif defined(ZONE_TILES)
// An invocation a block of eye z's (ZONE_TILES its side in tiles), or a tile of the blocks to be looked at so
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// the ray at t (texels, between them too: a tile's corners)
vec3 fov_tile_ray(vec2 t, uint v, inout bool any_used) {
	vec4 w0 = EYE_OF(fovp.warp0, v), w1 = EYE_OF(fovp.warp1, v);
	vec2 q = t - w0.zw;
	float rho = length(q);
	float tt = w1.y * max(rho - w1.x, 0.0);
	float k = rho > w1.x ? (w1.x + sinh(tt) / w1.y) / rho : 1.0;
	float s = cosh(tt);
	vec2 p = w0.xy + k * q;
	any_used = any_used || all(greaterThan(p, vec2(-2.0 * s))) && all(lessThan(p, fovp.pic.xy + 2.0 * s));
	return normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
}
void main() {
	uint known = 0xffffu;
#if ZONE_TILES == 1
	const uint many = ZONE_BLOCK * ZONE_BLOCK;
	uint i = gl_LocalInvocationIndex, listed = 64u / many * LIST_GROUP + i / many;
	if (listed >= zt.blocks[3]) return;
	uvec4 block = zt.tiles[ZONE_BLOCKS + listed];
	uint v = block.x >> 24 & 1u;
	known = block.y;
	uvec2 xy = uvec2(block.x & 0xfffu, block.x >> 12 & 0xfffu) + uvec2(i % ZONE_BLOCK, i / ZONE_BLOCK % ZONE_BLOCK);
	if (any(greaterThanEqual(8.0 * vec2(xy), EYE_OF(fovp.warp1, v).zw))) return;
#else
	uint v = gl_GlobalInvocationID.z, t = gl_GlobalInvocationID.x;
	uvec2 nt = (uvec2(EYE_OF(fovp.warp1, v).zw) + 8u * ZONE_BLOCK - 1u) / (8u * ZONE_BLOCK);
	if (t >= nt.x * nt.y) return;
	uvec2 xy = ZONE_BLOCK * uvec2(t % nt.x, t / nt.x);
#endif
	const float side = 8.0 * float(ZONE_TILES);
	vec2 o = vec2(8u * xy);
	// a cone round the tile's middle's ray with its corners' in it, a quarter wider against the warp's
	// curving of its edges between them
	bool any_used = false;
	vec3 dc = fov_tile_ray(o + 0.5 * side, v, any_used);
	float c = min(min(dot(dc, fov_tile_ray(o, v, any_used)), dot(dc, fov_tile_ray(o + vec2(side, 0.0), v, any_used))),
			min(dot(dc, fov_tile_ray(o + vec2(0.0, side), v, any_used)), dot(dc, fov_tile_ray(o + side, v, any_used))));
	if (!any_used) return;
	float rad = 1.25 * geo_acos(clamp(c, -1.0, 1.0)) + 1e-4;
	vec4 e = EYE(0, v);
	vec4 D = dc.x * EYE(1, v) + dc.y * EYE(2, v) + dc.z * EYE(3, v);
	vec3 T = D.yzw - dot(D.yzw, e.yzw) * e.yzw;
	float sa = length(T), sr = sin(rad);
	vec3 aside = sa > 1e-6 ? T / sa : vec3(0.0);
	// how far each way round the radial direction from the middle one's plane theirs are
	float turn = sr < sa ? asin(sr / sa) : GEO_PI;
	float chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x);
#if ZONE_TILES == 1
	// the narrowest spans, each on its own: some may be hard
	const float wide = GEO_PI / float(ZONE_BINS);
	uint at = 0u;
	vec3 bins = vec3(floor(max(chi - rad, 0.0) / wide), min(floor((chi + rad) / wide), float(ZONE_BINS - 1u)), wide);
#else
	uint at;
	vec3 bins = zone_bins(chi, rad, at);
#endif
	uvec4 tile = uvec4(xy.x | (xy.y << 12) | (v << 24), 0u, 0u, 0u);
	bool alone = fovp.pic.w < 0.0, hard = alone;
	for (uint left = known & (1u << (zb.n.x + zb.n.y)) - 1u; left != 0u; left &= left - 1u) {
		int b = findLSB(left);
		vec3 off = zb.body[4 * b].xyz;
		off -= dot(off, e.yzw) * e.yzw;
		float az = geo_acos(clamp(dot(off, aside) / max(length(off), GEO_TINY20), -1.0, 1.0));
		uint on = alone ? ZONE_ANY : 0u;
		for (float k = bins.x; k <= bins.y; k++) {
			uvec2 u = spans[ZONE_SPAN(v, b, at + uint(k))];
			vec2 lim = unpackHalf2x16(u.x);
			if (max(az - turn, 0.0) > lim.x && min(az + turn, GEO_PI) < lim.y) continue;
#if ZONE_TILES == 1
			if (u.y >> 5 == 0u) continue;
			hard = hard || (u.y & NEAR_HARD) != 0u;
#endif
			on |= u.y & ZONE_ANY;
		}
		if (on == 0u) continue;
		tile.y |= 1u << b;
		tile[2 + b / 8] |= (on >> 1) << (4 * (b % 8));
	}
	if (tile.y == 0u) return;
#if ZONE_TILES == 1
	if (hard) {
		LIST_ADD(zt.hard, 1u, n);
		zt.tiles[ZONE_HARD + n] = tile;
	} else {
		LIST_ADD(zt.soft_, 1u, n);
		zt.tiles[n] = tile;
	}
#else
	LIST_ADD(zt.blocks, 64u / (ZONE_BLOCK * ZONE_BLOCK), n);
	zt.tiles[ZONE_BLOCKS + n] = tile;
#endif
}
#else
#ifdef NEAR_SEARCH
#define TILES_MANY zt.soft_[3]
#define TILES_FROM 0u
#define EDGE_FIRST 0u
#else
#define TILES_MANY zt.hard[3]
#define TILES_FROM ZONE_HARD
#define EDGE_FIRST 2u
#endif

// The nearest of the tile's bodies on the way of eye v's ray through pixel p, if nearer than far metres: its slot, -1
// none; the way there, its colour, and a cube's look_box_edge (else -1)
int zone_seen(uint v, vec2 p, uvec4 tile, inout float far, out vec3 col, out float edge) {
	col = vec3(0.0);
	edge = -1.0;
	vec4 e = EYE(0, v);
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v)), t, at, dp;
	vec4 D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	int hit = -1, on;
#ifdef NEAR_SEARCH
	float sa = length(D.yzw);
	t = sa > 1e-7 ? D.yzw / sa : normalize(cross(e.yzw, abs(e.w) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	float place = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x) * (float(ZONE_BINS) / GEO_PI);
	uint bin = min(uint(place), ZONE_BINS - 1u);
	NearHit h;
	h.len = far;
	for (uint near = tile.y; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		uint code = spans[ZONE_SPAN(v, i, bin)].y, many = near_many(code);
		vec4 C = zb.body[4 * i];
		if (many == 0u || abs(dot(C.xyz, cross(e.yzw, t))) >= zone_reach(zone_cube(i), zone_size(i))) continue;
		ZoneBody q = zone_body(zone_cube(i), C, zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i], zt.axes[2 * i + 1], zone_size(i), e.yzw, t);
		for (uint k = near_first(code); k < near_first(code) + many; k++) if (near_meet(uint(NEAR_ROWS) * k, 2.0 * (place - float(bin)) - 1.0, q, h)) {
			hit = i;
			break;
		}
	}
	if (hit < 0) return hit;
	at = h.p;
	dp = h.dp;
	on = h.on;
	far = h.len;
#else
	vec3 eye = EYE(4, v).xyz;
	float ca, sa, b, gap, sigma, len;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, t, b, gap, sigma);
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
	ZoneHit h;
	h.len = far;
	for (uint near = tile.y; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		vec4 C = zb.body[4 * i], E1 = zb.body[4 * i + 1], E2 = zb.body[4 * i + 2], E3 = zt.axes[2 * i], N = zt.axes[2 * i + 1];
		ZoneBody q = zone_body(zone_cube(i), C, E1, E2, E3, N, zone_size(i), e.yzw, t);
		bool met;
		if (zone_within(vec4(eye.x * e.yzw, z.eye.z) - C, mat4(E1, E2, E3, N), q.cube, q.size)) met = zone_leave(z, q, h);
		else met = zone_meet(z, q, (tile[2 + i / 8] >> (4 * (i % 8)) & 15u) << 1 | 1u, h);
		if (met) hit = i;
	}
	if (hit < 0) return hit;
	zone_point(z, h.on, h.s, at, dp, len);
	on = h.on;
	far = h.len;
#endif
	// the light there: on the face it is on
	float out_ = length(at.xy), l = at.z;
	if (on != 2) l = (at.z < 0.0 ? -1.0 : 1.0) * ((on & 1) == 0 ? g_prof.w + max(out_ - g_prof2.x, 0.0)
			: g_prof.z + g_prof.y * (2.0 * geo_asin(min(sqrt(max(out_ - g_prof.x, 0.0) / (2.0 * g_prof.y)), 1.0)) - g_prof2.w));
	vec4 P = vec4(at.x * e.yzw + at.y * t, at.z), arrive = normalize(vec4(dp.x * e.yzw + dp.y * t, dp.z));
	vec4 N = geo_normal(P);
	vec4 sun = look_sun4(l);
	sun -= dot(sun, N) * N;
	vec4 up = vec4(0.0, 0.0, 1.0, 0.0) - N.z * N;
	vec4 o = P - zb.body[4 * hit];
	vec4 n = o;
	if (zone_cube(hit)) {
		vec3 box = vec3(dot(o, zb.body[4 * hit + 1]), dot(o, zb.body[4 * hit + 2]), dot(o, zt.axes[2 * hit])) / zone_size(hit);
		vec3 a = abs(box);
		int f = a.x >= a.y && a.x >= a.z ? 0 : (a.y >= a.z ? 1 : 2);
		n = (box[f] < 0.0 ? -1.0 : 1.0) * (f == 2 ? zt.axes[2 * hit] : zb.body[4 * hit + 1 + f]);
		edge = look_box_edge(box);
	}
	n = normalize(n - dot(n, N) * N);
	sun *= inversesqrt(max(dot(sun, sun), 1e-12));
	up *= inversesqrt(max(dot(up, up), 1e-12));
	col = look_body(zb.body[4 * hit + 3].yzw, dot(n, sun), dot(n, up), -dot(n, arrive), l);
	return hit;
}

#ifdef ZONE_EDGES
// A texel wider than a pixel at a body's outline takes the mean of ZONE_EDGES rays along the way from the gaze, as it is
// long: 8 all along it, or 4 along the half where the outline is, and the other half is as its own ray says. A ring
// thinner than a texel met by its middle's ray alone would be a row of dots that twinkles as the head turns. If that
// makes more than EDGE_MOST rays, as down a throat much longer than wide, each takes fewer: the frame's time has no
// room for more.
#define EDGE_MOST 262144u
#define EDGE_LIST (EDGE_FIRST + (ZONE_EDGES == 8 ? 1u : 0u))
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_c[64];        // what each ray sees: the colour, and the way to a body, -1 none
void main() {
	uint rays = ZONE_EDGES;
	for (uint all_ = 4u * (ze.lists[3] + ze.lists[11]) + 8u * (ze.lists[7] + ze.lists[15]); all_ > EDGE_MOST && rays > 1u; all_ /= 2u) rays /= 2u;
	uint i = gl_LocalInvocationIndex, j = i % rays, at = 64u / rays * LIST_GROUP + i / rays, room = uint(fovp.room.z);
	bool on = at < min(ze.lists[4u * EDGE_LIST + 3u], room);
	at += EDGE_LIST * room;
	uvec2 e = on ? ze.texels[at].xy : uvec2(0u);
	uvec4 tile = zt.tiles[TILES_FROM + (e.x >> 8)];
	tile.y = e.y;
	ivec3 id = ivec3(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu) + uvec2(e.x & 7u, e.x >> 3 & 7u), tile.x >> 24 & 1u);
	uint v = uint(id.z);
	vec2 p;
	float rho, s, k;
	fov_texel(vec2(id.xy), v, p, rho, s, k);
	if (on) {
		vec2 along = p - EYE_OF(fovp.warp0, v).xy;
		along *= inversesqrt(max(dot(along, along), 1e-6));
		float len = imageLoad(out_img, id).a, edge, f = (float(j) + 0.5) / float(rays);
		f = ZONE_EDGES == 8 ? f - 0.5 : ((e.x & 64u) != 0u ? 0.5 * f : -0.5 * f);
		vec3 col;
		int hit = zone_seen(v, p + f * s * along, tile, len, col, edge);
		if (edge >= 0.0 && edge < 0.04) col *= 0.45;
		s_c[i] = vec4(min(col, vec3(1.0)), hit < 0 ? -1.0 : len);
	}
	barrier();
	if (!on || j != 0u) return;
	uvec2 o = ze.texels[at].zw;
	vec4 back = imageLoad(out_img, id), own = vec4(unpackHalf2x16(o.x), unpackHalf2x16(o.y));
	float n = ZONE_EDGES == 4 ? float(rays) : 0.0, met = own.a < back.a ? n : 0.0, way = min(own.a, back.a);
	vec3 sum = n * own.rgb;
	for (uint m = 0u; m < rays; m++) {
		vec4 c = s_c[i + m];
		sum += c.w < 0.0 ? back.rgb : c.rgb;
		if (c.w >= 0.0) {
			met++;
			way = min(way, c.w);
		}
	}
	n += float(rays);
	// what the texel mostly shows says how far it is
	imageStore(out_img, id, fov_pixel(fov_shown(sum / n, s), 2.0 * met < n ? back.a : -way));
}
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec2 s_e[64];        // a cube's dark edges' measure (look_box_edge) and which body, -1 none
shared uint s_lo, s_hi;     // how far off the eye's axis the rays that meet one are, 1e-6 rad
shared uint s_met;          // the bodies they meet (bits)

// Does the texel o from q see another body than hit, or none? If that one is in another tile, those of q's own beside it.
bool edge_other(ivec2 q, float hit) {
	q = clamp(q, ivec2(0), ivec2(7));
	float o = s_e[q.y * 8 + q.x].y;
	return o != hit && o > -1.5;
}
bool edge_next(ivec2 q, ivec2 o, float hit) {
	ivec2 a = q + o, w = ivec2(-o.y, o.x);
	return edge_other(a, hit) || (a != clamp(a, ivec2(0), ivec2(7)) && (edge_other(a + w, hit) || edge_other(a - w, hit)));
}

// A ray a texel
void main() {
	uint listed = LIST_GROUP;
	if (listed >= TILES_MANY) return;
	uvec4 tile = zt.tiles[TILES_FROM + listed];
	uvec3 id = uvec3(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu) + gl_LocalInvocationID.xy, tile.x >> 24 & 1u);
	uint v = id.z;
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k);
	vec4 back = used ? imageLoad(out_img, ivec3(id)) : vec4(0.0);
	uvec2 lq = gl_LocalInvocationID.xy;
	if (gl_LocalInvocationIndex == 0u) {
		s_lo = 0xffffffffu;
		s_hi = 0u;
		s_met = 0u;
	}
	barrier();
	float len = back.a, edge = -1.0;
	vec3 col = vec3(0.0);
	int hit = used ? zone_seen(v, p, tile, len, col, edge) : -2;
	vec3 ray = fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v);
	float dist = length(ray);
	float chi = geo_acos(clamp(dot(ray, vec3(EYE(1, v).x, EYE(2, v).x, EYE(3, v).x)) / dist, -1.0, 1.0));
	s_e[gl_LocalInvocationIndex] = vec2(edge, float(hit));
	if (hit >= 0) {
		atomicMin(s_lo, uint(1e6 * chi));
		atomicMax(s_hi, uint(1e6 * chi));
		atomicOr(s_met, 1u << uint(hit));
	}
	barrier();
	if (!used) return;
	if (edge >= 0.0) {
		// a fragment shader's fwidth within each 2 x 2 square of texels
		uint row = lq.y * 8u + (lq.x & ~1u), cl = (lq.y & ~1u) * 8u + lq.x;
		float dx = s_e[row + 1u].y == s_e[row].y ? s_e[row + 1u].x - s_e[row].x : 0.0;
		float dy = s_e[cl + 8u].y == s_e[cl].y ? s_e[cl + 8u].x - s_e[cl].x : 0.0;
		col *= mix(0.45, 1.0, clamp((edge - 0.04) / max(abs(dx) + abs(dy), 1e-5) + 0.5, 0.0, 1.0));
	}
	if (s > 1.25) {
		// ZONE_EDGES': the next texel on the way from the gaze, or back, sees another body, or none
		vec2 along = p - EYE_OF(fovp.warp0, v).xy;
		ivec2 o = ivec2(round(along * inversesqrt(max(dot(along, along), 1e-6))));
		uint sides = uint(edge_next(ivec2(lq), o, float(hit))) | uint(edge_next(ivec2(lq), -o, float(hit))) << 1;
		// and an image as thin as a texel, met elsewhere in the tile, goes on round the eye's axis
		float size = s * length(EYE_OF(fovp.ray, v)[0].xyz) * 2.0 / (fovp.pic.x * dist), lo = 1e-6 * float(s_lo), hi = 1e-6 * float(s_hi);
		if (hit < 0 && hi - lo < 2.0 * size && chi > lo - size && chi < hi + size) sides = 3u;
		if (sides != 0u) {
			vec4 own = hit < 0 ? back : vec4(min(col, vec3(1.0)), len);
			uint list = 4u * (EDGE_FIRST + (sides == 3u ? 1u : 0u)), per = 64u / (sides == 3u ? 8u : 4u), n = atomicAdd(ze.lists[list + 3u], 1u);
			if (n % (LIST_ROW * per) == 0u) atomicAdd(ze.lists[list + 1u], 1u);
			if (n < uint(fovp.room.z)) ze.texels[list / 4u * uint(fovp.room.z) + n] = uvec4(gl_LocalInvocationIndex | (sides << 6) | (listed << 8), s_met, packHalf2x16(own.rg), packHalf2x16(own.ba));
			return;
		}
	}
	if (hit >= 0) imageStore(out_img, ivec3(id), fov_pixel(fov_shown(col, s), -len));
}
#endif
#endif
