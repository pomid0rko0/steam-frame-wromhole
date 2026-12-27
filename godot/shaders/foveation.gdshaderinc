// The floor, the sky, what is seen through the curved zone and the bodies in it: foveation.gd's compute
// shaders' body, not a Godot shader's. It puts the header (the version and EYES, TABLE, ZONE_TILES,
// ZONE_BODIES or GRAVITY and FLOOR_IN_ZONE) before it and geo.gdshaderinc, look.gdshaderinc and
// lens.gdshaderinc or zone_rays.gdshaderinc where it says.
//
// Map texels back to pixels with the inverse warp in docs/geometry.md, «Фовеация».
// The floor filter needs each texel's footprint before floor_sample.gdshader interpolates.

// EYES: the first pass, one invocation per eye: its place and axes in the space (geo_eye; r, the root of u and r - rho0 there), from the camera Godot renders with, and the
// ends of its rows of the way out (geo_xt_range).
// TABLE: the second, one invocation per texel of those rows (geo.gdshaderinc, «the way out by a
// table»): each eye's way out of the zone by a ray's sigma, outward and inward. A texel of the
// picture then takes its ray's way out from there (geo_xt_way), not from geo_exit's closed forms.
// The texture (neither): each texel's colour, and in its alpha the light's way to what it shows
// (the sky's FOV_SKY), for ZONE_BODIES and the depth test against the meshes. A tile of 8 x 8 texels with
// a ray that may meet the floor in the curved zone (geo_floor_plane) or whose way out the rows don't
// hold (geo_xt_good) is left to a second pass, FLOOR_IN_ZONE, dispatched by the tiles' count: with
// that search and those integrals in one program with the rest every texel would pay for their
// registers (lens.gdshaderinc).
// The bodies in the curved zone (zone_rays.gdshaderinc) over the texture, in the tiles of 8 x 8 texels
// that may show one: ZONE_TILES lists them, each with the bodies some of its rays may meet and on what
// pieces of their ways (zone_may). ZONE_PROBE shoots the first few rays of each, and ZONE_BODIES fills the
// tile from them where they all meet one smooth face, else looks for the bodies along each texel's own way.
// A texel's rays are a bundle: a body takes the share of them that meet it, over what is behind it
// (zone_rays.gdshaderinc).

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
layout(set = 0, binding = 3, std430) buffer Eyes {
	vec4 eyes[12];      // each eye: (el, en), ex, ey, ez, (r, the root of u, r - rho0), (its rows' ends)
};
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
layout(set = 0, binding = 11, std430) buffer FloorProbes {
	vec4 floors[];
};
// the bodies in the zone (Renderer.set_objects), per slot: C, E1, E2, (size, colour); the balls first
layout(set = 0, binding = 8, std140) uniform ZoneBodies {
	vec4 body[4 * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
// Their other axes E3 and N; their slots in order along the throat (by w), as a ray passes them, a bit
// each in a tile's word; and the tiles that may show them: xy, a tile as CutTiles', with the pieces of its
// rays' ways where it may (bits from the 25th), and its bodies' bits; z and w, the places of the tiles in
// two lists, those whose bodies the rays meet on the cylinder alone, which take a program half as long, and
// the rest. Each list's dispatch and count as CutTiles'.
layout(set = 0, binding = 9, std430) buffer ZoneTiles {
	vec4 axes[2 * BODY_SLOTS];
	uint slots[BODY_SLOTS];
	uint groups[8];
	uint probe[4];      // ZONE_PROBE's dispatch, and the tiles' count
	uvec4 tiles[];
} zt;
// what ZONE_PROBE's rays met: the colour (two half floats, and one with the edges'
// measure), the way there, and which body, on what piece of the way, what face; 0 none
layout(set = 0, binding = 10, std430) buffer ZoneProbes {
	uvec4 probes[];
};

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
	vec4 w0 = fovp.warp0[v], w1 = fovp.warp1[v];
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
		uint rank = 0u;
		for (uint i = 0u; int(i) < zb.n.x + zb.n.y; i++) {
			float w = zb.body[4u * i].w, own = zb.body[4u * v].w;
			if (w < own || (w == own && i < v)) rank++;
		}
		zt.slots[rank] = v;
	}
	if (v >= 2u) return;
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(fovp.inv_view, fovp.eye_off[v].xyz, el, en, ex, ey, ez);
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
	vec3 eye = eyes[6u * v + 4u].xyz;
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(abs(eyes[6u * v].x), eye, (row & 1) == 0, eyes[6u * v + 5u].xy, k));
}
#elif defined(ZONE_TILES)
// An invocation a tile of eye z's
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// the ray at t (texels, between them too: a tile's corners)
vec3 fov_tile_ray(vec2 t, uint v, inout bool any_used) {
	vec4 w0 = fovp.warp0[v], w1 = fovp.warp1[v];
	vec2 q = t - w0.zw;
	float rho = length(q);
	float tt = w1.y * max(rho - w1.x, 0.0);
	float k = rho > w1.x ? (w1.x + sinh(tt) / w1.y) / rho : 1.0;
	float s = cosh(tt);
	vec2 p = w0.xy + k * q;
	any_used = any_used || all(greaterThan(p, vec2(-2.0 * s))) && all(lessThan(p, fovp.pic.xy + 2.0 * s));
	return normalize((fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
}
// eye v's ray chi off the outward radial direction toward t
ZonePath fov_way(uint v, float chi, vec3 t) {
	vec4 e = eyes[6u * v];
	vec3 eye = eyes[6u * v + 4u].xyz;
	vec2 sc = geo_sincos(chi);
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, vec4((e.x < 0.0 ? -1.0 : 1.0) * sc.y, sc.x * t), ca, sa, tr, b, gap, sigma);
	return zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
}
void main() {
	uint v = gl_GlobalInvocationID.z;
	uvec2 nt = (uvec2(fovp.warp1[v].zw) + 7u) / 8u;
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
	vec3 en = eyes[6u * v].yzw;
	vec3 T = dc.x * eyes[6u * v + 1u].yzw + dc.y * eyes[6u * v + 2u].yzw + dc.z * eyes[6u * v + 3u].yzw;
	float T0 = dc.x * eyes[6u * v + 1u].x + dc.y * eyes[6u * v + 2u].x + dc.z * eyes[6u * v + 3u].x;
	float sa = length(T), sr = sin(rad);
	float dphi = sr < sa ? asin(sr / sa) : GEO_PI;
	// the tile's rays run between two, each as far off the radial direction as they come
	float ca = eyes[6u * v].x < 0.0 ? -T0 : T0, chi = geo_atan2(sa, ca);
	vec3 aside = sa > 1e-6 ? T / sa : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	ZonePath z0 = fov_way(v, max(chi - rad, 0.0), aside), z1 = fov_way(v, min(chi + rad, GEO_PI), aside);
	bool split = abs(chi - 0.5 * GEO_PI) <= rad;        // the largest impact between them
	uint near = 0u, pieces = 0u;
	for (int rank = 0; rank < zb.n.x + zb.n.y; rank++) {
		int b = int(zt.slots[rank]);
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
			vec3 o = C.xyz - eyes[6u * v + 4u].x * en;
			vec3 d = ca * en + T;
			float far = length(o);
			if (abs(z0.side * zone_h() - C.w) <= reach && (far <= reach || geo_acos(clamp(dot(o, d) / (far * length(d)), -1.0, 1.0)) <= asin(reach / far) + rad)) may |= 1u << z0.first;
		}
		if (may != 0u) near |= 1u << rank;
		pieces |= may;
	}
	if (near != 0u) {
		uint place = atomicAdd(zt.probe[3], 1u), list = pieces == 4u ? 0u : 1u;
		// a group of 64 rays more for each 64th
		if ((place * PROBES + PROBES - 1u) / 64u != (place * PROBES + 63u) / 64u - 1u) atomicAdd(zt.probe[0], 1u);
		zt.tiles[place].xy = uvec2(xy.x | (xy.y << 12) | (v << 24) | (pieces << 25), near);
		uint n = atomicAdd(zt.groups[4u * list + 3u], 1u);
		if (n % LIST_ROW == 0u) atomicAdd(zt.groups[4u * list + 1u], 1u);
		if (list == 0u) zt.tiles[n].z = place;
		else zt.tiles[n].w = place;
	}
}
#elif defined(ZONE_PROBE) || defined(ZONE_BODIES)
// A body's colour at a hit, lit as the meshes are (body.gdshaderinc), a cube's dark edges as wide as the
// texel's rays are apart there. off: how far from those (look_box_edge; -1 of a ball); key: which face of what
// body on what piece of the way.
vec3 fov_body(int i, ZonePath z, ZoneHit h, vec3 en, vec3 t, out float off, out uint key) {
	vec4 P, arrive, across;
	float l;
	zone_at(z, h, en, t, P, arrive, across, l);
	vec4 N = geo_normal(P);
	vec4 sun = look_sun4(l);
	sun -= dot(sun, N) * N;
	vec4 up = vec4(0.0, 0.0, 1.0, 0.0) - N.z * N;
	vec4 o = P - zb.body[4 * i];
	vec4 n = o;
	float edge = 1.0;
	off = -1.0;
	key = 1u + uint(i) + (uint(h.on) << 8);
	if (i >= zb.n.x) {
		mat3x4 E = mat3x4(zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i]);
		float size = zb.body[4 * i + 3].x;
		vec3 box = (o * E) / size, a = abs(box);
		int f = a.x >= a.y && a.x >= a.z ? 0 : (a.y >= a.z ? 1 : 2);
		n = (box[f] < 0.0 ? -1.0 : 1.0) * E[f];
		// how the place on the face moves from one of the rays to the next
		vec3 go = arrive * E, by = across * E;
		vec3 d = abs(by - go * (by[f] / (abs(go[f]) > 1e-3 ? go[f] : 1e-3)));
		d[f] = 0.0;
		float fw = 2.0 * h.half_ / size * max(d.x, max(d.y, d.z));
		off = look_box_edge(box);
		key += (uint(f) + (box[f] < 0.0 ? 4u : 0u)) << 12;
		edge = mix(0.45, 1.0, clamp((off - 0.04) / max(fw, 1e-5) + 0.5, 0.0, 1.0));
	}
	n = normalize(n - dot(n, N) * N);
	sun *= inversesqrt(max(dot(sun, sun), 1e-12));
	up *= inversesqrt(max(dot(up, up), 1e-12));
	return edge * look_body(zb.body[4 * i + 3].yzw, dot(n, sun), dot(n, up), -dot(n, arrive), l);
}
#ifdef ZONE_PROBE
// The nearest of the bodies near (their ranks' bits) on the way of eye v's ray through pixel p, on these pieces of
// it (bits), if nearer than far: the way there, its colour, off and key (fov_body; 0: none)
void zone_ray(uint v, vec2 p, uint near, uint pieces, inout float far, out vec3 col, out float off, out uint key) {
	col = vec3(0.0);
	off = -1.0;
	key = 0u;
	vec4 e = eyes[6u * v];
	vec3 eye = eyes[6u * v + 4u].xyz;
	vec3 d = normalize((fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
	vec4 D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, pieces);
	int hit = -1;
	ZoneHit h;
	h.len = far;
	for (; near != 0u; near &= near - 1u) {
		int i = int(zt.slots[findLSB(near)]);
		if (zone_meet(z, zone_body(i >= zb.n.x, zb.body[4 * i], zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i], zt.axes[2 * i + 1],
				zb.body[4 * i + 3].x, e.yzw, tr), ZoneFoot(0.0, 0.0, 0.0, 0.0), pieces, h)) hit = i;
	}
	if (hit < 0) return;
	far = h.len;
	col = fov_body(hit, z, h, e.yzw, tr, off, key);
}
// The first rays of each listed tile, for ZONE_BODIES to see whether a body fills it
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint at = gl_GlobalInvocationID.x, listed = at / PROBES, k = at % PROBES;
	if (listed >= zt.probe[3] || at >= uint(probes.length())) return;
	uvec2 tile = zt.tiles[listed].xy;
	uint v = tile.x >> 24 & 1u;
	vec2 p;
	float rho, s, w;
	// a place past the picture's edge has a ray too
	fov_texel(vec2(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)) + 7.0 * probe_at(k), v, p, rho, s, w);
	float len = 1e9, edge = -1.0;
	vec3 col = vec3(0.0);
	uint key = 0u;
	zone_ray(v, p, tile.y, tile.x >> 25, len, col, edge, key);
	col = min(col, vec3(1.0));
	probes[at] = uvec4(packHalf2x16(col.xy), packHalf2x16(vec2(col.z, edge)), floatBitsToUint(len), key);
}
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec3 s_ray[64];      // a texel's middle ray: its angle off the eye's radial, its turn where the cylinder starts and where it leaves the zone
// The tile's texel at f (0..1 across) where one body fills it: its colour, and the way there in w, by the
// first rays, if all are on one face, on one piece of the way, no dark edge there, the two between them as the
// others say, and no other body may be before it. Else w < 0.
vec4 zone_filled(uint place, uint near, uint v, vec2 f) {
	vec4 no = vec4(-1.0);
	uint i0 = PROBES * place;
	if (i0 + PROBES > uint(probes.length())) return no;
	uint face = probes[i0].w;
	if (face == 0u || probes[i0 + 4u].w != face) return no;
	vec4 out_ = vec4(0.0), at9 = vec4(0.0), at10 = vec4(0.0);
	vec3 fx = probe_shares(f.x), fy = probe_shares(f.y);
	vec3 lo_ = probe_shares(0.25), hi_ = probe_shares(0.75);
	float far = 0.0, edge = 1e9, wide = 0.0, first = 0.0;
	for (uint k = 0u; k < 9u; k++) {
		uvec4 q = probes[i0 + k];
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
		uvec4 q = probes[i0 + k];
		vec4 c = vec4(unpackHalf2x16(q.x), unpackHalf2x16(q.y).x, uintBitsToFloat(q.z)), d = abs(c - (k == 9u ? at9 : at10));
		if (q.w != face || any(greaterThan(d.rgb, 3e-4 + 4e-3 * c.rgb)) || d.w > 2e-3 * c.w) return no;
	}
	uint hit = (face - 1u) & 0xffu;
	vec4 eye = eyes[6u * v];
	vec4 E = vec4(eyes[6u * v + 4u].x * eye.yzw, zone_eye_w(eye.x, eyes[6u * v + 4u].y));
	for (; near != 0u; near &= near - 1u) {
		uint i = zt.slots[findLSB(near)];
		if (i != hit && distance(E, zb.body[4u * i]) - zone_reach(int(i) >= zb.n.x, zb.body[4u * i + 3u].x) < far) return no;
	}
	return out_;
}

