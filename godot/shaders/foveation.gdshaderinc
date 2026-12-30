// The floor, the sky, what is seen through the curved zone and the tail of the images of the bodies in it, for the texture the
// floor's quad shows (foveation.gd): a compute shader's body, not a Godot shader's; foveation.gd puts the header (the version and
// what pass it is, the names in capitals below) before it and geo.gdshaderinc, look.gdshaderinc and lens.gdshaderinc or
// zone_way.gdshaderinc where it says. CLEAR_BINS, FILL_ROWS, LISTS, HIDDEN_SIDE, HIDDEN_REACH and Shows' names are foveation.gd's, in that header too.
//
// Map texels back to pixels with the inverse warp in docs/geometry.md, «Фовеация». Without foveation a texel is a pixel.
// The floor filter needs each texel's footprint before floor_sample.gdshader interpolates.
//
// What is the same for all of an eye's rays, once a frame:
// ENDS: one invocation per eye: the ends of its rows of the way out (geo_xt_range).
// TABLE: one invocation per texel of those rows (geo.gdshaderinc, «the way out by a
// table»): each eye's way out of the zone by a ray's sigma, outward and inward. A ray then takes
// its way out from there (geo_xt_way), not from geo_exit's closed forms.
// CLEAR: a row an eye by its rays' angle off the outward radial
// direction: which of them are clear of the floor all through the zone (zone_span_clear).
// Then the texture: each texel's colour, and in its alpha the light's way to what it shows (the sky's FOV_SKY), for TAIL and for
// what is drawn over it (behind.gdshaderinc). Neighbouring rays mostly meet neighbouring places, so few are followed: nine of every
// tile of 16 x 16 texels, nine of each quarter of those that are no one thing, a ray a texel of the quarters that are none either.
// SORT: a tile's cone of rays, by CLEAR's rows and without a ray: whether one of them may meet the floor in the curved zone.
// In a small texture the tiles that none may are not probed (foveation.gd's probe_room); if there are no others, a ray goes from every texel at once.
// PROBE: where nine rays of each tile come to, and whether the whole tile sees one smooth piece of the floor or the sky. Such
// tiles' texels take their places from the nine (FILL), the others are split or go to RAYS.
// Over that the bodies past the zone and the suns, by the share of a texel they cover (docs/geometry.md, «Предметы за зоной»):
// NEAR: the tiles of 8 x 8 where any may show, and which. RINGS: those whose rays turn much round the throat, where images are thinner than a texel, by WINDOWS: between
// which rays each eye sees each thing, worked out once a frame. BODIES: the others, a texel for itself.
// PROBE and RAYS are each built with FLOOR_IN_ZONE too: then they search for the floor in the zone (geo_floor). That search, even unused, takes
// twice the registers on the headset and does not fit its cache of instructions: a ray through such a program costs it six times as much. So
// a tile takes it only if one of its rays may need it, at any height of the throat. RAYS with FLOOR_MAY does not search but finds that out by
// the tile's own rays. What SORT knows to need neither goes to a RAYS that does not ask: a program half as long again, though it skips what it has
// more, takes a third longer on the headset.
// The tail of the zone's bodies' images (zone_tail.gdshaderinc), per texel instead of per pixel, in
// a sequence of passes after the texture and after ZoneSections' IMAGES pass, which works out where each
// body's tail can be seen (its sectors round the eye's axis and its strips and band off it:
// zone_tail.gdshaderinc):
// TAIL_VIEW: each body's sector and ranges for each eye, once (an invocation a body and side), into
// a buffer; TAIL_TILES: the tiles of 8 x 8 texels that reach into one of them, listed (an invocation
// a tile, keeping the ranges its cone meets); TAIL_QUADS: in those, the bodies each texel's ray can
// meet, a bit a body, into an image, and the quads of 2 x 2 texels with any, listed (an invocation a
// quad, a workgroup four tiles, dispatched by the tiles' count); TAIL: those quads only, sixteen to a
// workgroup, packed as a rasterizer packs a primitive's quads. It runs four times, each over a list of
// its own and only for its own bodies: the balls and the cubes (TAIL_CUBES) wholly along the throat's
// cylinder (TAIL_CYLINDER), where a body is met by closed forms, then those that reach a fillet, which
// take a search. So a body at a mouth costs its own texels, not those of the rest. A texel looks
// through its bodies from the nearest along its ray on; where it meets one nearer than what the texel shows, the texel
// takes the body's colour there, lit as body.gdshaderinc lights the meshes. Their images are drawn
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
	vec4 space[4];      // the throat's numbers (WormholeSpace.numbers)
	vec4 tabx;          // g_tabx
	vec4 eyes[10];      // SpaceEyes.rows: each eye's (el, en), ex, ey, ez, (r, the root of u, r - rho0)
	mat4 ray[2];        // each eye's rays in the camera's space: ray * (clip.x, clip.y, 1, 0) points to where the projection gives w = 1
	vec4 warp0[2];      // each eye's g (pixels from the picture's corner at clip (-1, -1)) and c (texels)
	vec4 warp1[2];      // each eye's r0 (pixels), m (per pixel), the texels across and down
	vec4 pic;           // the picture's pixels across and down, show, what else the tests ask for (ALONE and on)
	vec4 room;          // tiles of 8 x 8 texels the buffers have room for, foveation.gd's probe_room
} fovp;
#ifdef ENDS
layout(set = 0, binding = 3, std430) buffer Ends {
	vec4 ends[2];       // each eye's rows' ends (geo_xt_range)
};
#else
layout(set = 0, binding = 3, std140) uniform Ends {
	vec4 ends[2];
};
#endif
// A uniform buffer's constant places are in the headset's registers before a shader starts: an eye's numbers are
// chosen of the two there, not loaded by the eye, for which the rays would wait.
#define EYE_OF(a, v) ((v) == 0u ? a[0] : a[1])
#define EYE(k, v) ((v) == 0u ? fovp.eyes[k] : fovp.eyes[5 + k])
vec3 fov_ray(vec2 clip, uint v) {
	return EYE_OF(fovp.ray, v)[0].xyz * clip.x + EYE_OF(fovp.ray, v)[1].xyz * clip.y + EYE_OF(fovp.ray, v)[2].xyz;
}
#if defined(TAIL) || defined(TAIL_VIEW) || defined(TAIL_TILES) || defined(TAIL_QUADS) || defined(BODIES) || defined(NEAR)
layout(set = 0, binding = 4, rgba16f) uniform restrict image2DArray out_img;
#else
layout(set = 0, binding = 4, rgba16f) uniform restrict writeonly image2DArray out_img;
#endif
// the way out's rows: GEO_XN texels each, eye 0 outward and inward, then eye 1's (geo_xt_texel); then a row an eye of
// the rays clear of the floor in the zone: CLEAR_BINS spans of 0..pi of their angle off the eye's outward radial
// direction, and between which two numbers their plane's direction's z has to be (zone_span_clear)
layout(set = 0, binding = 5, rgba32f) uniform restrict image2D xt_img;
layout(set = 0, binding = 6) uniform sampler2D g_gravtab;
// The tiles by what is to be done with them: a list for a pass, its dispatch of up to LIST_ROW groups a row (one direction takes 65535 at most on
// the headset, and without foveation there are more), then how many there are (list_join). In tiles each list has ROOM places.
#define LIST_ROW 256u
#define LIST_ROWS(n, per) (((n) + LIST_ROW * (per) - 1u) / (LIST_ROW * (per)))     // the rows for n of a pass that takes `per` a group
#define LIST_GROUP (gl_WorkGroupID.y * LIST_ROW + gl_WorkGroupID.x)
// For PROBE, 64 a group: tiles of 16 x 16 texels and of 8 x 8, each first the ones whose rays need no search for the floor in the zone, then those that
// may. For RAYS a group each, those left to it: without the search, a list an eye; those of which it is not known; those where a ray needs it. For FILL a
// group of 8 x 8 texels each: the quarters of wide tiles, and tiles
#define WIDE 0u
#define NARROW 2u
#define LEFT 4u             // and the other eye's
#define LEFT_MAY 6u
#define LEFT_FLOOR 7u
#define FILLS_WIDE 8u
#define FILLS 9u
// And a group each NEAR's, for RINGS and for BODIES. They lie after the rest (FILL's lists have no tiles there, but rows in Fills), two words each: the tile, with SUN_A
// and SUN_B, and the bodies, a bit each
#define THIN 10u
#define SOLID 11u
#define THINGS_AT(l, n) (8u * ROOM + ((l) == SOLID ? 2u * ROOM : 0u) + 2u * (n))
#define SUN_A (1u << 22)
#define SUN_B (1u << 23)
#define NONE uint(LISTS)
layout(set = 0, binding = 7, std430) buffer Tiles {
	uint list[LISTS][4];
	uint tiles[];
} cut;
#define ROOM uint(fovp.room.x)
// a tile: x | y << 10 | eye << 20, in tiles of 8 x 8, of a wide one its first
#define TILE_AT(t) uvec2((t) & 1023u, ((t) >> 10) & 1023u)
#define TILE_EYE(t) (((t) >> 20) & 1u)
#define TILE_WIDE (1u << 21)
// a wide tile's cone at most, radians round its first quarter's middle ray: wider ones the nine rays seldom fit, and the time is lost
#define WIDE_CONE 0.015
// What fills a tile, FILL_ROWS rows: what its nine rays met, as parabolas (tile_value) of its place off the middle one's, over the way there, and of
// 1 over the way (w); then the middle one's place, and the tile with FILL_FLOOR and FILL_A; then its texels' size in pixels, linear across it. The wide
// tiles' from the start, the others' from the end back: a texel is in one of them at most.
#define FILL_ROW(l, n) (uint(FILL_ROWS) * ((l) == FILLS_WIDE ? (n) / 4u : ROOM - 1u - (n)))
layout(set = 0, binding = 8, std430) buffer Fills {
	uvec4 fills[];
};
#define FILL_FLOOR (1u << 22)   // it shows the floor, else the sky
#define FILL_A (1u << 23)       // the middle ray meets it on universe A's side, else on B's
#if defined(PROBE) || defined(RAYS) || defined(FILL) || defined(BODIES)
layout(push_constant, std430) uniform Work {
	uvec4 list;         // the list the pass takes, and for RAYS without the search the eye
} work;
#endif
// (pic.w, what the tests ask for: foveation.gd's Shows)

#define g_prof fovp.space[0]
#define g_prof2 fovp.space[1]
#define g_tabx fovp.tabx
#define g_lift fovp.space[2].x
#define g_beta fovp.space[2].y
#define g_grav fovp.space[3]
#define lens_body lensp.body
#define lens_cull lensp.cull
#define lens_n lensp.n.xy

#if defined(TAIL) && defined(COPY_STRIDE)
#define COUNT_COPIES
void count_copy(float n);
#endif

// a loop the compiler is to leave one: the headset's makes five or nine copies of a ray's way otherwise, and a program longer than its cache of 3000 instructions takes
// several times as long
#define LOOP [[dont_unroll]]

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
	float e = exp(m * max(rho - r0, 0.0)), i = 1.0 / e;     // cosh and sinh are (e + i) / 2, (e - i) / 2
	k = rho > r0 ? (r0 + (0.5 / m) * (e - i)) / rho : 1.0;
	s = 0.5 * (e + i);
	p = w0.xy + k * q;
	return all(lessThan(id, w1.zw)) && all(greaterThan(p, vec2(-2.0 * s)))
			&& all(lessThan(p, fovp.pic.xy + 2.0 * s));
}

// the ray of the texture's place t in the camera's space; out_: farther out of the picture than the filter reaches, on which side (all of a tile's on one: nothing reads it)
vec3 fov_corner(vec2 t, uint v, out ivec2 out_) {
	vec2 p;
	float rho, s, k;
	fov_texel(t - 0.5, v, p, rho, s, k);
	out_ = ivec2(greaterThan(p, fovp.pic.xy + 2.0 * s)) - ivec2(lessThan(p, vec2(-2.0 * s)));
	return normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
}

// show: colour c with a coarse texel's tint by its size s in pixels
vec3 fov_tinted(vec3 c, float s) {
	if (fovp.pic.z < 0.5 || s <= 1.0) return c;
	vec3 tint = s < 2.0 ? vec3(0.1, 0.8, 0.2) : (s < 3.0 ? vec3(0.95, 0.85, 0.1) : (s < 4.0 ? vec3(1.0, 0.45, 0.05) : vec3(0.9, 0.05, 0.05)));
	return mix(c, tint, 0.35);
}

