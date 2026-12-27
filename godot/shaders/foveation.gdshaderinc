// The floor, the sky, what is seen through the curved zone and the bodies in it: foveation.gd's compute
// shaders' body, not a Godot shader's. It puts the header (the version and what pass it is: the names in
// capitals below) before it and geo.gdshaderinc, look.gdshaderinc and lens.gdshaderinc or zone_rays.gdshaderinc
// where it says.
//
// Map texels back to pixels with the inverse warp in docs/geometry.md, «Фовеация».
// The floor filter needs each texel's footprint before floor_sample.gdshader interpolates.
//
// EYES: the first pass, one invocation per eye: its place and axes in the space (geo_eye; r, the root of u and
// r - rho0 there), from the camera Godot renders with, and the ends of its rows of the way out (geo_xt_range).
// TABLE: the second, one invocation per texel of those rows (geo.gdshaderinc, «the way out by a
// table»): each eye's way out of the zone by a ray's sigma, outward and inward. A texel of the
// picture then takes its ray's way out from there (geo_xt_way), not from geo_exit's closed forms.
// ZONE_FLOOR: a row an eye by its rays' angle off the outward radial direction: which of them are clear of the floor
// all through the curved zone (zone_span_clear).
//
// Then the texture (none of the names): each texel's colour, and in its alpha the light's way to what it shows (the
// sky's FOV_SKY), for the bodies' passes and the depth test against the meshes. A tile of 8 x 8 texels with a ray that
// may meet the floor in the curved zone or whose way out the rows don't hold (geo_xt_good) is left to later passes, by
// the tiles' count: with that search and those integrals in one program with the rest every texel would pay for their
// registers (lens.gdshaderinc). FLOOR_PROBE first looks along PROBES rays of each. Where the floor lies on a parabola
// through them FLOOR_FILL takes the tile's texels from that, a small program, of which the headset runs many at once.
// The others are FLOOR_IN_ZONE's, a ray a texel.
//
// The bodies in the curved zone (zone_rays.gdshaderinc) go over that, in the tiles that may show one. By each eye's
// radial direction the rays are alike all round it, so ZONE_ANGLES works out for each body which of them may meet it by
// two angles (zone_span), and ZONE_TILES lists the tiles by that. ZONE_PROBE, ZONE_FILL and ZONE_BODIES then do as the
// floor's three. Over the nearest of the bodies that is nearer than what the texel shows, the texel takes its colour and
// the way there. ZONE_EDGES: more rays for the texels wider than a pixel at an outline.