// Bodies seen one past another in a texel. Near the limit all of them can be: fewer layers there mix
// their colours in the wrong shares.
#define FOV_LAYERS 8
// They wait for their colours in the group's memory: with the light worked out amid the search the program
// needs more registers than a core has, and keeps the rest in memory a hundred times slower.
shared uvec4 s_hits[64 * FOV_LAYERS];      // the way there (m), its rays, the place on the way, and (side, half_) as half floats
shared uint s_which[64 * FOV_LAYERS];      // which body, and on what piece of the way from the 8th bit
// What the texel's rays show of the bodies near (their ranks' bits) before back: the mean colour, and the
// way to what most of them show, -1 where none meets any
vec4 fov_bodies(ZonePath z, ZoneFoot f, uint near, uint pieces, vec4 e, vec3 tr, vec4 back) {
	uint mine = gl_LocalInvocationIndex * uint(FOV_LAYERS), n = 0u;
	float far = back.a;
	// in the order the ray passes them as a rule: nothing behind those that hide all is looked for
	bool rising = z.first == 2 ? z.dl2 > 0.0 : (z.dir.x < 0.0) == (e.x < 0.0);
	while (near != 0u) {
		int rank = rising ? findLSB(near) : findMSB(near);
		near &= ~(1u << uint(rank));
		int i = int(zt.slots[rank]);
		ZoneHit h;
		h.len = far;
		if (!zone_meet(z, zone_body(i >= zb.n.x, zb.body[4 * i], zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i], zt.axes[2 * i + 1],
				zb.body[4 * i + 3].x, e.yzw, tr), f, pieces, h)) continue;
		uint at = n;
		while (at > 0u && uintBitsToFloat(s_hits[mine + at - 1u].x) > h.len) at--;
		if (at == uint(FOV_LAYERS)) continue;
		n = min(n + 1u, uint(FOV_LAYERS));
		for (uint j = n - 1u; j > at; j--) {
			s_hits[mine + j] = s_hits[mine + j - 1u];
			s_which[mine + j] = s_which[mine + j - 1u];
		}
		s_hits[mine + at] = uvec4(floatBitsToUint(h.len), h.rays, floatBitsToUint(h.s), packHalf2x16(vec2(h.side, h.half_)));
		s_which[mine + at] = uint(i) | (uint(h.on) << 8);
		uint taken = 0u;
		for (uint j = 0u; j < n; j++) {
			taken |= s_hits[mine + j].y;
			if (taken == ~0u) {
				far = uintBitsToFloat(s_hits[mine + j].x);
				n = j + 1u;
			}
		}
	}
	if (n == 0u) return vec4(back.rgb, -1.0);
	vec3 col = vec3(0.0);
	uint left = ~0u;
	float len = back.a;
	for (uint j = 0u; j < n; j++) {
		uvec4 a = s_hits[mine + j];
		uint which = s_which[mine + j], rest = left & ~a.y, key;
		vec2 beside = unpackHalf2x16(a.w);
		float off;
		vec3 c = fov_body(int(which & 0xffu), z, ZoneHit(uintBitsToFloat(a.x), int(which >> 8), uintBitsToFloat(a.z), beside.x, a.y, beside.y), e.yzw, tr, off, key);
		if (!geo_finite(c.r + c.g + c.b)) continue;
		col += float(bitCount(left ^ rest)) / 32.0 * min(c, vec3(1.0));
		// the way to what most of the texel shows
		if (bitCount(left) > 16 && bitCount(rest) <= 16) len = uintBitsToFloat(a.x);
		left = rest;
	}
	return vec4(col + float(bitCount(left)) / 32.0 * back.rgb, len);
}
void main() {
#ifdef ZONE_CYLINDER
	const uint list = 0u;
#else
	const uint list = 1u;
#endif
	uint listed = gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x;
	if (listed >= zt.groups[4u * list + 3u]) return;
	uint place = list == 0u ? zt.tiles[listed].z : zt.tiles[listed].w;
	uvec2 tile = zt.tiles[place].xy;
	uvec3 id = uvec3(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu) + gl_LocalInvocationID.xy, tile.x >> 24 & 1u);
	uint v = id.z, me = gl_LocalInvocationIndex, pieces = tile.x >> 25;
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k) && fovp.pic.w < 0.5;
	vec4 back = used ? imageLoad(out_img, ivec3(id)) : vec4(0.0);
	vec4 filled = zone_filled(place, tile.y, v, vec2(gl_LocalInvocationID.xy) / 7.0);
	if (filled.w >= 0.0) {
		if (used && filled.w < back.a) imageStore(out_img, ivec3(id), fov_pixel(fov_shown(filled.rgb, s), filled.w));
		return;
	}
	vec4 e = eyes[6u * v];
	vec3 eye = eyes[6u * v + 4u].xyz;
	vec3 d = normalize((fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
	vec4 D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, pieces | (pieces & 8u) << 1);     // (how the rays spread past the throat: at its end)
	// how far the texel's rays spread, from its neighbours' middle ones
	s_ray[me] = vec3(geo_atan2(sa, ca), z.at2.x, z.at4.x);
	barrier();
	vec3 r0 = s_ray[me], rx = s_ray[me ^ 1u], ry = s_ray[me ^ 8u];
	// (a square spreads as widely whichever way it is seen: by the root of the squares)
	rx -= r0;
	ry -= r0;
	ZoneFoot f = zone_foot(z, 0.5 * length(vec2(rx.x, ry.x)), vec2(length(vec2(rx.y, ry.y)), length(vec2(rx.z, ry.z))));
	if (!used) return;
	// Next to the rays that wind round the throat for ever its neighbours may go the other way. They part the
	// rays that go through the throat from those that turn back: a texel with both is two
	float limit = zone_limit(e.x, eye), off = abs(limit - r0.x), whole = f.a;
	bool two = z.first != 2 && off < whole;
	vec3 col = vec3(0.0);
	float len = back.a, share = 1.0;
	bool met = false;
	for (int part = 0; part < (two ? 2 : 1); part++) {
		float at = r0.x;
		if (two) {
			float end = r0.x + (part == 0 ? -whole : whole);
			at = 0.5 * (end + limit);
			f.a = 0.5 * abs(end - limit);
			share = f.a / whole;
		}
		if (off < 2.0 * whole) z = zone_winding(e.x, eye, at, limit, f);
		vec4 seen = fov_bodies(z, f, tile.y, pieces, e, tr, back);
		col += share * seen.rgb;
		met = met || seen.a >= 0.0;
		if (seen.a >= 0.0 && share >= 0.5) len = seen.a;
	}
	if (!met) return;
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
	vec3 d = normalize((fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
	vec4 e = eyes[6u * v], D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	vec3 eye = eyes[6u * v + 4u].xyz, tr;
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
		vec4 b = floors[i + 2u * k], c = floors[i + 2u * k + 1u];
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
	vec4 c9 = floors[i + 19u], c10 = floors[i + 21u];
	vec4 fw = (highest - lowest) / 7.0;
	vec4 off = max(abs(floors[i + 18u] - a9), abs(floors[i + 20u] - a10)), oo = max(abs(c9 - o9), abs(c10 - o10));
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
	if (listed >= cut.groups[3]) return;
	uint tile = cut.tiles[listed];
	uvec3 id = uvec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + gl_LocalInvocationID.xy, tile >> 24);
#else
	uvec3 id = gl_GlobalInvocationID;
	if (gl_LocalInvocationIndex == 0u) s_cut = 0u;
#endif
	uint v = id.z;
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k);
	float r0 = fovp.warp1[v].x;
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
	vec4 e = eyes[6u * v], D;
	vec3 eye = eyes[6u * v + 4u].xyz;
	float ca, sa, b, gap, sigma;
	bool lensed = false, clear = true, hard = false;   // clear: not of the floor before the zone
	if (used) {
		d = normalize((fovp.ray[v] * vec4(clip, 1.0, 0.0)).xyz);
		D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
		// its way out of the zone, the way across from the eye's rows
		lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
		if (lensed) {
			float ale = abs(e.x);
			bool outward = ca >= 0.0;
			int xk;
			float x = geo_xt_place(ale, b, gap, sigma, eyes[6u * v + 5u].xy, xk);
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
			float ang = length(normalize((fovp.ray[v] * vec4(clip + vec2(4.0 * s / fovp.pic.x, 0.0), 1.0, 0.0)).xyz) - d);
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