#ifdef ENDS
layout(local_size_x = 2, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_GlobalInvocationID.x;
	if (v >= 2u) return;
	ends[v] = vec4(geo_xt_range(abs(EYE(0, v).x), EYE(4, v).xyz), 0.0, 0.0);
}
#elif defined(TABLE)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	int k = int(gl_GlobalInvocationID.x);
	int row = int(gl_GlobalInvocationID.y);
	uint v = uint(row >> 1);
	float ale = abs(EYE(0, v).x);
	bool outward = (row & 1) == 0;
	// out of the zone the rays going outward never enter it (geo_exit_ray): nothing reads their row
	if (k >= GEO_XN || (outward && ale >= g_prof.w)) return;
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(ale, EYE(4, v).xyz, outward, EYE_OF(ends, v).xy, k));
}
#elif defined(CLEAR)
// Four invocations for each of the ends of 15 of the CLEAR_BINS spans of 0..pi of eye z's, a quarter of its way's parts each: there are few rays here,
// and every tile waits for the longest
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_ray[64];
vec4 clear_ray(uint i) {
	vec4 a = s_ray[4u * i];
	for (uint j = 1u; j < 4u; j++) a.xy = vec2(max(a.x, s_ray[4u * i + j].x), min(a.y, s_ray[4u * i + j].y));
	return a;
}
void main() {
	uint v = gl_GlobalInvocationID.z, i = gl_LocalInvocationIndex;
	int k = 15 * int(gl_WorkGroupID.x);
	vec4 e = EYE(0, v);
	s_ray[i] = zone_chi_clear(e.x, EYE(4, v).xyz, e.yzw, GEO_PI * min(float(k + int(i >> 2)) / float(CLEAR_BINS), 1.0), int(i & 3u), 4);
	barrier();
	k += int(i);
	if (i < 15u && k < CLEAR_BINS) imageStore(xt_img, ivec2(k, 4 + int(v)), vec4(zone_span_clear(clear_ray(i), clear_ray(i + 1u), e.w), 0.0, 0.0));
}
#elif defined(TAIL) || defined(TAIL_VIEW) || defined(TAIL_TILES) || defined(TAIL_QUADS)
// The IMAGES pass in zone_sections.gdshaderinc stores tail data after each body's image
// texels. Read it with the matching body slots from Renderer.set_objects.
layout(set = 1, binding = 0, rgba32f) uniform restrict readonly image2DArray zone_cull;
layout(set = 1, binding = 1, std140) uniform TailBodies {
	vec4 body[4 * BODY_SLOTS];      // per slot: C, E1, E2, (size, colour)
} tb;
// the lists' dispatches (LIST_ROW): the tiles for TAIL_QUADS, then the quads for TAIL's
// balls and cubes, then for both on just the cylinder. TAIL_VIEW empties them, TAIL_TILES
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
// half width's cosine, -2 for all the way round: fov_tail_bodies), per body its axes E3 and N
// (tail_body_of's: once a frame, not each texel's), and per side and strip k (TAIL_STRIPS: the band)
// the angles off the eye's inward radial it spans: (least,
// greatest), none where least > greatest. Then the bodies in order along the throat, each kind on its
// own: a body's rank (at its slot), the slots by rank (the balls', the cubes'), and per kind the ranks'
// bits of those wholly along the cylinder. Then for each listed tile of 8 x 8 texels a header (x | y <<
// 12 | eye << 24 | body count << 25) and the first TILE_INLINE body masks, and the quads of 2 x 2
// texels (x | y << 12 | eye << 24) of each of TAIL's four passes.
#define FOV_TAIL_RANGES (2 * (TAIL_STRIPS + 1))
#define FOV_TILE_WORDS (1u + TILE_INLINE)
layout(set = 1, binding = 3, std430) restrict buffer TailData {
	vec4 sec[2 * BODY_SLOTS];
	vec4 sec2[2 * BODY_SLOTS];
	vec4 bod[2 * BODY_SLOTS];
	vec2 rng[2 * BODY_SLOTS * FOV_TAIL_RANGES];
	uint rank[BODY_SLOTS];
	uint slots[2 * BODY_SLOTS];
	uint along[2];
	uint lists[];
} td;
// the bodies whose strip or band each texel's ray lies in, a bit a rank, as TAIL_QUADS found them for
// TAIL (texels of the quads it listed only): the balls' in x, the cubes' in y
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
	vec4 ex = EYE(1, v), ey = EYE(2, v), ez = EYE(3, v);
	return normalize((EYE(0, v).x < 0.0 ? 1.0 : -1.0) * vec3(ex.x, ey.x, ez.x));
}

// the azimuth round the axis ax of direction d off b1, of side 1's sector (round -b1) if side
float fov_tail_azimuth(vec3 d, vec3 ax, vec3 b1, int side) {
	float phi = geo_atan2(dot(d, cross(ax, b1)), dot(d, b1));
	return side == 0 ? phi : (phi > 0.0 ? phi - GEO_PI : phi + GEO_PI);
}

// Index in td.lists for quad i of a pass's list, which can hold every quad.
uint fov_tail_quad(uint pass_, uint i) {
	uvec2 nt = (uvec2(fovp.warp1[0].zw) + 7u) / 8u;
	uint tiles = 2u * nt.x * nt.y;
	return tiles * (FOV_TILE_WORDS + 16u * pass_) + i;
}

// TAIL_TILES puts the extra masks in pick_img, one per quad. Use the first
// texel of each quad: the same lane of TAIL_QUADS reads it before overwriting it.
// The whole tile, including the padding at the texture edge, is allocated.
uvec2 fov_tail_xy(uvec2 tile, uint lane) {
	return 4u * tile + uvec2(lane & 3u, lane >> 2);
}

#ifdef TAIL_QUADS
shared uint s_items[4 * BODY_SLOTS];
// the bodies whose strip or band, within its sector, the ray d of eye v (off its inward radial ax)
// lies in, as pick_img holds them (the balls', the cubes'). Round the axis by the cosine of its way off
// b1 rather than its angle: the same sector, without an arctangent per body; and a cube's only where the
// ray's plane through the centre (normal nu) meets its 4D box, which its sector, by the box's bounding
// ball, takes wider (a hair wider: the sector's margin round the axis)
uvec2 fov_tail_bodies(vec3 d, uint v, vec3 ax, uint base, uint bodies) {
	float chi = geo_acos(clamp(dot(d, ax), -1.0, 1.0));
	vec4 D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	vec3 nu = cross(EYE(0, v).yzw, D.yzw);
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
			vec2 rg = td.rng[ob * FOV_TAIL_RANGES + r];
			if (chi < rg.x || chi > rg.y) continue;
			w[kind] |= 1u << td.rank[b];
			break;
		}
	}
	return w;
}

#endif

// texel id's ray, as the texture's pass has it (fov_texel's pixel), false if the filter never takes it
bool fov_tail_texel(uvec3 id, out vec3 d, out vec2 p, out float rho, out float s) {
	float k;
	bool used = fov_texel(vec2(id.xy), id.z, p, rho, s, k) && fovp.pic.w < PLACES;
	d = normalize((fovp.ray[id.z] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
	return used;
}

#if defined(TAIL_VIEW)
// An invocation a body and side of eye z's: its sector and its strips' and band's ranges into td
// (from ZoneSections' cull_img), and once the body's axes
// E3 and N (fov_tail_body); and TAIL's dispatch reset.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_WorkGroupID.z;
	int i = int(gl_LocalInvocationIndex);
#ifdef COPY_STRIDE
	if (v == 0u) for (int j = i; j < ta.counts.length(); j += 64) ta.counts[j] = 0u;
#endif
	if (i < 2 && v == 0u) td.along[i] = 0u;
	memoryBarrierBuffer();
	barrier();
	if (i == 0 && v == 0u) {
		for (int j = 0; j < 20; j += 4) {
			ta.args[j] = LIST_ROW;
			ta.args[j + 1] = 0u;
			ta.args[j + 2] = 1u;
			ta.args[j + 3] = 0u;
		}
	}
	int b = i >> 1, side = i & 1;
	if (b >= tk.n.x + tk.n.y) return;
	int o = int(v) * BODY_SLOTS + b;
	for (int k = 0; k <= TAIL_STRIPS; k++) td.rng[o * FOV_TAIL_RANGES + side * (TAIL_STRIPS + 1) + k] = vec2(1.0, 0.0);
	if (side == 0) {
		td.sec[o] = vec4(0.0);
		td.sec2[o] = vec4(0.0);
	}
	int i0 = ZONE_IMAGES;
	if (v == 0u && side == 0) {
		TailBody q = tail_body(b >= tk.n.x, tb.body[4 * b], tb.body[4 * b + 1], tb.body[4 * b + 2], tb.body[4 * b + 3].x);
		td.bod[2 * b] = q.E[2];
		td.bod[2 * b + 1] = q.E[3];
		// its place among its kind along the throat (a ray passes them in this order, or the other way)
		int first = q.cube ? tk.n.x : 0, last = q.cube ? tk.n.x + tk.n.y : tk.n.x;
		uint rank = 0u;
		for (int j = first; j < last; j++) {
			float w = tb.body[4 * j].w;
			if (w < q.C.w || (w == q.C.w && j < b)) rank++;
		}
		uint kind = q.cube ? 1u : 0u;
		td.rank[b] = rank;
		td.slots[kind * uint(BODY_SLOTS) + rank] = uint(b);
		// a tilted cube can extend along w by at most its bounding radius
		if (abs(q.C.w) + q.reach < g_prof.z - 1e-4) atomicOr(td.along[kind], 1u << rank);
	}
	vec4 at = imageLoad(zone_cull, ivec3(i0, b, v));
	if (at.w < 0.5 || any(notEqual(at.xyz, tb.body[4 * b].xyz))) return;
	vec4 bw = imageLoad(zone_cull, ivec3(i0 + 1, b, v));
	vec4 hd = imageLoad(zone_cull, ivec3(i0 + 3, b, v));
	float half_w = bw.z;
	if (side == 0) {
		vec4 ex = EYE(1, v), ey = EYE(2, v), ez = EYE(3, v);
		vec3 ax = fov_tail_axis(v);
		vec3 u = imageLoad(zone_cull, ivec3(i0 + 2, b, v)).xyz;
		vec3 b1 = vec3(dot(ex.yzw, u), dot(ey.yzw, u), dot(ez.yzw, u));
		b1 = normalize(b1 - dot(b1, ax) * ax);
		float w = min(half_w + TAIL_SECTOR_MARGIN, GEO_PI);
		td.sec[o] = vec4(b1, w);
		td.sec2[o] = vec4(cross(ax, b1), w >= GEO_PI ? -2.0 : geo_cos(w));
	}
	// a body round the axis: one sector, all of it
	if (side == 1 && half_w >= GEO_PI) return;
	bool strips = tk.n.z != 0 && hd.z > 0.5;
	vec2 kk = imageLoad(zone_cull, ivec3(i0 + 4, b, v)).xy;
	int K = int((side == 1 ? kk.y : kk.x) + 0.5);
	for (int k = 0; k <= TAIL_STRIPS; k++) {
		vec2 range = vec2(1.0, 0.0);
		if (strips) {
			if (k < TAIL_STRIPS && k >= K) continue;
			int j = k == TAIL_STRIPS ? K : k;
			vec4 tj = imageLoad(zone_cull, ivec3(i0 + 5 + j, b, v));
			vec2 sj = side == 1 ? tj.zw : tj.xy;
			if (k == TAIL_STRIPS) {
				range = hd.w > 0.5 ? vec2(bw.x, sj.y) : vec2(sj.x, bw.y);
			} else {
				range = sj;
			}
			range += vec2(-TAIL_STRIP_MARGIN, TAIL_STRIP_MARGIN);
		} else if (k == TAIL_STRIPS) {
			range = bw.xy + vec2(-TAIL_SECTOR_MARGIN, TAIL_SECTOR_MARGIN);
		} else {
			continue;
		}
		td.rng[o * FOV_TAIL_RANGES + side * (TAIL_STRIPS + 1) + k] = clamp(range, 0.0, GEO_PI);
	}
}
#elif defined(TAIL_TILES)
// An invocation a tile of 8 x 8 texels of eye z's: listed for TAIL_QUADS if a cone round its middle's
// ray through its corners' rays reaches into a sector and one of its ranges of any body (all of it a
// hair wider, against the warp's curving of a tile's edges between its corners).
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint v = gl_GlobalInvocationID.z;
	uvec2 nt = (uvec2(fovp.warp1[v].zw) + 7u) / 8u;
	uint t = gl_GlobalInvocationID.x;
	if (t >= nt.x * nt.y) return;
	uvec2 xy = uvec2(t % nt.x, t / nt.x);
	vec2 o = vec2(8u * xy);
	ivec2 a0, a1, a2, a3, a4;
	vec3 dc = fov_corner(o + 4.0, v, a0);
	vec3 d1 = fov_corner(o, v, a1), d2 = fov_corner(o + vec2(8.0, 0.0), v, a2);
	vec3 d3 = fov_corner(o + vec2(0.0, 8.0), v, a3), d4 = fov_corner(o + 8.0, v, a4);
	if (any(greaterThanEqual(abs(a0 + a1 + a2 + a3 + a4), ivec2(5)))) return;
	float c = min(min(dot(dc, d1), dot(dc, d2)), min(dot(dc, d3), dot(dc, d4)));
	float rad = 1.25 * geo_acos(clamp(c, -1.0, 1.0)) + 1e-4;
	vec3 ax = fov_tail_axis(v);
	float chi = geo_acos(clamp(dot(dc, ax), -1.0, 1.0));
	// the azimuths the cone spans round the axis, off its middle's
	float sc = sin(chi);
	float dphi = chi > rad && GEO_PI - chi > rad ? asin(min(sin(rad) / sc, 1.0)) : GEO_PI;
	// Keep the ranges the cone meets, in body order. Texels then test just those exact sectors
	// and intervals. A tile has at most one mask per body, with one bit per range.
	uint base = 0u, bodies = 0u;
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
				vec2 rg = td.rng[ob * FOV_TAIL_RANGES + r];
				if (rg.x <= rg.y && chi + rad >= rg.x && chi - rad <= rg.y) mask |= 1u << r;
			}
		}
		if (mask == 0u) continue;
		if (bodies == 0u) {
			uint i = atomicAdd(ta.args[3], 1u);
			base = i * FOV_TILE_WORDS;
			atomicMax(ta.args[1], LIST_ROWS(i + 1u, 4u));
		}
		uint item = (uint(b) << FOV_TAIL_RANGES) | mask;
		if (bodies < TILE_INLINE) td.lists[base + 1u + bodies] = item;
		else imageStore(pick_img, ivec3(2u * fov_tail_xy(xy, bodies - TILE_INLINE), v), uvec4(item, 0u, 0u, 0u));
		bodies++;
	}
	if (bodies > 0u) td.lists[base] = xy.x | (xy.y << 12) | (v << 24) | (bodies << 25);
}
#elif defined(TAIL_QUADS)
// A workgroup four tiles TAIL_TILES listed (a wave of sixteen would leave the most of the headset's
// wave idle), an invocation a quad of 2 x 2 texels of one: each texel's bodies into pick_img
// (fov_tail_bodies), and the quad listed for each of TAIL's passes that has one of them, so that TAIL's
// waves hold only quads where the tail can be, and of one kind of body, as a rasterizer's hold only
// those a primitive covers (a wave of two kinds would go through both searches).
// Reserve a contiguous run for these four tiles. One bit per lane in each list:
// two masks cover all 64 lanes. Nearby texels then tend to execute their search
// together, including those close to the limit with many candidate turns.
shared uint s_mask[8];
shared uint s_base[4];
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint t = 4u * LIST_GROUP + (gl_LocalInvocationIndex >> 4);
	uint lane = gl_LocalInvocationIndex;
	if (lane < 8u) s_mask[lane] = 0u;
	bool valid = t < ta.args[3];
	uint start = t * FOV_TILE_WORDS, tile = valid ? td.lists[start] : 0u;
	uint v = (tile >> 24) & 1u, l = lane & 15u;
	uint bodies = tile >> 25, base = (lane >> 4) * uint(BODY_SLOTS);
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
		uvec2 w = fov_tail_bodies(d, v, ax, base, bodies);
		imageStore(pick_img, ivec3(id), uvec4(w, 0u, 0u));
		picks |= w;
	}
	uint bit = 1u << (lane & 31u);
	uint lists = 0u;
	for (uint kind = 0u; kind < 2u; kind++) {
		for (uint c = 0u; c < 2u; c++) {
			if ((picks[kind] & (c == 0u ? td.along[kind] : ~td.along[kind])) == 0u) continue;
			uint slot = 2u * c + kind;
			atomicOr(s_mask[2u * slot + (lane >> 5)], bit);
			lists |= 1u << slot;
		}
	}
	barrier();
	if (lane < 4u) {
		uint count = bitCount(s_mask[2u * lane]) + bitCount(s_mask[2u * lane + 1u]);
		if (count != 0u) {
			uint a = 4u + 4u * lane;
			uint first = atomicAdd(ta.args[a + 3u], count);
			s_base[lane] = first;
			atomicMax(ta.args[a + 1u], LIST_ROWS(first + count, 16u));
		}
	}
	barrier();
	while (lists != 0u) {
		uint slot = findLSB(lists);
		lists &= lists - 1u;
		uint i = s_base[slot] + bitCount(s_mask[2u * slot + (lane >> 5)] & (bit - 1u));
		if (lane >= 32u) i += bitCount(s_mask[2u * slot]);
		td.lists[fov_tail_quad(slot, i)] = q.x | (q.y << 12) | (v << 24);
	}
}
#else
// TAIL: a workgroup 16 quads TAIL_QUADS listed for its pass, each over what the passes before left (the
// texture's alpha the way to what a texel shows), an invocation a texel of one: the 2 x 2 texels of a
// quad side by side, as a fragment shader's.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_e[64];
// the texel of invocation lq of a workgroup in quad (as TAIL_QUADS lists it)
uvec3 fov_tail_id(uint quad, uint lq) {
	return uvec3(2u * uvec2(quad & 0xfffu, (quad >> 12) & 0xfffu) + uvec2(lq & 1u, (lq >> 1) & 1u), quad >> 24);
}