layout(set = 0, binding = 0) uniform sampler2D g_tab;
layout(set = 0, binding = 1, std140) uniform Lens {
	vec4 body[4 * LENS_MAX];
	vec4 cull[LENS_MAX];
	vec4 n;             // lens_n
} lensp;
layout(set = 0, binding = 2, std140) uniform Params {
	vec4 prof;          // g_prof
	vec4 prof2;         // g_prof2
	vec4 tabx;          // g_tabx
	vec4 head_nl;       // head_n, head_l
	vec4 head_p;        // head_pos
	vec4 head_fr[3];    // head_f
	vec4 floor_;        // (g_lift, g_beta, g_grav)
	mat4 inv_view;      // INV_VIEW_MATRIX
	mat4 ray[2];        // each eye's rays: ray * (clip, 1, 0) matches geo_view_rays(PROJECTION_MATRIX) * vec3(clip, 1)
	vec4 eye_off[2];    // each eye's EYE_OFFSET
	vec4 warp0[2];      // each eye's g (pixels from the picture's corner at clip (-1, -1)) and c (texels)
	vec4 warp1[2];      // each eye's r0 (pixels), m (per pixel), the texels across and down
	vec4 pic;           // the picture's pixels across and down, show (2: mark), probe (-1: alone)
	vec4 room;          // tiles, parabolas, texels at outlines, blocks: as many as the buffers have room for
} fovp;
#ifdef EYES
layout(set = 0, binding = 3, std430) buffer Eyes {
	vec4 eyes[12];      // each eye: (el, en), ex, ey, ez, (r, the root of u, r - rho0), (its rows' ends)
};
#else
layout(set = 0, binding = 3, std140) uniform Eyes {
	vec4 eyes[12];
};
#endif
// A uniform buffer's constant places are in the headset's registers before a shader starts: an eye's numbers are
// chosen of the two there, not loaded by the eye, for which the rays would wait.
#define EYE_OF(a, v) ((v) == 0u ? a[0] : a[1])
#define EYE(k, v) ((v) == 0u ? eyes[k] : eyes[6 + k])
vec3 fov_ray(vec2 clip, uint v) {
	return EYE_OF(fovp.ray, v)[0].xyz * clip.x + EYE_OF(fovp.ray, v)[1].xyz * clip.y + EYE_OF(fovp.ray, v)[2].xyz;
}
#if defined(ZONE_BODIES) || defined(ZONE_FILL) || defined(ZONE_EDGES)
layout(set = 0, binding = 4, rgba16f) uniform restrict image2DArray out_img;
#else
layout(set = 0, binding = 4, rgba16f) uniform restrict writeonly image2DArray out_img;
#endif
// the way out's rows: GEO_XN texels each, eye 0 outward and inward, then eye 1's (geo_xt_texel); then a row an eye of
// the rays clear of the floor in the zone: FLOOR_BINS spans of 0..pi of their angle off the eye's outward radial
// direction, and between which two numbers their plane's direction's z has to be (zone_span_clear)
#define FLOOR_BINS 2048
layout(set = 0, binding = 5, rgba32f) uniform restrict image2D xt_img;
layout(set = 0, binding = 6) uniform sampler2D g_gravtab;
// A list for a later pass: its dispatch, LIST_ROW groups a row (one direction takes 65535 at most on the headset, and
// a picture without foveation has more tiles), then how many there are. n: the new one's place, for a pass that takes
// `per` of them a group.
#define LIST_ROW 256u
#define LIST_ADD(list, per, n) uint n = atomicAdd(list[3], 1u); if (n % (LIST_ROW * per) == 0u) atomicAdd(list[1], 1u)
#define LIST_GROUP (gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x)
// The tiles the first pass left, each x | y << 12 | eye << 24, and in tiles' second half those of
// them left to a ray a texel
layout(set = 0, binding = 7, std430) buffer CutTiles {
	uint probe[4];      // FLOOR_PROBE's list
	uint rest[4];       // FLOOR_IN_ZONE's
	uint fill[4];       // FLOOR_FILL's
	uint tiles[];
} cut;
// A listed tile's first rays, PROBES of them, at its corners and half way to its middle (probe_at). A parabola of both
// coordinates, six vectors (probe_fit), gives what all its texels show if that is one smooth thing, and then it goes
// through the eight. PROBE_TILES tiles a group.
#define PROBES 8u
#define PROBE_TILES 8u
// The parabolas of the tiles FLOOR_FILL takes from them, FLOOR_ROWS rows each: the floor's pattern's (lens_seen's a);
// then universe A's share's and the way's there (two half floats each), and the tile. As many tiles as the buffer
// has rows for, the others go to the rest.
#define FLOOR_ROWS 8u
layout(set = 0, binding = 12, std430) buffer FloorFills {
	uvec4 floors[];
};
// the bodies in the zone (Renderer.set_objects), per slot: C, E1, E2, (size, a cube's below 0; colour); the nearest first
layout(set = 0, binding = 8, std140) uniform ZoneBodies {
	vec4 body[4 * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
bool zone_cube(int i) { return zb.body[4 * i + 3].x < 0.0; }
float zone_size(int i) { return abs(zb.body[4 * i + 3].x); }
// Their other axes E3 and N, and the tiles that may show them (zone_seen has what is in each). They are looked at in
// blocks of ZONE_BLOCK x ZONE_BLOCK tiles first. In tiles the places of the tiles' list come first, then the rest's, then
// ZONE_FILL's, each room.x of them, then the blocks' and those of the blocks to be looked at by tiles, each room.w.
#define ZONE_BLOCK 4u
layout(set = 0, binding = 9, std430) buffer ZoneTiles {
	vec4 axes[2 * BODY_SLOTS];
	uint blocks[4];     // the list for ZONE_PROBE of blocks,
	uint split[4];      // ZONE_TILES of tiles,
	uint probe[4];      // ZONE_PROBE of tiles,
	uint rest[4];       // ZONE_BODIES
	uint fill[4];       // and ZONE_FILL
	uint parabolas[4];  // how many, the first
	uvec4 tiles[];
} zt;
#define ZONE_REST uint(fovp.room.x)
#define ZONE_FILLS (2u * uint(fovp.room.x))
#define ZONE_BLOCKS (3u * uint(fovp.room.x))
#define ZONE_SPLITS (3u * uint(fovp.room.x) + uint(fovp.room.w))
// What an eye's rays may meet of each body by their angle off its radial direction (zone_span): ZONE_SPANS a body, eye 0's
// bodies and then eye 1's: the planes (two half floats), and the pieces of the way, how far the rays spread (its log2 in
// sixteenths from -48, 11 bits) and how far apart they are (a half float)
layout(set = 0, binding = 13, std430) buffer ZoneSpans {
	uvec2 spans[];
};
// The parabolas ZONE_FILL takes tiles from, ZONE_ROWS rows each: the colour's and the way's (four half floats a vector)
#define ZONE_ROWS 3u
layout(set = 0, binding = 10, std430) buffer ZoneFills {
	uvec4 fills[];
};
// The texels ZONE_BODIES leaves to ZONE_EDGES, in two lists: one side of them along the rays' line is to be looked at, from
// the array's start on, or both, from its end back. Each one's place in its tile, 6 bits, the side, 2 bits (1 on the way
// from the gaze, 2 back), and the tile's place in the rest; the bodies met there (bits); and the colour its own ray sees
// (four half floats)
layout(set = 0, binding = 11, std430) buffer ZoneEdges {
	uint one[4];
	uint both[4];
	uvec4 texels[];
} ze;
// the rays of a group of ZONE_EDGES, and of a texel
#define EDGE_RAYS 64u

#define g_prof fovp.prof
#define g_prof2 fovp.prof2
#define g_tabx fovp.tabx
#define head_l fovp.head_nl.w
#define head_n fovp.head_nl.xyz
#define head_f fovp.head_fr
#define head_pos fovp.head_p.xyz
#define g_lift fovp.floor_.x
#define g_beta fovp.floor_.y
#define g_grav fovp.floor_.zw
#define lens_body lensp.body
#define lens_cull lensp.cull
#define lens_n lensp.n.xy

#include_geo_and_look

// the texture's alpha where the texel shows the sky: the farthest a half float holds, past any
// way to a body
#define FOV_SKY 65000.0

// Each texel is a finished pixel. Filter its displayable linear colour
// just as it would appear at full resolution. A saturated highlight
// covering a fraction of a pixel contributes at most that fraction.
vec4 fov_pixel(vec3 col, float way) {
	return vec4(min(col, vec3(1.0)), way);
}

// texel id's pixel p (from the picture's corner at clip (-1, -1)), rho its texel's texels from g's,
// the texel's size there in pixels: s along the way from g, k across it; false for a texel the
// filter never takes (beyond the picture by more than one)
bool fov_texel(vec2 id, uint v, out vec2 p, out float rho, out float s, out float k) {
	vec4 w0 = EYE_OF(fovp.warp0, v), w1 = EYE_OF(fovp.warp1, v);
	float r0 = w1.x, m = w1.y;
	vec2 q = id + 0.5 - w0.zw;
	rho = length(q);
	float t = m * max(rho - r0, 0.0);
	k = rho > r0 ? (r0 + sinh(t) / m) / rho : 1.0;
	s = cosh(t);
	p = w0.xy + k * q;
	return all(lessThan(id, w1.zw)) && all(greaterThan(p, vec2(-2.0 * s)))
			&& all(lessThan(p, fovp.pic.xy + 2.0 * s));
}

// where in its tile ray k of the first ones is, 0..1 across
vec2 probe_at(uint k) {
	if (k < 4u) return vec2(k & 1u, k >> 1);
	float h = (k & 1u) == 0u ? 0.25 : 0.75;
	return k < 6u ? vec2(h, 0.5) : vec2(0.5, h);
}

// The parabola nearest to eight values there (the least squares), of u and v, -1..1 across the tile:
// q[0] + q[1] u + q[2] v + q[3] u v + q[4] u^2 + q[5] v^2. The share of the value at u in q[k]:
float probe_share(uint k, vec2 u) {
	vec2 u2 = u * u;
	return k == 0u ? (65.0 - 36.0 * (u2.x + u2.y)) / 196.0 : (k == 1u ? u.x / 4.5 : (k == 2u ? u.y / 4.5 : (k == 3u ? 0.25 * u.x * u.y
			: (k == 4u ? 204.0 * u2.x - 188.0 * u2.y - 9.0 : 204.0 * u2.y - 188.0 * u2.x - 9.0) / 49.0)));
}
vec4 probe_value(vec4 q[6], vec2 u) {
	return q[0] + u.x * (q[1] + u.y * q[3] + u.x * q[4]) + u.y * (q[2] + u.y * q[5]);
}

// show: a coarse texel's tint by its size s in pixels
vec3 fov_tint(float s) {
	return s < 2.0 ? vec3(0.1, 0.8, 0.2) : (s < 3.0 ? vec3(0.95, 0.85, 0.1) : (s < 4.0 ? vec3(1.0, 0.45, 0.05) : vec3(0.9, 0.05, 0.05)));
}
vec3 fov_shown(vec3 col, float s) {
	return fovp.pic.z == 1.0 && s > 1.0 ? mix(col, fov_tint(s), 0.35) : col;
}

#ifdef EYES
layout(local_size_x = BODY_SLOTS, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_GlobalInvocationID.x;
	if (int(v) < zb.n.x + zb.n.y) {
		vec4 N = geo_normal(zb.body[4u * v]);
		zt.axes[2u * v] = -geo_cross4(zb.body[4u * v + 1u], zb.body[4u * v + 2u], N);
		zt.axes[2u * v + 1u] = N;
	}
	if (v >= 2u) return;
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(fovp.inv_view, EYE_OF(fovp.eye_off, v).xyz, el, en, ex, ey, ez);
	float ale = abs(el);
	vec3 eye = vec3(geo_r(ale), sqrt(geo_u(ale)), geo_dr(ale));
	eyes[6u * v] = vec4(el, en);
	eyes[6u * v + 1u] = ex;
	eyes[6u * v + 2u] = ey;
	eyes[6u * v + 3u] = ez;
	eyes[6u * v + 4u] = vec4(eye, 0.0);
	eyes[6u * v + 5u] = vec4(geo_xt_range(ale, eye), 0.0, 0.0);
}
#elif defined(TABLE)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	int k = int(gl_GlobalInvocationID.x);
	int row = int(gl_GlobalInvocationID.y);
	if (k >= GEO_XN) return;
	uint v = uint(row >> 1);
	vec3 eye = EYE(4, v).xyz;
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(abs(EYE(0, v).x), eye, (row & 1) == 0, EYE(5, v).xy, k));
}
#elif defined(ZONE_FLOOR)
// An invocation for each of the ends of 63 of the FLOOR_BINS spans of 0..pi of eye z's
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_ray[64];
void main() {
	int k = int(63u * gl_WorkGroupID.x + gl_LocalInvocationIndex);
	uint v = gl_GlobalInvocationID.z, i = gl_LocalInvocationIndex;
	vec4 e = EYE(0, v);
	s_ray[i] = zone_chi_clear(e.x, EYE(4, v).xyz, e.yzw, GEO_PI * min(float(k) / float(FLOOR_BINS), 1.0));
	barrier();
	if (i < 63u && k < FLOOR_BINS) imageStore(xt_img, ivec2(k, 4 + int(v)), vec4(zone_span_clear(s_ray[i], s_ray[i + 1u]), 0.0, 0.0));
}
#elif defined(ZONE_ANGLES)
// A workgroup for ZONE_BINS / 8 bins of body y's and eye z's, and what they make of the wider ones
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared ZoneSpan s_u[64];
void main() {
	uint k = gl_LocalInvocationIndex, v = gl_WorkGroupID.z;
	int i = int(gl_WorkGroupID.y);
	if (i >= zb.n.x + zb.n.y) return;
	uint to = ZONE_SPANS * (BODY_SLOTS * v + uint(i)), n = ZONE_BINS, bin = gl_GlobalInvocationID.x;
	float wide = GEO_PI / float(n);
	vec4 e = EYE(0, v);
	ZoneSpan u = zone_span(e.x, EYE(4, v).xyz, e.yzw, float(bin) * wide, float(bin + 1u) * wide, zb.body[4 * i], zone_reach(zone_cube(i), zone_size(i)));
	for (uint m = 64u; m > 0u; m /= 2u) {
		if (k < m) {
			s_u[k] = u;
			// a hair more than the half floats lose
			spans[to + 2u * (ZONE_BINS - n) + gl_WorkGroupID.x * m + k] = uvec2(packHalf2x16(u.az + vec2(3e-3, -3e-3)),
					u.on | uint(clamp(ceil(16.0 * log2(max(u.spread, 1e-9)) + 768.0), 0.0, 2047.0)) << 5 | (packHalf2x16(vec2(0.0, min(1.001 * u.apart, ZONE_FAR))) & 0xffff0000u));
		}
		barrier();
		if (2u * k + 1u < m) {
			ZoneSpan a = s_u[2u * k], b = s_u[2u * k + 1u];
			u = ZoneSpan(a.on | b.on, vec2(max(a.az.x, b.az.x), min(a.az.y, b.az.y)), max(a.apart, b.apart), max(a.spread, b.spread));
		}
		barrier();
		n /= 2u;
	}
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
#if ZONE_TILES == 1
	const uint many = ZONE_BLOCK * ZONE_BLOCK;
	uint i = gl_LocalInvocationIndex, listed = 64u / many * LIST_GROUP + i / many;
	if (listed >= zt.split[3]) return;
	uvec4 block = zt.tiles[ZONE_SPLITS + listed];
	uint v = block.x >> 24 & 1u, known_ = block.y;
	uvec2 xy = uvec2(block.x & 0xfffu, block.x >> 12 & 0xfffu) + uvec2(i % ZONE_BLOCK, i / ZONE_BLOCK % ZONE_BLOCK);
	if (any(greaterThanEqual(8.0 * vec2(xy), EYE_OF(fovp.warp1, v).zw))) return;
#else
	uint v = gl_GlobalInvocationID.z, t = gl_GlobalInvocationID.x, known_ = 0xffffu;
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
	uint at;
	float chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x);
	vec3 bins = zone_bins(chi, rad, at);
	uvec4 tile = uvec4(xy.x | (xy.y << 12) | (v << 24), 0u, 0u, 0u);
	float apart = 0.0;
	for (uint left = known_ & (1u << (zb.n.x + zb.n.y)) - 1u; left != 0u; left &= left - 1u) {
		int b = findLSB(left);
		vec3 off = zb.body[4 * b].xyz;
		off -= dot(off, e.yzw) * e.yzw;
		float az = geo_acos(clamp(dot(off, aside) / max(length(off), GEO_TINY20), -1.0, 1.0));
		uint on = 0u;
		float far = 0.0;
		for (float k = bins.x; k <= bins.y; k++) {
			uvec2 u = spans[ZONE_SPANS * (BODY_SLOTS * v + uint(b)) + at + uint(k)];
			vec2 lim = unpackHalf2x16(u.x);
			if (max(az - turn, 0.0) > lim.x && min(az + turn, GEO_PI) < lim.y) continue;
			on |= u.y & ZONE_ANY;
			far = max(far, abs(chi - 0.5 * GEO_PI) < rad ? exp2(float(u.y >> 5 & 2047u) / 16.0 - 48.0) : unpackHalf2x16(u.y).y);
		}
		// No ray of a tile is further than 2.5 texels from one of ZONE_PROBE's, and rad is 7. Over a block the texels
		// grow by a third on the way from its middle.
		far *= (ZONE_TILES == 1 ? 0.45 : 0.6) * rad;
		if (fovp.pic.w < 0.0) {
			on = ZONE_ANY;
			far = ZONE_FAR;
		}
		if (on == 0u) continue;
		bool known = far < 100.0;
		tile.y |= (known ? 1u : 0x10001u) << b;
		tile[2 + b / 8] |= (on >> 1) << (4 * (b % 8));
		if (known) apart = max(apart, far);
	}
	if (tile.y != 0u) {
		tile.x |= uint(clamp(ceil(4.0 * log2(max(apart, 1e-9)) + 80.0), 0.0, 127.0)) << 25;
#if ZONE_TILES == 1
		LIST_ADD(zt.probe, PROBE_TILES, n);
		zt.tiles[n] = tile;
#else
		LIST_ADD(zt.blocks, PROBE_TILES, n);
		zt.tiles[ZONE_BLOCKS + n] = tile;
#endif
	}
}
#elif defined(ZONE_FILL)
// The tiles one body fills, by ZONE_PROBE's rays
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint n = LIST_GROUP;
	if (n >= zt.fill[3]) return;
	// the tile, its parabola, and the tile or block that is for: x | y << 12 of its first tile, its side from the 24th bit
	uvec4 at = zt.tiles[ZONE_FILLS + n];
	uvec4 e0 = fills[at.y], e1 = fills[at.y + 1u], e2 = fills[at.y + 2u];
	uint tile = at.x;
	vec4 q[6] = vec4[6](vec4(unpackHalf2x16(e0.x), unpackHalf2x16(e0.y)), vec4(unpackHalf2x16(e0.z), unpackHalf2x16(e0.w)),
			vec4(unpackHalf2x16(e1.x), unpackHalf2x16(e1.y)), vec4(unpackHalf2x16(e1.z), unpackHalf2x16(e1.w)),
			vec4(unpackHalf2x16(e2.x), unpackHalf2x16(e2.y)), vec4(unpackHalf2x16(e2.z), unpackHalf2x16(e2.w)));
	uvec2 lq = gl_LocalInvocationID.xy;
	ivec3 id = ivec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + lq, tile >> 24 & 1u);
	vec2 u = vec2(id.xy) - 8.0 * vec2(at.z & 0xfffu, at.z >> 12 & 0xfffu);
	vec4 c = probe_value(q, 2.0 * u / (8.0 * float(at.z >> 24) - 1.0) - 1.0);
	vec2 p;
	float rho, s, k;
	if (fov_texel(vec2(id.xy), uint(id.z), p, rho, s, k) && c.w < imageLoad(out_img, id).a) imageStore(out_img, id, fov_pixel(fov_shown(c.rgb, s), c.w));
}
#elif defined(ZONE_PROBE) || defined(ZONE_BODIES) || defined(ZONE_EDGES)
// A listed tile: x | y << 12 | eye << 24, and from the 25th bit how near (its grow) a ray that passes a body is told so;
// its bodies' bits, and from the 16th those of which it is not known how near is near enough; then of each body the
// pieces of the rays' ways, but the straight one to the zone, where they may meet it, 4 bits.
//
// The nearest of the tile's bodies on the way of eye v's ray through pixel p, if nearer than far metres: its slot, -1
// none; the way there, its colour, and a cube's look_box_edge (else -1). key: which face of what body on what piece of
// the way, and what time round the throat. grown: only which of the bodies so much bigger a ray meets,
// or starts in (bits).
int zone_seen(uint v, vec2 p, uvec4 tile, bool grown, inout float far, out vec3 col, out float edge, out uint key) {
	col = vec3(0.0);
	edge = -1.0;
	key = 0u;
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz;
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	vec4 D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
	uint pieces = tile.z | tile.w;
	pieces |= pieces >> 16;
	pieces |= pieces >> 8;
	pieces |= pieces >> 4;
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, (pieces & 15u) << 1);
	int hit = -1;
	ZoneHit h;
	h.len = far;
	for (uint near = tile.y & 0xffffu; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		ZoneBody q = zone_body(zone_cube(i), zb.body[4 * i], zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i], zt.axes[2 * i + 1],
				zone_size(i), e.yzw, tr);
