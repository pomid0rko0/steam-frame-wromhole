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
// The texture (none of the names): each texel's colour, and in its alpha the light's way to what it shows
// (the sky's FOV_SKY), for ZONE_BODIES and the depth test against the meshes. A tile of 8 x 8 texels with
// a ray that may meet the floor in the curved zone (geo_floor_plane) or whose way out the rows don't
// hold (geo_xt_good) is left to a second pass, FLOOR_IN_ZONE, dispatched by the tiles' count: with
// that search and those integrals in one program with the rest every texel would pay for their
// registers (lens.gdshaderinc). Most of those tiles show the floor and nothing else, smooth within the tile. So
// FLOOR_PROBE first looks along PROBES rays of each, and where they lie on a parabola FLOOR_FILL takes its texels from
// it: a small program, of which the headset runs many at once.
// The bodies in the curved zone (zone_rays.gdshaderinc) over the texture, in the tiles of 8 x 8 texels
// that may show one. By each eye's radial direction the rays are alike all round it, so ZONE_SPANS_ first works out for
// each body which of the rays may meet it by two angles (zone_span), and ZONE_TILES lists the tiles by that, each with
// its bodies and the pieces of the way where they may be. ZONE_PROBE then goes
// as the floor's: a tile one body fills is ZONE_FILL's, the others are ZONE_BODIES', a ray a texel. Over the nearest of
// them that is nearer than what the texel shows, the texel takes its colour and the way there. ZONE_EDGES: more rays
// for the texels wider than a pixel next to an outline.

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
// the way out's rows: GEO_XN texels each, eye 0 outward and inward, then eye 1's (geo_xt_texel)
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
// A listed tile's first rays, PROBES of them: nine over it, to its edges, whose quadratic gives what all its texels
// show if that is one smooth thing, and two between them to tell (probe_at). PROBE_TILES tiles a group.
#define PROBES 11u
#define PROBE_TILES 5u
// What the nine met, FLOOR_ROWS rows a tile: the floor's pattern (lens_seen's a) of each; then each one's universe A's
// share and way there (two half floats), and the tile. As many tiles as the buffer has rows for, the others go to
// the rest.
#define FLOOR_ROWS 12u
layout(set = 0, binding = 12, std430) buffer FloorFills {
	uvec4 floors[];
};
// the bodies in the zone (Renderer.set_objects), per slot: C, E1, E2, (size, colour); the balls first
layout(set = 0, binding = 8, std140) uniform ZoneBodies {
	vec4 body[4 * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
// their other axes E3 and N, and the tiles that may show them, as CutTiles', each with its bodies (zone_tile)
layout(set = 0, binding = 9, std430) buffer ZoneTiles {
	vec4 axes[2 * BODY_SLOTS];
	uint probe[4];      // ZONE_PROBE's list
	uint rest[4];       // ZONE_BODIES'
	uint fill[4];       // ZONE_FILL's
	uvec4 tiles[];
} zt;
// What an eye's rays may meet of each body by their angle off its radial direction (zone_span): ZONE_SPANS a body, eye 0's
// bodies and then eye 1's: the planes (two half floats), and the pieces of the way, how far the rays spread (its log2 in
// sixteenths from -48, 11 bits) and how far apart they are (a half float)
layout(set = 0, binding = 13, std430) buffer ZoneSpans {
	uvec2 spans[];
};
// what ZONE_PROBE's nine met, ZONE_ROWS rows a tile: the tile; then each one's colour and way there (four half floats)
#define ZONE_ROWS 5u
layout(set = 0, binding = 10, std430) buffer ZoneFills {
	uvec4 fills[];
};
// the texels ZONE_BODIES leaves to ZONE_EDGES: its list, then each one's place in its tile, 6 bits, and the tile's in
// the rest, and the bodies met there (bits)
#define ZONE_RAYS 8u
layout(set = 0, binding = 11, std430) buffer ZoneEdges {
	uint list[4];
	uvec2 texels[];
} ze;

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

// where in its tile ray k of the first ones is, 0..1 across, and the nine's shares in a place's value, and in its
// change from texel to texel, by one of its coordinates
vec2 probe_at(uint k) {
	return k < 9u ? 0.5 * vec2(k % 3u, k / 3u) : (k == 9u ? vec2(0.25, 0.75) : vec2(0.75, 0.25));
}
vec3 probe_shares(float f) { return vec3((2.0 * f - 1.0) * (f - 1.0), 4.0 * f * (1.0 - f), f * (2.0 * f - 1.0)); }
vec3 probe_slopes(float f) { return vec3(4.0 * f - 3.0, 4.0 - 8.0 * f, 4.0 * f - 1.0) / 7.0; }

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
#elif defined(ZONE_SPANS_)
// A workgroup for ZONE_BINS / 8 bins of body y's and eye z's, and what they make of the wider ones
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared ZoneSpan s_u[64];
void main() {
	uint k = gl_LocalInvocationIndex, i = gl_WorkGroupID.y, v = gl_WorkGroupID.z;
	if (int(i) >= zb.n.x + zb.n.y) return;
	uint to = ZONE_SPANS * (BODY_SLOTS * v + i), n = ZONE_BINS, bin = gl_GlobalInvocationID.x;
	float wide = GEO_PI / float(n);
	vec4 e = EYE(0, v);
	ZoneSpan u = zone_span(e.x, EYE(4, v).xyz, e.yzw, float(bin) * wide, float(bin + 1u) * wide, zb.body[4u * i], zone_reach(int(i) >= zb.n.x, zb.body[4u * i + 3u].x));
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
// An invocation a tile of eye z's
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
	uint v = gl_GlobalInvocationID.z;
	uvec2 nt = (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u;
	uint t = gl_GlobalInvocationID.x;
	if (t >= nt.x * nt.y) return;
	uvec2 xy = uvec2(t % nt.x, t / nt.x);
	vec2 o = vec2(8u * xy);
	// a cone round the tile's middle's ray with its corners' in it, a quarter wider against the warp's
	// curving of its edges between them
	bool any_used = false;
	vec3 dc = fov_tile_ray(o + 4.0, v, any_used);
	float c = min(min(dot(dc, fov_tile_ray(o, v, any_used)), dot(dc, fov_tile_ray(o + vec2(8.0, 0.0), v, any_used))),
			min(dot(dc, fov_tile_ray(o + vec2(0.0, 8.0), v, any_used)), dot(dc, fov_tile_ray(o + 8.0, v, any_used))));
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
	for (int b = 0; b < zb.n.x + zb.n.y; b++) {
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
		// no ray of the tile is further than 2.5 texels from one of ZONE_PROBE's, and rad is 7
		far *= 0.45 * rad;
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
		LIST_ADD(zt.probe, PROBE_TILES, n);
		zt.tiles[n] = tile;
	}
}
#elif defined(ZONE_FILL)
// The tiles one body fills, by ZONE_PROBE's rays
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint n = LIST_GROUP, i = ZONE_ROWS * n;
	if (n >= zt.fill[3] || i + ZONE_ROWS > uint(fills.length())) return;
	uvec4 q[5] = uvec4[5](fills[i], fills[i + 1u], fills[i + 2u], fills[i + 3u], fills[i + 4u]);
	uvec2 lq = gl_LocalInvocationID.xy;
	ivec3 id = ivec3(8u * uvec2(q[0].x & 0xfffu, (q[0].x >> 12) & 0xfffu) + lq, q[0].x >> 24 & 1u);
	vec3 fx = probe_shares(float(lq.x) / 7.0), fy = probe_shares(float(lq.y) / 7.0);
	vec4 c = vec4(0.0);
	for (uint k = 0u; k < 9u; k++) {
		uvec4 e = q[(k + 1u) / 2u];
		uvec2 h = k % 2u == 0u ? e.zw : e.xy;
		c += fx[k % 3u] * fy[k / 3u] * vec4(unpackHalf2x16(h.x), unpackHalf2x16(h.y));
	}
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
// the way, and what time round the throat. close: the bodies met, or passed no further off than the tile's grow.
int zone_seen(uint v, vec2 p, uvec4 tile, inout float far, out vec3 col, out float edge, out uint key, out uint close) {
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
	close = tile.y >> 16;
	for (uint near = tile.y & 0xffffu; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		bool cube = i >= zb.n.x;
		ZoneBody q = zone_body(cube, zb.body[4 * i], zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i], zt.axes[2 * i + 1],
				zb.body[4 * i + 3].x, e.yzw, tr);
#ifdef ZONE_PROBE
		if ((tile.y >> 16 >> i & 1u) == 0u) q.grow = exp2(0.25 * float(tile.x >> 25) - 20.0);
#endif
		h.near = false;
		if (zone_meet(z, q, (tile[2 + i / 8] >> (4 * (i % 8)) & 15u) << 1 | 1u, h)) hit = i;
		if (h.near) close |= 1u << i;
	}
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
	if (hit >= zb.n.x) {
		vec3 box = vec3(dot(o, zb.body[4 * hit + 1]), dot(o, zb.body[4 * hit + 2]), dot(o, zt.axes[2 * hit])) / zb.body[4 * hit + 3].x;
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
// The first rays of each listed tile, and which of the two lists it goes to next; neither if all of them pass every body
// so far off that no ray between them can meet one
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_c[PROBES * PROBE_TILES];     // the colour each ray met and the way there
shared float s_e[PROBES * PROBE_TILES];    // a cube's look_box_edge there
shared uint s_key[PROBES * PROBE_TILES];   // zone_seen's key; 0 none
shared uint s_close[PROBES * PROBE_TILES];    // and its close

// One body fills the tile whose rays are from i0 on: all are on one face, on one piece and turn of the way, no dark edge
// there, the two between the nine as those say, and no other body may be before it.
bool zone_fills(uint i0, uint near, uint v) {
	uint face = s_key[i0];
	vec4 at9 = vec4(0.0), at10 = vec4(0.0);
	vec3 lo_ = probe_shares(0.25), hi_ = probe_shares(0.75);
	float far = 0.0, edge = 1e9, wide = 0.0, first = s_e[i0];
	bool one = face != 0u;
	for (uint k = 0u; k < 9u; k++) {
		vec4 c = s_c[i0 + k];
		one = one && s_key[i0 + k] == face;
		at9 += lo_[k % 3u] * hi_[k / 3u] * c;
		at10 += hi_[k % 3u] * lo_[k / 3u] * c;
		edge = min(edge, s_e[i0 + k]);
		wide = max(wide, abs(s_e[i0 + k] - first));
		far = max(far, c.w);
	}
	vec4 c9 = s_c[i0 + 9u], c10 = s_c[i0 + 10u], off = max(abs(c9 - at9), abs(c10 - at10)), least = min(c9, c10);
	if (!one || s_key[i0 + 9u] != face || s_key[i0 + 10u] != face || first >= 0.0 && edge < 0.05 + wide / 7.0
			|| any(greaterThan(off.rgb, 3e-4 + 4e-3 * least.rgb)) || off.w > 2e-3 * least.w) return false;
	vec4 eye = EYE(0, v), E = vec4(EYE(4, v).x * eye.yzw, zone_eye_w(eye.x, EYE(4, v).y));
	for (near &= ~(1u << ((face - 1u) & 0xffu)); near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		if (distance(E, zb.body[4 * i]) - zone_reach(i >= zb.n.x, zb.body[4 * i + 3].x) < far) return false;
	}
	return true;
}

void main() {
	uint i = gl_LocalInvocationIndex, k = i % PROBES, listed = PROBE_TILES * LIST_GROUP + i / PROBES;
	bool on = i < PROBES * PROBE_TILES && listed < zt.probe[3] && fovp.pic.w < 0.5;
	uvec4 tile = on ? zt.tiles[listed] : uvec4(0u);
	uint v = tile.x >> 24 & 1u;
	if (on) {
		vec2 p;
		float rho, s, w;
		// a place past the picture's edge has a ray too
		fov_texel(vec2(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)) + 7.0 * probe_at(k), v, p, rho, s, w);
		float len = 1e9, edge;
		vec3 col;
		uint key;
		zone_seen(v, p, tile, len, col, edge, key, s_close[i]);
		s_c[i] = vec4(min(col, vec3(1.0)), len);
		s_e[i] = edge;
		s_key[i] = key;
	}
	barrier();
	if (!on || k != 0u) return;
	tile.y = 0u;
	for (uint j = 0u; j < PROBES; j++) tile.y |= s_close[i + j];
	if (tile.y == 0u) return;
	if (fovp.pic.w == 0.0 && zone_fills(i, tile.y, v)) {
		LIST_ADD(zt.fill, 1u, n);
		uint row = ZONE_ROWS * n;
		if (row + ZONE_ROWS <= uint(fills.length())) {
			uvec2 h[9];
			for (uint j = 0u; j < 9u; j++) h[j] = uvec2(packHalf2x16(s_c[i + j].xy), packHalf2x16(s_c[i + j].zw));
			fills[row] = uvec4(tile.xy, h[0]);
			for (uint j = 1u; j < ZONE_ROWS; j++) fills[row + j] = uvec4(h[2u * j - 1u], h[2u * j]);
			return;
		}
	}
	LIST_ADD(zt.rest, 1u, n);
	zt.tiles[uint(zt.tiles.length()) / 2u + n] = tile;
}
#elif defined(ZONE_EDGES)
// A texel wider than a pixel next to a body's outline: ZONE_RAYS rays along it, and it takes their mean. A ring
// thinner than a texel met by its middle's ray alone would be a row of dots that twinkles as the head turns. If there
// are more than ZONE_EDGY such texels, as down a throat much longer than wide, each takes fewer rays: the frame's time
// has no room for more.
#define ZONE_EDGY 32768u
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_c[64];        // what each ray sees: the colour, and the way to a body, -1 none
void main() {
	uint all_ = ze.list[3], rays = ZONE_RAYS;
	while (rays > 1u && all_ * rays > ZONE_EDGY * ZONE_RAYS) rays /= 2u;
	uint i = gl_LocalInvocationIndex, j = i % rays, at = 64u / rays * LIST_GROUP + i / rays;
	bool on = at < all_;
	uvec2 e = on ? ze.texels[at] : uvec2(0u);
	uvec4 tile = zt.tiles[uint(zt.tiles.length()) / 2u + (e.x >> 6)];
	tile.y = e.y;
	ivec3 id = ivec3(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu) + uvec2(e.x & 7u, e.x >> 3 & 7u), tile.x >> 24 & 1u);
	uint v = uint(id.z);
	vec2 p;
	float rho, s, k;
	fov_texel(vec2(id.xy), v, p, rho, s, k);
	vec4 back = imageLoad(out_img, id);
	if (on) {
		vec2 along = p - EYE_OF(fovp.warp0, v).xy;
		along *= inversesqrt(max(dot(along, along), 1e-6));
		float len = back.a, edge;
		vec3 col;
		uint key, close;
		int hit = zone_seen(v, p + ((float(j) + 0.5) / float(rays) - 0.5) * s * along, tile, len, col, edge, key, close);
		if (edge >= 0.0 && edge < 0.04) col *= 0.45;
		s_c[i] = hit < 0 ? vec4(back.rgb, -1.0) : vec4(min(col, vec3(1.0)), len);
	}
	barrier();
	if (!on || j != 0u) return;
	vec3 sum = vec3(0.0);
	float way = back.a, met = 0.0;
	for (uint n = 0u; n < rays; n++) {
		vec4 c = s_c[i + n];
		sum += c.rgb;
		if (c.w >= 0.0) {
			met++;
			way = min(way, c.w);
		}
	}
	// what the texel mostly shows says how far it is
	imageStore(out_img, id, fov_pixel(fov_shown(sum / float(rays), s), 2.0 * met < float(rays) ? back.a : way));
}
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec2 s_e[64];        // a cube's dark edges' measure (look_box_edge) and which body, -1 none
shared uint s_lo, s_hi;     // how far off the eye's axis the rays that meet one are, 1e-6 rad
shared uint s_met;          // the bodies they meet (bits)

// A ray a texel
void main() {
	uint listed = LIST_GROUP;
	if (listed >= zt.rest[3]) return;
	uvec4 tile = zt.tiles[uint(zt.tiles.length()) / 2u + listed];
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
	uint key, close;
	int hit = used ? zone_seen(v, p, tile, len, col, edge, key, close) : -2;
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
	if (s > 1.25) {
		// ZONE_EDGES': next to another body, or to none; and an image met elsewhere in the tile goes on round the
		// eye's axis, however thin
		float size = s * length(EYE_OF(fovp.ray, v)[0].xyz) * 2.0 / (fovp.pic.x * dist);
		bool rough = hit < 0 && chi > 1e-6 * float(s_lo) - size && chi < 1e-6 * float(s_hi) + size;
		for (int i = 0; i < 9; i++) {
			ivec2 q = clamp(ivec2(lq) + ivec2(i % 3, i / 3) - 1, ivec2(0), ivec2(7));
			float o = s_e[q.y * 8 + q.x].y;
			rough = rough || o != float(hit) && o > -1.5;
		}
		if (rough) {
			LIST_ADD(ze.list, 64u / ZONE_RAYS, n);
			ze.texels[n] = uvec2(gl_LocalInvocationIndex | (listed << 6), s_met);
			return;
		}
	}
	if (hit < 0) return;
	if (edge >= 0.0) {
		// a fragment shader's fwidth within each 2 x 2 square of texels
		uint row = lq.y * 8u + (lq.x & ~1u), cl = (lq.y & ~1u) * 8u + lq.x;
		float dx = s_e[row + 1u].y == s_e[row].y ? s_e[row + 1u].x - s_e[row].x : 0.0;
		float dy = s_e[cl + 8u].y == s_e[cl].y ? s_e[cl + 8u].x - s_e[cl].x : 0.0;
		col *= mix(0.45, 1.0, clamp((edge - 0.04) / max(abs(dx) + abs(dy), 1e-5) + 0.5, 0.0, 1.0));
	}
	imageStore(out_img, ivec3(id), fov_pixel(fov_shown(col, s), len));
}
#endif
#else
// probe: the pixel's place as phases over this many pixels (floor_sample.gdshader): long beside a
// texel, so that the filter's mix of two neighbours' phases is the phase between them
#define FOV_PROBE 256.0

#ifdef FLOOR_FILL
// The tiles that show the floor in the zone and nothing else, by FLOOR_PROBE's rays: its pattern a, with the changes
// across the 2 x 2 square of a texel (a parabola's slope half way between them), and universe A's share and the way there
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint n = LIST_GROUP, i = FLOOR_ROWS * n;
	if (n >= cut.fill[3] || i + FLOOR_ROWS > uint(floors.length())) return;
	uvec4 q[FLOOR_ROWS];
	for (uint k = 0u; k < FLOOR_ROWS; k++) q[k] = floors[i + k];
	uint tile = q[11].y;
	uvec2 lq = gl_LocalInvocationID.xy;
	ivec3 id = ivec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + lq, tile >> 24);
	vec2 p;
	float rho, s, w;
	if (!fov_texel(vec2(id.xy), uint(id.z), p, rho, s, w)) return;
	vec2 f = vec2(lq) / 7.0, mid = (vec2(lq & ~1u) + 0.5) / 7.0;
	vec3 fx = probe_shares(f.x), fy = probe_shares(f.y), sx = probe_slopes(mid.x), sy = probe_slopes(mid.y);
	vec4 a = vec4(0.0), dx = vec4(0.0), dy = vec4(0.0);
	vec2 o = vec2(0.0);
	for (uint k = 0u; k < 9u; k++) {
		vec4 b = uintBitsToFloat(q[k]);
		uint x = k % 3u, y = k / 3u;
		a += fx[x] * fy[y] * b;
		dx += sx[x] * fy[y] * b;
		dy += fx[x] * sy[y] * b;
		o += fx[x] * fy[y] * unpackHalf2x16(q[9u + k / 4u][k % 4u]);
	}
	vec3 col = look_ground(a, dx, dy, sqrt(s * w), o.x, o.y);
	imageStore(out_img, id, fov_pixel(fov_shown(col, s), min(o.y, FOV_SKY)));
}
#elif defined(FLOOR_PROBE)
// The first rays of each tile left to the second pass, and which of the two lists it goes to next
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_a[PROBES * PROBE_TILES];     // the floor's pattern where each ray met it
shared vec4 s_o[PROBES * PROBE_TILES];     // universe A's share there, the way there, the ray's turn, 1 if in the zone (else 0)