void main() {
	uint lq = gl_LocalInvocationIndex;
	uint qi = 16u * LIST_GROUP + (lq >> 2);
	const uint kind = uint(TAIL_CUBES);
#ifdef TAIL_CYLINDER
	const uint pass_ = kind;
#else
	const uint pass_ = 2u + kind;
#endif
	bool listed = qi < ta.args[7u + 4u * pass_];
	uint quad = listed ? td.lists[fov_tail_quad(pass_, qi)] : 0u;
	uint v = quad >> 24;
	vec3 d = vec3(0.0);
	vec2 p;
	float rho, s;
	bool used = listed && fov_tail_texel(fov_tail_id(quad, lq), d, p, rho, s);
	// The nearest way into a body: its slot (-1: none) and what tail_hit takes. The bodies in the order
	// the ray passes them, so that the first met as a rule hides the rest: those that start past it cost
	// no search.
	int hit = -1;
	float best = used ? imageLoad(out_img, ivec3(fov_tail_id(quad, lq))).a : FOV_SKY;
	uint mask = used ? imageLoad(pick_img, ivec3(fov_tail_id(quad, lq)))[kind] : 0u;
#ifdef TAIL_CYLINDER
	const bool far = false;
	mask &= td.along[kind];
#else
	const bool far = true;
	mask &= ~td.along[kind];
#endif
#ifdef COUNT_COPIES
	uint ranges = uint(bitCount(mask));
#endif
	TailRay z;
	vec4 ev = EYE(0, v);
	vec4 D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	if (mask != 0u && !tail_ray(ev.x, EYE(4, v).xyz, ev.yzw, D, TAIL_PSI_MIN, far, z)) mask = 0u;
	float y = 0.0, ang = 0.0, psi = 0.0;
	int on = 0;
	while (mask != 0u) {
		int r = z.dl > 0.0 ? findLSB(mask) : findMSB(mask);
		mask &= ~(1u << uint(r));
		int b = int(td.slots[kind * uint(BODY_SLOTS) + uint(r)]);
		// Nothing of it nearer than its bounding ball's near end along the throat. Leave room for
		// rounding and for the entry's tolerance.
		float near = (tb.body[4 * b].w - z.el) * z.dl - (TAIL_CUBES == 1 ? 2.0 : TAIL_REACH) * tb.body[4 * b + 3].x - 1e-3;
#ifdef TAIL_CYLINDER
		if (near > z.y0) near = z.at0.y + (near - z.y0) * z.cyl.y;
#endif
		if (near > best) continue;
		TailBody q = fov_tail_body(b);
		float y1, ang1, psi1;
		int on1;
		if (!tail_meet(z, q, TAIL_PSI_MIN, -1e9, 1e9, far, y1, ang1, psi1, on1)) continue;
		float len = tail_len(z, y1, on1);
		if (!geo_finite(len) || len >= best) continue;
		best = len;
		hit = b;
		y = y1;
		ang = ang1;
		psi = psi1;
		on = on1;
	}
#ifdef COUNT_COPIES
	count_texel(ranges, v, hit, uint(floor(psi / GEO_PI)));
#endif
	// lit as body.gdshaderinc lights a mesh, and for a cube its dark edges' measure (look_box_edge), whose
	// differences within the quad stand for a fragment shader's fwidth
	vec3 col = vec3(0.0);
	float edge = -1.0;
	if (hit >= 0) {
		TailBody q = fov_tail_body(hit);
		vec4 P, arrive;
		float len;
		tail_hit(z, y, ang, on, P, arrive, len);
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
		vec4 nn;
		if (q.cube) {
			vec3 box = vec3(dot(qd, q.E[0]), dot(qd, q.E[1]), dot(qd, q.E[2])) / q.size;
			vec3 ab = abs(box);
			int f = ab.x >= ab.y && ab.x >= ab.z ? 0 : (ab.y >= ab.z ? 1 : 2);
			nn = q.E[f] - dot(q.E[f], Np) * Np;
			nn *= box[f] < 0.0 ? -1.0 : 1.0;
			edge = look_box_edge(box);
		} else {
			nn = qd - dot(qd, Np) * Np;
		}
		nn *= inversesqrt(max(dot(nn, nn), 1e-12));
		col = look_body(tb.body[4 * hit + 3].yzw, dot(nn, sh), dot(nn, uh), -dot(nn, arrive), l);
		// The floor hides what is under it by the way to it, but where a body stands on it the two
		// ways differ by rounding alone.
		if (!geo_finite(col.r + col.g + col.b) || P.z + g_lift < 0.0) hit = -1;
	}
#if TAIL_CUBES == 1
	s_e[lq] = vec4(edge, float(hit), 0.0, 0.0);
	barrier();
#endif
	if (hit < 0) return;
#if TAIL_CUBES == 1
	{
		// the quad's texels: 0 (x, y), 1 (x + 1, y), 2 (x, y + 1), 3 (x + 1, y + 1)
		uint qb = lq & ~3u, row = qb + (lq & 2u), cl = qb + (lq & 1u);
		float dx = s_e[row + 1u].y == s_e[row].y ? s_e[row + 1u].x - s_e[row].x : 0.0;
		float dy = s_e[cl + 2u].y == s_e[cl].y ? s_e[cl + 2u].x - s_e[cl].x : 0.0;
		float fw = max(abs(dx) + abs(dy), 1e-5);
		col *= mix(0.45, 1.0, clamp((edge - 0.04) / fw + 0.5, 0.0, 1.0));
	}
#endif
	uvec3 id = fov_tail_id(quad, lq);
	if (fovp.pic.z > 0.5) {
		vec2 p;
		float rho, s, k;
		fov_texel(vec2(id.xy), id.z, p, rho, s, k);
		col = fov_tinted(col, s);
	}
	imageStore(out_img, ivec3(id), fov_pixel(col, best));
}
#endif
#else
// The parabola of u and v, -1..1 across a tile: q[0] + q[1] u + q[2] v + q[3] u v + q[4] u^2 + q[5] v^2
vec4 tile_value(vec4 q[6], vec2 u) {
	return q[0] + u.x * (q[1] + u.y * q[3] + u.x * q[4]) + u.y * (q[2] + u.y * q[5]);
}

// The way across the zone of a ray that enters it (geo_exit_ray), by its eye's row, if that holds it; spread: geo_xt_spread's
bool fov_way(uint v, vec4 e, float b, float gap, float sigma, bool outward, out vec3 w, out float spread) {
	int k, row = 2 * int(v) + (outward ? 0 : 1);
	float ale = abs(e.x), x = geo_xt_place(ale, b, gap, sigma, EYE_OF(ends, v).xy, k);
	vec4 a = imageLoad(xt_img, ivec2(k, row)), c = imageLoad(xt_img, ivec2(k + 1, row));
	w = geo_xt_way(a, c, x, ale, b, sigma, outward);
	spread = geo_xt_spread(a, c, ale, b, gap, sigma, outward);
	return a.w > 0.5;
}
// A ray whose way the row does not hold, for those that take no geo_exit_way for it: a program with that takes the headset a tenth longer. Next to the photon sphere (by sigma) it
// makes turns without end, and any will do. From an eye out of the zone it only grazes it: straight. Along the sphere of an eye in it the row is off by less than a tenth of a
// thousandth of a radian
#define NEXT_TO 1e-3
#define FOV_ENDLESS(sigma) (abs((sigma) - g_prof2.y) < NEXT_TO)
bool fov_way(uint v, vec4 e, float b, float gap, float sigma, bool outward, out vec3 w) {
	float spread;
	return fov_way(v, e, b, gap, sigma, outward, w, spread);
}

// from a place in the picture straight into the tangent space at the eye (geo_exit_ray takes the ray of any length)
mat3x4 fov_rays(uint v) { return mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat3(EYE_OF(fovp.ray, v)); }