#ifdef ZONE_PROBE
		if (grown) {
			q = zone_grown(q, exp2(0.25 * float(tile.x >> 25) - 20.0));
			h.len = 1e9;
			if (zone_within(z, q)) {
				key |= 1u << i;
				continue;
			}
		}
#endif
		if (zone_meet(z, q, (tile[2 + i / 8] >> (4 * (i % 8)) & 15u) << 1 | 1u, h)) {
			hit = i;
			key |= 1u << i;
		}
	}
#ifdef ZONE_PROBE
	if (grown) return hit;
#endif
	if (hit < 0) return hit;
	far = h.len;
	vec4 P, arrive;
	float l;
	int round_;
	zone_at(z, h, e.yzw, tr, zb.body[4 * hit], P, arrive, l, round_);
	vec4 N = geo_normal(P);
	vec4 sun = look_sun4(l);
	sun -= dot(sun, N) * N;
	vec4 up = vec4(0.0, 0.0, 1.0, 0.0) - N.z * N;
	vec4 o = P - zb.body[4 * hit];
	vec4 n = o;
	key = 1u + uint(hit) + (uint(h.on) << 8) + (uint(round_) << 16);
	if (zone_cube(hit)) {
		vec3 box = vec3(dot(o, zb.body[4 * hit + 1]), dot(o, zb.body[4 * hit + 2]), dot(o, zt.axes[2 * hit])) / zone_size(hit);
		vec3 a = abs(box);
		int f = a.x >= a.y && a.x >= a.z ? 0 : (a.y >= a.z ? 1 : 2);
		n = (box[f] < 0.0 ? -1.0 : 1.0) * (f == 2 ? zt.axes[2 * hit] : zb.body[4 * hit + 1 + f]);
		edge = look_box_edge(box);
		key += (uint(f) + (box[f] < 0.0 ? 4u : 0u)) << 12;
	}
	n = normalize(n - dot(n, N) * N);
	sun *= inversesqrt(max(dot(sun, sun), 1e-12));
	up *= inversesqrt(max(dot(up, up), 1e-12));
	col = look_body(zb.body[4 * hit + 3].yzw, dot(n, sun), dot(n, up), -dot(n, arrive), l);
	return hit;
}

