// The floor, the sky, what is seen through the curved zone and the bodies in it: foveation.gd's compute
// shaders' body, not a Godot shader's. It puts the header (the version and what pass it is: the names in
// capitals below) before it and geo.gdshaderinc, look.gdshaderinc and lens.gdshaderinc or zone_way.gdshaderinc
// where it says, and for a pass of the bodies in the zone (ZONE_PASS) zone_passes.gdshaderinc with theirs.
//
// Map texels back to pixels with the inverse warp in docs/geometry.md, «Фовеация».
// The floor filter needs each texel's footprint before floor_sample.gdshader interpolates.

// EYES: the first pass, one invocation per eye: its place and axes in the space (geo_eye; r, the root of u and r - rho0 there), from the camera Godot renders with, and the
// ends of its rows of the way out (geo_xt_range).
// TABLE: the second, one invocation per texel of those rows (geo.gdshaderinc, «the way out by a
// table»): each eye's way out of the zone by a ray's sigma, outward and inward. A texel of the
// picture then takes its ray's way out from there (geo_xt_way), not from geo_exit's closed forms.
// ZONE_FLOOR, where the floor is in the curved zone: a row an eye by its rays' angle off the outward radial
// direction: which of them are clear of the floor all through the zone (zone_span_clear).
// The texture (none of the names): each texel's colour, and in its alpha the light's way to what it shows
// (the sky's FOV_SKY), for the bodies' passes and for what is drawn over it (behind.gdshaderinc). A tile of 8 x 8 texels with
// a ray that may meet the floor in the curved zone or whose way out the rows don't hold (geo_xt_good)
// is left to later passes, by the tiles' count: with that search and those integrals in one program with the rest every
// texel would pay for their registers (lens.gdshaderinc). FLOOR_PROBE first looks along PROBES rays of each. Where the
// floor lies on a parabola through them FLOOR_FILL takes the tile's texels from that, a small program, of which the
// headset runs many at once. The others are FLOOR_IN_ZONE's, a ray a texel.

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
	vec4 room;          // tiles, parabolas, texels for ZONE_LEFT, stretches: as many as the buffers have room for
	vec4 frame;         // the frame's stamp for the squares at the bodies' outlines, 0 without foveation: there are none; how many ZoneAsks has room for
} fovp;
#ifdef EYES
layout(set = 0, binding = 3, std430) buffer Eyes {
	vec4 eyes[14];      // each eye: (el, en), ex, ey, ez, (r, the root of u, r - rho0), (its rows' ends; zone_parts), zone_places
};
#else
layout(set = 0, binding = 3, std140) uniform Eyes {
	vec4 eyes[14];
};
#endif
// A uniform buffer's constant places are in the headset's registers before a shader starts: an eye's numbers are
// chosen of the two there, not loaded by the eye, for which the rays would wait.
#define EYE_OF(a, v) ((v) == 0u ? a[0] : a[1])
#define EYE(k, v) ((v) == 0u ? eyes[k] : eyes[7 + k])
vec3 fov_ray(vec2 clip, uint v) {
	return EYE_OF(fovp.ray, v)[0].xyz * clip.x + EYE_OF(fovp.ray, v)[1].xyz * clip.y + EYE_OF(fovp.ray, v)[2].xyz;
}
#ifdef ZONE_PASS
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
layout(set = 0, binding = 8, std430) buffer FloorFills {
	uvec4 floors[];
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
	vec4 w0 = EYE_OF(fovp.warp0, v), w1 = EYE_OF(fovp.warp1, v);
	float r0 = w1.x, m = w1.y;
	vec2 q = id + 0.5 - w0.zw;
	rho = length(q);
	float e = exp(m * max(rho - r0, 0.0)), i = 1.0 / e;     // cosh and sinh are (e + i) / 2, (e - i) / 2
	k = rho > r0 ? (r0 + (0.5 / m) * (e - i)) / rho : 1.0;
	s = 0.5 * (e + i);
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
	return fovp.pic.z > 0.5 && s > 1.0 ? mix(col, fov_tint(s), 0.35) : col;
}

