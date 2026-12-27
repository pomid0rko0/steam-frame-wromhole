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
// that may show one: ZONE_TILES lists them, each with the bodies whose ball the plane of one of its rays
// through the throat's centre can meet (a ray never leaves its plane), and ZONE_BODIES looks for those
// along each texel's own way. Over the nearest of them that is nearer than what the texel shows, the
// texel takes its colour and the way there.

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
	uint tiles[];
} cut;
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
// what ZONE_PROBE's rays met, PROBES a tile: the colour (two half floats, and one with the edges'
// measure), the way there, and which body, on what piece of the way, what face; 0 none
#define PROBES 5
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
	return zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma);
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
			vec3 o = C.xyz - eyes[6u * v + 4u].x * en;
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
// The nearest of the bodies near (bits) on the way of eye v's ray through pixel p, if nearer than far
// metres, on these pieces of the ray's way (bits): its slot, -1 none; the way there, its colour, and a cube's look_box_edge (else -1). key: which
// face of what body on what piece of the way.
int zone_seen(uint v, vec2 p, uint near, uint pieces, inout float far, out vec3 col, out float edge, out uint key) {
	col = vec3(0.0);
	edge = -1.0;
	key = 0u;
	vec4 e = eyes[6u * v];
	vec3 eye = eyes[6u * v + 4u].xyz;
	vec3 d = normalize((fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
	vec4 D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma);
	int hit = -1;
	ZoneHit h;
	h.len = far;
	for (; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		if (zone_meet(z, zone_body(i >= zb.n.x, zb.body[4 * i], zb.body[4 * i + 1], zb.body[4 * i + 2], zt.axes[2 * i], zt.axes[2 * i + 1],
				zb.body[4 * i + 3].x, e.yzw, tr), pieces, h)) hit = i;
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
// Five rays of each listed tile, its corners' and its middle's, for ZONE_BODIES to see whether a body fills it
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint at = gl_GlobalInvocationID.x, listed = at / PROBES, k = at % PROBES;
	if (listed >= zt.groups[3]) return;
	uvec2 tile = zt.tiles[listed];
	uint v = tile.x >> 24 & 1u;
	vec2 p;
	float rho, s, w;
	bool used = fov_texel(vec2(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)) + (k == 4u ? vec2(3.5) : 7.0 * vec2(k & 1u, k >> 1)), v, p, rho, s, w);
	float len = 1e9, edge = -1.0;
	vec3 col = vec3(0.0);
	uint key = 0u;
	if (used) zone_seen(v, p, tile.y, tile.x >> 25, len, col, edge, key);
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
	vec2 along = p - fovp.warp0[v].xy;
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
// corners' rays, if they and the middle's are as one: on one face, on one piece of the way, no dark edge
// there, the middle what the corners make it, and no other body may be before it. Else w < 0.
vec4 zone_filled(uint listed, uint near, uint v, vec2 f) {
	uvec4 a = probes[PROBES * listed];
	uvec4 m = probes[PROBES * listed + 4u];
	vec4 no = vec4(-1.0);
	if (a.w == 0u || m.w != a.w) return no;
	vec4 c[4];
	vec4 e;
	float far = 0.0;
	for (uint k = 0u; k < 4u; k++) {
		uvec4 q = probes[PROBES * listed + k];
		if (q.w != a.w) return no;
		vec2 be = unpackHalf2x16(q.y);
		c[k] = vec4(unpackHalf2x16(q.x), be.x, uintBitsToFloat(q.z));
		e[k] = be.y;
		far = max(far, c[k].w);
	}
	if (e.x >= 0.0 && min(min(e.x, e.y), min(e.z, e.w)) < 0.05 + (abs(e.y - e.x) + abs(e.z - e.x)) / 7.0) return no;
	vec4 mean = 0.25 * (c[0] + c[1] + c[2] + c[3]);
	vec3 mid = vec3(unpackHalf2x16(m.x), unpackHalf2x16(m.y).x);
	if (any(greaterThan(abs(mid - mean.xyz), 3e-4 + 4e-3 * mid)) || abs(uintBitsToFloat(m.z) - mean.w) > 2e-3 * mean.w) return no;
	uint hit = (a.w - 1u) & 0xffu;
	vec4 eye = eyes[6u * v];
	vec4 E = vec4(eyes[6u * v + 4u].x * eye.yzw, zone_eye_w(eye.x, eyes[6u * v + 4u].y));
	for (; near != 0u; near &= near - 1u) {
		uint i = uint(findLSB(near));
		if (i != hit && distance(E, zb.body[4u * i]) - zone_reach(int(i) >= zb.n.x, zb.body[4u * i + 3u].x) < far) return no;
	}
	return mix(mix(c[0], c[1], f.x), mix(c[2], c[3], f.x), f.y);
}

// A ray a texel
void main() {
	uint listed = gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x;
	if (listed >= zt.groups[3]) return;
	uvec2 tile = zt.tiles[listed];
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
	vec3 ray = (fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz;
	float dist = length(ray);
	float chi = geo_acos(clamp(dot(ray, vec3(eyes[6u * v + 1u].x, eyes[6u * v + 2u].x, eyes[6u * v + 3u].x)) / dist, -1.0, 1.0));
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
		float size = s * length(fovp.ray[v][0].xyz) * 2.0 / (fovp.pic.x * dist);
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