#ifdef ZONE_PROBE
// The first rays of each listed tile, or block (ZONE_PROBE its side in tiles), and what is next for it: ZONE_FILL, or a
// look at each of its texels, or of its tiles; nothing if all of them pass every body so far off that no ray between them
// can meet one
#if ZONE_PROBE == 1
#define ZONE_LIST zt.probe
#define ZONE_FROM 0u
#else
#define ZONE_LIST zt.blocks
#define ZONE_FROM ZONE_BLOCKS
#endif
const float ZONE_ACROSS = 8.0 * float(ZONE_PROBE) - 1.0;    // texels from its first to its last
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_c[64];        // the colour each ray met and the way there; then the tile's parabola (probe_share)
shared float s_e[64];       // a cube's look_box_edge there
shared uint s_key[64];      // zone_seen's key; 0 none
shared bool s_on[64];       // the parabola is so there
shared uint s_near[PROBE_TILES];   // the bodies met (bits); above them 1 if one of them fills the tile

void main() {
	uint i = gl_LocalInvocationIndex, k = i % PROBES, t = i / PROBES, listed = PROBE_TILES * LIST_GROUP + t;
	// first the bodies themselves; then, in the tiles none of them fills, the ones not met there, grown
	for (uint pass = 0u; pass < 2u; pass++) {
		uvec4 tile = listed < ZONE_LIST[3] && fovp.pic.w < 0.5 ? zt.tiles[ZONE_FROM + listed] : uvec4(0u);
		uint v = tile.x >> 24 & 1u, key = 0u, met = pass == 0u ? 0u : s_near[t];
		if (pass == 1u) {
			// what is not looked for is near
			if (k == 0u) s_key[i] = tile.y & (met | tile.y >> 16);
			tile.y = (met & 0x10000u) != 0u ? 0u : tile.y & 0xffffu & ~(met | tile.y >> 16);
			barrier();
		}
		vec4 mine = vec4(0.0, 0.0, 0.0, 1e9);
		float edge0 = -1.0;
		if (tile.y != 0u) {
			vec2 p;
			float rho, s, w;
			// a place past the picture's edge has a ray too
			fov_texel(vec2(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)) + ZONE_ACROSS * probe_at(k), v, p, rho, s, w);
			zone_seen(v, p, tile, pass == 1u, mine.w, mine.rgb, edge0, key);
			mine.rgb = min(mine.rgb, vec3(1.0));
		}
		if (pass == 1u) {
			if (key != 0u) atomicOr(s_key[i - k], key);
			barrier();
			break;
		}
		s_c[i] = mine;
		s_e[i] = edge0;
		s_key[i] = key;
		if (k == 0u) s_near[t] = 0u;
		barrier();
		if (key != 0u) atomicOr(s_near[t], 1u << ((key - 1u) & 0xffu));
		vec4 fit = vec4(0.0);
		for (uint j = 0u; j < PROBES; j++) fit += probe_share(k, 2.0 * probe_at(j) - 1.0) * s_c[i - k + j];
		barrier();
		s_c[i] = fit;
		barrier();
		vec4 q[6];
		for (uint j = 0u; j < 6u; j++) q[j] = s_c[i - k + j];
		vec4 off = abs(probe_value(q, 2.0 * probe_at(k) - 1.0) - mine);
		s_on[i] = key != 0u && all(lessThanEqual(off, vec4(3e-4 + 4e-3 * mine.rgb, 2e-3 * mine.w)));
		barrier();
		if (k == 0u && s_on[i]) {
			// One body fills it: all are on one face, on one piece and turn of the way, no dark edge there, the parabola goes
			// through them, and no other body may be before it
			float edge = 1e9, wide = 0.0;
			bool one = fovp.pic.w == 0.0;
			for (uint j = 0u; j < PROBES; j++) {
				one = one && s_on[i + j] && s_key[i + j] == key;
				edge = min(edge, s_e[i + j]);
				wide = max(wide, abs(s_e[i + j] - s_e[i]));
			}
			// the furthest of a parabola is at most so far
			float far = s_c[i].w;
			for (uint j = 1u; j < 6u; j++) far += abs(s_c[i + j].w);
			one = one && (s_e[i] < 0.0 || edge >= 0.05 + wide / ZONE_ACROSS);
			vec4 eye = EYE(0, v), E = vec4(EYE(4, v).x * eye.yzw, zone_eye_w(eye.x, EYE(4, v).y));
			for (uint near = tile.y & 0xffffu & ~(1u << ((key - 1u) & 0xffu)); near != 0u && one; near &= near - 1u) {
				int b = findLSB(near);
				one = distance(E, zb.body[4 * b]) - zone_reach(zone_cube(b), zone_size(b)) >= far;
			}
			if (one) {
				uint n = atomicAdd(zt.parabolas[0], 1u);
				if (n < uint(fovp.room.y)) {
					for (uint j = 0u; j < 3u; j++) {
						vec4 a = s_c[i + 2u * j], b = s_c[i + 2u * j + 1u];
						fills[ZONE_ROWS * n + j] = uvec4(packHalf2x16(a.xy), packHalf2x16(a.zw), packHalf2x16(b.xy), packHalf2x16(b.zw));
					}
					for (uint j = 0u; j < uint(ZONE_PROBE * ZONE_PROBE); j++) {
						LIST_ADD(zt.fill, 1u, m);
						uint side = uint(ZONE_PROBE), x = (tile.x & 0xfffu) + j % side, y = (tile.x >> 12 & 0xfffu) + j / side;
						zt.tiles[ZONE_FILLS + m] = uvec4(x | y << 12 | v << 24, ZONE_ROWS * n, tile.x & 0xffffffu | side << 24, 0u);
					}
					atomicOr(s_near[t], 0x10000u);
				}
			}
		}
		barrier();
	}
	uvec4 tile = zt.tiles[ZONE_FROM + listed];
	tile.y = s_key[i];
	if (k != 0u || tile.y == 0u || (s_near[t] & 0x10000u) != 0u) return;
