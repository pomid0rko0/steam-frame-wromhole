// The floor, the sky and what is seen through the curved zone, for foveation (foveation.gd): a
// compute shader's body, not a Godot shader's; foveation.gd puts the header (the version, EYES,
// TABLE, ZONE_FLOOR, GRAVITY, FLOOR_PROBE, FLOOR_FILL, FLOOR_IN_ZONE, TAIL_VIEW, TAIL_TILES, TAIL_QUADS or TAIL with
// TAIL_CUBES 0 or 1) before it and geo.gdshaderinc, look.gdshaderinc and lens.gdshaderinc or zone_way.gdshaderinc where it
// says.
//
// Map texels back to pixels with the inverse warp in docs/geometry.md, «Фовеация».
// The floor filter needs each texel's footprint before floor_sample.gdshader interpolates.

// EYES: the first pass, one invocation per eye: what floor.gdshaderinc's vertex() works out per
// eye (geo_eye; r, the root of u and r - rho0 there), from the camera Godot renders with, and the
// ends of its rows of the way out (geo_xt_range).
// TABLE: the second, one invocation per texel of those rows (geo.gdshaderinc, «the way out by a
// table»): each eye's way out of the zone by a ray's sigma, outward and inward. A texel of the
// picture then takes its ray's way out from there (geo_xt_way), not from geo_exit's closed forms.
// ZONE_FLOOR, where the floor is in the curved zone: a row an eye by its rays' angle off the outward radial
// direction: which of them are clear of the floor all through the zone (zone_span_clear).
// The texture (none of the names): each texel's colour, and in its alpha the light's way to what it shows
// (the sky's FOV_SKY), for TAIL and the depth test against the meshes. A tile of 8 x 8 texels with
// a ray that may meet the floor in the curved zone or whose way out the rows don't hold (geo_xt_good)
// is left to later passes, by the tiles' count: with that search and those integrals in one program with the rest every
// texel would pay for their registers (lens.gdshaderinc). FLOOR_PROBE first looks along PROBES rays of each. Where the
// floor lies on a parabola through them FLOOR_FILL takes the tile's texels from that, a small program, of which the
// headset runs many at once. The others are FLOOR_IN_ZONE's, a ray a texel.
// The tail of the zone's bodies' images (zone_tail.gdshaderinc), per texel instead of per pixel, in
// a sequence of passes after the texture and after ZoneSections' IMAGES pass, which works out where each
// body's tail can be seen (its sectors round the eye's axis and its strips and band off it:
// zone_tail.gdshader's top):
// TAIL_VIEW: each body's sector and ranges for each eye, once (an invocation a body and side), into
// a buffer; TAIL_TILES: the tiles of 8 x 8 texels that reach into one of them, listed (an invocation
// a tile, keeping the ranges its cone meets); TAIL_QUADS: in those, each texel's strips and bands its ray lies in, into an image, and the
// quads of 2 x 2 texels one of whose rays lies in one listed (an invocation a quad, a workgroup four
// tiles, dispatched by the tiles' count), separate lists for balls and cubes, each split into
// the cylinder alone (TAIL_CYLINDER) and general rays through the fillets; TAIL: those
// quads only, sixteen to a workgroup, packed as a rasterizer packs a primitive's quads, the balls'
// and then the cubes' (TAIL_CUBES). A texel looks into the copies of each body whose strip or
// band its ray lies in (TAIL_QUADS' list of them, not looked for again), as
// zone_tail.gdshader's fragment does; where it meets one nearer than what the texel shows, the texel
// takes the body's colour there, lit as zone_tail.gdshader lights it. The meshes' images are drawn
// over the floor's quad, so the tail stays behind them as their depth kept it (along a ray the turn
// grows with the way, and the tail's ways in are at turns past the meshes'). A pass over every texel
// costs the headset milliseconds a frame even where no tail is (the speed check's zone passes), so
// only the listed tiles are worked out.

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
	vec4 pic;           // the picture's pixels across and down, show, probe (-1: alone)
	vec4 room;          // tiles, parabolas: as many as the buffers have room for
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
#if defined(TAIL) || defined(TAIL_VIEW) || defined(TAIL_TILES) || defined(TAIL_QUADS)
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

#if defined(TAIL) && defined(COPY_STRIDE)
#define COUNT_COPIES
void count_copy(float n);
#endif

#include_geo_and_look