// The floor in the zone fills the tile whose rays are from i0 on: the two between the nine are where those say,
// within a two-hundredth of a texel, and no turn round the throat is between any.
bool floor_fills(uint i0) {
	vec3 lo_ = probe_shares(0.25), hi_ = probe_shares(0.75);
	vec4 a9 = vec4(0.0), a10 = vec4(0.0), lowest = vec4(1e9), highest = vec4(-1e9), o9 = vec4(0.0), o10 = vec4(0.0);
	vec4 last = vec4(1e9), most = vec4(-1e9);
	for (uint k = 0u; k < 9u; k++) {
		vec4 b = s_a[i0 + k], c = s_o[i0 + k];
		float w9 = lo_[k % 3u] * hi_[k / 3u], w10 = hi_[k % 3u] * lo_[k / 3u];
		a9 += w9 * b;
		a10 += w10 * b;
		o9 += w9 * c;
		o10 += w10 * c;
		lowest = min(lowest, b);
		highest = max(highest, b);
		last = min(last, c);
		most = max(most, c);
	}
	vec4 c9 = s_o[i0 + 9u], c10 = s_o[i0 + 10u], fw = (highest - lowest) / 7.0;
	vec4 off = max(abs(s_a[i0 + 9u] - a9), abs(s_a[i0 + 10u] - a10)), oo = max(abs(c9 - o9), abs(c10 - o10));
	return min(last.w, min(c9.w, c10.w)) > 0.5 && most.z - last.z < 1.0
			&& all(lessThanEqual(off, vec4(vec3(0.005 * max(fw.x, max(fw.y, fw.z))), 0.02 * fw.w + 2e-5)))
			&& oo.x < 2e-3 && oo.y <= 2e-3 * min(c9.y, c10.y);
}