#if defined(NEAR) || defined(WINDOWS) || defined(BODIES)
#define SUNS 32         // the suns' places after the bodies'
float sheet_of(int i) { return (i < SUNS ? i < int(lens_n.x) : i == SUNS) ? 1.0 : -1.0; }
// Its middle, and how far from there it reaches
vec3 place_of(int i, out float reach) {
	reach = i < SUNS ? lens_cull[(i & ~3) + 3][i & 3] : LENS_FAR * LOOK_SUN_SIN;
	return i < SUNS ? lens_body[4 * i].xyz : LENS_FAR * lens_sun(sheet_of(i));
}
// Body i of the lens list, or a sun
void thing_of(int i, out int kind, out vec3 c, out mat3 E, out vec3 size, out vec3 albedo, out float sheet) {
	E = mat3(1.0);
	albedo = min(1.2 * LOOK_SUN, vec3(1.0));
	if (i >= SUNS) {
		kind = 0;
		sheet = i == SUNS ? 1.0 : -1.0;
		c = LENS_FAR * lens_sun(sheet);
		size = vec3(LENS_FAR * LOOK_SUN_SIN);
		return;
	}
	vec4 r0 = lens_body[4 * i], r1 = lens_body[4 * i + 1], r2 = lens_body[4 * i + 2], r3 = lens_body[4 * i + 3];
	kind = int(r0.w + 0.5);
	c = r0.xyz;
	E = mat3(r1.xyz, r2.xyz, cross(r1.xyz, r2.xyz));
	size = kind == 3 ? vec3(r1.ww, r3.w) : vec3(r1.w, r2.w, r3.w);
	albedo = r3.rgb;
	sheet = i < int(lens_n.x) ? 1.0 : -1.0;
}
#endif
#if defined(WINDOWS) || defined(BODIES)
// How far over the floor a body's lowest point is (its middle c, axes and size), a hair over that: one that stands on it is not under it by the sums' last digits. Under it
// a body has only what falls into the pit of a throat as that comes down
float low_of(int kind, vec3 c, mat3 E, vec3 size) { return c.z + g_lift + 1e-3 - lens_reach(kind, size, vec3(E[0].z, E[1].z, E[2].z)); }
#endif
#if defined(NEAR) || defined(BODIES)
// The first of those left, a bit each: bodies, then suns
int next_of(inout uvec2 left) {
	int i = left.x != 0u ? findLSB(left.x) : SUNS + findLSB(left.y);
	if (left.x != 0u) left.x &= left.x - 1u;
	else left.y &= left.y - 1u;
	return i;
}
#endif
#if defined(SORT) || defined(PROBE) || defined(NEAR)
// Each invocation of a group gives `many` tiles to the list l (NONE: none) and learns the place of the first. A counter is touched once a
// group and list: on the headset the atomics of all invocations on one word cost as much as SORT's work.
shared uint s_many[NONE];
shared uint s_first[NONE];
uint list_join(uint l, uint many) {
	uint i = gl_LocalInvocationIndex, at = 0u;
	if (i < NONE) s_many[i] = 0u;
	barrier();
	if (l < NONE) at = atomicAdd(s_many[l], many);
	barrier();
	if (i < NONE && s_many[i] > 0u) {
		uint n = atomicAdd(cut.list[i][3], s_many[i]), per = i < LEFT ? 64u : 1u;
		s_first[i] = n;
		n += s_many[i];
		atomicMax(cut.list[i][0], min((n + per - 1u) / per, LIST_ROW));
		atomicMax(cut.list[i][1], LIST_ROWS(n, per));
	}
	barrier();
	return l < NONE ? s_first[l] + at : 0u;
}
#endif

#if defined(SORT) || defined(NEAR)
// What the lenses never show of each eye's picture, by squares of the plane a metre ahead of the eye (foveation.gd's set_hidden): a bit each, 1 if hidden
layout(set = 0, binding = 9, std140) uniform Hidden {
	uvec4 squares[2 * HIDDEN_SIDE * HIDDEN_SIDE / 128];
} hidden;
// Whether they hide all of the tile whose corners' rays these are
bool hidden_tile(uint v, vec3 a, vec3 b, vec3 c, vec3 d) {
	mat4x2 at = mat4x2(a.xy / -a.z, b.xy / -b.z, c.xy / -c.z, d.xy / -d.z);
	vec2 lo = min(min(at[0], at[1]), min(at[2], at[3])), hi = max(max(at[0], at[1]), max(at[2], at[3]));
	ivec2 i0 = clamp(ivec2((lo / HIDDEN_REACH * 0.5 + 0.5) * float(HIDDEN_SIDE)), 0, HIDDEN_SIDE - 1), i1 = clamp(ivec2((hi / HIDDEN_REACH * 0.5 + 0.5) * float(HIDDEN_SIDE)), 0, HIDDEN_SIDE - 1);
	// (one that is seen mostly ends at its first square)
	for (int y = i0.y; y <= i1.y; y++) for (int x = i0.x; x <= i1.x; x++) {
		uint n = (v * uint(HIDDEN_SIDE) + uint(y)) * uint(HIDDEN_SIDE) + uint(x);
		if ((hidden.squares[n >> 7][(n >> 5) & 3u] & (1u << (n & 31u))) == 0u) return false;
	}
	return true;
}
#endif

#if defined(SORT)
// An invocation a tile of 8 x 8: a cone round its middle's ray that holds two texels past the tile too, as the quad filters between
// neighbouring texels
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
shared uint s_list[64];
void main() {
	uint v = gl_GlobalInvocationID.z, i = gl_LocalInvocationIndex;
	uvec2 xy = gl_GlobalInvocationID.xy;
	vec2 o = vec2(8u * xy);
	ivec2 a0, a1, a2, a3, a4;
	vec3 mid = fov_corner(o + 4.0, v, a0);
	vec3 d1 = fov_corner(o - 2.0, v, a1), d2 = fov_corner(o + vec2(10.0, -2.0), v, a2);
	vec3 d3 = fov_corner(o + vec2(-2.0, 10.0), v, a3), d4 = fov_corner(o + 10.0, v, a4);
	bool none = any(greaterThanEqual(o, fovp.warp1[0].zw)) || any(greaterThanEqual(abs(a0 + a1 + a2 + a3 + a4), ivec2(5))) || fovp.pic.w < ALONE && hidden_tile(v, d1, d2, d3, d4);
	float rad = 1.02 * max(max(length(d1 - mid), length(d2 - mid)), max(length(d3 - mid), length(d4 - mid)));
	vec4 e = EYE(0, v), D = mid.x * EYE(1, v) + mid.y * EYE(2, v) + mid.z * EYE(3, v);
	float re = EYE(4, v).x, sa = length(D.yzw), chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x);     // off the outward radial
	// A circle of the eye's view where what it sees changes at once goes through the cone: the photon sphere's (or the crease's), and from
	// outside the edge of the zone. A small one can lie between the tile's rays.
	vec2 rims = vec2(g_prof2.z, g_prof2.x), root = sqrt(max((re - rims) * (re + rims), 0.0));
	bool rim = abs(GEO_PI - chi - geo_atan2(rims.x, root.x)) < rad || (abs(e.x) >= g_prof.w && abs(GEO_PI - chi - geo_atan2(rims.y, root.y)) < rad);
	// Its rays are clear of the floor if their planes' z are between the numbers of all their angles. The planes turn round the radial direction by
	// up to turn from the middle one's, and that z is up at most, times the cosine of the plane's angle from there.
	int k0 = clamp(int((chi - rad) * float(CLEAR_BINS) / GEO_PI), 0, CLEAR_BINS - 1), k1 = clamp(int((chi + rad) * float(CLEAR_BINS) / GEO_PI), 0, CLEAR_BINS - 1);
	vec2 clear = vec2(-1e9, 1e9);
	if (g_lift < g_prof2.x) for (int k = k0; k <= k1; k++) {       // (else the whole zone is over the floor, and CLEAR is not run)
		vec2 c = imageLoad(xt_img, ivec2(k, 4 + int(v))).xy;
		clear = vec2(max(clear.x, c.x), min(clear.y, c.y));
	}
	float up = sqrt(max(1.0 - e.w * e.w, 0.0)), plane = geo_acos(clamp(D.w / max(sa * up, 1e-6), -1.0, 1.0));
	float turn = sa > rad ? 0.5 * GEO_PI - geo_acos(rad / sa) : GEO_PI;
	bool above = up * geo_sincos(min(plane + turn, GEO_PI)).y > clear.x && up * geo_sincos(max(plane - turn, 0.0)).y < clear.y;
	// Or, from outside, if they all come to the floor before the zone, then what is in it does not matter: at the height of the least steep
	// of them where the first of them would enter it (nearest the centre, but for the cone)
	float in_ = max(GEO_PI - chi - rad, 0.0), s_ = re * geo_sincos(in_).x;
	float to = re * geo_sincos(in_).y - sqrt(max((g_prof2.x - s_) * (g_prof2.x + s_), 0.0));
	bool before = abs(e.x) >= g_prof.w && s_ < g_prof2.x && re * e.w + g_lift + to * min((e.x < 0.0 ? -D.x : D.x) * e.w + D.w + rad, 0.0) < 0.0;
	uint may = (above || before) && fovp.pic.w < ALONE ? 0u : 1u;
	bool many = fovp.room.x >= fovp.room.y;
	uint l = none ? NONE : (rim && !before) || fovp.pic.w >= ALONE || !many && may == 0u ? (may == 0u ? LEFT + v : LEFT_MAY) : NARROW + may;
	// four of a kind that are narrow go as one: the narrower, the more often the nine rays do
	uint first = i & ~9u, narrow = rad < WIDE_CONE && many ? 16u : 0u;
	s_list[i] = l + narrow;
	barrier();
	bool one = narrow != 0u && (l & ~1u) == NARROW && s_list[first] == s_list[i] && s_list[first + 1u] == s_list[i] && s_list[first + 8u] == s_list[i]
			&& s_list[first + 9u] == s_list[i];
	if (one) l = i == first ? WIDE + may : NONE;
	uint n = list_join(l, 1u);
	if (l < NONE) cut.tiles[l * ROOM + n] = xy.x | (xy.y << 10) | (v << 20) | (one ? TILE_WIDE : 0u);
}
#elif defined(PROBE)
// What a tile's texels show is worked out from where nine of its rays come to, if nothing else can be between them: no other thing's
// edge, no nearer floor, no image after another turn round the throat. (The bodies past the zone and the suns are drawn over it: NEAR.) A plane seen in perspective, and so the flat floor, has its place over
// the way and 1 over the way linear across the picture: such ratios of parabolas fit it at any slant. In the zone they fit it where it bends little
// over the tile. It is the place that is smooth, w too, not the pattern (|w| has a crease in the middle of the throat).
// An invocation a tile. (An invocation a ray, the nine put together through shared memory, takes the headset three times as long where no floor is
// searched for, and no less where it is.)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// what a ray came to
#define MET_WHERE 3u        // geo_floor's: 0 past the zone, 1 in it, 2 before it or without it
#define MET_FLOOR 4u        // the floor, else the sky
#define MET_A 8u            // on universe A's side
void main() {
	uint listed = 64u * LIST_GROUP + gl_LocalInvocationIndex, from_list = work.list.x;
	bool on = listed < cut.list[from_list][3];
	uint tile = on ? cut.tiles[from_list * ROOM + listed] : 0u, v = TILE_EYE(tile);
	bool wide = (tile & TILE_WIDE) != 0u;
	float half_ = wide ? 7.5 : 3.5, h = geo_h();
	mat3x4 rays = fov_rays(v);
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz;
	// the nine's sums for the least squares: over the corners, of the place by 1, u, v and u v; over the two half way along u by 1 and u's sign; along v
	vec4 middle = vec4(0.0), c1 = vec4(0.0), cu = vec4(0.0), cv = vec4(0.0), cuv = vec4(0.0), a1 = vec4(0.0), au = vec4(0.0), b1 = vec4(0.0), bv = vec4(0.0);
	vec3 px = vec3(0.0);        // the texels' size by the corners': in the middle, its change to the right edge and to the lower one
	vec3 first = vec3(0.0), from0 = vec3(0.0), dir0 = vec3(0.0);
	float side0 = 1.0, turn0 = 0.0;
	vec2 far = vec2(0.0), lows = vec2(1e9, -1e9);
	uint met0 = 0u;
	bool one = true, deep = false;
	for (int k = 0; k < 9; k++) {
		// the middle, the corners, half way from the middle to the edges
		vec2 u = k == 0 ? vec2(0.0) : k < 5 ? vec2((k & 1) * 2 - 1, k < 3 ? -1 : 1) : k < 7 ? vec2(float(k) - 5.5, 0.0) : vec2(0.0, float(k) - 7.5);
		vec2 p;
		float rho, s, across;
		fov_texel(vec2(8u * TILE_AT(tile)) + half_ * (1.0 + u), v, p, rho, s, across);
		vec4 D = rays * vec3(p * (2.0 / fovp.pic.xy) - 1.0, 1.0);
		vec3 t;
		float ca, sa, b, gap, sigma;
		bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, t, b, gap, sigma);
		// its straight way past the zone, or from the eye
		vec3 from = eye.x * e.yzw, dir = ca * e.yzw + sa * t;
		float side = e.x < 0.0 ? -1.0 : 1.0, way = 0.0, turn = 0.0;
		uint met = 2u;
		vec4 place = vec4(0.0);     // x, y and wd (GeoFloor) of the floor, or the sky's direction; and 1 over the way there
		if (lensed) {
			vec3 w;
			bool told = fov_way(v, e, b, gap, sigma, ca >= 0.0, w);
#ifdef FLOOR_IN_ZONE
			GeoFloor f;
			met = uint(geo_floor(e.x, eye, e.yzw, t, ca, sa, b, gap, sigma, w.x, f));
			if (f.low < 1e8) lows = vec2(min(lows.x, f.low), max(lows.y, f.low));
			if (met == 1u) {
				vec2 sc = geo_sincos(f.psi);
				side = f.l < 0.0 ? -1.0 : 1.0;
				place = vec4(f.r * (sc.y * e.yz + sc.x * t.xy), f.wd, 1.0 / max(f.way, 1e-4));
				turn = f.psi;
				met |= MET_FLOOR;
				deep = true;
			}
#else
			if (!(abs(e.x) >= g_prof.w && geo_floor_first(eye, e.yzw, t, ca, sa, geo_to_zone(eye, b, gap).x))) met = 0u;
#endif
			if (met != 2u && !told) one = false;
			if (met == 0u) {
				if (w.z > 0.5) side = -side;
				geo_exit_at(e.yzw, t, b, w.x, from, dir);
				way = w.y;
				turn = w.x;
			}
		}
		if ((met & MET_WHERE) != 1u) {
			if (dir.z < 0.0) {
				float to = (-g_lift - from.z) / dir.z;
				place = vec4(from.xy + to * dir.xy, 0.0, 1.0 / max(way + to, 1e-4));
				met |= MET_FLOOR;
			} else place = vec4(dir, 1.0);
			// in the zone a tile may show both halves of the throat, past it but one universe
			if (side > 0.0) met |= MET_A;
		}
		if (k == 0) {
			met0 = met;
			turn0 = turn;
			side0 = side;
			first = place.xyz;
			from0 = from;
			dir0 = dir;
		}
		one = one && met == met0 && abs(turn - turn0) <= 0.5;
		far = max(far, vec2(length(from - from0), length(dir - dir0)));
		// w off the middle one's, by how far each is from its own sheet's: far from the middle of a long throat w itself has not the digits
		vec3 off = place.xyz - first;
		if ((met0 & MET_FLOOR) != 0u) off.z = side == side0 ? side * (first.z - place.z) : side * (h - place.z) - side0 * (h - first.z);
		vec4 q = vec4(off * place.w, place.w);
		if (k == 0) middle = q;
		else if (k < 5) {
			c1 += q;
			cu += u.x * q;
			cv += u.y * q;
			cuv += u.x * u.y * q;
			px += 0.25 * sqrt(s * across) * vec3(1.0, u);
		} else if (k < 7) {
			a1 += q;
			au += sign(u.x) * q;
		} else {
			b1 += q;
			bv += sign(u.y) * q;
		}
	}
	bool ground = (met0 & MET_FLOOR) != 0u;
	vec4 sum = c1 + a1 + b1 + middle, uu = c1 + 0.25 * a1, vv = c1 + 0.25 * b1;
	vec4 fit[6];
	fit[0] = (65.0 / 261.0) * sum - (4.0 / 29.0) * (uu + vv);
	fit[1] = (cu + 0.5 * au) / 4.5;
	fit[2] = (cv + 0.5 * bv) / 4.5;
	fit[3] = 0.25 * cuv;
	fit[4] = (120.0 * uu - 112.0 * vv - 4.0 * sum) / 29.0;
	fit[5] = (120.0 * vv - 112.0 * uu - 4.0 * sum) / 29.0;
	// Nine values and six numbers: what the parabola misses has three parts, one the most at the middle and one along each of u and v, the most half
	// way to the edge, where the first has 8/28 of its own. Each coordinate has to go through the nine within a hundredth of its own change over a
	// texel: the floor's pattern changes by up to 90 of 255 across an edge a texel wide, so that is less than one. It shows by
	// exp(-way / LOOK_HAZE) of itself through the haze, and so do its errors. The sky
	// changes so slowly that a twentieth shows nowhere.
	vec4 most = abs(c1 - 8.0 * (a1 + b1) + 28.0 * middle) * (28.0 / 1044.0);
	vec4 miss = max(most, (8.0 / 28.0) * most + max(abs(cu - 4.0 * au), abs(cv - 4.0 * bv)) / 9.0);
	vec3 reach = (abs(fit[1].xyz) + abs(fit[2].xyz)) / middle.w;       // half its change over the tile
	float haze = ground ? exp(min(1.0 / (middle.w * LOOK_HAZE), 20.0)) : 1.0;
	vec3 may = (ground ? 0.01 : 0.05) * max(reach / half_, vec3(1e-4)) * haze + 1e-6 * abs(first);
	one = one && all(lessThanEqual((miss.xyz + 0.5 * reach * miss.w) / middle.w, may)) && miss.w <= 2e-3 * middle.w * (ground ? 1.0 + 0.02 * haze : 1.0);
	// Not where another ray of the tile may meet the floor first: these pass over it on their way by no more than they differ. (Where only some of
	// them come over it at all, the nearer floor and what is past it run together: a slip there shows nowhere)
	one = one && (lows.x > 1e8 || lows.x > 0.5 * (lows.y - lows.x) + 1e-3);
	// Nor where a body may be in the light's way past the zone, four at a time (lens_cull). The body is drawn over the tile whichever way that is worked out (NEAR), but the
	// search for the floor does not fit the headset's cache of instructions, and how this program happens to lie there decides its time: without these lines
	// the speed check's low throats took it a twentieth of a millisecond more, up to a tenth
	if (one && (met0 & MET_WHERE) == 0u) {
		far *= 1.25;
		int i0 = side0 > 0.0 ? 0 : int(lens_n.x), i1 = i0 + int(side0 > 0.0 ? lens_n.x : lens_n.y);
		for (int g = i0 & ~3; one && g < i1; g += 4) {
			vec4 x = lens_cull[g] - from0.x, y = lens_cull[g + 1] - from0.y, z = lens_cull[g + 2] - from0.z, r = lens_cull[g + 3];
			vec4 to = max(x * dir0.x + y * dir0.y + z * dir0.z, vec4(0.0));
			x -= to * dir0.x;
			y -= to * dir0.y;
			z -= to * dir0.z;
			vec4 near = r + far.x + far.y * (to + r);
			ivec4 b = g + ivec4(0, 1, 2, 3);
			one = uvec4(lessThan(x * x + y * y + z * z, near * near)) * uvec4(greaterThanEqual(b, ivec4(i0))) * uvec4(lessThan(b, ivec4(i1))) == uvec4(0u);
		}
	}
	// A wide tile's quarters are tried by themselves. A narrow one's texels take a ray each, with the search if one of the nine met the floor in the zone
	uint many = wide ? 4u : 1u, l = !on ? NONE : one ? (wide ? FILLS_WIDE : FILLS) : wide ? NARROW + (from_list & 1u) : deep ? LEFT_FLOOR : (from_list & 1u) != 0u ? LEFT_MAY : LEFT + v;
	uint n = list_join(l, many);
	if (l < FILLS_WIDE) for (uint j = 0u; j < many; j++) cut.tiles[l * ROOM + n + j] = (tile & ~TILE_WIDE) + (j & 1u) + ((j >> 1) << 10);
	if (l != FILLS_WIDE && l != FILLS) return;
	uint r = FILL_ROW(l, n);
	for (uint j = 0u; j < 6u; j++) fills[r + j] = floatBitsToUint(fit[j]);
	fills[r + 6u] = uvec4(floatBitsToUint(first), tile | (ground ? FILL_FLOOR : 0u) | (side0 > 0.0 ? FILL_A : 0u));
	fills[r + 7u] = uvec4(floatBitsToUint(px), 0u);
}
#elif defined(NEAR)
// An invocation a tile of 8 x 8: whether a body past the zone or a sun may show in it, by where the rays of its middle and corners go. Few tiles have any, and
// that every ray should ask for all the bodies took longer than all else of it. Where the floor may be in the zone it runs after the texture: under the throat's
// floor it hides most of what is past it.