#if ZONE_PROBE == 1
	LIST_ADD(zt.rest, 1u, n);
	zt.tiles[ZONE_REST + n] = tile;
#else
	LIST_ADD(zt.split, 64u / (ZONE_BLOCK * ZONE_BLOCK), n);
	zt.tiles[ZONE_SPLITS + n] = tile;
#endif
}
#elif defined(ZONE_EDGES)
// A texel wider than a pixel at a body's outline takes the mean of ZONE_EDGES rays along the way from the gaze, as it is
// long: 8 all along it, or 4 along the half where the outline is, and the other half is as its own ray says. A ring
// thinner than a texel met by its middle's ray alone would be a row of dots that twinkles as the head turns. If that
// makes more than EDGE_MOST rays, as down a throat much longer than wide, each takes fewer: the frame's time has no
// room for more.
#define EDGE_MOST 262144u
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_c[64];        // what each ray sees: the colour, and the way to a body, -1 none
void main() {
	uint rays = ZONE_EDGES;
	for (uint all_ = 4u * ze.one[3] + 8u * ze.both[3]; all_ > EDGE_MOST && rays > 1u; all_ /= 2u) rays /= 2u;
	uint i = gl_LocalInvocationIndex, j = i % rays, at = 64u / rays * LIST_GROUP + i / rays;
	if (at >= (ZONE_EDGES == 4 ? ze.one[3] : ze.both[3])) at = 0xffffffffu;
	bool on = at != 0xffffffffu;
	if (ZONE_EDGES == 8) at = uint(fovp.room.z) - 1u - at;
	uvec2 e = on ? ze.texels[at].xy : uvec2(0u);
	uvec4 tile = zt.tiles[ZONE_REST + (e.x >> 8)];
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
		uint key;
		int hit = zone_seen(v, p + f * s * along, tile, false, len, col, edge, key);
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
	imageStore(out_img, id, fov_pixel(fov_shown(sum / n, s), 2.0 * met < n ? back.a : way));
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
	if (listed >= zt.rest[3]) return;
	uvec4 tile = zt.tiles[ZONE_REST + listed];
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
	uint key;
	int hit = used ? zone_seen(v, p, tile, false, len, col, edge, key) : -2;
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
			uvec4 e = uvec4(gl_LocalInvocationIndex | (sides << 6) | (listed << 8), s_met, packHalf2x16(own.rg), packHalf2x16(own.ba));
			if (sides == 3u) {
				LIST_ADD(ze.both, EDGE_RAYS / 8u, n);
				ze.texels[uint(fovp.room.z) - 1u - n] = e;
			} else {
				LIST_ADD(ze.one, EDGE_RAYS / 4u, n);
				ze.texels[n] = e;
			}
			return;
		}
	}
	if (hit >= 0) imageStore(out_img, ivec3(id), fov_pixel(fov_shown(col, s), len));
}
#endif
#else
// probe: the pixel's place as phases over this many pixels (floor_sample.gdshader): long beside a
// texel, so that the filter's mix of two neighbours' phases is the phase between them
#define FOV_PROBE 256.0