void main() {
	uint i = gl_LocalInvocationIndex, k = i % PROBES, listed = PROBE_TILES * LIST_GROUP + i / PROBES;
	bool on = i < PROBES * PROBE_TILES && listed < cut.probe[3];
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
			o = vec4(sn.ab, sn.way, turn, 1.0);
		}
	}
	if (i < PROBES * PROBE_TILES) {
		s_a[i] = a;
		s_o[i] = o;
	}
	barrier();
	if (!on || k != 0u) return;
	// the tests' pictures (mark, probe) are a ray's a texel
	if (fovp.pic.z < 1.5 && fovp.pic.w == 0.0 && floor_fills(i)) {
		LIST_ADD(cut.fill, 1u, n);
		uint row = FLOOR_ROWS * n;
		if (row + FLOOR_ROWS <= uint(floors.length())) {
			uint h[12];
			h[9] = tile;
			h[10] = h[11] = 0u;
			for (uint j = 0u; j < 9u; j++) {
				floors[row + j] = floatBitsToUint(s_a[i + j]);
				h[j] = packHalf2x16(s_o[i + j].xy);
			}
			for (uint j = 0u; j < 3u; j++) floors[row + 9u + j] = uvec4(h[4u * j], h[4u * j + 1u], h[4u * j + 2u], h[4u * j + 3u]);
			return;
		}
	}
	LIST_ADD(cut.rest, 1u, n);
	cut.tiles[uint(cut.tiles.length()) / 2u + n] = tile;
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
	uint tile = cut.tiles[uint(cut.tiles.length()) / 2u + listed];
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
			hard = hard || met == 1;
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