#ifdef EYES
layout(local_size_x = 2, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_GlobalInvocationID.x;
	if (v >= 2u) return;
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(fovp.inv_view, fovp.eye_off[v].xyz, el, en, ex, ey, ez);
	float ale = abs(el);
	vec3 eye = vec3(geo_r(ale), sqrt(geo_u(ale)), geo_dr(ale));
	eyes[7u * v] = vec4(el, en);
	eyes[7u * v + 1u] = ex;
	eyes[7u * v + 2u] = ey;
	eyes[7u * v + 3u] = ez;
	vec2 parts = zone_parts(eye.x);
	eyes[7u * v + 4u] = vec4(eye, 0.0);
	eyes[7u * v + 5u] = vec4(geo_xt_range(ale, eye), parts);
	eyes[7u * v + 6u] = zone_places(parts);
}
#elif defined(TABLE)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	int k = int(gl_GlobalInvocationID.x);
	int row = int(gl_GlobalInvocationID.y);
	uint v = uint(row >> 1);
	float ale = abs(eyes[7u * v].x);
	bool outward = (row & 1) == 0;
	// out of the zone the rays going outward never enter it (geo_exit_ray): nothing reads their row
	if (k >= GEO_XN || (outward && ale >= g_prof.w)) return;
	vec3 eye = eyes[7u * v + 4u].xyz;
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(ale, eye, outward, eyes[7u * v + 5u].xy, k));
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
#elif defined(ZONE_PASS)
#include_zone_passes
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
	// no turn round the throat is between any. Without foveation within half of that: where two lines of the pattern cross on a floor seen along itself,
	// their pixels show more than that between the eight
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
			&& all(lessThanEqual(abs(probe_value(qa, u) - a), (fovp.frame.x == 0.0 ? 0.5 : 1.0) * vec4(vec3(0.005 * max(fw.x, max(fw.y, fw.z))), 0.02 * fw.w + 2e-5)));
	barrier();
	if (!on || k != 0u) return;
	// the tests' picture (probe) is a ray's a texel
	bool one = fovp.pic.w == 0.0;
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
// show and probe are in a program of their own (foveation.gd, "floor_marks"): even switched off they
// would cost every texel of every frame.
layout(constant_id = 0) const bool MARKS = false;
#ifndef FLOOR_IN_ZONE
// The eye, by a dispatch of its own: what is the same all over its picture is then worked out once
// a dispatch (ir3's preamble), not per texel, and read from no buffer there.
layout(push_constant, std430) uniform Eye {
	ivec4 eye;
} fove;
#endif

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared vec4 s_a[64];
shared float s_edge[64];
shared uint s_cut;
void main() {
#ifdef FLOOR_IN_ZONE
	uint listed = LIST_GROUP;
	if (listed >= cut.rest[3]) return;
	uint tile = cut.tiles[uint(fovp.room.x) + listed], v = tile >> 24;
	uvec3 id = uvec3(8u * uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + gl_LocalInvocationID.xy, v);
#else
	uint v = uint(fove.eye.x);
	uvec3 id = uvec3(gl_GlobalInvocationID.xy, v);
	if (gl_LocalInvocationIndex == 0u) s_cut = 0u;
#endif
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), v, p, rho, s, k);
	float r0 = EYE_OF(fovp.warp1, v).x;
	vec4 a = vec4(0.0);
	float edge = -1.0;
	LensSeen sn;
	// from a place in the picture straight into the tangent space at the eye (geo_exit_ray takes the ray of any length)
	mat3x4 rays = mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat3(EYE_OF(fovp.ray, v));
	vec3 tr, w = vec3(0.0);
	vec4 e = EYE(0, v), D;
	vec3 eye = EYE(4, v).xyz;
	float ca, sa, b, gap, sigma;
	bool lensed = false, clear = true, hard = false;   // clear: not of the floor before the zone
	if (used) {
		D = rays * vec3(p * (2.0 / fovp.pic.xy) - 1.0, 1.0);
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
#if defined(FLOOR_IN_ZONE) || defined(FLOOR_CLEAR)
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
#if !defined(FLOOR_IN_ZONE) && !defined(FLOOR_CLEAR)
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
			// how far the ray turns with the point two texels along x: its change there, less what
			// of it only makes the ray longer
			vec4 to = rays[0] * (4.0 / fovp.pic.x);
			float DD = dot(D, D);
			vec4 turn = to - (dot(to, D) / DD) * D;
			bodies = lens_near(e.x, eye.x, D, s * sqrt(dot(turn, turn) / DD));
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
	if (MARKS && fovp.pic.z > 1.5) c = vec3(0.0, 0.0, lensed);
	else if (MARKS && fovp.pic.z > 0.5 && rho > r0) c = mix(c, fov_tint(s), 0.35);
	vec4 o = fov_pixel(c, sn.kind == 0 ? FOV_SKY : min(sn.way, FOV_SKY));
	if (MARKS && fovp.pic.w > 0.5) {
		// probe: where this texel's pixel is, as a phase along x and along y (smooth: the filter
		// mixes neighbours' phases into the phase between them)
		vec2 ph = 6.2831853 * p / FOV_PROBE;
		o = vec4(cos(ph.x), sin(ph.x), cos(ph.y), sin(ph.y));
	}
	imageStore(out_img, ivec3(id), o);
}
#endif
#endif