// the texture's alpha where the texel shows the sky: the farthest a half float holds, past any
// way the tail can meet a body at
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
#elif defined(TAIL) || defined(TAIL_VIEW) || defined(TAIL_TILES) || defined(TAIL_QUADS)
// The IMAGES pass in zone_sections.gdshaderinc stores tail data after each body's image
// texels. Read it with the matching body slots from Renderer.set_objects.
layout(set = 1, binding = 0, rgba32f) uniform restrict readonly image2DArray zone_cull;
layout(set = 1, binding = 1, std140) uniform TailBodies {
	vec4 body[4 * BODY_SLOTS];      // per slot: C, E1, E2, (size, colour)
} tb;
// the indirect dispatches: TAIL_QUADS' (its workgroups, 1, 1, the tiles listed), then TAIL's for the
// balls and cubes, then both on just the cylinder (workgroups, 1, 1, quads listed). TAIL_VIEW sets them, TAIL_TILES
// and TAIL_QUADS count
layout(set = 1, binding = 2, std430) restrict buffer TailArgs {
	uint args[20];
#ifdef COPY_STRIDE
	uint counts[2u * COPY_STRIDE + 2u * BODY_SLOTS * ORDER_WORDS];
#endif
} ta;

#ifdef COUNT_COPIES
// --copies only, never timed. One row per kind, summed over both eyes. Each invocation
// is one texel. Count every cylinder candidate (misses too), by full turn n, and separately
// which images won a texel before the next pass or the meshes, by half turn floor(psi / pi).
const uint row_base = uint(TAIL_CUBES) * COPY_STRIDE;
uint attempts = 0u;
void count_copy(float n) {
	attempts++;
	uint bin = n < 20.0 ? 0u : n < 50.0 ? 1u : n < 100.0 ? 2u : n < 200.0 ? 3u :
			n < 500.0 ? 4u : n < 1000.0 ? 5u : n < 5000.0 ? 6u : 7u;
	atomicAdd(ta.counts[row_base + 8u + bin], 1u);
}

void count_texel(uint ranges, uint v, int hit, uint order) {
	if (ranges == 0u) return;
	atomicAdd(ta.counts[row_base], ranges);
	atomicAdd(ta.counts[row_base + 1u], attempts);
	atomicMax(ta.counts[row_base + 3u], attempts);
	atomicAdd(ta.counts[row_base + 7u], 1u);
	atomicAdd(ta.counts[row_base + 16u + min(attempts, 31u)], 1u);
	if (hit < 0) return;
	atomicAdd(ta.counts[row_base + 2u], 1u);
	if (order >= 32u * ORDER_WORDS) {
		atomicAdd(ta.counts[row_base + 6u], 1u);
		return;
	}
	uint word = 2u * COPY_STRIDE + (v * uint(BODY_SLOTS) + uint(hit)) * ORDER_WORDS + (order >> 5);
	uint bit = 1u << (order & 31u);
	if ((atomicOr(ta.counts[word], bit) & bit) == 0u) atomicAdd(ta.counts[row_base + 4u + v], 1u);
}
#endif

// each eye's view of each body's tail, the same for all its texels: per eye and body, (b1, the
// sector's half width round the axis with its margins; nought: no tail this frame), (ax x b1, the
// half width's cosine, -2 for all the way round: fov_tail_ranges), per body its axes E3 and N
// (tail_body_of's: once a frame, not each texel's), and per side and
// strip k (TAIL_STRIPS: the band) the angles off the eye's inward radial it spans and the copies it
// looks into, as zone_tail.gdshader's vertices take them: (least, greatest, first, last), past the
// zone too where first is -1e9 (the band of a body without strips), none where least > greatest;
// then for each listed tile of 8 x 8 texels a header (x | y << 12 | eye << 24 | body count << 25 |
// general passes << 30) and the first TILE_INLINE body masks. Then the quads of 2 x 2 texels (x | y << 12 |
// eye << 24) for the balls and the cubes. Each kind lists a quad only once: the two programs
// fill the same space from opposite ends, with no overlap, even for a full texture.
#define FOV_TAIL_RANGES (2 * (TAIL_STRIPS + 1))
#define FOV_TILE_WORDS (1u + TILE_INLINE)
layout(set = 1, binding = 3, std430) restrict buffer TailData {
	vec4 sec[2 * BODY_SLOTS];
	vec4 sec2[2 * BODY_SLOTS];
	vec4 bod[2 * BODY_SLOTS];
	vec4 rng[2 * BODY_SLOTS * FOV_TAIL_RANGES];
	uint lists[];
} td;
// each texel's ranges its ray lies in, as TAIL_QUADS found them for TAIL (texels of the quads it
// listed only): the balls' in x, the cubes' in y, each FOV_TAIL_PICK (body b's range r: b
// FOV_TAIL_RANGES + r) in 9 bits, the first three in the order fov_tail_pick takes them, how many
// (up to 3) from bit 27 on, and bit 29 if there are more (then TAIL looks for them past the third)
layout(set = 1, binding = 4, rg32ui) uniform restrict uimage2DArray pick_img;
layout(push_constant, std430) uniform TailKind {
	ivec4 n;            // balls, cubes, strips enabled, 0
} tk;

// the zone's body b (its slot's row, its other axes as TAIL_VIEW worked them out); in TAIL, a body of
// its program's kind, known as it compiles: the other kind's search is not in it
TailBody fov_tail_body(int b) {
#ifdef TAIL
	bool cube = TAIL_CUBES == 1;
#else
	bool cube = b >= tk.n.x;
#endif
	return tail_body_of(cube, tb.body[4 * b], tb.body[4 * b + 1], tb.body[4 * b + 2], td.bod[2 * b], td.bod[2 * b + 1], tb.body[4 * b + 3].x);
}