#ifdef FLOOR_FILL
// The tiles that show the floor in the zone and nothing else, by FLOOR_PROBE's rays: its pattern a, with the changes
// across the 2 x 2 square of a texel (the parabola's slope half way between them), and universe A's share and the way there
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint n = LIST_GROUP, i = FLOOR_ROWS * n;
	if (n >= cut.fill[3] || n >= uint(fovp.room.y)) return;
	uvec4 e[FLOOR_ROWS];
	for (uint k = 0u; k < FLOOR_ROWS; k++) e[k] = floors[i + k];
	uint tile = e[7].z;
	uvec2 lq = gl_LocalInvocationID.xy;
	ivec3 id = ivec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + lq, tile >> 24);
	vec2 p;
	float rho, s, w;
	if (!fov_texel(vec2(id.xy), uint(id.z), p, rho, s, w)) return;
	vec4 q[6], o6[6];
	for (uint k = 0u; k < 6u; k++) {
		q[k] = uintBitsToFloat(e[k]);
		o6[k] = vec4(unpackHalf2x16(e[6u + k / 4u][k % 4u]), 0.0, 0.0);
	}
	vec2 u = vec2(lq) / 3.5 - 1.0, mid = (vec2(lq & ~1u) + 0.5) / 3.5 - 1.0;
	vec4 a = probe_value(q, u), dx = (q[1] + u.y * q[3] + 2.0 * mid.x * q[4]) / 3.5, dy = (q[2] + u.x * q[3] + 2.0 * mid.y * q[5]) / 3.5;
	vec4 o = probe_value(o6, u);
	vec3 col = look_ground(a, dx, dy, sqrt(s * w), o.x, o.y);
	imageStore(out_img, id, fov_pixel(fov_shown(col, s), min(o.y, FOV_SKY)));
}
#elif defined(FLOOR_PROBE)
// The first rays of each tile left to the second pass, and which of the two lists it goes to next
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_a[64];        // the floor's pattern where each ray met it; then the tile's parabola (probe_share)
shared vec4 s_o[64];        // universe A's share there, the way there, the ray's turn, 1 if in the zone (else 0); then so too
shared bool s_on[64];       // the parabolas are so there

