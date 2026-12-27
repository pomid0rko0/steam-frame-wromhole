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
// each eye: (el, en), ex, ey, ez, (r, the root of u, r - rho0), (its rows' ends)
#ifdef EYES
layout(set = 0, binding = 3, std430) buffer Eyes {
	vec4 eyes[12];
};
#else
layout(set = 0, binding = 3, std140) uniform Eyes {
	vec4 eyes[12];
};
#endif
#if defined(ZONE_BODIES) || defined(ZONE_FILL)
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
#define PROBE_TILES 5u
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
// The same bodies in the order they stand in along the throat (by w), as a ray passes them, seven vec4 each: C, E1,
// E2, E3, the normal N, (size, colour), (zone_reach); and a bit each if it is a cube.
#ifdef EYES
layout(set = 0, binding = 12, std430) buffer ZoneOrder {
#else
layout(set = 0, binding = 12, std140) uniform ZoneOrder {
#endif
	vec4 bodies[7 * BODY_SLOTS];
	uint cubes;
} zo;
// The tiles that may show them, in four lists by the program they take, each with its dispatch and count as
// CutTiles'. The shorter a program, the more rays a core has at once: 0, the bodies are met on the cylinder alone;
// 1, on the fillets or straight too; 2, next to the rays that wind for ever (ZONE_LIMIT); 3, a body as wide as the
// throat's bends, found by steps (without ZONE_FAST). Lists 0 and 1 go up from the start of the first and of the second
// eighth, 2 and 3 down from its end. The third is ZONE_PROBE's list (its dispatch and count after the four), and the rest
// ZONE_FILL's (after that), five a tile; past the eight, for ZONE_TILES, the bodies ZONE_BLOCKS leaves it, a uvec4 a block. A tile as CutTiles', then the bodies its rays may meet on each piece of their ways, by their
// places in that order, 16 bits a piece from the straight way in.
layout(set = 0, binding = 9, std430) buffer ZoneTiles {
	uint groups[24];
	uvec4 tiles[];
} zt;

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

// Memory is what these passes cost on the headset: a wave of 64 rays waits for a vec4 of a buffer each as long
// as for a hundred instructions. Constant places of a uniform buffer are at hand before the shader starts, so
// of an eye's numbers there the eye's are chosen, not loaded, and a body's are taken by its number.
#define EYE_OF(a, v) ((v) == 0u ? a[0] : a[1])
#define EYE(k, v) ((v) == 0u ? eyes[k] : eyes[6 + k])
// And what the whole workgroup reads at one place, one of the wave's rays reads for the others.
#define SAME(T, name, what) T name = T(0); if (subgroupElect()) name = what; name = subgroupBroadcastFirst(name)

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

vec3 fov_ray(vec2 clip, uint v) {
	return EYE_OF(fovp.ray, v)[0].xyz * clip.x + EYE_OF(fovp.ray, v)[1].xyz * clip.y + EYE_OF(fovp.ray, v)[2].xyz;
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

// both eyes' tiles: an eighth of the lists; and where the bodies block xy of eye v may show wait for ZONE_TILES
uint zone_places() {
	uvec2 n = (uvec2(fovp.warp1[0].zw) + 7u) / 8u;
	return 2u * n.x * n.y;
}
uint zone_block(uvec2 xy, uint v) { return 8u * zone_places() + 2u * ((uint(fovp.warp1[0].z) + 31u) / 32u * xy.y + xy.x) + v; }

#if defined(ZONE_TILES) || defined(ZONE_PROBE)
void fov_list(uvec4 tile, bool wide, bool winds) {
	if ((tile.y | tile.z | tile.w) == 0u) return;
	uint half_ = zone_places();
	uint list = wide ? 3u : winds ? 2u : ((tile.y | (tile.z >> 16) | tile.w) == 0u ? 0u : 1u);
	uint n = atomicAdd(zt.groups[4u * list + 3u], 1u);
	if (n % LIST_ROW == 0u) atomicAdd(zt.groups[4u * list + 1u], 1u);
	zt.tiles[(list & 1u) * half_ + (list < 2u ? n : half_ - 1u - n)] = tile;
}
#endif

#ifdef EYES
layout(local_size_x = BODY_SLOTS, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_GlobalInvocationID.x;
	if (int(v) < zb.n.x + zb.n.y) {
		uint rank = 0u;
		for (uint i = 0u; int(i) < zb.n.x + zb.n.y; i++) {
			float w = zb.body[4u * i].w, own = zb.body[4u * v].w;
			if (w < own || (w == own && i < v)) rank++;
		}
		vec4 N = geo_normal(zb.body[4u * v]);
		for (uint k = 0u; k < 3u; k++) zo.bodies[7u * rank + k] = zb.body[4u * v + k];
		zo.bodies[7u * rank + 3u] = -geo_cross4(zb.body[4u * v + 1u], zb.body[4u * v + 2u], N);
		zo.bodies[7u * rank + 4u] = N;
		zo.bodies[7u * rank + 5u] = zb.body[4u * v + 3u];
		zo.bodies[7u * rank + 6u] = vec4(zone_reach(int(v) >= zb.n.x, zb.body[4u * v + 3u].x));
		if (int(v) >= zb.n.x) atomicOr(zo.cubes, 1u << rank);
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
	vec3 eye = EYE(4, v).xyz;
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(abs(EYE(0, v).x), eye, (row & 1) == 0, EYE(5, v).xy, k));
}
#elif defined(ZONE_TILES)
// An invocation a tile of eye z's. ZONE_BLOCKS goes before it with blocks of 32 x 32 texels: the bodies none of a
// block's rays can meet are not asked about for its tiles.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
#ifdef ZONE_BLOCKS
const uint FOV_TILE = 32u;
const float FOV_BENT = 0.1;         // of its half diagonal: how far the warp may bend a side out of the way between its corners
const float FOV_WIDER = 1.1;       // a body's reach: its window (zone_leg_window) may be wider between a block's end rays than at both
#else
const uint FOV_TILE = 8u;
const float FOV_BENT = 0.02;
const float FOV_WIDER = 1.0;
#endif
// the ray at t (texels, between them too: a tile's corners); within: how far inside the picture's four sides the
// farthest of the points asked for is (its side may cross a tile whose corners are all outside)
vec3 fov_tile_ray(vec2 t, uint v, inout vec4 within) {
	vec4 w0 = EYE_OF(fovp.warp0, v), w1 = EYE_OF(fovp.warp1, v);
	vec2 q = t - w0.zw;
	float rho = length(q);
	float tt = w1.y * max(rho - w1.x, 0.0);
	float k = rho > w1.x ? (w1.x + sinh(tt) / w1.y) / rho : 1.0;
	float s = cosh(tt);
	vec2 p = w0.xy + k * q;
	within = max(within, vec4(p, fovp.pic.xy - p) + 2.0 * s);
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
	uvec2 nt = (uvec2(EYE_OF(fovp.warp1, v).zw) + FOV_TILE - 1u) / FOV_TILE;
	uint t = gl_GlobalInvocationID.x;
	if (t >= nt.x * nt.y) return;
	uvec2 xy = uvec2(t % nt.x, t / nt.x);
	vec2 o = vec2(FOV_TILE * xy);
#ifdef ZONE_BLOCKS
	uint block = zone_block(xy, v), asked = (1u << uint(zb.n.x + zb.n.y)) - 1u;
	zt.tiles[block] = uvec4(0u);
#else
	uint asked = zt.tiles[zone_block(xy / 4u, v)].x;
	if (asked == 0u) return;
#endif
	// how far off the eye's radial direction the tile's rays are, and at what azimuths round it: its corners',
	// and by the bend of a side past the foot of the perpendicular on it more
	vec4 within = vec4(-1.0);
	float ca = 1.0, lo = GEO_PI, hi = 0.0, rad = 0.0;
	vec3 en = EYE(0, v).yzw, mid = vec3(0.0), aside = vec3(0.0), T = vec3(0.0);
	for (int k = 4; k >= 0; k--) {
		vec3 d = fov_tile_ray(o + float(FOV_TILE) * (k == 4 ? vec2(0.5) : vec2(k & 1, k >> 1)), v, within);
		vec3 across = d.x * EYE(1, v).yzw + d.y * EYE(2, v).yzw + d.z * EYE(3, v).yzw;
		float out_ = (d.x * EYE(1, v).x + d.y * EYE(2, v).x + d.z * EYE(3, v).x) * (EYE(0, v).x < 0.0 ? -1.0 : 1.0), sa = length(across);
		float chi = geo_atan2(sa, out_);
		lo = min(lo, chi);
		hi = max(hi, chi);
		if (k == 4) {
			mid = d;
			T = across;
			ca = out_;
			aside = sa > 1e-6 ? across / sa : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
		} else rad = max(rad, length(cross(mid, d)));
	}
	if (any(lessThanEqual(within, vec4(0.0)))) return;
	rad = (1.0 + FOV_BENT) * geo_asin(min(rad, 1.0)) + 1e-5;
	float sr = sin(rad), sa = length(T), dphi = sr < sa ? asin(sr / sa) : GEO_PI;
	lo = dphi == GEO_PI ? 0.0 : max(lo - 0.5 * rad * rad / max(lo, rad) - 0.5 * FOV_BENT * rad, 0.0);
	hi = min(hi + 0.5 * rad * rad / max(GEO_PI - hi, rad) + 0.5 * FOV_BENT * rad, GEO_PI);
	if (sr >= sa && ca < 0.0) {
		lo = GEO_PI - 2.0 * rad;
		hi = GEO_PI;
	}
	float limit = zone_limit(EYE(0, v).x, EYE(4, v).xyz);
	// the tile's middle ray in R^4: outward along the throat at the eye is away from the axis and along w
	float sd = EYE(0, v).x < 0.0 ? -1.0 : 1.0;
	vec4 E = vec4(EYE(4, v).x * en, zone_eye_w(EYE(0, v).x, EYE(4, v).y));
	vec4 D = vec4(ca * clamp((abs(E.w) - g_prof.z) / g_prof.y + geo_sin(g_prof2.w), 0.0, 1.0) * en + T, ca * sd * clamp((g_prof2.x - EYE(4, v).x) / g_prof.y, 0.0, 1.0));
	uint near[5] = uint[5](0u, 0u, 0u, 0u, 0u);
	// covered: one body may be all a tile shows, or not in it at all (a guess: ZONE_PROBE sees)
	bool covered = false, wide = false, winds = limit > lo - 0.3 * rad && limit < hi + 0.3 * rad;
	// how far a ray turns only grows or only falls between those with the largest impact and those that wind for ever
	float cut0 = min(limit, 0.5 * GEO_PI), cut1 = max(limit, 0.5 * GEO_PI);
	for (int part = 0; part < 3; part++) {
		float from = max(lo, part == 0 ? 0.0 : (part == 1 ? cut0 : cut1) + 1e-6), to = min(hi, part == 0 ? cut0 - 1e-6 : (part == 1 ? cut1 - 1e-6 : GEO_PI));
		if (from > to) continue;
		ZonePath z0 = fov_way(v, from, aside), z1 = fov_way(v, to, aside);
		// (body by body for all the group's tiles, as ZONE_PROBE)
		for (uint all_ = subgroupOr(asked); all_ != 0u; all_ &= all_ - 1u) {
			uint rank = uint(findLSB(all_));
			if ((asked >> rank & 1u) == 0u) continue;
			vec4 C = zo.bodies[7u * rank];
			float along = dot(C.xyz, en);
			vec3 off = C.xyz - along * en;
			float side = length(off), reach = FOV_WIDER * zo.bodies[7u * rank + 6u].x;
			// a ray's plane cuts the ball round the body in a circle, the smaller the farther its centre is off the plane
			// (at least as far as off the nearest of the tile's planes)
			float out_ = dot(off, aside), beside = dphi < 0.5 * GEO_PI ? max(length(off - out_ * aside) - side * sr / sa, 0.0) : 0.0;
			if (beside > reach) continue;
			float circle = 1.01 * sqrt(reach * reach - beside * beside);
			float az = geo_acos(clamp(out_ / max(side, GEO_TINY20), -1.0, 1.0));
			// the centre's turn in the tile's planes
			float c0 = cos(max(az - dphi, 0.0)), c1 = cos(min(az + dphi, GEO_PI));
			vec2 psi = vec2(geo_atan2(side * c1, along), geo_atan2(side * c0, along));
			if (along < 0.0) psi = vec2(psi.y, psi.x < psi.y ? psi.x + ZONE_PI2 : psi.x);
			float inner = 1.2 * zo.bodies[7u * rank + 5u].x;
			// The eye is outside a body nearer than the space bends, and all the rays start away from it: how far
			// they are from its centre only grows then, and to meet it they must first go round the throat
			vec4 to_ = C - E;
			float apart = length(to_);
			bool gone = apart > reach && apart < min(g_prof.y, g_prof2.z) && dot(to_, D) < -sr * apart;
			uint may = zone_may(z0, z1, sqrt(max(dot(C.xyz, C.xyz) - beside * beside, 0.0)), C.w, circle, inner, psi, gone);
			bool covers = zone_covers;
			// before the zone the rays are straight
			if (z0.first == 0 || z0.first == 4) {
				vec3 o = C.xyz - EYE(4, v).x * en;
				vec3 d = ca * en + T;
				float far = length(o), aside_ = geo_acos(clamp(dot(o, d) / (far * length(d)), -1.0, 1.0));
				if (abs(z0.side * zone_h() - C.w) <= reach && (far <= reach || aside_ <= asin(reach / far) + rad)) may |= 1u << z0.first;
				covers = covers || 2.0 * rad * far < inner;
			}
			if (may == 0u) continue;
			covered = covered || covers;
#ifdef ZONE_BLOCKS
			zt.tiles[block].x |= 1u << rank;
			continue;
#endif
			for (int k = 0; k < 5; k++) near[k] |= (may >> k & 1u) << rank;
			wide = wide || !zone_small(reach, 2.0 * geo_asin(min(reach / sqrt(4.0 * g_prof2.z * length(C.xyz)), 1.0)));
			if ((may & 10u) != 0u && !winds) {
				vec2 a = zone_within(z0, length(C.xyz), abs(C.w), reach), b = zone_within(z1, length(C.xyz), abs(C.w), reach);
				winds = max(a.y - a.x, b.y - b.x) > ZONE_LINGER;
			}
		}
	}
#ifdef ZONE_BLOCKS
	return;
#endif
	uvec4 tile = uvec4(xy.x | (xy.y << 12) | (v << 24), near[0] | (near[1] << 16), near[2] | (near[3] << 16), near[4]);
	if (wide || winds || !covered) fov_list(tile, wide, winds);
	else if ((tile.y | tile.z | tile.w) != 0u) {
		uint n = atomicAdd(zt.groups[19], 1u);
		if (n % PROBE_TILES == 0u) atomicAdd(zt.groups[16], 1u);
		zt.tiles[2u * (zone_places()) + n] = tile;
	}
}
#elif defined(ZONE_BODIES) || defined(ZONE_PROBE) || defined(ZONE_FILL)
#ifndef ZONE_FILL
// A body's colour at a hit, lit as the meshes are (body.gdshaderinc), a cube's dark edges as wide as the
// texel's rays are apart there.
// off: how far from those (look_box_edge; -1 of a ball); face: which of a cube's.
vec3 fov_body(ZoneHit h, vec3 en, vec3 t, bool cube, vec4 C, mat3x4 E, float size, vec3 albedo, out float off, out uint face) {
	off = -1.0;
	face = 0u;
	vec4 P, N, arrive, across;
	float l;
	zone_at(h, en, t, P, N, arrive, across, l);
	vec4 n = P - C;
	float edge = 1.0;
	if (cube) {
		vec3 box = (n * E) / size, a = abs(box);
		int f = a.x >= a.y && a.x >= a.z ? 0 : (a.y >= a.z ? 1 : 2);
		off = look_box_edge(box);
		face = uint(f) + (box[f] < 0.0 ? 4u : 0u);
		n = (box[f] < 0.0 ? -1.0 : 1.0) * E[f];
		// how the place on the face moves from one of the rays to the next
		vec3 go = arrive * E, by = across * E;
		vec3 d = abs(by - go * (by[f] / (abs(go[f]) > 1e-3 ? go[f] : 1e-3)));
		d[f] = 0.0;
		float fw = 2.0 * h.half_ / size * max(d.x, max(d.y, d.z));
		edge = mix(0.45, 1.0, clamp((off - 0.04) / max(fw, 1e-5) + 0.5, 0.0, 1.0));
	}
	// the angles between the surface, the sun and the zenith in the space: each less its part along the space's
	// normal N (the light's way has none)
	vec4 sun = look_sun4(l);
	float nn = dot(n, N), sn = dot(sun, N), k = inversesqrt(max(dot(n, n) - nn * nn, 1e-12));
	return edge * look_body(albedo, k * (dot(n, sun) - nn * sn) * inversesqrt(max(dot(sun, sun) - sn * sn, 1e-12)),
			k * (n.z - nn * N.z) * inversesqrt(max(1.0 - N.z * N.z, 1e-12)), -k * dot(n, arrive), l);
}

// the pieces (bits) a tile's rays may meet the body at place rank on
uint fov_may(uvec4 tile, uint rank) {
	return (tile.y >> rank & 1u) | (tile.y >> (rank + 16u) & 1u) << 1 | (tile.z >> rank & 1u) << 2 | (tile.z >> (rank + 16u) & 1u) << 3 | (tile.w >> rank & 1u) << 4;
}
#endif

#ifdef ZONE_PROBE
// The first rays of the tiles one of the two short programs would take, PROBE_TILES tiles a group: which of the
// tile's bodies come near it at all, and whether one of them is all there is to see
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec3 s_ray[PROBES * PROBE_TILES];   // as ZONE_BODIES'
shared vec4 s_seen[PROBES * PROBE_TILES];  // the colour each ray meets and the way there
shared vec2 s_edge[PROBES * PROBE_TILES];  // how far it is from a cube's dark edges (look_box_edge; -1 of a ball), and 1 if all of the texel's rays meet that body
shared uint s_key[PROBES * PROBE_TILES];   // which body's place, on what piece of the way from the 4th bit, what face from the 7th; 0 none
shared uint s_near[PROBES * PROBE_TILES];  // the bodies that come near its ray, and in the upper half those of them that may be before what it meets
void main() {
	uint i = gl_LocalInvocationIndex, k = i % PROBES, i0 = i - k, half_ = zone_places(), at = PROBE_TILES * gl_WorkGroupID.x + i / PROBES;
	bool on = i < PROBES * PROBE_TILES && at < zt.groups[19];
	uvec4 tile = on ? zt.tiles[2u * half_ + at] : uvec4(0u);
	uint v = tile.x >> 24 & 1u;
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz, tr;
	vec2 p;
	float rho, s, w, ca, sa, b, gap, sigma;
	// (a place past the picture's edge has a ray too)
	fov_texel(vec2(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)) + 7.0 * probe_at(k), v, p, rho, s, w);
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v), ca, sa, tr, b, gap, sigma);
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
	if (i < PROBES * PROBE_TILES) s_ray[i] = vec3(geo_atan2(sa, ca), z.at2.x, z.at4.x);
	barrier();
	if (i < PROBES * PROBE_TILES) {
		s_key[i] = s_near[i] = 0u;
		uint near = (tile.y | (tile.y >> 16) | tile.z | (tile.z >> 16) | tile.w) & 0xffffu, c = k < 9u ? k % 3u : 1u, r = k < 9u ? k / 3u : 1u;
		if (on && near != 0u) {
			// how far a texel's rays spread, from the other first rays
			vec3 mid = s_ray[i0 + 3u * r + 1u], up = s_ray[i0 + 3u + c];
			vec3 rx = max(abs(mid - s_ray[i0 + 3u * r]), abs(s_ray[i0 + 3u * r + 2u] - mid)) / 3.5, ry = max(abs(up - s_ray[i0 + c]), abs(s_ray[i0 + 6u + c] - up)) / 3.5;
			ZoneFoot f = zone_foot(z, 0.5 * length(vec2(rx.x, ry.x)), vec2(length(vec2(rx.y, ry.y)), length(vec2(rx.z, ry.z))));
			ZoneHit h;
			h.len = 1e9;
			uint hit = 16u;
			// (body by body for all the group's tiles, the same one for each ray at once: its numbers are then in the
			// registers they share)
			bool rising = subgroupBroadcastFirst(z.first == 2 ? z.dl2 > 0.0 : (z.dir.x < 0.0) == (e.x < 0.0));
			uint all_ = subgroupOr(near);
			while (all_ != 0u) {
				uint rank = uint(rising ? findLSB(all_) : findMSB(all_));
				all_ &= ~(1u << rank);
				if ((near >> rank & 1u) == 0u) continue;
				zone_close = 0;
				if (zone_meet(z, zone_body((zo.cubes >> rank & 1u) != 0u, zo.bodies[7u * rank], zo.bodies[7u * rank + 1u], zo.bodies[7u * rank + 2u], zo.bodies[7u * rank + 3u],
						zo.bodies[7u * rank + 4u], zo.bodies[7u * rank + 5u].x, zo.bodies[7u * rank + 6u].x, e.yzw, tr), f, fov_may(tile, rank), h)) hit = rank;
				s_near[i] |= (zone_close > 0 ? 1u << rank : 0u) | (zone_close > 1 ? 0x10000u << rank : 0u);
			}
			if (hit < 16u) {
				vec4 look = zo.bodies[7u * hit + 5u];
				float edge;
				uint face;
				vec3 col = fov_body(h, e.yzw, tr, (zo.cubes >> hit & 1u) != 0u, zo.bodies[7u * hit], mat3x4(zo.bodies[7u * hit + 1u], zo.bodies[7u * hit + 2u], zo.bodies[7u * hit + 3u]), look.x, look.yzw, edge, face);
				s_seen[i] = vec4(min(col, vec3(1.0)), h.len);
				s_edge[i] = vec2(edge, h.rays == ~0u);
				s_key[i] = 1u + hit + (uint(h.on) << 5) + (face << 8);
			}
		}
	}
	barrier();
	if (!on || k != 0u) return;
	// all on one face, no dark edge there, and the two between the nine as those say
	uint key = s_key[i0], near = 0u;
	vec4 at9 = vec4(0.0), at10 = vec4(0.0);
	vec3 lo = probe_shares(0.25), hi = probe_shares(0.75);
	float far = 0.0, edge = 1e9, wide = 0.0, first = s_edge[i0].x;
	bool smooth_ = key != 0u, hidden = smooth_;
	for (uint j = 0u; j < PROBES; j++) {
		vec4 c = s_seen[i0 + j];
		uint other = s_key[i0 + j];
		smooth_ = smooth_ && other == key;
		hidden = hidden && other != 0u && ((other - 1u) & 31u) == ((key - 1u) & 31u) && s_edge[i0 + j].y > 0.5;
		near |= s_near[i0 + j];
		if (j > 8u) continue;
		at9 += lo[j % 3u] * hi[j / 3u] * c;
		at10 += hi[j % 3u] * lo[j / 3u] * c;
		edge = min(edge, s_edge[i0 + j].x);
		wide = max(wide, abs(s_edge[i0 + j].x - first));
		far = max(far, c.w);
	}
	if (hidden) {
		// (nothing behind the body that covers the whole tile is looked for)
		uint own = (key - 1u) & 31u;
		near = (near >> 16) & ~(1u << own);
		vec4 E = vec4(eye.x * e.yzw, zone_eye_w(e.x, eye.y));
		for (uint rest = near; rest != 0u; rest &= rest - 1u) {
			uint rank = uint(findLSB(rest));
			if (distance(E, zo.bodies[7u * rank]) - zo.bodies[7u * rank + 6u].x > far) near &= ~(1u << rank);
		}
		near |= 1u << own;
		vec4 c9 = s_seen[i0 + 9u], c10 = s_seen[i0 + 10u], off = max(abs(c9 - at9), abs(c10 - at10)), least = min(c9, c10);
		if (smooth_ && near == 1u << own && (first < 0.0 || edge > 0.05 + wide / 7.0) && all(lessThanEqual(off.rgb, 3e-4 + 4e-3 * least.rgb)) && off.w <= 2e-3 * least.w) {
			uint n = atomicAdd(zt.groups[23], 1u), row = 3u * half_ + 5u * n;
			if (n % LIST_ROW == 0u) atomicAdd(zt.groups[21], 1u);
			#define FILL(j) uvec2(packHalf2x16(s_seen[i0 + j].rg), packHalf2x16(s_seen[i0 + j].ba))
			for (uint j = 0u; j < 4u; j++) zt.tiles[row + j] = uvec4(FILL(2u * j), FILL(2u * j + 1u));
			zt.tiles[row + 4u] = uvec4(FILL(8u), tile.x, 0u);
			return;
		}
	}
	near = (near & 0xffffu) * 0x10001u;
	fov_list(uvec4(tile.x, tile.yz & near, tile.w & near), false, false);
}
#elif defined(ZONE_FILL)
// The tiles one body fills: each texel's colour and the way there by the parabola through ZONE_PROBE's nine
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint n = gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x, row = 3u * (zone_places()) + 5u * n, all_ = 0u;
	uvec4 r[5] = uvec4[5](uvec4(0u), uvec4(0u), uvec4(0u), uvec4(0u), uvec4(0u));
	if (subgroupElect()) {
		all_ = zt.groups[23];
		for (uint j = 0u; j < 5u; j++) r[j] = zt.tiles[row + j];
	}
	if (n >= subgroupBroadcastFirst(all_)) return;
	for (uint j = 0u; j < 5u; j++) r[j] = subgroupBroadcastFirst(r[j]);
	uint tile = r[4].z, v = tile >> 24;
	uvec3 id = uvec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + gl_LocalInvocationID.xy, v);
	vec2 p;
	float rho, s, k;
	if (!fov_texel(vec2(id.xy), v, p, rho, s, k) || fovp.pic.w > 0.5) return;
	vec3 fx = probe_shares(float(gl_LocalInvocationID.x) / 7.0), fy = probe_shares(float(gl_LocalInvocationID.y) / 7.0);
	vec4 c = vec4(0.0);
	for (uint j = 0u; j < 9u; j++) {
		uvec2 q = j % 2u == 0u ? r[j / 2u].xy : r[j / 2u].zw;
		c += fx[j % 3u] * fy[j / 3u] * vec4(unpackHalf2x16(q.x), unpackHalf2x16(q.y));
	}
	if (c.a < imageLoad(out_img, ivec3(id)).a) imageStore(out_img, ivec3(id), fov_pixel(fov_shown(max(c.rgb, vec3(0.0)), s), c.a));
}
#else
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#if !defined(ZONE_FAST) || defined(ZONE_LIMIT)
shared vec4 s_part[128];    // (the texel's middle ray's angle, half its rays' spread), then its colour so far and the way there
#endif
shared vec3 s_ray[64];      // a texel's middle ray: its angle off the eye's radial, its turn where the cylinder starts and where it leaves the zone
// Bodies seen one past another in a texel: past so many the farthest takes the rays of all the rest. Twice as many
// took the headset half as long again: the more of its memory a tile takes, the fewer tiles a core has at once.
#define FOV_LAYERS 4
// The way there (m), in its last eight bits the body's place, 16 times the piece of the way and 128 if outward
// (zone_outward); its rays; the point from the body's centre in the ray's plane and half the rays' spread there (half
// floats). The light is worked out after the search: amid it, it would take registers of every ray looked for.
shared uvec4 s_hits[64 * FOV_LAYERS];
// What the texel's rays show of the tile's bodies before back: the mean colour, and the way to what most of
// them show, -1 where none meets any
ivec3 fov_id(uvec4 tile) { return ivec3(8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu) + gl_LocalInvocationID.xy, tile.x >> 24); }
vec4 fov_bodies(ZonePath z, ZoneFoot f, uvec4 tile, vec4 e, vec3 tr) {
	uint mine = gl_LocalInvocationIndex * uint(FOV_LAYERS), n = 0u;
	float far = imageLoad(out_img, fov_id(tile)).a;
	uint near = (tile.y | (tile.y >> 16) | tile.z | (tile.z >> 16) | tile.w) & 0xffffu;
	// in the order the rays pass them as a rule: nothing behind those that hide all is looked for
	bool rising = subgroupBroadcastFirst(z.first == 2 ? z.dl2 > 0.0 : (z.dir.x < 0.0) == (e.x < 0.0));
	while (near != 0u) {
		uint rank = uint(rising ? findLSB(near) : findMSB(near));
		near &= ~(1u << rank);
		ZoneBody q = zone_body((zo.cubes >> rank & 1u) != 0u, zo.bodies[7u * rank], zo.bodies[7u * rank + 1u], zo.bodies[7u * rank + 2u], zo.bodies[7u * rank + 3u],
				zo.bodies[7u * rank + 4u], zo.bodies[7u * rank + 5u].x, zo.bodies[7u * rank + 6u].x, e.yzw, tr);
		ZoneHit h;
		h.len = far;
		if (!zone_meet(z, q, f, fov_may(tile, rank), h)) continue;
		vec3 o = h.p - q.c;
		if (!geo_finite(o.x + o.y + o.z)) continue;
		uvec4 hit = uvec4((floatBitsToUint(h.len) & ~0xffu) | rank | (uint(h.on) << 4) | (zone_outward(h) ? 128u : 0u), h.rays, packHalf2x16(o.xy), packHalf2x16(vec2(o.z, h.half_)));
		for (uint j = 0u; j < n; j++) {
			uvec4 other = s_hits[mine + j];
			if (other.x > hit.x) {
				s_hits[mine + j] = hit;
				hit = other;
			}
		}
		if (n < uint(FOV_LAYERS)) s_hits[mine + n++] = hit;
		else s_hits[mine + n - 1u].y |= hit.y;
		uint taken = 0u;
		for (uint j = 0u; j < n; j++) {
			taken |= s_hits[mine + j].y;
			if (taken == ~0u) {
				far = uintBitsToFloat(s_hits[mine + j].x);
				n = j + 1u;
			}
		}
	}
	// (read again: kept, it would take registers through all of the search)
	vec4 back = imageLoad(out_img, fov_id(tile));
	if (n == 0u) return vec4(back.rgb, -1.0);
	vec3 col = vec3(0.0);
	uint left = ~0u;
	float len = back.a, b = z.g.b;
	for (uint j = 0u; j < n; j++) {
		uvec4 a = s_hits[mine + j];
		uint rest = left & ~a.y, rank = a.x & 15u;
		if (rest == left) continue;
		vec4 C = zo.bodies[7u * rank], look = zo.bodies[7u * rank + 5u];
		vec2 o = unpackHalf2x16(a.w);
		ZoneHit h;
		h.on = int(a.x >> 4 & 7u);
		h.half_ = o.y;
		h.p = vec3(dot(C.xyz, e.yzw), dot(C.xyz, tr), C.w) + vec3(unpackHalf2x16(a.z), o.x);
		zone_ways(b, (a.x & 128u) != 0u, h);
		float off;
		uint face;
		vec3 own = fov_body(h, e.yzw, tr, (zo.cubes >> rank & 1u) != 0u, C, mat3x4(zo.bodies[7u * rank + 1u], zo.bodies[7u * rank + 2u], zo.bodies[7u * rank + 3u]), look.x, look.yzw, off, face);
		col += float(bitCount(left ^ rest)) / 32.0 * min(own, vec3(1.0));
		// the way to what most of the texel shows
		if (bitCount(left) > 16 && bitCount(rest) <= 16) len = uintBitsToFloat(a.x);
		left = rest;
	}
	return vec4(col + float(bitCount(left)) / 32.0 * back.rgb, len);
}
void main() {
	uint row = gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x, half_ = zone_places();
#ifdef ZONE_CYLINDER
	const uint list = 0u;
#elif defined(ZONE_LIMIT)
	const uint list = 2u;
#elif defined(ZONE_FAST)
	const uint list = 1u;
#else
	const uint list = 3u;
#endif
	uint all_ = 0u;
	uvec4 tile = uvec4(0u);
	if (subgroupElect()) {
		all_ = zt.groups[4u * list + 3u];
		tile = zt.tiles[(list & 1u) * half_ + (list < 2u ? row : half_ - 1u - row)];
	}
	if (row >= subgroupBroadcastFirst(all_)) return;
	tile = subgroupBroadcastFirst(tile);
	ivec3 id = fov_id(tile);
	uint v = uint(id.z), me = gl_LocalInvocationIndex;
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k) && fovp.pic.w < 0.5;
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz;
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	vec4 D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	float ca, sa, b, gap, sigma;
	vec3 tr;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma);
	// (how the rays spread past the throat: at its end)
	uint pieces = (tile.y >> 16 != 0u ? 2u : 0u) | ((tile.z & 0xffffu) != 0u ? 4u : 0u) | (tile.z >> 16 != 0u ? 24u : 0u) | (tile.w != 0u ? 16u : 0u);