// eye v's inward radial direction in the camera's space
vec3 fov_tail_axis(uint v) {
	vec4 ex = eyes[6u * v + 1u], ey = eyes[6u * v + 2u], ez = eyes[6u * v + 3u];
	return normalize((eyes[6u * v].x < 0.0 ? 1.0 : -1.0) * vec3(ex.x, ey.x, ez.x));
}

// the azimuth round the axis ax of direction d off b1, of side 1's sector (round -b1) if side
float fov_tail_azimuth(vec3 d, vec3 ax, vec3 b1, int side) {
	float phi = geo_atan2(dot(d, cross(ax, b1)), dot(d, b1));
	return side == 0 ? phi : (phi > 0.0 ? phi - GEO_PI : phi + GEO_PI);
}

// Index in td.lists for quad i of one of the two lists for this kind.
uint fov_tail_quad(uint kind, bool cylinder, uint i) {
	uvec2 nt = (uvec2(fovp.warp1[0].zw) + 7u) / 8u;
	uint tiles = 2u * nt.x * nt.y;
	uint base = tiles * (FOV_TILE_WORDS + 16u * kind);
	return base + (cylinder ? 16u * tiles - 1u - i : i);
}

// TAIL_TILES puts the extra masks in pick_img, one per quad. Use the first
// texel of each quad: the same lane of TAIL_QUADS reads it before overwriting it.
// The whole tile, including the padding at the texture edge, is allocated.
uvec2 fov_tail_xy(uvec2 tile, uint lane) {
	return 4u * tile + uvec2(lane & 3u, lane >> 2);
}

#ifdef TAIL_QUADS
shared uint s_items[4 * BODY_SLOTS];
// the ranges of the bodies whose strip or band, within its sector, the ray d of eye v (off its
// inward radial ax) lies in, as pick_img holds them (the balls', the cubes'). Round the axis by the
// cosine of its way off b1 rather than its angle: the same sector, without an arctangent per body;
// and a cube's only where the ray's plane through the centre (normal nu) meets its 4D box, which its
// sector, by the box's bounding ball, takes wider (a hair wider: the sector's margin round the axis)
uvec2 fov_tail_ranges(vec3 d, uint v, vec3 ax, uint base, uint bodies) {
	float chi = geo_acos(clamp(dot(d, ax), -1.0, 1.0));
	vec4 D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	vec3 nu = cross(eyes[6u * v].yzw, D.yzw);
	uvec2 w = uvec2(0u);
	for (uint i = 0u; i < bodies; i++) {
		uint item = s_items[base + i];
		int b = int(item >> FOV_TAIL_RANGES);
		uint mask = item & ((1u << FOV_TAIL_RANGES) - 1u);
		int ob = int(v) * BODY_SLOTS + b;
		vec4 sec = td.sec[ob];
		vec4 s2 = td.sec2[ob];
		float x = dot(d, sec.xyz), y = dot(d, s2.xyz);
		float rc = s2.w * sqrt(x * x + y * y);
		int kind = b < tk.n.x ? 0 : 1;
		if (kind == 1) {
			vec3 C = tb.body[4 * b].xyz;
			float sup = abs(dot(nu, tb.body[4 * b + 1].xyz)) + abs(dot(nu, tb.body[4 * b + 2].xyz))
					+ abs(dot(nu, td.bod[2 * b].xyz)) + abs(dot(nu, td.bod[2 * b + 1].xyz));
			if (abs(dot(nu, C)) > tb.body[4 * b + 3].x * sup + 2e-3 * length(C) * length(nu)) continue;
		}
		while (mask != 0u) {
			int r = findLSB(mask);
			mask &= mask - 1u;
			if ((r <= TAIL_STRIPS ? x : -x) < rc) continue;
			vec4 rg = td.rng[ob * FOV_TAIL_RANGES + r];
			if (chi < rg.x || chi > rg.y) continue;
			uint n = (w[kind] >> 27) & 3u;
			if (n < 3u) w[kind] = (w[kind] & ~(3u << 27)) | (uint(b * FOV_TAIL_RANGES + r) << (9u * n)) | ((n + 1u) << 27);
			else w[kind] |= 1u << 29;
		}
	}
	return w;
}

#endif

