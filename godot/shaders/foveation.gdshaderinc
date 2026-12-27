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
// registers (lens.gdshaderinc). Most of those tiles show the floor and nothing else, smooth within the tile, so
// FLOOR_PROBE first looks along PROBES rays of each, and FLOOR_IN_ZONE takes what lies on their parabolas.
// The bodies in the curved zone (zone_rays.gdshaderinc) over the texture, in the tiles of 8 x 8 texels
// that may show one. ZONE_TILES lists them, each with the bodies some ray between its nearest to the eye's
// radial direction and its furthest may meet, and the pieces of the way where it may (zone_may). ZONE_PROBE and
// ZONE_BODIES then go as the floor's two: a tile one body fills, or a ray a texel. Over the nearest of them
// that is nearer than what the texel shows, the texel takes its colour and the way there. ZONE_EDGES: more rays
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
	vec4 pic;           // the picture's pixels across and down, show (2: mark), probe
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
// Memory is what these passes cost on the headset: a wave of 64 rays waits as long for a vec4 of a buffer each as
// for a hundred instructions. A uniform buffer's constant places are in registers before the shader starts, so an
// eye's numbers are chosen of the two there, not loaded by the eye.
#define EYE_OF(a, v) ((v) == 0u ? a[0] : a[1])
#define EYE(k, v) ((v) == 0u ? eyes[k] : eyes[6 + k])
// And what the whole workgroup reads at one place, one of the wave's rays reads for the others.
#define SAME(T, name, what) T name = T(0); if (subgroupElect()) name = what; name = subgroupBroadcastFirst(name)
vec3 fov_ray(vec2 clip, uint v) {
	return EYE_OF(fovp.ray, v)[0].xyz * clip.x + EYE_OF(fovp.ray, v)[1].xyz * clip.y + EYE_OF(fovp.ray, v)[2].xyz;
}
#ifdef ZONE_BODIES
layout(set = 0, binding = 4, rgba16f) uniform restrict image2DArray out_img;
#else
layout(set = 0, binding = 4, rgba16f) uniform restrict writeonly image2DArray out_img;
#endif
// the way out's rows: GEO_XN texels each, eye 0 outward and inward, then eye 1's (geo_xt_texel)
layout(set = 0, binding = 5, rgba32f) uniform restrict image2D xt_img;
layout(set = 0, binding = 6) uniform sampler2D g_gravtab;
// The tiles the first pass left to the second: its dispatch, LIST_ROW groups a row (one direction takes
// 65535 at most on the headset, and a picture without foveation has more tiles) and their count, then
// each tile x | y << 12 | eye << 24
#define LIST_ROW 256u
layout(set = 0, binding = 7, std430) buffer CutTiles {
	uint groups[4];
	uint probe[4];      // FLOOR_PROBE's dispatch
	uint tiles[];
} cut;
// A listed tile's first rays, PROBES of them: nine over it, to its edges, whose quadratic gives what all its texels
// show if that is one smooth thing, and two between them to tell (probe_at). A place for so many tiles as the
// buffers have; the others are never filled so.
#define PROBES 11
// what FLOOR_PROBE's rays met: the floor's pattern there (lens_seen's a), and universe
// A's share of it, the way there, the ray's turn, 1 if in the zone (else 0)
layout(set = 0, binding = 12, std430) buffer FloorProbes {
	vec4 floors[];
};
// the bodies in the zone (Renderer.set_objects), per slot: C, E1, E2, (size, colour); the balls first
layout(set = 0, binding = 8, std140) uniform ZoneBodies {
	vec4 body[4 * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
// their other axes E3 and N, and the tiles that may show them, as CutTiles', each with
// the pieces of its rays' ways where it may (bits from the 25th) and its bodies' bits
layout(set = 0, binding = 9, std430) buffer ZoneTiles {
	vec4 axes[2 * BODY_SLOTS];
	uint groups[4];
	uint probe[4];      // ZONE_PROBE's dispatch
	uvec2 tiles[];
} zt;
// what ZONE_PROBE's rays met: the colour (two half floats, and one with the edges'
// measure), the way there, and which body, on what piece of the way, what face; 0 none
layout(set = 0, binding = 10, std430) buffer ZoneProbes {
	uvec4 probes[];
};
// the texels ZONE_BODIES leaves to ZONE_EDGES: its dispatch and their count, then each as a tile above with
// its bodies' bits, and what was there before them (four half floats)
layout(set = 0, binding = 11, std430) buffer ZoneEdges {
	uint groups[4];
	uvec4 texels[];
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
// eye v's ray chi off the outward radial direction toward t
ZonePath fov_way(uint v, float chi, vec3 t) {
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz;
	vec2 sc = geo_sincos(chi);
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, vec4((e.x < 0.0 ? -1.0 : 1.0) * sc.y, sc.x * t), ca, sa, tr, b, gap, sigma);
	return zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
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
	// round the eye's radial direction the cone spans dphi each way from its middle's azimuth
	vec3 en = EYE(0, v).yzw;
	vec3 T = dc.x * EYE(1, v).yzw + dc.y * EYE(2, v).yzw + dc.z * EYE(3, v).yzw;
	float T0 = dc.x * EYE(1, v).x + dc.y * EYE(2, v).x + dc.z * EYE(3, v).x;
	float sa = length(T), sr = sin(rad);
	float dphi = sr < sa ? asin(sr / sa) : GEO_PI;
	// the tile's rays run between two, each as far off the radial direction as they come
	float ca = EYE(0, v).x < 0.0 ? -T0 : T0, chi = geo_atan2(sa, ca);
	vec3 aside = sa > 1e-6 ? T / sa : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	ZonePath z0 = fov_way(v, max(chi - rad, 0.0), aside), z1 = fov_way(v, min(chi + rad, GEO_PI), aside);
	bool split = abs(chi - 0.5 * GEO_PI) <= rad;        // the largest impact between them
	uint near = 0u, pieces = 0u;
	for (int b = 0; b < zb.n.x + zb.n.y; b++) {
		vec4 C = zb.body[4 * b];
		float along = dot(C.xyz, en);
		vec3 off = C.xyz - along * en;
		float side = length(off), reach = zone_reach(b >= zb.n.x, zb.body[4 * b + 3].x);
		// within reach of the plane: the angle between the plane and the centre's own
		float az = geo_acos(clamp(dot(off, aside) / max(side, GEO_TINY20), -1.0, 1.0));
		if (side > reach && min(az, GEO_PI - az) > asin(reach / side) + dphi) continue;
		// the centre's turn in the tile's planes
		float c0 = cos(max(az - dphi, 0.0)), c1 = cos(min(az + dphi, GEO_PI));
		vec2 psi = vec2(geo_atan2(side * c1, along), geo_atan2(side * c0, along));
		if (along < 0.0 && psi.x < 0.0 && psi.y >= 0.0) psi = vec2(psi.y, psi.x + ZONE_PI2);
		uint may = split ? ZONE_ANY : zone_may(z0, z1, length(C.xyz), C.w, reach, psi);
		// before the zone the rays are straight
		if (z0.first == 0 || z0.first == 4) {
			vec3 o = C.xyz - EYE(4, v).x * en;
			vec3 d = ca * en + T;
			float far = length(o);
			if (abs(z0.side * zone_h() - C.w) <= reach && (far <= reach || geo_acos(clamp(dot(o, d) / (far * length(d)), -1.0, 1.0)) <= asin(reach / far) + rad)) may |= 1u << z0.first;
		}
		if (may != 0u) near |= 1u << b;
		pieces |= may;
	}
	if (near != 0u) {
		uint n = atomicAdd(zt.groups[3], 1u);
		if (n % LIST_ROW == 0u) atomicAdd(zt.groups[1], 1u);
		// a group of 64 rays more for each 64th
		if ((n * PROBES + PROBES - 1u) / 64u != (n * PROBES + 63u) / 64u - 1u) atomicAdd(zt.probe[0], 1u);
		zt.tiles[n] = uvec2(xy.x | (xy.y << 12) | (v << 24) | (pieces << 25), near);
	}
}
#elif defined(ZONE_PROBE) || defined(ZONE_BODIES) || defined(ZONE_EDGES)
// a body's numbers: the same for all of ZONE_BODIES' tile, each ray's own in the other passes
#ifdef ZONE_BODIES
#define TILE_SAME(T, name, what) SAME(T, name, what)
#else
#define TILE_SAME(T, name, what) T name = what
#endif

// The nearest of the bodies near (bits) on the way of eye v's ray through pixel p, if nearer than far
// metres, on these pieces of the ray's way (bits): its slot, -1 none; the way there, its colour, and a cube's look_box_edge (else -1). key: which
// face of what body on what piece of the way.
int zone_seen(uint v, vec2 p, uint near, uint pieces, inout float far, out vec3 col, out float edge, out uint key) {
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
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, pieces);
	int hit = -1;
	ZoneHit h;
	h.len = far;
	for (; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		bool cube = i >= zb.n.x;
		TILE_SAME(vec4, C, zb.body[4 * i]);
		TILE_SAME(float, size, zb.body[4 * i + 3].x);
		vec4 E1 = vec4(0.0), E2 = E1, E3 = E1, N = E1;
		if (cube) {
			TILE_SAME(vec4, b1, zb.body[4 * i + 1]);
			TILE_SAME(vec4, b2, zb.body[4 * i + 2]);
			TILE_SAME(vec4, a3, zt.axes[2 * i]);
			TILE_SAME(vec4, a4, zt.axes[2 * i + 1]);
			E1 = b1;
			E2 = b2;
			E3 = a3;
			N = a4;
		}
		if (zone_meet(z, zone_body(cube, C, E1, E2, E3, N, size, e.yzw, tr), pieces, h)) hit = i;
	}
	if (hit < 0) return hit;
	far = h.len;
	vec4 P, arrive;
	float l;
	zone_at(z, h, e.yzw, tr, P, arrive, l);
	vec4 N = geo_normal(P);
	vec4 sun = look_sun4(l);
	sun -= dot(sun, N) * N;
	vec4 up = vec4(0.0, 0.0, 1.0, 0.0) - N.z * N;
	vec4 o = P - zb.body[4 * hit];
	vec4 n = o;
	key = 1u + uint(hit) + (uint(h.on) << 8);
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
// The first rays of each listed tile, for ZONE_BODIES to see whether a body fills it
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint at = gl_GlobalInvocationID.x, listed = at / PROBES, k = at % PROBES;
	if (listed >= zt.groups[3] || at >= uint(probes.length())) return;
	uvec2 tile = zt.tiles[listed];
	uint v = tile.x >> 24 & 1u;
	vec2 p;
	float rho, s, w;
	// a place past the picture's edge has a ray too
	fov_texel(vec2(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)) + 7.0 * probe_at(k), v, p, rho, s, w);
	float len = 1e9, edge = -1.0;
	vec3 col = vec3(0.0);
	uint key = 0u;
	zone_seen(v, p, tile.y, tile.x >> 25, len, col, edge, key);
	col = min(col, vec3(1.0));
	probes[at] = uvec4(packHalf2x16(col.xy), packHalf2x16(vec2(col.z, edge)), floatBitsToUint(len), key);
}
#elif defined(ZONE_EDGES)
// A texel wider than a pixel next to a body's outline: a ray a pixel along it (to ZONE_RAYS), and it takes their
// mean. A ring thinner than a texel met by its middle's ray alone would be a row of dots that twinkles as the
// head turns.
const int ZONE_RAYS = 8;
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint at = gl_GlobalInvocationID.x;
	if (at >= min(ze.groups[3], uint(ze.texels.length()))) return;
	uvec4 e = ze.texels[at];
	ivec3 id = ivec3(e.x & 0xfffu, (e.x >> 12) & 0xfffu, e.x >> 24 & 1u);
	uint v = uint(id.z);
	vec2 p;
	float rho, s, k;
	fov_texel(vec2(id.xy), v, p, rho, s, k);
	vec2 along = p - EYE_OF(fovp.warp0, v).xy;
	along *= inversesqrt(max(dot(along, along), 1e-6));
	vec4 back = vec4(unpackHalf2x16(e.z), unpackHalf2x16(e.w));
	vec3 sum = vec3(0.0);
	float way = back.a;
	int met = 0, rays = clamp(int(ceil(s)), 2, ZONE_RAYS);
	for (int j = 0; j < rays; j++) {
		float len = back.a, edge;
		vec3 col;
		uint key;
		int hit = zone_seen(v, p + ((float(j) + 0.5) / float(rays) - 0.5) * s * along, e.y, e.x >> 25, len, col, edge, key);
		if (hit >= 0) {
			met++;
			way = min(way, len);
			if (edge >= 0.0 && edge < 0.04) col *= 0.45;
		}
		sum += hit < 0 ? back.rgb : min(col, vec3(1.0));
	}
	// what the texel mostly shows says how far it is
	imageStore(out_img, id, fov_pixel(fov_shown(sum / float(rays), s), 2 * met < rays ? back.a : way));
}
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec2 s_e[64];        // a cube's dark edges' measure (look_box_edge) and which body, -1 none
shared uint s_lo, s_hi;     // how far off the eye's axis the rays that meet one are, 1e-6 rad