void main() {
	uint i = gl_LocalInvocationIndex, k = i % PROBES, listed = PROBE_TILES * LIST_GROUP + i / PROBES;
	bool on = listed < cut.probe[3];
	uint tile = on ? cut.tiles[listed] : 0u, v = tile >> 24;
	vec2 p;
	float rho, s, w;
	fov_texel(vec2(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu)) + 7.0 * probe_at(k), v, p, rho, s, w);
	vec4 a = vec4(0.0), o = vec4(0.0);
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	vec4 e = EYE(0, v), D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	vec3 eye = EYE(4, v).xyz, tr;
	float ca, sa, b, gap, sigma;
	if (on && geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma)) {
		LensSeen sn;
		vec3 way = geo_exit_way(abs(e.x), eye, b, sigma, gap, ca >= 0.0);
		float turn;
		if (lens_floor(e.x, eye, e.yzw, tr, ca, sa, b, gap, sigma, way.x, sn, turn) == 1) {
			a = sn.a;
			// between rays past the photon sphere on its two sides something else shows, however thin
			o = vec4(sn.ab, sn.way, turn + (sigma < g_prof2.y ? 100.0 : 0.0), 1.0);
		}
	}
	s_a[i] = a;
	s_o[i] = o;
	barrier();
	// The floor in the zone fills the tile if the parabolas go through its eight, within a two-hundredth of a texel, and
	// no turn round the throat is between any
	vec4 fa = vec4(0.0), fo = vec4(0.0), lowest = vec4(1e9), highest = vec4(-1e9);
	vec2 last = vec2(1e9), most = vec2(-1e9);
	for (uint j = 0u; j < PROBES; j++) {
		float share = probe_share(k, 2.0 * probe_at(j) - 1.0);
		vec4 c = s_a[i - k + j], b = s_o[i - k + j];
		fa += share * c;
		fo += share * b;
		lowest = min(lowest, c);
		highest = max(highest, c);
		last = min(last, b.zw);
		most = max(most, b.zw);
	}
	barrier();
	s_a[i] = fa;
	s_o[i] = fo;
	barrier();
	vec4 qa[6], qo[6];
	for (uint j = 0u; j < 6u; j++) {
		qa[j] = s_a[i - k + j];
		qo[j] = s_o[i - k + j];
	}
	vec2 u = 2.0 * probe_at(k) - 1.0;
	vec4 fw = (highest - lowest) / 7.0, off = abs(probe_value(qo, u) - o);
	s_on[i] = last.y > 0.5 && most.x - last.x < 1.0 && off.x < 2e-3 && off.y <= 2e-3 * o.y
			&& all(lessThanEqual(abs(probe_value(qa, u) - a), vec4(vec3(0.005 * max(fw.x, max(fw.y, fw.z))), 0.02 * fw.w + 2e-5)));
	barrier();
	if (!on || k != 0u) return;
	// the tests' pictures (mark, probe) are a ray's a texel
	bool one = fovp.pic.z < 1.5 && fovp.pic.w == 0.0;
	for (uint j = 0u; j < PROBES; j++) one = one && s_on[i + j];
	if (one) {
		LIST_ADD(cut.fill, 1u, n);
		uint row = FLOOR_ROWS * n;
		if (n < uint(fovp.room.y)) {
			for (uint j = 0u; j < 6u; j++) floors[row + j] = floatBitsToUint(s_a[i + j]);
			floors[row + 6u] = uvec4(packHalf2x16(s_o[i].xy), packHalf2x16(s_o[i + 1u].xy), packHalf2x16(s_o[i + 2u].xy), packHalf2x16(s_o[i + 3u].xy));
			floors[row + 7u] = uvec4(packHalf2x16(s_o[i + 4u].xy), packHalf2x16(s_o[i + 5u].xy), tile, 0u);
			return;
		}
	}
	LIST_ADD(cut.rest, 1u, n);
	cut.tiles[uint(fovp.room.x) + n] = tile;
}
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec4 s_a[64];
shared float s_edge[64];
shared uint s_cut;
void main() {
#ifdef FLOOR_IN_ZONE
	uint listed = LIST_GROUP;
	if (listed >= cut.rest[3]) return;
	uint tile = cut.tiles[uint(fovp.room.x) + listed];
	uvec3 id = uvec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + gl_LocalInvocationID.xy, tile >> 24);