// texel id's ray, as the texture's pass has it (fov_texel's pixel), false if the filter never takes it
bool fov_tail_texel(uvec3 id, out vec3 d, out vec2 p, out float rho, out float s) {
	float k;
	bool used = fov_texel(vec2(id.xy), id.z, p, rho, s, k) && fovp.pic.w < 0.5;
	d = normalize((fovp.ray[id.z] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
	return used;
}

#if defined(TAIL_VIEW)
// An invocation a body and side of eye z's: its sector and its strips' and band's ranges into td
// (from ZoneSections' cull_img, as zone_tail.gdshader's vertices read it), and once the body's axes
// E3 and N (fov_tail_body); and TAIL's dispatch reset.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_WorkGroupID.z;
	int i = int(gl_LocalInvocationIndex);
#ifdef COPY_STRIDE
	if (v == 0u) for (int j = i; j < ta.counts.length(); j += 64) ta.counts[j] = 0u;
#endif
	if (i == 0 && v == 0u) {
		ta.args[0] = 0u;
		ta.args[1] = 1u;
		ta.args[2] = 1u;
		ta.args[3] = 0u;
		for (int j = 4; j < 20; j += 4) {
			ta.args[j] = 0u;
			ta.args[j + 1] = 1u;
			ta.args[j + 2] = 1u;
			ta.args[j + 3] = 0u;
		}
	}
	int b = i >> 1, side = i & 1;
	if (b >= tk.n.x + tk.n.y) return;
	int o = int(v) * BODY_SLOTS + b;
	for (int k = 0; k <= TAIL_STRIPS; k++) td.rng[o * FOV_TAIL_RANGES + side * (TAIL_STRIPS + 1) + k] = vec4(1.0, 0.0, 0.0, 0.0);
	if (side == 0) {
		td.sec[o] = vec4(0.0);
		td.sec2[o] = vec4(0.0);
	}
	int i0 = ZONE_IMAGES;
	if (v == 0u && side == 0) {
		TailBody q = tail_body(b >= tk.n.x, tb.body[4 * b], tb.body[4 * b + 1], tb.body[4 * b + 2], tb.body[4 * b + 3].x);
		td.bod[2 * b] = q.E[2];
		td.bod[2 * b + 1] = q.E[3];
	}
	vec4 at = imageLoad(zone_cull, ivec3(i0, b, v));
	if (at.w < 0.5 || any(notEqual(at.xyz, tb.body[4 * b].xyz))) return;
	vec4 bw = imageLoad(zone_cull, ivec3(i0 + 1, b, v));
	vec4 hd = imageLoad(zone_cull, ivec3(i0 + 3, b, v));
	float half_w = bw.z;
	if (side == 0) {
		vec4 ex = eyes[6u * v + 1u], ey = eyes[6u * v + 2u], ez = eyes[6u * v + 3u];
		vec3 ax = fov_tail_axis(v);
		vec3 u = imageLoad(zone_cull, ivec3(i0 + 2, b, v)).xyz;
		vec3 b1 = vec3(dot(ex.yzw, u), dot(ey.yzw, u), dot(ez.yzw, u));
		b1 = normalize(b1 - dot(b1, ax) * ax);
		float w = min(min(half_w, GEO_PI) + tail_margins(half_w).x, GEO_PI);
		td.sec[o] = vec4(b1, w);
		td.sec2[o] = vec4(cross(ax, b1), w >= GEO_PI ? -2.0 : geo_cos(w));
	}
	// a body round the axis: one sector, all of it
	if (side == 1 && half_w >= GEO_PI) return;
	bool strips = tk.n.z != 0 && hd.z > 0.5;
	vec2 kk = imageLoad(zone_cull, ivec3(i0 + 4, b, v)).xy;
	int K = int((side == 1 ? kk.y : kk.x) + 0.5);
	float n0 = side == 1 ? hd.y : hd.x;
	for (int k = 0; k <= TAIL_STRIPS; k++) {
		vec2 range = vec2(1.0, 0.0);
		vec2 copies = vec2(-1e9, 1e9);
		if (strips) {
			if (k < TAIL_STRIPS && k >= K) continue;
			int j = k == TAIL_STRIPS ? K : k;
			vec4 tj = imageLoad(zone_cull, ivec3(i0 + 5 + j, b, v));
			vec2 sj = side == 1 ? tj.zw : tj.xy;
			if (k == TAIL_STRIPS) {
				range = hd.w > 0.5 ? vec2(bw.x, sj.y) : vec2(sj.x, bw.y);
				copies = vec2(n0 + float(K), 1e9);
			} else {
				range = sj;
				copies = vec2(n0 + float(k));
			}
			range += vec2(-tail_margin(range.x, half_w), tail_margin(range.y, half_w));
		} else if (k == TAIL_STRIPS) {
			float mg = tail_margins(half_w).x;
			range = bw.xy + vec2(-mg, mg);
		} else {
			continue;
		}
		td.rng[o * FOV_TAIL_RANGES + side * (TAIL_STRIPS + 1) + k] = vec4(clamp(range, 0.0, GEO_PI), copies);
	}
}
#elif defined(TAIL_TILES)
// An invocation a tile of 8 x 8 texels of eye z's: listed for TAIL_QUADS if a cone round its middle's
// ray through its corners' rays reaches into a sector and one of its ranges of any body (all of it a
// hair wider, against the warp's curving of a tile's edges between its corners).
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
vec3 fov_tail_ray(vec2 t, uint v, out bool used) {
	vec4 w0 = fovp.warp0[v], w1 = fovp.warp1[v];
	float r0 = w1.x, m = w1.y;
	vec2 q = t - w0.zw;
	float rho = length(q);
	float tt = m * max(rho - r0, 0.0);
	float k = rho > r0 ? (r0 + sinh(tt) / m) / rho : 1.0;
	float s = cosh(tt);
	vec2 p = w0.xy + k * q;
	used = all(greaterThan(p, vec2(-2.0 * s))) && all(lessThan(p, fovp.pic.xy + 2.0 * s));
	return normalize((fovp.ray[v] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
}
void main() {
	uint v = gl_GlobalInvocationID.z;
	uvec2 nt = (uvec2(fovp.warp1[v].zw) + 7u) / 8u;
	uint t = gl_GlobalInvocationID.x;
	if (t >= nt.x * nt.y) return;
	uvec2 xy = uvec2(t % nt.x, t / nt.x);
	vec2 o = vec2(8u * xy);
	bool u0, u1, u2, u3, u4;
	vec3 dc = fov_tail_ray(o + 4.0, v, u0);
	vec3 d1 = fov_tail_ray(o, v, u1), d2 = fov_tail_ray(o + vec2(8.0, 0.0), v, u2);
	vec3 d3 = fov_tail_ray(o + vec2(0.0, 8.0), v, u3), d4 = fov_tail_ray(o + 8.0, v, u4);
	if (!(u0 || u1 || u2 || u3 || u4)) return;
	float c = min(min(dot(dc, d1), dot(dc, d2)), min(dot(dc, d3), dot(dc, d4)));
	float rad = 1.25 * geo_acos(clamp(c, -1.0, 1.0)) + 1e-4;
	vec3 ax = fov_tail_axis(v);
	float chi = geo_acos(clamp(dot(dc, ax), -1.0, 1.0));
	// the azimuths the cone spans round the axis, off its middle's
	float sc = sin(chi);
	float dphi = chi > rad && GEO_PI - chi > rad ? asin(min(sin(rad) / sc, 1.0)) : GEO_PI;
	// Keep the ranges the cone meets, in body order. Texels then test just those exact sectors
	// and intervals. A tile has at most one mask per body, with one bit per range.
	uint base = 0u, bodies = 0u, general = 0u;
	int nb = tk.n.x + tk.n.y;
	for (int b = 0; b < nb; b++) {
		int ob = int(v) * BODY_SLOTS + b;
		vec4 sec = td.sec[ob];
		if (sec.w <= 0.0) continue;
		uint mask = 0u;
		float phi = abs(fov_tail_azimuth(dc, ax, sec.xyz, 0));
		for (int side = 0; side < 2; side++) {
			if ((side == 0 ? phi : GEO_PI - phi) > sec.w + dphi) continue;
			for (int k = 0; k <= TAIL_STRIPS; k++) {
				int r = side * (TAIL_STRIPS + 1) + k;
				vec4 rg = td.rng[ob * FOV_TAIL_RANGES + r];
				if (rg.x <= rg.y && chi + rad >= rg.x && chi - rad <= rg.y) mask |= 1u << r;
			}
		}
		if (mask == 0u) continue;
		if (bodies == 0u) {
			uint i = atomicAdd(ta.args[3], 1u);
			base = i * FOV_TILE_WORDS;
			atomicMax(ta.args[0], i / 4u + 1u);
		}
		uint item = (uint(b) << FOV_TAIL_RANGES) | mask;
		if (bodies < TILE_INLINE) td.lists[base + 1u + bodies] = item;
		else imageStore(pick_img, ivec3(2u * fov_tail_xy(xy, bodies - TILE_INLINE), v), uvec4(item, 0u, 0u, 0u));
		bodies++;
		// A tilted cube can extend along w by at most its bounding radius. Test the actual
		// eye of this tile. A single body reaching either fillet keeps the general program
		// for the whole kind. TAIL_QUADS also sends any pick_img overflow there.
		bool cube = b >= tk.n.x;
		float reach = (cube ? 2.0 : TAIL_REACH) * tb.body[4 * b + 3].x;
		if (max(abs(eyes[6u * v].x), abs(tb.body[4 * b].w) + reach) >= g_prof.z - 1e-4)
			general |= cube ? 2u : 1u;
	}
	if (bodies > 0u) td.lists[base] = xy.x | (xy.y << 12) | (v << 24) | (bodies << 25) | (general << 30);
}
#elif defined(TAIL_QUADS)
// A workgroup four tiles TAIL_TILES listed (a wave of sixteen would leave the most of the headset's
// wave idle), an invocation a quad of 2 x 2 texels of one: each texel's ranges into pick_img
// (fov_tail_ranges), and the quad listed for TAIL's balls if one of its texels' rays lies in a ball's
// strip or band, for its cubes if in a cube's, so that TAIL's waves hold only quads where the tail
// can be, and of one kind of body, as a rasterizer's hold only those a primitive covers (a wave of
// both would go through both searches).
// Reserve a contiguous run for these four tiles. One bit per lane in each list:
// two masks cover all 64 lanes. Nearby texels then tend to execute their search
// together, including those close to the limit with many candidate turns.
shared uint s_mask[8];
shared uint s_base[4];
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint t = 4u * gl_WorkGroupID.x + (gl_LocalInvocationIndex >> 4);
	uint lane = gl_LocalInvocationIndex;
	if (lane < 8u) s_mask[lane] = 0u;
	bool valid = t < ta.args[3];
	uint start = t * FOV_TILE_WORDS, tile = valid ? td.lists[start] : 0u;
	uint v = (tile >> 24) & 1u, l = lane & 15u;
	uint bodies = (tile >> 25) & 31u, base = (lane >> 4) * uint(BODY_SLOTS);
	uvec2 q = fov_tail_xy(uvec2(tile & 0xfffu, (tile >> 12) & 0xfffu), l);
	if (l < TILE_INLINE && l < bodies) s_items[base + l] = td.lists[start + 1u + l];
	if (TILE_INLINE + l < bodies) s_items[base + TILE_INLINE + l] = imageLoad(pick_img, ivec3(2u * q, v)).x;
	barrier();
	vec3 ax = fov_tail_axis(v);
	uvec2 picks = uvec2(0u);
	for (uint j = 0u; valid && j < 4u; j++) {
		vec3 d;
		vec2 p;
		float rho, s;
		uvec3 id = uvec3(2u * q + uvec2(j & 1u, j >> 1), v);
		if (!fov_tail_texel(id, d, p, rho, s)) continue;
		uvec2 w = fov_tail_ranges(d, v, ax, base, bodies);
		imageStore(pick_img, ivec3(id), uvec4(w, 0u, 0u));
		picks |= w;
	}
	uint bit = 1u << (lane & 31u);
	uint lists = 0u;
	for (uint kind = 0u; kind < 2u; kind++) {
		if (picks[kind] == 0u) continue;
		// Past three picks fov_tail_pick resumes over all bodies, not only this tile's masks.
		bool cylinder = (picks[kind] >> 29) == 0u && (tile & (1u << (30u + kind))) == 0u;
		uint slot = (cylinder ? 2u : 0u) + kind;
		atomicOr(s_mask[2u * slot + (lane >> 5)], bit);
		lists |= 1u << slot;
	}
	barrier();
	if (lane < 4u) {
		uint count = bitCount(s_mask[2u * lane]) + bitCount(s_mask[2u * lane + 1u]);
		if (count != 0u) {
			uint a = 4u + 4u * lane;
			uint first = atomicAdd(ta.args[a + 3u], count);
			s_base[lane] = first;
			atomicMax(ta.args[a], (first + count + 15u) / 16u);
		}
	}
	barrier();
	while (lists != 0u) {
		uint slot = findLSB(lists);
		lists &= lists - 1u;
		uint i = s_base[slot] + bitCount(s_mask[2u * slot + (lane >> 5)] & (bit - 1u));
		if (lane >= 32u) i += bitCount(s_mask[2u * slot]);
		td.lists[fov_tail_quad(slot & 1u, slot >= 2u, i)] = q.x | (q.y << 12) | (v << 24);
	}
}
#else
// TAIL: a workgroup 16 quads TAIL_QUADS listed for its kind (TAIL_CUBES: the balls, then in a pass of its
// own the cubes, over what the balls' left: the texture's alpha the way to what a texel shows), an
// invocation a texel of one: the 2 x 2 texels of a quad side by side, as a fragment shader's.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_e[64];
// the texel of invocation lq of a workgroup in quad (as TAIL_QUADS lists it)
uvec3 fov_tail_id(uint quad, uint lq) {
	return uvec3(2u * uvec2(quad & 0xfffu, (quad >> 12) & 0xfffu) + uvec2(lq & 1u, (lq >> 1) & 1u), quad >> 24);
}

// its ray in the camera's space
vec3 fov_tail_dir(uint quad, uint lq) {
	vec2 p;
	float rho, s, k;
	uvec3 id = fov_tail_id(quad, lq);
	fov_texel(vec2(id.xy), id.z, p, rho, s, k);
	return normalize((fovp.ray[id.z] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
}

// the first range from the from-th on (body b's range r: b FOV_TAIL_RANGES + r) of the sectors of
// the bodies of TAIL's kind that its ray lies in (fov_tail_ranges'), -1 past the last: past the
// three pick_img holds of a texel in more
int fov_tail_pick(uint quad, uint lq, int from) {
	uint v = quad >> 24;
	vec3 d = fov_tail_dir(quad, lq), ax = fov_tail_axis(v);
	float chi = geo_acos(clamp(dot(d, ax), -1.0, 1.0));
	bool cubes = TAIL_CUBES == 1;
	int nb = tk.n.x + tk.n.y;
	int b0 = from / FOV_TAIL_RANGES;
	for (int b = max(b0, cubes ? tk.n.x : 0); b < (cubes ? nb : tk.n.x); b++) {
		int ob = int(v) * BODY_SLOTS + b;
		vec4 sec = td.sec[ob];
		if (sec.w <= 0.0) continue;
		for (int r = b == b0 ? from - b0 * FOV_TAIL_RANGES : 0; r < FOV_TAIL_RANGES; r++) {
			vec4 rg = td.rng[ob * FOV_TAIL_RANGES + r];
			if (rg.x > rg.y || chi < rg.x || chi > rg.y) continue;
			if (abs(fov_tail_azimuth(d, ax, sec.xyz, r / (TAIL_STRIPS + 1))) > sec.w) continue;
			return b * FOV_TAIL_RANGES + r;
		}
	}
	return -1;
}
#if defined(TAIL_CYLINDER) && TAIL_CUBES == 0
// Bubble the closest interval to the front. Cross only disjoint slabs, so equal
// depths (including two strips of one body) are still decided in body order.
vec2 fov_tail_depth(uint pick, TailRay z) {
	int b = int(pick) / FOV_TAIL_RANGES;
	float d = (tb.body[4 * b].w - z.el) * z.dl;
	float h = TAIL_REACH * tb.body[4 * b + 3].x + 1e-3;
	return vec2(d - h, d + h);
}
uint fov_tail_front(uint word, TailRay z) {
	if ((word >> 27) < 2u) return word;
	uint a = word & 511u, b = (word >> 9) & 511u, c = (word >> 18) & 511u;
	vec2 db = fov_tail_depth(b, z);
	if ((word >> 27) == 3u) {
		vec2 dc = fov_tail_depth(c, z);
		if (dc.y < db.x) {
			uint old = b;
			b = c;
			c = old;
			db = dc;
		}
	}
	if (db.y < fov_tail_depth(a, z).x) {
		uint old = a;
		a = b;
		b = old;
	}
	return (word & (3u << 27)) | a | (b << 9) | (c << 18);
}
#endif
void main() {
	uint lq = gl_LocalInvocationIndex;
	uint qi = 16u * gl_WorkGroupID.x + (lq >> 2);
	uint kind = uint(TAIL_CUBES);
#ifdef TAIL_CYLINDER
	const bool cylinder = true;
#else
	const bool cylinder = false;
#endif
	bool listed = qi < ta.args[(cylinder ? 15u : 7u) + 4u * kind];
	uint quad = listed ? td.lists[fov_tail_quad(kind, cylinder, qi)] : 0u;
	uint v = quad >> 24;
	vec3 d = vec3(0.0);
	vec2 p;
	float rho, s;
	bool used = listed && fov_tail_texel(fov_tail_id(quad, lq), d, p, rho, s);
	// the nearest way into a body among the texel's sectors' ranges: its body slot (-1: none), its
	// colour there as zone_tail.gdshader lights it, and for a cube its dark edges' measure
	// (look_box_edge), whose differences within the quad stand for a fragment shader's fwidth. Range
	// after range (pick_img's, then fov_tail_pick's past them), each shaded at once. On the
	// cylinder the ray is the same for every pick. Else a band can ask for the way out too.
	int hit = -1;
#ifdef COUNT_COPIES
	uint ranges = 0u, order = 0u;
#endif
	bool cube = false;
	vec3 col = vec3(0.0);
	float edge = -1.0;
	float best = used ? imageLoad(out_img, ivec3(fov_tail_id(quad, lq))).a : FOV_SKY;
	uvec2 pw = used ? imageLoad(pick_img, ivec3(fov_tail_id(quad, lq))).xy : uvec2(0u);
	uint word = kind == 1u ? pw.y : pw.x;
	TailRay z;
	vec4 ev = eyes[6u * v];
	vec4 D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	bool through = !cylinder || tail_ray(ev.x, eyes[6u * v + 4u].xyz, ev.yzw, D, TAIL_PSI_MIN, false, z);
#if defined(TAIL_CYLINDER) && TAIL_CUBES == 0
	word = fov_tail_front(word, z);
#endif
	int pick = -1;
	for (int n = 0; used && n < BODY_SLOTS * FOV_TAIL_RANGES; n++) {
		if (uint(n) < ((word >> 27) & 3u)) {
			pick = int((word >> (9u * uint(n))) & 511u);
		} else {
			if (cylinder || (word >> 29) == 0u) break;
			pick = fov_tail_pick(quad, lq, pick + 1);
			if (pick < 0) break;
		}
		int b = pick / FOV_TAIL_RANGES;
		int ob = int(v) * BODY_SLOTS + b;
		vec4 rg = td.rng[ob * FOV_TAIL_RANGES + pick % FOV_TAIL_RANGES];
		bool far = !cylinder && rg.z < -5e8;
		TailBody q = fov_tail_body(b);
		float y, ang, psi;
		int on;
#ifdef COUNT_COPIES
		ranges++;
#endif
		if (!through || (!cylinder && !tail_ray(ev.x, eyes[6u * v + 4u].xyz, ev.yzw, D, TAIL_PSI_MIN, far, z))) continue;
#ifdef TAIL_CYLINDER
		// y is monotone here and len = y * z.cyl.y. Even the near end of the
		// body's bounding ball may be behind a hit from an earlier range or pass.
		// Leave room for rounding y and for the entry tolerance.
		float first = (q.C.w - z.el) * z.dl - q.reach;
		if ((first - 1e-3) * z.cyl.y > best) continue;
#endif
		if (!tail_meet(z, q, TAIL_PSI_MIN, rg.z, rg.w, far, y, ang, psi, on)) continue;
		vec4 P, arrive;
		float len;
		tail_hit(z, y, ang, on, P, arrive, len);
		if (!geo_finite(len) || len >= best || P.z + g_lift < 0.0) continue;
		// lit as zone_tail.gdshader lights it
		float l = on == 2 ? z.dl * (g_prof.w + length(P.xyz) - g_prof2.x) : tail_l(z, y);
#ifdef TAIL_CYLINDER
		// The whole bounding sphere is within the cylinder: geo_sdf's gradient is (1, 0).
		vec4 Np = normalize(vec4(P.xyz / length(P.xyz), 0.0));
#else
		vec4 Np = geo_normal(P);
#endif
		vec4 s4 = look_sun4(l);
		vec4 sun = s4 - dot(s4, Np) * Np;
		vec4 up4 = vec4(0.0, 0.0, 1.0, 0.0) - Np.z * Np;
		vec4 sh = sun * inversesqrt(max(dot(sun, sun), 1e-12));
		vec4 uh = up4 * inversesqrt(max(dot(up4, up4), 1e-12));
		vec4 qd = P - q.C;
		vec3 albedo = tb.body[4 * b + 3].yzw;
		vec4 nn;
		float ed = -1.0;
		if (q.cube) {
			vec3 box = vec3(dot(qd, q.E[0]), dot(qd, q.E[1]), dot(qd, q.E[2])) / q.size;
			vec3 ab = abs(box);
			int f = ab.x >= ab.y && ab.x >= ab.z ? 0 : (ab.y >= ab.z ? 1 : 2);
			nn = q.E[f] - dot(q.E[f], Np) * Np;
			nn *= box[f] < 0.0 ? -1.0 : 1.0;
			ed = look_box_edge(box);
		} else {
			nn = qd - dot(qd, Np) * Np;
		}
		nn *= inversesqrt(max(dot(nn, nn), 1e-12));
		vec3 c = look_body(albedo, dot(nn, sh), dot(nn, uh), -dot(nn, arrive), l);
		if (!geo_finite(c.r + c.g + c.b)) continue;
		best = len;
		hit = b;
#ifdef COUNT_COPIES
		order = uint(floor(psi / GEO_PI));
#endif
		cube = q.cube;
		col = c;
		edge = ed;
	}
#ifdef COUNT_COPIES
	count_texel(ranges, v, hit, order);
#endif
#if TAIL_CUBES == 1
	s_e[lq] = vec4(edge, float(hit), 0.0, 0.0);
	barrier();
#endif
	if (hit < 0) return;
	if (cube) {
		// the quad's texels: 0 (x, y), 1 (x + 1, y), 2 (x, y + 1), 3 (x + 1, y + 1)
		uint qb = lq & ~3u, row = qb + (lq & 2u), cl = qb + (lq & 1u);
		float dx = s_e[row + 1u].y == s_e[row].y ? s_e[row + 1u].x - s_e[row].x : 0.0;
		float dy = s_e[cl + 2u].y == s_e[cl].y ? s_e[cl + 2u].x - s_e[cl].x : 0.0;
		float fw = max(abs(dx) + abs(dy), 1e-5);
		col *= mix(0.45, 1.0, clamp((edge - 0.04) / fw + 0.5, 0.0, 1.0));
	}
	uvec3 id = fov_tail_id(quad, lq);
	if (fovp.pic.z > 0.5) {
		vec2 p;
		float rho, s, k;
		fov_texel(vec2(id.xy), id.z, p, rho, s, k);
		if (rho > fovp.warp1[v].x) col = mix(col, fov_tint(s), 0.35);
	}
	imageStore(out_img, ivec3(id), fov_pixel(col, best));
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
#elif !defined(FLOOR_CLEAR)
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
			uint tile = gl_WorkGroupID.x | (gl_WorkGroupID.y << 12) | (v << 24);
#ifdef FLOOR_CLEAR
			LIST_ADD(cut.rest, 1u, n);
			cut.tiles[uint(fovp.room.x) + n] = tile;
#else
			LIST_ADD(cut.probe, PROBE_TILES, n);
			cut.tiles[n] = tile;
#endif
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
	if (fovp.pic.z > 0.5 && rho > r0) c = mix(c, fov_tint(s), 0.35);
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