// The tile's texel at f (0..1 across) where one body fills it: its colour, and the way there in w, by the
// first rays, if all are on one face, on one piece of the way, no dark edge there, the two between them as the
// others say, and no other body may be before it. Else w < 0.
vec4 zone_filled(uint listed, uint near, uint v, vec2 f) {
	vec4 no = vec4(-1.0);
	uint i0 = PROBES * listed;
	if (i0 + PROBES > uint(probes.length())) return no;
	SAME(uint, face, probes[i0].w);
	if (face == 0u) return no;
	vec4 out_ = vec4(0.0), at9 = vec4(0.0), at10 = vec4(0.0);
	vec3 fx = probe_shares(f.x), fy = probe_shares(f.y);
	vec3 lo_ = probe_shares(0.25), hi_ = probe_shares(0.75);
	float far = 0.0, edge = 1e9, wide = 0.0, first = 0.0;
	for (uint k = 0u; k < 9u; k++) {
		SAME(uvec4, q, probes[i0 + k]);
		if (q.w != face) return no;
		vec2 be = unpackHalf2x16(q.y);
		vec4 c = vec4(unpackHalf2x16(q.x), be.x, uintBitsToFloat(q.z));
		uint x = k % 3u, y = k / 3u;
		out_ += fx[x] * fy[y] * c;
		at9 += lo_[x] * hi_[y] * c;
		at10 += hi_[x] * lo_[y] * c;
		if (k == 0u) first = be.y;
		edge = min(edge, be.y);
		wide = max(wide, abs(be.y - first));
		far = max(far, c.w);
	}
	if (first >= 0.0 && edge < 0.05 + wide / 7.0) return no;
	for (uint k = 9u; k < 11u; k++) {
		SAME(uvec4, q, probes[i0 + k]);
		vec4 c = vec4(unpackHalf2x16(q.x), unpackHalf2x16(q.y).x, uintBitsToFloat(q.z)), d = abs(c - (k == 9u ? at9 : at10));
		if (q.w != face || any(greaterThan(d.rgb, 3e-4 + 4e-3 * c.rgb)) || d.w > 2e-3 * c.w) return no;
	}
	uint hit = (face - 1u) & 0xffu;
	vec4 eye = EYE(0, v);
	vec4 E = vec4(EYE(4, v).x * eye.yzw, zone_eye_w(eye.x, EYE(4, v).y));
	for (; near != 0u; near &= near - 1u) {
		uint i = uint(findLSB(near));
		SAME(vec4, C, zb.body[4u * i]);
		SAME(float, size, zb.body[4u * i + 3u].x);
		if (i != hit && distance(E, C) - zone_reach(int(i) >= zb.n.x, size) < far) return no;
	}
	return out_;
}