// Whether thing i may show in a tile, by the rays of its middle and corners (o: where each is nearest to the throat's centre, d; w: how far round that it leaves): whether a
// line parts it from the tile, one of the tile's edges or of the rays' own frame (u, nu), where they go by it. If they hardly turn from one another that is in the plane across
// the middle one at the thing's middle. If they do (turning), how far round the centre each leaves from the one of its plane that would pass the middle, and how far its
// plane passes it: the thing is there as large as the ball round it, and once more a turn on.
bool tile_meets(int i, vec3 en, vec3 o[5], vec3 d[5], float w[5], vec3 u, vec3 nu, float wide, bool turning) {
	int kind;
	vec3 c, size, albedo;
	mat3 E;
	float sheet, ball, scale = 0.0, first = 0.0;
	thing_of(i, kind, c, E, size, albedo, sheet);
	place_of(i, ball);
	float to = dot(c, d[0]);
	vec2 p[5];
	LOOP for (int k = 0; k < 5; k++) {
		if (turning) {
			vec3 across = cross(o[k], d[k]);
			float b = length(across);
			across /= max(b, 1e-6);
			vec2 at = vec2(dot(c, en), dot(c, cross(across, en)));
			float past = sqrt(max(dot(at, at) - b * b, 1e-6)), off = geo_atan2(at.y, at.x) + geo_atan2(b, past);
			if (past < 2.0 * ball) return true;
			if (k == 0) {
				scale = past;
				first = off;
				first -= 2.0 * GEO_PI * round((off - w[0]) * (0.5 / GEO_PI));
			}
			off -= 2.0 * GEO_PI * round((off - first) * (0.5 / GEO_PI));
			p[k] = vec2(scale * (w[k] - off), -dot(c, across));
		} else {
			vec3 q = o[k] + (to - dot(o[k], d[0])) / max(dot(d[k], d[0]), 0.1) * d[k] - c;
			p[k] = vec2(dot(q, u), dot(q, nu));
		}
	}
	// half the tile along its sides, and by how much its rays are no plane's
	vec2 m = 0.25 * (p[1] + p[2] + p[3] + p[4]), S = 0.25 * (p[1] - p[2] + p[3] - p[4]), T = 0.25 * (p[3] + p[4] - p[1] - p[2]);
	vec2 bend = 2.0 * abs(p[0] - m) + abs(0.25 * (p[1] - p[2] - p[3] + p[4])) + (turning ? 0.0 : wide * length(size));
	vec2 least = min(min(p[1], p[2]), min(p[3], p[4])), most = max(max(p[1], p[2]), max(p[3], p[4])), half_ = 0.55 * (most - least) + vec2(0.05 * scale, 0.0), mid = 0.5 * (least + most);
	bool apart = false, on = false;
	LOOP for (int k = 0; k < 4; k++) {
		vec2 g = k == 0 ? vec2(1.0, 0.0) : k == 1 ? vec2(0.0, 1.0) : k == 2 ? vec2(-S.y, S.x) : vec2(-T.y, T.x);
		float reach = turning || kind == 0 ? (turning ? 1.2 * ball : size.x) * length(g) : lens_reach(kind, size, (g.x * u + g.y * nu) * E), at = dot(m, g);
		if (turning && k < 2) {
			// (the farther a ray is from the photon sphere the less it turns: no ray of the tile turns more than some corner's or less)
			reach += dot(half_, g);
			at = dot(mid, g);
		} else reach += 1.1 * (abs(dot(S, g)) + abs(dot(T, g))) + dot(bend, abs(g));
		apart = apart || abs(at) > reach;
		on = on || abs(at - (p[0].x < 0.0 ? -1.0 : 1.0) * 2.0 * GEO_PI * scale * g.x) > reach;
	}
	return !apart || turning && !on;
}
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint v = gl_GlobalInvocationID.z;
	uvec2 xy = gl_GlobalInvocationID.xy;
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz, en = e.yzw, d[5], o_[5], dir_[5], o0, dir0, nu0;
	ivec2 out_ = ivec2(0);
	LOOP for (int k = 0; k < 5; k++) {
		ivec2 a;
		d[k] = fov_corner(vec2(8u * xy) + (k == 0 ? vec2(4.0) : vec2(8 * (k & 1), k < 3 ? 0 : 8)), v, a);
		out_ += a;
	}
	bool none = any(greaterThanEqual(8u * xy, uvec2(fovp.warp1[0].zw))) || any(greaterThanEqual(abs(out_), ivec2(5))) || hidden_tile(v, d[1], d[2], d[3], d[4]);
	float rad = 0.0, turn = 0.0, from = 0.0, wide = 0.0, w0 = 0.0, w_[5], sheet0 = 1.0, gone = 1e30;
	vec2 off0 = vec2(0.0);          // the middle one off the way out from the centre at the eye: the cosine and the sine
	vec2 turned = vec2(0.0);        // by how much the others leave round the centre farther than the middle one, and less far
	// some ray goes through the zone, or so near it that bodies seen straight are the texture's too; they turn by a tenth of a radian a texel, and what is past the zone is a few
	// texels wide at most
	bool past = false, thin = false, rim = false;
	LOOP for (int k = 0; k < 5; k++) {
		vec4 D = d[k].x * EYE(1, v) + d[k].y * EYE(2, v) + d[k].z * EYE(3, v);
		vec3 t, w = vec3(0.0);
		float ca, sa, b, gap, sigma, sheet = e.x < 0.0 ? -1.0 : 1.0;
		rad = max(rad, 1.05 * length(d[k] - d[0]));
		bool lensed = geo_exit_ray(e.x, eye, en, D, ca, sa, t, b, gap, sigma);
		vec3 o = eye.x * en, dir = ca * en + sa * t;
		bool bent = lensed;
		if (lensed && !fov_way(v, e, b, gap, sigma, ca >= 0.0, w)) {
			if (FOV_ENDLESS(sigma)) {
				rim = true;
				w = vec3(0.0);
			} else bent = abs(e.x) < g_prof.w;
		}
		if (bent) {
			geo_exit_at(en, t, b, w.x, o, dir);
			if (w.z > 0.5) sheet = -sheet;
			gone = min(gone, w.y);
			// (how far round the centre it leaves: its turn in the zone alone changes fast by the zone's edge, and the turn on from there back again)
			w.x += geo_atan2(b, sqrt(max((g_prof2.x - b) * (g_prof2.x + b), 0.0)));
		} else {
			gone = min(gone, max(-eye.x * ca, 0.0));
			w.x = geo_atan2(sa, ca);
		}
		// (each from where it is nearest to the throat's centre)
		o -= dot(o, dir) * dir;
		o_[k] = o;
		w_[k] = w.x;
		dir_[k] = dir;
		if (k == 0) {
			o0 = o;
			dir0 = dir;
			nu0 = cross(en, t);
			sheet0 = sheet;
			w0 = w.x;
			off0 = vec2(ca, sa);
			turn = sa;
		}
		past = past || lensed;
		rim = rim || sheet != sheet0;
		thin = thin || abs(w.x - w0) > 0.6;
		turned = max(turned, vec2(w.x - w0, w0 - w.x));
		from = max(from, length(o - o0));
		wide = max(wide, length(dir - dir0));
	}
	turn = turn > rad ? min(1.1 * rad / turn, 2.0) : 2.0;
	past = past || lens_near(e.x, eye.x, vec4(e.x < 0.0 ? -off0.x : off0.x, off0.y, 0.0, 0.0), 1.5 * rad);
	// The photon sphere's circle in the eye's view (or the crease's) may go through between the five
	rim = rim || abs(geo_atan2(off0.y, -off0.x) - geo_atan2(g_prof2.z, sqrt(max((eye.x - g_prof2.z) * (eye.x + g_prof2.z), 0.0)))) < rad;
	thin = thin || rim;
	uint bodies = 0u, suns = 0u;
	if (!none) for (int k = 0; k < 2; k++) {
		float sheet = k == 0 ? 1.0 : -1.0;
		if (sheet != sheet0 && !rim) continue;
		if (past) bodies |= lens_bodies(o0, dir0, nu0, sheet, 1.25 * from, 1.25 * wide, turn, thin);
		if (lens_sun_near(dir0, nu0, sheet, 1.25 * wide, turn, thin)) suns |= k == 0 ? SUN_A : SUN_B;
	}
	// Of those a ball round them and a cone round the tile let through
	bool turning = thin || turned.x + turned.y > 0.5;
	if (!turning || !rim && turn < 0.5 && turned.x + turned.y < 5.0) {
		vec3 u0 = cross(nu0, dir0);
		for (uvec2 left = uvec2(bodies, (suns / SUN_A) & 3u); (left.x | left.y) != 0u;) {
			int i = next_of(left);
			if (tile_meets(i, en, o_, dir_, w_, u0, nu0, wide, turning)) continue;
			if (i < SUNS) bodies &= ~(1u << i);
			else suns &= ~(SUN_A << (i - SUNS));
		}
	}
	// The floor each of its rays meets before it leaves the zone hides them
	if ((bodies | suns) != 0u && g_lift < g_prof2.x) {
		float far = 0.0;
		// (by rows, eight reads that do not wait for one another: most tiles are told by the first)
		#define FAR_AT(x) imageLoad(out_img, ivec3(8u * xy + uvec2(x, y), v)).a
		LOOP for (int y = 0; y < 8 && far < 0.95 * gone; y++) {
			vec4 a = vec4(FAR_AT(0), FAR_AT(1), FAR_AT(2), FAR_AT(3)), c = max(a, vec4(FAR_AT(4), FAR_AT(5), FAR_AT(6), FAR_AT(7)));
			far = max(far, max(max(c.x, c.y), max(c.z, c.w)));
		}
		if (far < 0.95 * gone) bodies = suns = 0u;
	}
	// (the tests' picture asks for all of them everywhere, or a tile left out that has some would go unseen)
	if (fovp.pic.w >= ALONE && !none) {
		bodies = lens_n.x + lens_n.y > 0.0 ? 0xffffffffu >> (32 - int(lens_n.x + lens_n.y)) : 0u;
		suns = SUN_A | SUN_B;
	}
	uint l = bodies == 0u && suns == 0u ? NONE : thin ? THIN : SOLID, n = list_join(l, 1u);
	if (l == NONE) return;
	cut.tiles[THINGS_AT(l, n)] = xy.x | (xy.y << 10) | (v << 20) | suns;
	cut.tiles[THINGS_AT(l, n) + 1u] = bodies;
}
#elif defined(WINDOWS) || defined(BODIES)
#ifdef BODIES
// Of a tile's things (ask, the same for all of its texels) those that a texel's rays may meet, a bit each: its middle ray passes b from the throat's centre, d its way, u across
// that in its plane, nu across the plane; the others turn off it in the plane by up to turn and with the plane by up to across radians. Four at a time and by nothing but
// sums: on the headset a step of a loop over things costs as much as all four
uint four_of(vec4 X, vec4 Y, vec4 Z, vec4 r, vec3 d, vec3 u, vec3 nu, float b, float turn, float across) {
	vec4 ahead = X * d.x + Y * d.y + Z * d.z, aside = X * u.x + Y * u.y + Z * u.z, off = X * nu.x + Y * nu.y + Z * nu.z, far = abs(ahead) + abs(aside), more = turn * far;
	uvec4 on = uvec4(lessThan(abs(aside + b), r + more)) & uvec4(lessThan(abs(off), r + across * far)) & uvec4(greaterThan(ahead, -more));
	return on.x | (on.y << 1) | (on.z << 2) | (on.w << 3);
}
uvec2 those_of(uvec2 ask, float sheet, bool both, vec3 d, vec3 u, vec3 nu, float b, float turn, float across) {
	uvec2 got = uvec2(0u);
	for (uint left = ask.x; left != 0u;) {
		int g = findLSB(left) & ~3;
		left &= ~(15u << g);
		got.x |= four_of(lens_cull[g], lens_cull[g + 1], lens_cull[g + 2], lens_cull[g + 3], d, u, nu, b, turn, across) << g;
	}
	if (ask.y != 0u) {
		vec3 A = LENS_FAR * lens_sun(1.0), B = LENS_FAR * lens_sun(-1.0);
		got.y = four_of(vec4(A.x, B.x, 0.0, 0.0), vec4(A.y, B.y, 0.0, 0.0), vec4(A.z, B.z, 0.0, 0.0), vec4(LENS_FAR * LOOK_SUN_SIN), d, u, nu, b, turn, across);
	}
	// a texel sees those of the universe its rays go to
	uvec2 A = uvec2(lens_n.x > 0.0 ? 0xffffffffu >> (32 - int(lens_n.x)) : 0u, 1u);
	return got & ask & (both ? uvec2(0xffffffffu) : sheet > 0.0 ? A : ~A);
}
#endif
// The windows each eye sees a thing by: WINDOW_B rows of b from -WINDOW_MOST on, WINDOW_OFF places in them of how far off the rays' plane the thing's middle is, from -1 to
// 1 of how far the thing reaches across that: so the first and the last just touch it, whatever its end there. Between which w such rays meet it: the middle and half the
// span by its square (it has no root's bend at a ball's edge; negative: they do not); how far off they meet it; and how far it reaches across the plane whose off is as much
// of the ball round it. In the layer over that its light: 0.6 of the way from the middle to where they meet it first and last, a colour of both in the halves of a number,
// and by how much more than their mean the middle has. And over that how far off it is met there and there, and how far over the floor its lowest point is (low_of).
#define WINDOW_MOST (1.05 * g_prof2.x)
#define WINDOW_ROW(v, i) (int(v) * (SUNS + 2) + (i)) * WINDOW_B
#ifdef WINDOWS
layout(set = 0, binding = 10, rgba32f) uniform restrict writeonly image2DArray windows;
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	int n = int(gl_GlobalInvocationID.x), x = n % WINDOW_OFF, row = n / WINDOW_OFF, one = row / WINDOW_B, i = one % (SUNS + 2);
	uint v = uint(one / (SUNS + 2));
	if (v > 1u) return;
	if (i >= int(lens_n.x + lens_n.y) && i < SUNS) return;
	int kind;
	vec3 c, size, albedo, en = EYE(0, v).yzw;
	mat3 E;
	float sheet;
	thing_of(i, kind, c, E, size, albedo, sheet);
	// the plane through the throat's centre and the eye that passes the middle by off, t the way to it in that
	float reach, s = 2.0 * float(x) / float(WINDOW_OFF - 1) - 1.0, b = WINDOW_MOST * (2.0 * float(row % WINDOW_B) / float(WINDOW_B - 1) - 1.0);
	place_of(i, reach);
	vec3 out_ = c - dot(c, en) * en, t, nu;
	float from = length(out_), off = s * reach, wide;
	out_ = from > 1e-6 * reach ? out_ / from : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	LOOP for (int k = 0; k < 4; k++) {
		float turn = clamp(-off / max(from, 1e-6), -1.0, 1.0);
		t = sqrt(max(1.0 - turn * turn, 0.0)) * out_ + turn * cross(en, out_);
		nu = cross(en, t);
		// (a hair inside it: what just touches a corner may as well miss it)
		float its = lens_reach(kind, size, nu * E);
		if (k == 0) wide = its;
		if (k < 3) off = 0.9995 * s * its;
	}
	// the line there to the middle, and how much on either side of it meets the thing
	float ce = dot(c, en), ct = dot(c, t), to = sqrt(max(ce * ce + ct * ct - b * b, 1e-4)), w = geo_atan2(ct, ce) + geo_atan2(b, to);
	vec2 sw = geo_sincos(w), from_, upto;
	lens_chords(kind, size, (sw.y * en + sw.x * t) * E, (sw.y * t - sw.x * en) * E, nu * E, vec2(-dot(c, nu)), 0.0, -1.0 / to, 0.0, 2.0 * vec2(-reach, reach), from_, upto);
	from_ = clamp(from_ / to, vec2(-reach / to), vec2(reach / to));
	upto = clamp(upto / to, vec2(-reach / to), vec2(reach / to));
	w -= 0.5 * (from_.x + upto.x);
	float half_ = 0.5 * (upto.x - from_.x), span = half_ * abs(half_);
	vec3 light[3], far = vec3(1e9);
	LOOP for (int k = -1; k <= 1; k++) {
		vec2 sc = geo_sincos(w + 0.6 * float(k) * max(half_, 0.0));
		vec3 d = sc.y * en + sc.x * t, normal, box;
		float at = lens_first(kind, c, E, size, b * (sc.x * en - sc.y * t), d, 0.0, normal, box);
		if (i < SUNS) far[k + 1] = at;
		light[k + 1] = i < SUNS ? min(lens_body_colour(albedo, normal, d, sheet, kind == 2 ? box : vec3(0.0), 0.5), vec3(1.0)) : albedo;
	}
	imageStore(windows, ivec3(x, row, 0), vec4(w, span, far.y, wide));
	imageStore(windows, ivec3(x, row, 1), vec4(uintBitsToFloat(uvec3(packHalf2x16(vec2(light[0].r, light[2].r)), packHalf2x16(vec2(light[0].g, light[2].g)), packHalf2x16(vec2(light[0].b, light[2].b)))), 2.0 * dot(light[1], vec3(1.0)) / max(dot(light[0] + light[2], vec3(1.0)), 1e-3) - 1.0));
	imageStore(windows, ivec3(x, row, 2), vec4(far.x, far.z, i < SUNS ? low_of(kind, c, E, size) : 0.0, 0.0));
}
#else
// What covers the texels of a tile NEAR listed, over the floor or the sky they show. With RINGS the rays of a texel pass a body not as if along a plane but round it, maybe
// more than once: how much of the texel it covers is told by between which w they meet it (windows). 24 planes tell a large image's corners badly, and there are none here.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#ifdef RINGS
#define TILES THIN
layout(set = 0, binding = 10) uniform sampler2DArray windows;
// Towards the photon sphere the turn grows as the logarithm of how far a ray is from it: w - K ln(y / at) at y, for the ray at at with w. y is the angle at the eye from
// the sphere. A texel sees y from from to upto. inv: 1 / K; least: the w at upto; on: what y is less by after a turn
struct Turns {
	float w, at, from, upto, inv, least, on;
};
// What of a texel's y meets a thing that is met between these w, and a turn on again, and again: of the first two turns, and of the others what they are on the average
float turns_in(Turns q, vec2 edges) {
	edges += 2.0 * GEO_PI * ceil((q.least - edges.y) * (0.5 / GEO_PI));
	vec2 y = q.at * exp((q.w - edges) * q.inv);
	float much = max(min(y.x, q.upto) - max(y.y, q.from), 0.0);
	y *= q.on;
	much += max(min(y.x, q.upto) - max(y.y, q.from), 0.0);
	return much + max(min(y.x * q.on, q.upto) - q.from, 0.0) * min((edges.y - edges.x) * (0.5 / GEO_PI), 1.0);
}
// How far off a thing is met at x of it, -1 .. 1 from where w meets it first to where last
float far_at(vec3 far, float x) { x = clamp(x, -1.0, 1.0); return far.x + x * (far.y + x * far.z); }
#else
#define TILES SOLID
#endif
void main() {
	// (all it reads that does not hang on what it works out is asked for at once: a wave waits for memory longer than it counts)
	uint n = min(LIST_GROUP, ROOM - 1u);
	uvec3 it = uvec3(0u);
	if (subgroupElect()) it = uvec3(cut.tiles[THINGS_AT(TILES, n)], cut.tiles[THINGS_AT(TILES, n) + 1u], cut.list[TILES][3]);
	it = subgroupBroadcastFirst(it);
	if (LIST_GROUP >= it.z) return;
	uint v = TILE_EYE(it.x);
	uvec2 ask = uvec2(it.y, (it.x >> 22) & 3u);
	vec4 e = EYE(0, v);
	vec3 eye = EYE(4, v).xyz, en = e.yzw;
	mat3x4 rays = fov_rays(v);
	vec2 px = 2.0 / fovp.pic.xy;
	uvec3 id = uvec3(8u * TILE_AT(it.x) + gl_LocalInvocationID.xy, v);
	vec4 was = imageLoad(out_img, ivec3(id));
	vec2 p;
	float rho, s, k;
	if (!fov_texel(vec2(id.xy), v, p, rho, s, k)) return;
	vec4 D = rays * vec3(p * px - 1.0, 1.0);
	vec3 t;
	float ca, sa, b, gap, sigma, sheet = e.x < 0.0 ? -1.0 : 1.0, turns = 1.0;
	bool lensed = geo_exit_ray(e.x, eye, en, D, ca, sa, t, b, gap, sigma);
	// A texel on: how much farther off the outward radial its ray starts, and how much it goes round that
	vec2 to = (vec2(id.xy) + 0.5 - EYE_OF(fovp.warp0, v).zw) / max(rho, 1e-6);
	float inv = inversesqrt(dot(D, D)), out_ = e.x < 0.0 ? -1.0 : 1.0;
	vec4 along = vec4(out_ * -sa, ca * t);
	vec3 nu = cross(en, t);
	vec2 on = vec2(dot(rays[0], along) * px.x, dot(rays[1], along) * px.y) * inv, off = k * on + (s - k) * dot(on, to) * to;
	vec2 on2 = vec2(dot(rays[0].yzw, nu) * px.x, dot(rays[1].yzw, nu) * px.y) * inv, dt = (k * on2 + (s - k) * dot(on2, to) * to) / max(sa, 1e-6);
	float half_ = 0.5 * max(abs(off.x), abs(off.y)) + 0.2 * min(abs(off.x), abs(off.y)), across = max(abs(dt.x), abs(dt.y)) + 0.4 * min(abs(dt.x), abs(dt.y));
	// where it is nearest to the throat's centre on its last way: so far from the eye; and where that way begins
	float way = -eye.x * ca, gone = max(way, 0.0), w = geo_atan2(sa, ca);
	vec3 out3;
	float spread;
	bool told = !lensed || fov_way(v, e, b, gap, sigma, ca >= 0.0, out3, spread), endless = !told && FOV_ENDLESS(sigma);
	if (endless) out3 = vec3(0.0);
	if (lensed && (told || endless || abs(e.x) < g_prof.w)) {
		float out2 = max((g_prof2.x - b) * (g_prof2.x + b), 1e-6);
		w = out3.x + geo_atan2(b, sqrt(out2));
		way = out3.y - sqrt(out2);
		gone = out3.y;
		if (out3.z > 0.5) sheet = -sheet;
		// From outside, at the zone's edge the light begins to turn as the root of how far inside it a ray passes: without bound there, but not over a texel
		float edge = abs(e.x) >= g_prof.w ? 0.5 * eye.x * abs(ca) * half_ : 0.0, inside = max(g_prof2.x - b, 1e-9);
		turns = endless ? 1e6 : eye.x * ca * (spread * sqrt(inside / (inside + edge)) + inversesqrt(out2 + 2.0 * g_prof2.x * edge));
		// So near that edge b goes by float32's steps, and the row's slope is what they make of it. By that root: half of how far the ray is turned aside, over inside
		if (abs(e.x) >= g_prof.w && inside < 5e-5 * g_prof2.x) turns = 1.0 - eye.x * ca * (w - geo_atan2(sa, ca)) * 0.5 / (inside + edge);
	}
	// The floor met before that hides all of them. Past it they stand over it, and so do their edges, whatever the texel's middle ray sees (half floats: 0.05 %)
	if (was.a < gone * 0.999) return;
	// A ray that misses the zone sees the bodies by their meshes, but for two texels round it, as the quad filters between neighbouring texels. There it has those it
	// has not left behind where it comes nearest to the zone (0 of far; it leaves one as far past the middle as it met it before that): the zone hides nothing of the others. How far it turns with the point two texels along x: its change
	// there, less what of it only makes the ray longer
	vec4 two = 2.0 * px.x * rays[0];
	two -= dot(two, D) * inv * inv * D;
	if (!lensed && !lens_near(e.x, eye.x, D, s * length(two) * inv)) ask.x = 0u;
	vec2 sw = geo_sincos(w);
	vec3 d = sw.y * en + sw.x * t, u = sw.y * t - sw.x * en;
#ifdef RINGS
	// (three hundred half texels from the sphere the logarithm is a line, and farther float32 would not tell one side of the texel from the other)
	float at_y = clamp(abs(sigma - g_prof2.y) * 2.0 * g_prof.y / (eye.x * (abs(ca) + half_)), 1e-3 * half_, 300.0 * half_);
	// past the sphere, other of the texel, the rays go to the other universe
	float other = max(half_ - at_y, 0.0) / (2.0 * half_), alpha = was.a, row = clamp(0.5 * b / WINDOW_MOST, -0.5, 0.5) * float(WINDOW_B - 1), sees = 2.0 * half_ * abs(turns), over = 0.5 / half_;
	Turns q;
	q.w = w;
	q.at = at_y;
	q.from = max(at_y - half_, 0.0);
	q.upto = at_y + half_;
	q.inv = 1.0 / max(abs(turns) * at_y, 1e-9);
	q.least = w - log(q.upto / at_y) / q.inv;
	q.on = exp(-2.0 * GEO_PI * q.inv);
	float round_ = q.from > 0.0 ? max(w - q.least, log(at_y / q.from) / q.inv) : GEO_PI;
	// (all in its plane if it sees half the way round)
	uvec2 left = those_of(ask, sheet, other > 0.0, d, u, nu, b, round_ > 1.5 ? 1e3 : round_, across);
	vec4 all_ = vec4(0.0);
	// the widest of those so far: between which w it is met, the middle and half of it; its light; and how far off, by far_at
	vec2 kept = vec2(0.0);
	vec3 kept_light = vec3(0.0), kept_far = vec3(1e30, 0.0, 0.0);
	while ((left.x | left.y) != 0u) {
		int i = next_of(left);
		float its = sheet_of(i), ball;
		vec3 c = place_of(i, ball);
		// the plane with t the way to the thing: if that is the other way from the ray's, all is the other way round
		float to = dot(c, t), side = to < 0.0 ? -1.0 : 1.0, off_ = side * dot(c, nu), sees_ = max(abs(to) * across, 1e-9);
		#define WINDOWS_AT(x, y, layer) textureLod(windows, vec3((vec2((0.5 + 0.5 * (x)) * float(WINDOW_OFF - 1), y) + 0.5) / vec2(WINDOW_OFF, (2 * (SUNS + 2)) * WINDOW_B), layer), 0.0)
		float from_ = float(WINDOW_ROW(v, i)), reach = WINDOWS_AT(off_ / ball, from_, 0.0).w;
		// how much of the texel the thing is in across the plane, and the middle of that
		float lo = max(off_ - 0.5 * sees_, -reach), hi = min(off_ + 0.5 * sees_, reach);
		if (lo >= hi) continue;
		vec2 at = vec2((0.5 + 0.25 * (lo + hi) / reach) * float(WINDOW_OFF - 1), from_ + 0.5 * float(WINDOW_B - 1) + side * row);
		vec3 window = WINDOWS_AT(0.5 * (lo + hi) / reach, at.y, 0.0).xyz;
		if (window.y <= 0.0 || !lensed && window.z >= 2.0 * dot(c, d)) continue;
		float wide = sqrt(window.y), much = (its == sheet ? turns_in(q, side * window.x + vec2(-wide, wide)) * over : other * min(wide / GEO_PI, 1.0)) * (hi - lo) / sees_;
		if (much < 1e-3) continue;
		vec3 ends = WINDOWS_AT(0.5 * (lo + hi) / reach, at.y, 2.0).xyz;
		if (ends.z < 0.0) {
			// but for what of it light would come to under the floor: how high above that the middle is, and how much higher either end
			vec2 sc = geo_sincos(side * window.x);
			float up = sc.y * t.z - sc.x * en.z;
			much *= clamp(0.5 + 0.5 * (window.z * (sc.y * en.z + sc.x * t.z) - b * up + g_lift) / max(window.z * wide * abs(up), 1e-6), 0.0, 1.0);
		}
		// from where to where of it the texel looks, from -1 to 1
		float x = side * w - window.x;
		x = (x - 2.0 * GEO_PI * round(x * (0.5 / GEO_PI))) / wide;
		vec2 seen = clamp(x + vec2(-0.5, 0.5) * sees / wide, -1.0, 1.0);
		x = 0.5 * (seen.x + seen.y);
		// its light, the mean of what in it the texel sees
		vec4 lit = texelFetch(windows, ivec3(at + 0.5, 1), 0);
		uvec3 halves = floatBitsToUint(lit.rgb);
		vec2 red = unpackHalf2x16(halves.r), green = unpackHalf2x16(halves.g), blue = unpackHalf2x16(halves.b);
		vec3 light = mix(vec3(red.x, green.x, blue.x), vec3(red.y, green.y, blue.y), 0.5 + x / 1.2) * (1.0 + lit.w * (1.0 - (x * x + (seen.y - seen.x) * (seen.y - seen.x) / 12.0) / 0.36));
		// and how far off, a parabola of the place in it, along w
		vec3 far = vec3(window.z, side * (ends.y - ends.x) / 1.2, (0.5 * (ends.x + ends.y) - window.z) / 0.36);
		// What of that it shares with the widest one before is the nearer one's, along a ray in the middle of what they share
		float mid = side * window.x, off = kept.x - mid;
		off -= 2.0 * GEO_PI * round(off * (0.5 / GEO_PI));
		seen = side < 0.0 ? -seen.yx : seen;
		vec2 shared_ = vec2(max(seen.x, (off - kept.y) / wide), min(seen.y, (off + kept.y) / wide));
		float x2 = 0.5 * (shared_.x + shared_.y), both = much * clamp((shared_.y - shared_.x) / max(seen.y - seen.x, 1e-6), 0.0, 1.0);
		bool nearer = far_at(far, x2) < far_at(kept_far, (x2 * wide - off) / max(kept.y, 1e-6));
		all_ += vec4(light, 1.0) * (nearer ? much : much - both) - (nearer ? vec4(kept_light, 1.0) * both : vec4(0.0));
		if ((nearer ? much : much - both) > 0.5) alpha = min(way + far_at(far, side * x), FOV_SKY);
		if (wide > kept.y) {
			kept = vec2(mid, wide);
			kept_light = light;
			kept_far = far;
		}
	}
	all_ = max(all_, vec4(0.0));
	if (all_.a < 2e-3) return;
	vec3 c = all_.rgb / max(all_.a, 1.0);
	all_.a = min(all_.a, 1.0);
	if (fovp.pic.z > 0.5) c = fov_tinted(c / all_.a, s) * all_.a;
	imageStore(out_img, ivec3(id), vec4((1.0 - all_.a) * was.rgb + c, alpha));
}
#else
	LensRay q;
	q.d = d;
	q.u = u;
	q.nu = nu;
	q.b = b;
	q.du = 2.0 * half_ * turns;
	q.dn = sw.x * across;
	q.bn = 2.0 * half_ * eye.x * ca;
	q.bu = -b * sw.y * across;
	uvec2 left = those_of(ask, sheet, false, d, u, nu, b, abs(q.du) + 0.01, abs(q.dn) + 0.002);
	// What each covers, and its light where the texel sees it. What it shares with the largest one before is the nearer one's: the one the ray meets first, not the one that
	// stands nearer by its middle, or a pillar would hide a ball in front of it
	vec3 c = vec3(0.0), kept_light = vec3(0.0);
	float all_ = 0.0, alpha = was.a, kept_much = 0.0, kept_far = 1e30;
	vec4 part = vec4(0.0);
	while ((left.x | left.y) != 0u) {
		int i = next_of(left), kind;
		vec3 at, size, albedo;
		mat3 E;
		float its;
		thing_of(i, kind, at, E, size, albedo, its);
		vec3 in_ = vec3(dot(at, d), dot(at, u), dot(at, nu));
		vec3 Ed = vec3(dot(E[0], d), dot(E[1], d), 0.0), Eu = vec3(dot(E[0], u), dot(E[1], u), 0.0), En = vec3(dot(E[0], nu), dot(E[1], nu), 0.0);
		Ed.z = Eu.x * En.y - En.x * Eu.y;
		Eu.z = En.x * Ed.y - Ed.x * En.y;
		En.z = Ed.x * Eu.y - Eu.x * Ed.y;
		vec4 its_part;
		float much = lens_share(q, kind, in_, Ed, Eu, En, size, its_part);
		if (much < 2e-3) continue;
		float far = 1e29;
		if (i < SUNS) {
			vec3 normal, box;
			float blur = abs(q.du) * in_.x;
			far = lens_first(kind, at, E, size, -b * u, d, blur, normal, box);
			if (!lensed && far >= 2.0 * in_.x) continue;
			albedo = min(lens_body_colour(albedo, normal, d, its, kind == 2 ? box : vec3(0.0), blur / size.x), vec3(1.0));
			if (low_of(kind, at, E, size) < 0.0) {
				// the floor hides what of it light would come to under it: how high above it four rays meet it, each in the middle of a quarter of what the texel sees
				vec4 high;
				LOOP for (int k = 0; k < 4; k++) {
					vec2 in4 = mix(its_part.xz, its_part.yw, vec2(0.25) + 0.5 * vec2(k & 1, k >> 1));
					vec3 d4 = d + q.du * in4.x * u + q.dn * in4.y * nu, o4 = in_.x * (d - d4) - b * u + (q.du * in_.x - q.bn) * in4.x * u + (q.bu + q.dn * in_.x) * in4.y * nu, n4, box4;
					high[k] = o4.z + lens_first(kind, at, E, size, o4, normalize(d4), 0.0, n4, box4) * normalize(d4).z + g_lift;
				}
				much *= dot(clamp(0.5 + high / max(abs(high.y - high.x) + abs(high.z - high.x), 1e-6), 0.0, 1.0), vec4(0.25));
			}
			far += way;
		}
		vec4 shared_ = vec4(max(part.xz, its_part.xz), min(part.yw, its_part.yw));
		float both = min(max(shared_.z - shared_.x, 0.0) * max(shared_.w - shared_.y, 0.0), min(much, kept_much));
		bool nearer = far < kept_far;
		float shows = nearer ? much : much - both;
		c += shows * albedo - (nearer ? both : 0.0) * kept_light;
		all_ += much - both;
		if (shows > 0.5) alpha = min(far, FOV_SKY);
		if (much > kept_much) {
			kept_much = much;
			kept_far = far;
			kept_light = albedo;
			part = its_part;
		}
	}
	// (of three some may share more)
	c /= max(all_, 1.0);
	all_ = min(all_, 1.0);
	if (all_ <= 0.0) return;
	if (fovp.pic.z > 0.5) c = fov_tinted(c / all_, s) * all_;
	imageStore(out_img, ivec3(id), vec4((1.0 - all_) * was.rgb + c, alpha));
}
#endif
#endif
#else
// show and what the tests ask for are in programs of their own (foveation.gd, "_marks"): even switched off they
// would cost every texel of every frame.
layout(constant_id = 0) const bool MARKS = false;
// RAYS over every tile there is, no list
layout(constant_id = 1) const bool ALL = false;
#define FOV_PROBE 256.0         // PLACES: the pixel's place as phases over this many pixels (floor_sample.gdshader): long beside a
                                // texel, so that the filter's mix of two neighbours' phases is the phase between them

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
// texel id's colour c of what its light came from along way
void fov_store(uvec3 id, vec3 c, float way, bool lensed) {
	if (MARKS) {
		vec2 p;
		float rho, s, k;
		fov_texel(vec2(id.xy), id.z, p, rho, s, k);
		c = fov_tinted(c, s);
		if (fovp.pic.w == LENS) c = vec3(0.0, 0.0, lensed ? 1.0 : 0.0);
		if (fovp.pic.w == PLACES) {
			// where this texel's pixel is, as a phase along x and along y (smooth: the filter
			// mixes neighbours' phases into the phase between them)
			vec2 ph = 6.2831853 * p / FOV_PROBE;
			imageStore(out_img, ivec3(id), vec4(cos(ph.x), sin(ph.x), cos(ph.y), sin(ph.y)));
			return;
		}
	}
	imageStore(out_img, ivec3(id), fov_pixel(c, way));
}
#ifdef FILL
// The floor at a texel of a tile, by at, the tile's parabolas there (tile_value), and the tile's last-but-one row: its pattern; its l (GeoFloor)
vec4 fill_floor(vec4 at, vec3 first, float sheet, out float l) {
	at.xyz /= at.w;
	// w from the middle ray's sheet, and past the middle of the throat from the other
	float up = sheet * at.z, h = geo_h(), wd = min(first.z - up, 2.0 * h - first.z + up), r = length(vec3(at.xy + first.xy, g_lift));
	l = (h - first.z + up < 0.0 ? -sheet : sheet) * geo_l_at(r, wd);
	return look_ground_in(at.xy + first.xy, wd, l, r);
}
void main() {
	uint n = LIST_GROUP, l = work.list.x, r = FILL_ROW(l, n);
	if (n >= cut.list[l][3]) return;
	// The tile's rows are the same for all of the group: read by each invocation, they took more of the headset's time than all the rest of this pass
	uvec4 rows[FILL_ROWS];
	for (int j = 0; j < FILL_ROWS; j++) rows[j] = uvec4(0u);
	if (subgroupElect()) for (int j = 0; j < FILL_ROWS; j++) rows[j] = fills[r + uint(j)];
	vec4 fit[6];
	for (uint j = 0u; j < 6u; j++) fit[j] = uintBitsToFloat(subgroupBroadcastFirst(rows[j]));
	uvec4 last = subgroupBroadcastFirst(rows[6]);
	vec3 first = uintBitsToFloat(last.xyz), px = uintBitsToFloat(subgroupBroadcastFirst(rows[7]).xyz);
	uint tile = last.w;
	uvec2 lq = gl_LocalInvocationID.xy + (l == FILLS_WIDE ? 8u * uvec2(n & 1u, (n >> 1) & 1u) : uvec2(0u));
	float step_ = l == FILLS_WIDE ? 1.0 / 7.5 : 1.0 / 3.5;
	vec2 u = vec2(lq) * step_ - 1.0;
	vec4 at = tile_value(fit, u);
	LensSeen sn;
	sn.kind = (tile & FILL_FLOOR) != 0u ? 1 : 0;
	sn.sheet = (tile & FILL_A) != 0u ? 1.0 : -1.0;
	sn.d = at.xyz + first;
	sn.way = 1.0 / max(at.w, 1.0 / FOV_SKY);        // (the horizon, and past it)
	vec4 dx = vec4(0.0), dy = vec4(0.0);
	if (sn.kind == 1) {
		float l_, other;
		sn.a = fill_floor(at, first, sn.sheet, l_);
		sn.ab = look_side(l_);
		// the differences to the neighbours in its 2 x 2 square of texels, as RAYS has them: the parabola a step on
		vec2 to = step_ * (1.0 - 2.0 * vec2(lq & 1u));
		dx = fill_floor(at + to.x * (fit[1] + u.y * fit[3] + (2.0 * u.x + to.x) * fit[4]), first, sn.sheet, other) - sn.a;
		dy = fill_floor(at + to.y * (fit[2] + u.x * fit[3] + (2.0 * u.y + to.y) * fit[5]), first, sn.sheet, other) - sn.a;
	}
	fov_store(uvec3(8u * TILE_AT(tile) + lq, TILE_EYE(tile)), lens_ground(sn, dx, dy, px.x + dot(px.yz, u)), sn.kind == 0 ? FOV_SKY : sn.way, false);
}
#else
shared vec4 s_a[64];
#ifdef FLOOR_MAY
shared bool s_deep;         // one of the tile's rays may meet the floor in the zone
#endif
void main() {
	uint n = LIST_GROUP, l = work.list.x, i = gl_LocalInvocationIndex;
	uint tile;
	if (ALL) tile = gl_WorkGroupID.x | (gl_WorkGroupID.y << 10);
	else {
		if (n >= cut.list[l][3]) return;
		tile = subgroupBroadcastFirst(subgroupElect() ? cut.tiles[l * ROOM + n] : 0u);
	}
#if defined(FLOOR_MAY) || defined(FLOOR_IN_ZONE)
	uint v = TILE_EYE(tile);
#else
	// Pushed, not read from the tile: known to be the same for all the pass's rays it spares each of them the choice between the eyes' numbers, a sixth
	// of its time on the headset. (The passes over few tiles have both eyes' in one: two take longer to run out than that spares)
	uint v = work.list.y;
#endif
	uvec3 id = uvec3(8u * TILE_AT(tile) + gl_LocalInvocationID.xy, v);
	vec2 p;
	float rho, s, k;
	bool used = fov_texel(vec2(id.xy), id.z, p, rho, s, k), lensed = false;
	LensSeen sn;
	sn.a = vec4(0.0);
	mat3x4 rays = fov_rays(id.z);
	vec4 e = EYE(0, id.z), D = rays * vec3(p * (2.0 / fovp.pic.xy) - 1.0, 1.0);
	vec3 eye = EYE(4, id.z).xyz, t, w = vec3(0.0);
	float ca, sa, b, gap, sigma;
	lensed = used && geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, t, b, gap, sigma);
	bool through = lensed;      // it comes out of the zone, or may
	if (lensed && !fov_way(id.z, e, b, gap, sigma, ca >= 0.0, w)) w = geo_exit_way(abs(e.x), eye, b, sigma, gap, ca >= 0.0);