#else
	uvec3 id = gl_GlobalInvocationID;
	if (gl_LocalInvocationIndex == 0u) s_cut = 0u;
#endif
	uint v = id.z;
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k);
	float r0 = EYE_OF(fovp.warp1, v).x;
	vec4 a = vec4(0.0);
	float edge = -1.0;
	LensSeen sn;
	vec2 clip = p / fovp.pic.xy * 2.0 - 1.0;
	vec3 d, tr, w = vec3(0.0);
	vec4 e = EYE(0, v), D;
	vec3 eye = EYE(4, v).xyz;
	float ca, sa, b, gap, sigma;
	bool lensed = false, clear = true, hard = false;   // clear: not of the floor before the zone
	if (used) {
		d = normalize(fov_ray(clip, v));
		D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
		// its way out of the zone, the way across from the eye's rows
		lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
		if (lensed) {
			float ale = abs(e.x);
			bool outward = ca >= 0.0;
			int xk;
			float x = geo_xt_place(ale, b, gap, sigma, EYE(5, v).xy, xk);
			int xrow = 2 * int(v) + (outward ? 0 : 1);
			vec4 xa = imageLoad(xt_img, ivec2(xk, xrow));
			hard = xa.w < 0.5;
			w = geo_xt_way(xa, imageLoad(xt_img, ivec2(xk + 1, xrow)), x, ale, b, sigma, outward);
#ifdef FLOOR_IN_ZONE
			if (hard) w = geo_exit_way(ale, eye, b, sigma, gap, outward);
#else
			float dc, phi;
			vec2 path;
			int met = geo_floor_plane(e.x, eye, e.yzw, tr, ca, sa, b, gap, w.x, dc, phi, path);
			vec2 above = imageLoad(xt_img, ivec2(min(int(geo_atan2(sa, ca) * float(FLOOR_BINS) / GEO_PI), FLOOR_BINS - 1), 4 + int(v))).xy;
			hard = hard || met == 1 && !(tr.z > above.x && tr.z < above.y && fovp.pic.w >= 0.0);
			clear = met != 2;
#endif
		}
	}
#ifndef FLOOR_IN_ZONE
	barrier();
	if (hard) atomicOr(s_cut, 1u);
	barrier();
	if (s_cut != 0u) {
		if (gl_LocalInvocationIndex == 0u) {
			LIST_ADD(cut.probe, PROBE_TILES, n);
			cut.tiles[n] = gl_WorkGroupID.x | (gl_WorkGroupID.y << 12) | (v << 24);
		}
		used = false;
	}
#endif
	if (used) {
		// a ray that misses the zone: two texels' turn, as the quad filters between neighbouring
		// texels (lens_near); one through it looks for the bodies anyway
		bool bodies = lensed;
		if (!lensed || !clear) {
			float ang = length(normalize(fov_ray(clip + vec2(4.0 * s / fovp.pic.x, 0.0), v)) - d);
			bodies = lens_near(e.x, eye.x, D, ang);
		}
		sn = lens_seen(e.x, eye, e.yzw, tr, ca, sa, b, gap, sigma, lensed && clear, w, bodies);
		a = sn.a;
		edge = dot(sn.box, sn.box) > 0.0 ? look_box_edge(sn.box) : -1.0;
	}
	// a fragment shader's dFdxFine and dFdyFine: the differences within each 2 x 2 square of texels
	uvec2 lq = gl_LocalInvocationID.xy;
	s_a[lq.y * 8u + lq.x] = a;
	s_edge[lq.y * 8u + lq.x] = edge;
	barrier();
	if (!used) return;
	uint row = lq.y * 8u + (lq.x & ~1u), col = (lq.y & ~1u) * 8u + lq.x;
	vec4 dx = s_a[row + 1u] - s_a[row];
	vec4 dy = s_a[col + 8u] - s_a[col];
	float de = abs(s_edge[row + 1u] - s_edge[row]) + abs(s_edge[col + 8u] - s_edge[col]);
	vec3 c = lens_colour(sn, dx, dy, vec2(edge, de), sqrt(s * k));
	if (fovp.pic.z > 1.5) c = vec3(0.0, 0.0, lensed);
	else if (fovp.pic.z > 0.5 && rho > r0) c = mix(c, fov_tint(s), 0.35);
	vec4 o = fov_pixel(c, sn.kind == 0 ? FOV_SKY : min(sn.way, FOV_SKY));
	if (fovp.pic.w > 0.5) {
		// probe: where this texel's pixel is, as a phase along x and along y (smooth: the filter
		// mixes neighbours' phases into the phase between them)
		vec2 ph = 6.2831853 * p / FOV_PROBE;
		o = vec4(cos(ph.x), sin(ph.x), cos(ph.y), sin(ph.y));
	}
	imageStore(out_img, ivec3(id), o);
}
#endif
#endif