// A ray a texel
void main() {
	uint listed = gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x;
	SAME(uint, all_, zt.groups[3]);
	if (listed >= all_) return;
	SAME(uvec2, tile, zt.tiles[listed]);
	uvec3 id = uvec3(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu) + gl_LocalInvocationID.xy, tile.x >> 24 & 1u);
	uint v = id.z;
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k) && fovp.pic.w < 0.5;
	vec4 back = used ? imageLoad(out_img, ivec3(id)) : vec4(0.0);
	uvec2 lq = gl_LocalInvocationID.xy;
	if (gl_LocalInvocationIndex == 0u) {
		s_lo = 0xffffffffu;
		s_hi = 0u;
	}
	barrier();
	vec4 filled = zone_filled(listed, tile.y, v, vec2(lq) / 7.0);
	if (filled.w >= 0.0) {
		if (used && filled.w < back.a) imageStore(out_img, ivec3(id), fov_pixel(fov_shown(filled.rgb, s), filled.w));
		return;
	}
	float len = back.a, edge = -1.0;
	vec3 col = vec3(0.0);
	uint key;
	int hit = used ? zone_seen(v, p, tile.y, tile.x >> 25, len, col, edge, key) : -2;
	vec3 ray = fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v);
	float dist = length(ray);
	float chi = geo_acos(clamp(dot(ray, vec3(EYE(1, v).x, EYE(2, v).x, EYE(3, v).x)) / dist, -1.0, 1.0));
	s_e[gl_LocalInvocationIndex] = vec2(edge, float(hit));
	if (hit >= 0) {
		atomicMin(s_lo, uint(1e6 * chi));
		atomicMax(s_hi, uint(1e6 * chi));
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
			uint n = atomicAdd(ze.groups[3], 1u);
			if (n < uint(ze.texels.length())) {
				if (n % 64u == 0u) atomicAdd(ze.groups[0], 1u);
				ze.texels[n] = uvec4(id.x | (id.y << 12) | (tile.x & 0xff000000u), tile.y, packHalf2x16(back.rg), packHalf2x16(back.ba));
			}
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

#ifdef FLOOR_PROBE
// The first rays of each tile left to the second pass
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint at = gl_GlobalInvocationID.x, listed = at / PROBES, k = at % PROBES;
	if (listed >= cut.groups[3] || 2u * at >= uint(floors.length())) return;
	uint tile = cut.tiles[listed], v = tile >> 24;
	vec2 p;
	float rho, s, w;
	fov_texel(vec2(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu)) + 7.0 * probe_at(k), v, p, rho, s, w);
	vec4 a = vec4(0.0), o = vec4(0.0);
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	vec4 e = EYE(0, v), D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	vec3 eye = EYE(4, v).xyz, tr;
	float ca, sa, b, gap, sigma;
	if (geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma)) {
		LensSeen sn;
		vec3 way = geo_exit_way(abs(e.x), eye, b, sigma, gap, ca >= 0.0);
		float turn;
		if (lens_floor(e.x, eye, e.yzw, tr, ca, sa, b, gap, sigma, way.x, sn, turn) == 1) {
			a = sn.a;
			o = vec4(sn.ab, sn.way, turn, 1.0);
		}
	}
	floors[2u * at] = a;
	floors[2u * at + 1u] = o;
}
#else
#ifdef FLOOR_IN_ZONE
// The floor in the zone at texel lq of a tile where nothing else is, by the first rays: its pattern a, its
// changes across the 2 x 2 square lq is in (a parabola's slope half way between them), (universe A's share, the way there). If the two between them are where the others
// say, within a two-hundredth of a texel, and no turn round the throat is between any.
bool floor_filled(uint listed, uvec2 lq, out vec4 a, out vec4 dx, out vec4 dy, out vec2 o) {
	uint i = 2u * PROBES * listed;
	a = dx = dy = vec4(0.0);
	o = vec2(0.0);
	if (i + 2u * PROBES > uint(floors.length())) return false;
	vec2 f = vec2(lq) / 7.0, mid = (vec2(lq & ~1u) + 0.5) / 7.0;
	vec3 fx = probe_shares(f.x), fy = probe_shares(f.y), sx = probe_slopes(mid.x), sy = probe_slopes(mid.y);
	vec3 lo_ = probe_shares(0.25), hi_ = probe_shares(0.75);
	vec4 a9 = vec4(0.0), a10 = vec4(0.0), lowest = vec4(1e9), highest = vec4(-1e9);
	vec4 o9 = vec4(0.0), o10 = vec4(0.0);
	float t0 = 1e9, t1 = -1e9;
	for (uint k = 0u; k < 9u; k++) {
		SAME(vec4, b, floors[i + 2u * k]);
		SAME(vec4, c, floors[i + 2u * k + 1u]);
		if (c.w < 0.5) return false;
		uint x = k % 3u, y = k / 3u;
		a += fx[x] * fy[y] * b;
		o += fx[x] * fy[y] * c.xy;
		dx += sx[x] * fy[y] * b;
		dy += fx[x] * sy[y] * b;
		a9 += lo_[x] * hi_[y] * b;
		a10 += hi_[x] * lo_[y] * b;
		o9 += lo_[x] * hi_[y] * c;
		o10 += hi_[x] * lo_[y] * c;
		lowest = min(lowest, b);
		highest = max(highest, b);
		t0 = min(t0, c.z);
		t1 = max(t1, c.z);
	}
	SAME(vec4, b9, floors[i + 18u]);
	SAME(vec4, c9, floors[i + 19u]);
	SAME(vec4, b10, floors[i + 20u]);
	SAME(vec4, c10, floors[i + 21u]);
	vec4 fw = (highest - lowest) / 7.0;
	vec4 off = max(abs(b9 - a9), abs(b10 - a10)), oo = max(abs(c9 - o9), abs(c10 - o10));
	return min(c9.w, c10.w) > 0.5 && t1 - t0 < 1.0
			&& all(lessThanEqual(off, vec4(vec3(0.005 * max(fw.x, max(fw.y, fw.z))), 0.02 * fw.w + 1e-4)))
			&& oo.x < 2e-3 && oo.y <= 2e-3 * min(c9.y, c10.y);
}
#endif

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec4 s_a[64];
shared float s_edge[64];
shared uint s_cut;
void main() {
#ifdef FLOOR_IN_ZONE
	uint listed = gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x;
	SAME(uint, all_, cut.groups[3]);
	if (listed >= all_) return;
	SAME(uint, tile, cut.tiles[listed]);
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
#ifdef FLOOR_IN_ZONE
	if (fovp.pic.z < 1.5 && fovp.pic.w < 0.5) {
		LensSeen fl;
		vec4 fx, fy;
		vec2 share;
		if (floor_filled(listed, gl_LocalInvocationID.xy, fl.a, fx, fy, share)) {
			if (used) {
				vec3 col = look_ground(fl.a, fx, fy, sqrt(s * k), share.x, share.y);
				imageStore(out_img, ivec3(id), fov_pixel(fov_shown(col, rho > r0 ? s : 0.0), min(share.y, FOV_SKY)));
			}
			return;
		}
	}
#endif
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
			uint n = atomicAdd(cut.groups[3], 1u);
			if (n % LIST_ROW == 0u) atomicAdd(cut.groups[1], 1u);
			if ((n * PROBES + PROBES - 1u) / 64u != (n * PROBES + 63u) / 64u - 1u) atomicAdd(cut.probe[0], 1u);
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