#if defined(FLOOR_MAY)
	if (i == 0u) s_deep = false;
	barrier();
	if (lensed) {
		float d, phi, low;
		vec2 path, clear = imageLoad(xt_img, ivec2(min(int(geo_atan2(sa, ca) * float(CLEAR_BINS) / GEO_PI), CLEAR_BINS - 1), 4 + int(id.z))).xy;
		int met = geo_floor_may(e.x, eye, e.yzw, t, ca, sa, b, gap, w.x, d, phi, path, low);
		// (the tests' ray for every texel does not trust the rows it is to check)
		if (met == 1 && (fovp.pic.w >= ALONE || !(t.z > clear.x && t.z < clear.y))) s_deep = true;
		through = met != 2;
	}
	barrier();
	if (s_deep) {
		if (i == 0u) {
			uint m = atomicAdd(cut.list[LEFT_FLOOR][3], 1u);
			cut.tiles[LEFT_FLOOR * ROOM + m] = tile;
			atomicMax(cut.list[LEFT_FLOOR][0], min(m + 1u, LIST_ROW));
			atomicMax(cut.list[LEFT_FLOOR][1], LIST_ROWS(m + 1u, 1u));
		}
		return;
	}
#elif !defined(FLOOR_IN_ZONE)
	// of the floor it asks only on its straight way to the zone: this program is short, and that is most of its speed
	if (lensed && abs(e.x) >= g_prof.w && g_lift < g_prof2.x) through = !geo_floor_first(eye, e.yzw, t, ca, sa, geo_to_zone(eye, b, gap).x);
#endif
	if (used) sn = lens_seen(e.x, eye, e.yzw, t, ca, sa, b, gap, sigma, through, w);
	// a fragment shader's dFdxFine and dFdyFine: the differences within each 2 x 2 square of texels
	s_a[i] = sn.a;
	barrier();
	if (!used) return;
	uint row = i & ~1u, col = i & ~8u;
	fov_store(id, lens_ground(sn, s_a[row + 1u] - s_a[row], s_a[col + 8u] - s_a[col], sqrt(s * k)), sn.kind == 0 ? FOV_SKY : min(sn.way, FOV_SKY), lensed);
}
#endif
#endif
#endif