#if !defined(ZONE_FAST) || defined(ZONE_LIMIT)
	pieces |= 16u;                  // (zone_within asks for a whole fillet's turn on the way in too)
#endif
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, pieces);
	// how far the texel's rays spread, from its neighbours' middle ones
	s_ray[me] = vec3(geo_atan2(sa, ca), z.at2.x, z.at4.x);
	barrier();
	vec3 r0 = s_ray[me], rx = s_ray[me ^ 1u], ry = s_ray[me ^ 8u];
	// (a square spreads as widely whichever way it is seen: by the root of the squares)
	rx -= r0;
	ry -= r0;
	ZoneFoot f = zone_foot(z, 0.5 * length(vec2(rx.x, ry.x)), vec2(length(vec2(rx.y, ry.y)), length(vec2(rx.z, ry.z))));
	if (!used) return;
#if defined(ZONE_FAST) && !defined(ZONE_LIMIT)
	vec4 seen = fov_bodies(z, f, tile, e, tr);
#else
	// Next to the rays that wind round the throat for ever its neighbours may go the other way. They part the
	// rays that go through the throat from those that turn back: a texel with both is two. What is needed again
	// after the search waits in the group's memory, or it would take registers through all of it.
	float limit = zone_limit(e.x, eye);
	s_part[me] = vec4(r0.x, f.a, 0.0, 0.0);
	s_part[64u + me] = vec4(0.0, 0.0, 0.0, -1.0);
	for (int part = 0; part < 2; part++) {
		vec4 mid = s_part[me];
		float off = abs(limit - mid.x), at = mid.x;
		bool two = z.first != 2 && off < mid.y;
		if (part == 1 && !two) break;
		if (two) {
			float end = mid.x + (part == 0 ? -mid.y : mid.y);
			at = 0.5 * (end + limit);
			f.a = 0.5 * abs(end - limit);
		}
		if (off < 2.0 * mid.y) z = zone_winding(e.x, eye, at, limit, f);
		vec4 one = fov_bodies(z, f, tile, e, tr), sum = s_part[64u + me];
		mid = s_part[me];
		float share = z.first != 2 && abs(limit - mid.x) < mid.y ? 0.5 * abs(mid.x + (part == 0 ? -mid.y : mid.y) - limit) / mid.y : 1.0;
		s_part[64u + me] = vec4(sum.rgb + share * one.rgb, one.a >= 0.0 && (share >= 0.5 || sum.a < 0.0) ? (share >= 0.5 ? one.a : FOV_SKY) : sum.a);
	}
	vec4 seen = s_part[64u + me];
#endif
	if (seen.a < 0.0) return;
	if (fovp.pic.z == 1.0) fov_texel(vec2(gl_LocalInvocationID.xy + 8u * uvec2(tile.x & 0xfffu, (tile.x >> 12) & 0xfffu)), v, p, rho, s, k);
	imageStore(out_img, fov_id(tile), fov_pixel(fov_shown(seen.rgb, s), seen.a));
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
