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
// a tile, keeping the ranges its cone meets); TAIL_QUADS: in those, the bodies each texel's ray can
// meet, a bit a body, into an image, and the quads of 2 x 2 texels with any, listed (an invocation a
// quad, a workgroup four tiles, dispatched by the tiles' count); TAIL: those quads only, sixteen to a
// workgroup, packed as a rasterizer packs a primitive's quads. It runs four times, each over a list of
// its own and only for its own bodies: the balls and the cubes (TAIL_CUBES) wholly along the throat's
// cylinder (TAIL_CYLINDER), where a body is met by closed forms, then those that reach a fillet, which
// take a search. So a body at a mouth costs its own texels, not those of the rest. A texel looks
// through its bodies from the nearest along its ray on, as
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
	vec4 room;          // tiles, parabolas, texels at outlines: as many as the buffers have room for; tiles across
	vec4 hide[16];      // each eye's two bodies right before it (fov_hidden), four rows each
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
#if defined(TAIL) || defined(TAIL_VIEW) || defined(TAIL_TILES) || defined(TAIL_QUADS) || defined(LENS_PAIRS) || defined(LENS_RINGS) || defined(LENS_SIDES) || defined(LENS_EDGES)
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
// What each texel's ray meets after the zone, for the passes that follow the outlines of what is seen through it: 0 if it
// does not get there (the floor or a body before the eyes hides it), else the body's number in the lens list and 1 (the low 6 bits,
// LENS_SUN for the sun's disc with its soft edge, 0 for neither); for a
// ray that passes the zone by LENS_BESIDE too, for one through it how far it is
// turned from the eye's radius, and the sign of its universe. The turn is a float's bits less the constant ones and the last
// two: near the photon sphere it is hundreds of radians, and a hundredth less there shows another part of the sky
#if defined(LENS_WINDOWS) || defined(LENS_TILES) || defined(LENS_PAIRS) || defined(LENS_RINGS) || defined(LENS_SIDES)
layout(set = 0, binding = 10, r32ui) uniform restrict readonly uimage2DArray line_img;
#else
layout(set = 0, binding = 10, r32ui) uniform restrict writeonly uimage2DArray line_img;
#endif
#define LENS_BESIDE 64u
#define LENS_SUN 63u
#define LENS_BODY_OF(w) ((w) & 63u)
#define LENS_LINE(turn, sheet) (((floatBitsToUint(min((turn), 60000.0) + 2.0) - 0x3f800000u) << 4 & 0x7fffffc0u) | ((sheet) < 0.0 ? 0x80000000u : 0u))
#define LENS_TURN(w) (uintBitsToFloat(((w) >> 4 & 0x07fffffcu) + 0x3f800000u) - 2.0)
#define LENS_THROUGH(w) (((w) & 0x7fffff80u) != 0u)
// Where the bodies and the suns seen through the lens end: LENS_TILES' list of the tiles that may hold such an outline,
// LENS_WORDS each in data (the tile as CutTiles has it, a bit for each of the bodies near its rays, 1 and 2 for A's sun and
// B's); after them LENS_PAIRS' three lists of the texels there, for LENS_RINGS, LENS_SIDES and LENS_EDGES
layout(set = 0, binding = 9, std430) buffer LensEdges {
	uint tiles[4];
	uint rings[4];
	uint sides[4];
	uint edges[4];
	uint data[];
} le;
#define LENS_WORDS 3u
#define LENS_ROOM uint(fovp.room.z)                 // texels a list has room for
#define LENS_RINGS_AT(m) (LENS_WORDS * uint(fovp.room.x) + 5u * (m))      // the texel x | y << 12 | eye << 24 | suns << 25, its bodies, what is behind, ahead, back
#define LENS_SIDES_AT(m) (LENS_RINGS_AT(LENS_ROOM) + 3u * (m))            // the texel, its bodies, what is behind
#define LENS_EDGES_AT(m) (LENS_SIDES_AT(LENS_ROOM) + (m))                 // the texel
// How each body of the lens list, and after them A's sun and B's, looks from the eye by the lines past the zone (LENS_WINDOWS).
// Such a line is known by three numbers: the turn of its plane round the eye's radius (chi), that of its direction in the
// plane off that radius (omega) and how far from the throat's middle it passes (b). A plane chi shows the body between two omegas:
//   at     = the middle chi and how far on each side of it the planes meet the body (half pi: all do); the omega of its centre and
//            1 / its distance, as lines through the middle see it: one of impact b sees it asin(b / distance) farther on
//   more   = (the least and the most omega past that anywhere on it, 1 if there is such a body, 0)
//   cut    = by LENS_CHIS planes, their chis' sines even, and LENS_BENDS impacts from -Rout to Rout: the two omegas past that
//            (two halves) and the colour between them (lens_packed)
#define LENS_CHIS 18
#define LENS_BENDS 7
#define LENS_CUTS 128              // room for them all: a group of LENS_WINDOWS
#define LENS_ALL 34u
#define LENS_QUARTER 1.57079       // half pi and a hair less: every plane
struct LensWindow {
	vec4 at, more;
	uvec2 cut[LENS_CUTS];
};
layout(set = 0, binding = 11, std430) buffer LensWindows {
	LensWindow windows[];
} lw;
// the rays of a texel at an outline
#define LENS_RAYS 16u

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
	float e = exp(m * max(rho - r0, 0.0)), i = 1.0 / e;     // cosh and sinh are (e + i) / 2, (e - i) / 2
	k = rho > r0 ? (r0 + (0.5 / m) * (e - i)) / rho : 1.0;
	s = 0.5 * (e + i);
	p = w0.xy + k * q;
	return all(lessThan(id, w1.zw)) && all(greaterThan(p, vec2(-2.0 * s)))
			&& all(lessThan(p, fovp.pic.xy + 2.0 * s));
}

// Whether a body right before the eyes hides the texel at clip, s pixels in size, from eye v: what is seen through all the
// rest is not worked out there (a cube held up to the eyes covers a third of the texels). Its rows: the ray's direction in the
// camera's space to the body's own axes, in units of its half size or radius, and the eye there; then how much less a texel
// of a pixel leaves of the body, so that all the filter reads at its outline is worked out, 1 for a ball, 1 if it is there.
// The eye is outside and all of the body before it (foveation.gd): a line that meets it does so ahead.
#define FOV_HIDE(k, v) ((v) == 0u ? fovp.hide[k] : fovp.hide[8u + (k)])
bool fov_hidden(vec2 clip, uint v, float s) {
	if (FOV_HIDE(3u, v).z == 0.0) return false;
	bool hidden = false;
	vec3 d = fov_ray(clip, v);
	for (uint j = 0u; j < 8u; j += 4u) {
		vec4 a0 = FOV_HIDE(j, v), a1 = FOV_HIDE(j + 1u, v), a2 = FOV_HIDE(j + 2u, v), how = FOV_HIDE(j + 3u, v);
		vec3 q = vec3(dot(a0.xyz, d), dot(a1.xyz, d), dot(a2.xyz, d)), side = abs(q);
		// a line's moment about the centre: against the ball's radius, or the cube's reach across each axis and the line
		vec3 m = abs(cross(vec3(a0.w, a1.w, a2.w), q));
		float left = how.z - how.x * s;
		bool ball = dot(m, m) < left * left * dot(q, q), cube = all(lessThan(m, left * (side.yzx + side.zxy)));
		hidden = hidden || (left > 0.0 && (how.y > 0.5 ? ball : cube));
	}
	return hidden;
}

// where in its tile ray k of the first ones is, 0..1 across
vec2 probe_at(uint k) {
	if (k < 4u) return vec2(k & 1u, k >> 1);
	float h = (k & 1u) == 0u ? 0.25 : 0.75;
	return k < 6u ? vec2(h, 0.5) : vec2(0.5, h);
}

#if defined(LENS_SIDES) || defined(LENS_EDGES)
// Where in its texel ray j of LENS_RAYS goes.
// Far images are rings about the eye's line to the throat's middle: the rays part the texel into strips of one area across
// the rings, one ray in each, somewhere along it. (As many spread evenly both ways stray several times as far.)
// g: how the rays' angle to that line changes along the texel's sides, which are 1 long; own: the texel's own part of a
// strip and place along it, or a thin line that lies in many texels alike would be wrong in all of them alike
vec2 lens_ray_at(vec2 g, uint j, vec2 own) {
	bool turned = abs(g.y) > abs(g.x);
	if (turned) g = g.yx;
	float A = max(abs(g.x), 1e-12), B = max(abs(g.y), 1e-6 * A);
	// of a point (x, y) anywhere in the texel A x + B y has a trapezoid's density: its place for a share u of the area
	float u = (float(j) + own.x) / float(LENS_RAYS), low = min(u, 1.0 - u);
	float across = (low < B / (2.0 * A) ? sqrt(2.0 * A * B * low) - 0.5 * (A + B) : A * (low - 0.5)) * (u < 0.5 ? 1.0 : -1.0);
	float lo = max(-0.5, (across - 0.5 * A) / B), hi = min(0.5, (across + 0.5 * A) / B);
	float y = mix(lo, hi, fract(own.y + float(j) * 0.6180340)), x = (across - B * y) / A;
	vec2 f = vec2(g.x < 0.0 ? -x : x, g.y < 0.0 ? -y : y);
	return turned ? f.yx : f;
}
// (at random: any even steps from texel to texel fall into step with some thin line)
vec2 lens_own(ivec2 at, uint v) {
	uvec2 q = uvec2(at - ivec2(EYE_OF(fovp.warp0, v).zw));
	uint h = (q.x * 0x9E3779B1u ^ q.y * 0x85EBCA77u) * 0xC2B2AE3Du;
	h = (h ^ h >> 15) * 0x27D4EB2Fu;
	h ^= h >> 13;
	return (vec2(h & 0xffffu, h >> 16) + 0.5) / 65536.0;
}
#endif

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
	uint v = uint(row >> 1);
	float ale = abs(eyes[6u * v].x);
	bool outward = (row & 1) == 0;
	// out of the zone the rays going outward never enter it (geo_exit_ray): nothing reads their row
	if (k >= GEO_XN || (outward && ale >= g_prof.w)) return;
	vec3 eye = eyes[6u * v + 4u].xyz;
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(ale, eye, outward, eyes[6u * v + 5u].xy, k));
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
// half width's cosine, -2 for all the way round: fov_tail_bodies), per body its axes E3 and N
// (tail_body_of's: once a frame, not each texel's), and per side and strip k (TAIL_STRIPS: the band)
// the angles off the eye's inward radial it spans, as zone_tail.gdshader's vertices take them: (least,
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
	vec4 ex = eyes[6u * v + 1u], ey = eyes[6u * v + 2u], ez = eyes[6u * v + 3u];
	return normalize((eyes[6u * v].x < 0.0 ? 1.0 : -1.0) * vec3(ex.x, ey.x, ez.x));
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
	bool used = fov_texel(vec2(id.xy), id.z, p, rho, s, k) && fovp.pic.w < 0.5;
	vec2 clip = p / fovp.pic.xy * 2.0 - 1.0;
	d = normalize((fovp.ray[id.z] * vec4(clip, 1.0, 0.0)).xyz);
	return used && !fov_hidden(clip, id.z, s);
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
	if (i < 2 && v == 0u) td.along[i] = 0u;
	memoryBarrierBuffer();
	barrier();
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
			range += vec2(-tail_margin(range.x, half_w), tail_margin(range.y, half_w));
		} else if (k == TAIL_STRIPS) {
			float mg = tail_margins(half_w).x;
			range = bw.xy + vec2(-mg, mg);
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
			atomicMax(ta.args[0], i / 4u + 1u);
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
	uint t = 4u * gl_WorkGroupID.x + (gl_LocalInvocationIndex >> 4);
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
			atomicMax(ta.args[a], (first + count + 15u) / 16u);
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

// its ray in the camera's space
vec3 fov_tail_dir(uint quad, uint lq) {
	vec2 p;
	float rho, s, k;
	uvec3 id = fov_tail_id(quad, lq);
	fov_texel(vec2(id.xy), id.z, p, rho, s, k);
	return normalize((fovp.ray[id.z] * vec4(p / fovp.pic.xy * 2.0 - 1.0, 1.0, 0.0)).xyz);
}

void main() {
	uint lq = gl_LocalInvocationIndex;
	uint qi = 16u * gl_WorkGroupID.x + (lq >> 2);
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
	vec4 ev = eyes[6u * v];
	vec4 D = d.x * eyes[6u * v + 1u] + d.y * eyes[6u * v + 2u] + d.z * eyes[6u * v + 3u];
	if (mask != 0u && !tail_ray(ev.x, eyes[6u * v + 4u].xyz, ev.yzw, D, TAIL_PSI_MIN, far, z)) mask = 0u;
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
	// lit as zone_tail.gdshader lights it, and for a cube its dark edges' measure (look_box_edge), whose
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
#elif defined(LENS_WINDOWS) || defined(LENS_TILES) || defined(LENS_PAIRS) || defined(LENS_RINGS) || defined(LENS_SIDES)
// the suns as bodies: so far off that every line of their direction meets them
#define LENS_FAR 1e6
#define LENS_SUN_REACH (LENS_FAR * sqrt(1.0 - LOOK_SUN_COS * LOOK_SUN_COS))
#define LENS_SUN_AT(in_a) (LENS_FAR * ((in_a) ? LOOK_SUN_A : vec3(-LOOK_SUN_B.x, LOOK_SUN_B.yz)))

// A texel's ray past the zone, a straight line in a plane through the throat's middle (its turns there are the first pass's:
// next to the photon sphere the same ray worked out by another program goes elsewhere)
struct LensLine {
	vec3 n;             // the plane's normal
	vec3 d, e;          // the line's direction, and across it in the plane (n x d)
	float b;            // how far from the middle it passes, at -b e
	float turn;         // how far d is turned from the eye's radius, whole turns too
	float chi;          // the plane's turn round that (LensWindows)
	float sheet;        // its universe
	float s;            // the texel's size (fov_texel)
	float step_;        // how far the next texel's ray is from this one at the eye, and its plane from this one's (radians, no less)
	float wide;
};
// across the eye's radius: chi from the first to the second
void lens_axes(uint v, out vec3 a1, out vec3 a2) {
	vec3 en = EYE(0, v).yzw;
	a1 = normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	a2 = cross(en, a1);
}
LensLine lens_line(vec2 at, uint v, uint w) {
	LensLine l;
	vec2 p;
	float rho, k, ca, sa, gap, sigma;
	fov_texel(at, v, p, rho, l.s, k);
	mat3x4 rays = mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat3(EYE_OF(fovp.ray, v));
	vec4 e = EYE(0, v), D = rays * vec3(p * (2.0 / fovp.pic.xy) - 1.0, 1.0);
	vec3 t;
	geo_exit_ray(e.x, EYE(4, v).xyz, e.yzw, D, ca, sa, t, l.b, gap, sigma);
	l.step_ = 2.0 * max(l.s, k) / fovp.pic.x * sqrt(dot(rays[0], rays[0]) / dot(D, D));
	l.wide = l.step_ / max(sa, 1e-6);
	if (LENS_THROUGH(w)) {
		l.turn = LENS_TURN(w);
		l.sheet = (w >> 31) != 0u ? -1.0 : 1.0;
	} else {
		l.turn = geo_atan2(sa, ca);
		l.sheet = e.x < 0.0 ? -1.0 : 1.0;
	}
	vec2 sc = geo_sincos(l.turn);
	vec3 a1, a2;
	lens_axes(v, a1, a2);
	l.chi = geo_atan2(dot(t, a2), dot(t, a1));
	l.n = cross(e.yzw, t);
	l.d = sc.y * e.yzw + sc.x * t;
	l.e = sc.y * t - sc.x * e.yzw;
	return l;
}
uint lens_at(ivec2 at, uint v) {
	return imageLoad(line_img, ivec3(at, v)).r;
}
uint lens_packed(vec3 col) {
	uvec3 c = uvec3(sqrt(min(col, vec3(1.0))) * vec3(2047.0, 2047.0, 1023.0) + 0.5);
	return c.r | (c.g << 11) | (c.b << 22);
}
vec3 lens_unpacked(uint c) {
	vec3 col = vec3(c & 0x7ffu, (c >> 11) & 0x7ffu, c >> 22) / vec3(2047.0, 2047.0, 1023.0);
	return col * col;
}
// a body's colour way along that line, sun4 its universe's sun and l (look_sun4)
vec3 lens_shade(LensBody o, vec3 from, vec3 dir, float way, vec4 sun4) {
	vec3 box, n = lens_normal(o, from + way * dir, box);
	vec3 col = look_body(o.r3.rgb, dot(n, sun4.xyz), n.z, -dot(n, dir), sun4.w);
	if (o.r0.w > 1.5 && o.r0.w < 2.5 && look_box_edge(box) < 0.04) col *= 0.45;
	return min(col, vec3(1.0));
}
// the difference of two angles, the short way
float lens_wrap(float a) {
	return a - 2.0 * GEO_PI * round(a / (2.0 * GEO_PI));
}
#ifdef LENS_WINDOWS
// Which way the lines of impact b that meet that ball go, past the direction d of one in the same plane (e across it):
// between these two turns. off: the ball's middle off the plane
bool lens_span(vec3 c, float r, float off, vec3 d, vec3 e, float b, out float t1, out float t2) {
	if (abs(off) >= r) return false;
	float rr = sqrt(r * r - off * off);
	vec2 at = vec2(dot(c, d), dot(c, e));
	float far = length(at), mid = geo_atan2(at.y, at.x);
	t1 = mid - geo_asin(clamp((b + rr) / far, -1.0, 1.0));
	t2 = mid - geo_asin(clamp((b - rr) / far, -1.0, 1.0));
	return true;
}
// The directions of the lines of impact b through four points of the plane, X along mid and Y across it: the least and the most
// of their sines off mid. on: the points that count
void lens_ends(vec4 X, vec4 Y, bvec4 on, float b, inout vec2 ends) {
	vec4 inv = inversesqrt(X * X + Y * Y), sb = clamp(b * inv, -1.0, 1.0);
	vec4 t = (Y * sqrt(1.0 - sb * sb) - X * sb) * inv;
	vec4 lo = mix(vec4(2.0), t, on), hi = mix(vec4(-2.0), t, on);
	ends = vec2(min(ends.x, min(min(lo.x, lo.y), min(lo.z, lo.w))), max(ends.y, max(max(hi.x, hi.y), max(hi.z, hi.w))));
}
// The same as lens_span for a box or a pillar cut by the plane nn . x = at: by the corners of the cut. A box's are where the
// plane crosses its edges; a pillar has two at each end, and between the ends eight round it stand for the ellipse.
bool lens_cut_span(LensBody o, vec3 nn, float at, vec3 d, vec3 e, float b, out float t1, out float t2) {
	vec3 c = o.r0.xyz, e3 = cross(o.r1.xyz, o.r2.xyz);
	vec2 C = vec2(dot(c, d), dot(c, e)), mid = normalize(C), ends = vec2(2.0, -2.0);
	vec3 u = mid.x * d + mid.y * e, w = mid.x * e - mid.y * d;
	// the plane by the body's own axes, and those by the plane's
	vec3 m = vec3(dot(nn, o.r1.xyz), dot(nn, o.r2.xyz), dot(nn, e3)), U = vec3(dot(u, o.r1.xyz), dot(u, o.r2.xyz), dot(u, e3));
	vec3 W = vec3(dot(w, o.r1.xyz), dot(w, o.r2.xyz), dot(w, e3)), s = vec3(o.r1.w, o.r2.w, o.r3.w);
	float off = at - dot(nn, c), far = length(C);
	vec3 safe = mix(m, vec3(1e-6), lessThan(abs(m), vec3(1e-6)));
	const vec4 A = vec4(1.0, 1.0, -1.0, -1.0), B = vec4(1.0, -1.0, 1.0, -1.0);
	vec4 x, y, z;
	if (o.r0.w < 2.5) {
		y = s.y * A;
		z = s.z * B;
		x = (off - m.y * y - m.z * z) / safe.x;
		lens_ends(far + U.x * x + U.y * y + U.z * z, W.x * x + W.y * y + W.z * z, lessThanEqual(abs(x), vec4(s.x)), b, ends);
		x = s.x * A;
		y = (off - m.x * x - m.z * z) / safe.y;
		lens_ends(far + U.x * x + U.y * y + U.z * z, W.x * x + W.y * y + W.z * z, lessThanEqual(abs(y), vec4(s.y)), b, ends);
		y = s.y * B;
		z = (off - m.x * x - m.y * y) / safe.z;
		lens_ends(far + U.x * x + U.y * y + U.z * z, W.x * x + W.y * y + W.z * z, lessThanEqual(abs(z), vec4(s.z)), b, ends);
	} else {
		// (1.04: as far out of the ellipse at the corners as inside between them)
		float r = 1.04 * s.x, flat_ = 1.0 / max(length(m.xy), 1e-6);
		x = r * vec4(1.0, 0.0, -1.0, 0.0);
		y = r * vec4(0.0, 1.0, 0.0, -1.0);
		z = (off - m.x * x - m.y * y) / safe.z;
		lens_ends(far + U.x * x + U.y * y + U.z * z, W.x * x + W.y * y + W.z * z, lessThanEqual(abs(z), vec4(s.z)), b, ends);
		x = 0.70710678 * r * A;
		y = 0.70710678 * r * B;
		z = (off - m.x * x - m.y * y) / safe.z;
		lens_ends(far + U.x * x + U.y * y + U.z * z, W.x * x + W.y * y + W.z * z, lessThanEqual(abs(z), vec4(s.z)), b, ends);
		// where an end's rim meets the plane: along its trace there and across that
		z = s.z * A;
		vec4 across = (off - m.z * z) * flat_, along = sqrt(max(s.x * s.x - across * across, vec4(0.0))) * B;
		x = (across * m.x - along * m.y) * flat_;
		y = (across * m.y + along * m.x) * flat_;
		lens_ends(far + U.x * x + U.y * y + U.z * z, W.x * x + W.y * y + W.z * z, lessThanEqual(abs(across), vec4(s.x)), b, ends);
	}
	float turn = geo_atan2(mid.y, mid.x);
	t1 = turn + geo_asin(clamp(ends.x, -1.0, 1.0));
	t2 = turn + geo_asin(clamp(ends.y, -1.0, 1.0));
	return ends.x < 1.5;
}
// An invocation a cut of a body, a group a body: by eye v the j-th of the list, or a sun
layout(local_size_x = LENS_CUTS, local_size_y = 1, local_size_z = 1) in;
shared vec2 s_cut[LENS_CUTS];
void main() {
	uint j = gl_WorkGroupID.x, v = gl_WorkGroupID.y, i = gl_LocalInvocationIndex, k = LENS_ALL * v + j;
	bool sun = j >= 32u;
	if (!sun && j >= uint(lens_n.x + lens_n.y)) {
		if (i == 0u) lw.windows[k].more = vec4(0.0);
		return;
	}
	bool in_a = sun ? j == 32u : float(j) < lens_n.x;
	LensBody o = lens_rows(sun ? 0 : int(j));
	if (sun) o.r0 = vec4(LENS_SUN_AT(in_a), 0.0);
	vec3 en = EYE(0, v).yzw, c = o.r0.xyz, a1, a2;
	lens_axes(v, a1, a2);
	bool ball = o.r0.w < 0.5, box = o.r0.w < 2.5;
	float r = sun ? LENS_SUN_REACH : o.r1.w, along = dot(c, en), off = length(c - along * en), chi = geo_atan2(dot(c, a2), dot(c, a1)), half_;
	if (ball) half_ = r < off ? geo_asin(r / off) : 0.5 * GEO_PI;
	else {
		// by a box's corners, or a pillar's at its ends, eight round each and as far out as its sides are
		vec3 e3 = cross(o.r1.xyz, o.r2.xyz);
		vec2 ends = vec2(0.0);
		for (int m = 0; m < (box ? 8 : 16); m++) {
			vec2 rim = box ? vec2((m & 1) == 0 ? o.r1.w : -o.r1.w, (m & 2) == 0 ? o.r2.w : -o.r2.w) : 1.0823922 * r * geo_sincos(0.25 * GEO_PI * float(m & 7));
			vec3 q = c + rim.x * o.r1.xyz + rim.y * o.r2.xyz + ((box ? m & 4 : m & 8) == 0 ? o.r3.w : -o.r3.w) * e3;
			float x = lens_wrap(geo_atan2(dot(q, a2), dot(q, a1)) - chi);
			ends = vec2(min(ends.x, x), max(ends.y, x));
		}
		chi += 0.5 * (ends.x + ends.y);
		half_ = 0.5 * (ends.y - ends.x);
		// the eye's radius goes through it, one way or the other
		if (half_ > 0.5 * GEO_PI || lens_meet(o, 0.0 * en, en, 1e30) < 1e30 || lens_meet(o, 0.0 * en, -en, 1e30) < 1e30) half_ = 0.5 * GEO_PI;
	}
	float far = length(c), omega = geo_atan2(off, along), B = g_prof2.x;
	bool all_ = half_ >= LENS_QUARTER;
	int a = int(i) / LENS_BENDS;
	float b = B * (2.0 * float(int(i) % LENS_BENDS) / float(LENS_BENDS - 1) - 1.0), u = float(a) / float(LENS_CHIS - 1), x = geo_sincos(GEO_PI * (u - 0.5)).x * half_;
	vec2 seen = vec2(0.0);
	vec3 col = vec3(0.0);
	float ref = omega + geo_asin(clamp(b / far, -1.0, 1.0));
	// (the outermost planes only touch it)
	for (int m = 0; m < 3; m++) {
		vec2 sc = geo_sincos(chi + x * (all_ ? 1.0 : 1.0 - 0.0005 * float(1 + 40 * m)));
		vec3 t = sc.y * a1 + sc.x * a2, nn = cross(en, t);
		float t1, t2;
		if (!(ball ? lens_span(c, r, dot(c, nn), en, t, -b, t1, t2) : lens_cut_span(o, nn, 0.0, en, t, -b, t1, t2))) continue;
		float mid = lens_wrap(0.5 * (t1 + t2) - ref);
		seen = mid + 0.5 * (t2 - t1) * vec2(-1.0, 1.0);
		vec4 sun4 = vec4(look_sun4(in_a ? 100.0 : -100.0).xyz, in_a ? 100.0 : -100.0), sum = vec4(0.0);
		if (sun) sum = vec4(min(LOOK_SUN * 1.2, vec3(1.0)), 1.0);
		else for (int h = 0; h < 2; h++) {
			// (two lines where Gauss would have them)
			vec2 w = geo_sincos(mix(t1, t2, h == 0 ? 0.2113249 : 0.7886751));
			vec3 dir = w.y * en + w.x * t, from = -b * (w.y * t - w.x * en);
			float way = lens_meet(o, from, dir, 1e30);
			if (way < 1e30) sum += vec4(lens_shade(o, from, dir, way, sun4), 1.0);
		}
		col = sum.rgb / max(sum.w, 1.0);
		if (sum.w > 0.0) break;
	}
	if (i < uint(LENS_CHIS * LENS_BENDS)) lw.windows[k].cut[i] = uvec2(packHalf2x16(seen), lens_packed(col));
	s_cut[i] = i < uint(LENS_CHIS * LENS_BENDS) ? seen : vec2(1e9, -1e9);
	barrier();
	if (i != 0u) return;
	vec2 most = vec2(1e9, -1e9);
	for (int m = 0; m < LENS_CUTS; m++) most = vec2(min(most.x, s_cut[m].x), max(most.y, s_cut[m].y));
	lw.windows[k].at = vec4(chi, half_, omega, 1.0 / far);
	lw.windows[k].more = vec4(most, 1.0, in_a ? 1.0 : -1.0);
}
#else
// Body j's window at a plane chi and the planes half_ on each side of it, for lines of impact b: which part of those planes meet
// the body (0: none) and between which omegas the middle one of the part sees it; lean: how much each of the two changes half_ on
float lens_window(uint j, uint v, float chi, float half_, float b, out vec2 seen, out vec2 lean, out vec3 col) {
	uint k = LENS_ALL * v + j;
	vec4 at = lw.windows[k].at;
	float x = lens_wrap(chi - at.x), flip = 1.0;
	bool all_ = at.y >= LENS_QUARTER;
	// the same plane from the eye's other side
	if (abs(x) > 0.5 * GEO_PI) {
		x -= x > 0.0 ? GEO_PI : -GEO_PI;
		flip = -1.0;
	}
	float from = max(x - half_, -at.y), to = min(x + half_, at.y);
	seen = lean = vec2(0.0);
	col = vec3(0.0);
	if (!all_ && to <= from) return 0.0;
	float part = all_ ? 1.0 : (to - from) / (2.0 * half_), u = (all_ ? x : 0.5 * (from + to)) / at.y;
	float f = (geo_asin(clamp(u, -1.0, 1.0)) / GEO_PI + 0.5) * float(LENS_CHIS - 1), g = clamp((0.5 * flip * b / g_prof2.x + 0.5) * float(LENS_BENDS - 1), 0.0, float(LENS_BENDS - 1) - 0.0001);
	int a = min(int(f), LENS_CHIS - 2), m = int(g), i = LENS_BENDS * a + m, near = g - float(m) > 0.5 ? 1 : 0;
	g -= float(m);
	f -= float(a);
	uvec2 c0 = lw.windows[k].cut[i + near], c1 = lw.windows[k].cut[i + LENS_BENDS + near];
	vec2 s0 = mix(unpackHalf2x16(lw.windows[k].cut[i].x), unpackHalf2x16(lw.windows[k].cut[i + 1].x), g);
	vec2 s1 = mix(unpackHalf2x16(lw.windows[k].cut[i + LENS_BENDS].x), unpackHalf2x16(lw.windows[k].cut[i + LENS_BENDS + 1].x), g);
	seen = mix(s0, s1, f) + at.z + geo_asin(clamp(flip * b * at.w, -1.0, 1.0));
	lean = abs(s1 - s0) * (half_ / at.y) * float(LENS_CHIS - 1) / (GEO_PI * sqrt(max(1.0 - u * u, 1e-4)));
	if (flip < 0.0) {
		seen = -seen.yx;
		lean = lean.yx;
	}
	col = mix(lens_unpacked(c0.y), lens_unpacked(c1.y), f);
	return part;
}
#ifdef LENS_TILES
// The tiles that an image of a body out in a flat universe, or of a sun, seen through the zone may be in. By five rays of
// a tile, its corners' and its middle's: most tiles have none, and LENS_PAIRS need not ask 64 texels about every body. An
// invocation a tile.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint k = gl_GlobalInvocationID.x, v = gl_GlobalInvocationID.z, across = uint(fovp.room.w);
	if (k >= uint(fovp.room.x) / 2u || fovp.pic.w > 0.5) return;      // (nor in the tests' picture of places)
	uvec2 at = uvec2(k % across, k / across);
	uint w[5], any_ = 0u;
	ivec2 q[5];
	for (int m = 0; m < 5; m++) {
		q[m] = 8 * ivec2(at) + (m == 4 ? ivec2(4) : 7 * ivec2(m & 1, m >> 1));
		w[m] = lens_at(q[m], v);
		any_ |= w[m];
	}
	if (!LENS_THROUGH(any_)) return;
	uint sheets = 0u;           // 1 A's, 2 B's
	int there = 0;
	bool coarse = false;
	vec2 omega = vec2(1e30, -1e30), chi = vec2(0.0), b = vec2(1e30, -1e30);      // the least and the most
	float mid = 0.0, wide = 0.0;
	for (int m = 4; m >= 0; m--) {
		LensLine l = lens_line(vec2(q[m]), v, w[m]);
		coarse = coarse || l.s > 1.0;
		if (m == 4) mid = l.chi;
		float x = lens_wrap(l.chi - mid);
		chi = vec2(min(chi.x, x), max(chi.y, x));
		wide = max(wide, l.wide);
		if (w[m] == 0u) continue;
		there++;
		sheets |= l.sheet > 0.0 ? 1u : 2u;
		b = vec2(min(b.x, l.b), max(b.y, l.b));
		omega = vec2(min(omega.x, l.turn), max(omega.y, l.turn));
	}
	if (!coarse) return;
	// A quarter of the way over: past the tile's side to the next texels, and as nothing here is straight. All the way where some
	// of the five rays are missing, at the picture's edge or before the floor. Next to the photon sphere the rays go every way
	// in their planes, in both universes; next to the eye's radius their planes go every way
	float over = there < 5 ? 1.0 : 0.25;
	bool any_way = omega.y - omega.x > 2.5 || sheets == 3u || there < 3, round_ = chi.y - chi.x > 2.0 || wide > 0.5;
	omega += over * (omega.y - omega.x) * vec2(-1.0, 1.0);
	chi += over * (chi.y - chi.x) * vec2(-1.0, 1.0);
	uint bodies = 0u, suns = 0u;
	float len = omega.y - omega.x;
	uint count = uint(lens_n.x + lens_n.y);
	for (uint m = 0u; m < count + 2u; m++) {
		uint j = m < count ? m : 32u + m - count;
		vec4 where_ = lw.windows[LENS_ALL * v + j].at, more = lw.windows[LENS_ALL * v + j].more;
		if (more.z == 0.0 || !any_way && (more.w > 0.0) != (sheets == 1u)) continue;
		bool near = false;
		for (int side = 0; side < 2; side++) {
			// its own side, and the planes from the eye's other side
			float x = lens_wrap(mid + 0.5 * (chi.x + chi.y) - where_.x + float(side) * GEO_PI);
			bool on = round_ || abs(x) < where_.y + 0.5 * (chi.y - chi.x);
			vec2 bend = vec2(side == 0 ? b.x : -b.y, side == 0 ? b.y : -b.x) * where_.w;
			float from = where_.z + more.x + min(bend.x, 1.2 * bend.x), to = where_.z + more.y + max(bend.y, 1.2 * bend.y);
			float start = side == 0 ? omega.x : -omega.y, past = mod(from - start, 2.0 * GEO_PI);
			on = on && (any_way || past < len || past + to - from > 2.0 * GEO_PI);
			near = near || on;
		}
		if (near) {
			if (j < 32u) bodies |= 1u << j;
			else suns |= j == 32u ? 1u : 2u;
		}
	}
	if ((bodies | suns) == 0u) return;
	LIST_ADD(le.tiles, 1u, m);
	le.data[LENS_WORDS * m] = at.x | (at.y << 12) | (v << 24);
	le.data[LENS_WORDS * m + 1u] = bodies;
	le.data[LENS_WORDS * m + 2u] = suns;
}
#else
// the next of a texel's bodies and suns, by a bit of each: its window's number
uint lens_next(inout uint bodies, inout uint suns) {
	if (bodies != 0u) {
		uint j = uint(findLSB(bodies));
		bodies &= bodies - 1u;
		return j;
	}
	uint j = 32u + uint(findLSB(suns));
	suns &= suns - 1u;
	return j;
}
// How much of a texel is within t >= 0 radians of turn past its middle ray's, a radian and time round spread evenly
// across and down it: a is how far the neighbours on that side are. In all 0.5
vec2 lens_sides(vec2 a) {
	float most = max(max(a.x, a.y), 1e-6);
	return vec2(most, max(min(a.x, a.y), 0.02 * most));
}
vec4 lens_within(vec4 t, vec2 a) {
	vec2 m = lens_sides(a);
	float flat_ = 0.5 * (m.x - m.y);
	vec4 u = clamp(t - flat_, 0.0, m.y);
	return (clamp(t, 0.0, flat_) + u - 0.5 * u * u / m.y) / m.x;
}
// the texel's share between the turns t1 and t2 past its middle ray's, whole turns on and back too. They are less than half a
// turn apart and a side is no longer than three quarters of one, so of all those turns two may count on each side
float lens_share(float t1, float t2, vec2 ahead, vec2 back) {
	const float TURN = 2.0 * GEO_PI;
	float len = t2 - t1;
	t1 -= TURN * round(t1 / TURN);
	vec4 on = lens_within(vec4(t1 + len, t1, t1 + len + TURN, t1 + TURN), ahead), off = lens_within(vec4(-t1, -t1 - len, TURN - t1, TURN - t1 - len), back);
	bvec2 round_ = greaterThan(vec2(dot(lens_sides(ahead), vec2(1.0)), dot(lens_sides(back), vec2(1.0))), vec2(1.5 * TURN));     // all the way
	vec2 share = mix(vec2(on.x - on.y + on.z - on.w, off.x - off.y + off.z - off.w), vec2(0.5 * len / TURN), round_);
	return share.x + share.y;
}
// the texels beside one
const ivec2 LENS_SIDE[4] = ivec2[4](ivec2(1, 0), ivec2(-1, 0), ivec2(0, 1), ivec2(0, -1));
#ifdef LENS_PAIRS
// The texels of a listed tile that such an outline is in. An invocation a texel.
// Far images are rings about the eye's line to the throat's middle, thinner than a texel: by its middle ray alone one
// would be a row of dots, that run along it as the head turns. Across them the rays' directions sweep a wide angle in one
// plane, so where the rays beside a texel's differ enough its share of each body follows from the angles there
// (LENS_RINGS) and no more rays are needed. Else it goes on another list if an outline passes through it.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
#define LENS_SWEEP 0.1          // radians across a texel: a body's image there is a few texels thick at most
void main() {
	uint n = LIST_GROUP, i = gl_LocalInvocationIndex;
	if (n >= le.tiles[3]) return;
	uint tile = le.data[LENS_WORDS * n], bodies = le.data[LENS_WORDS * n + 1u], suns = le.data[LENS_WORDS * n + 2u], v = tile >> 24;
	ivec2 at = 8 * ivec2(tile & 0xfffu, (tile >> 12) & 0xfffu) + ivec2(i & 7u, i >> 3);
	uint w = lens_at(at, v);
	if (w == 0u) return;
	LensLine l = lens_line(vec2(at), v, w);
	if (l.s <= 1.0) return;
	// how much farther the rays beside it turn, to the right and left, below and above. One of the other universe is past
	// any number of turns; one that isn't there or doesn't go through the zone: as the one at the other side
	uint beside[4];
	for (int m = 0; m < 4; m++) beside[m] = lens_at(at + LENS_SIDE[m], v);
	bool wide = LENS_THROUGH(w), both = false, all_ = true;
	vec4 turn = vec4(0.0);
	for (int m = 0; m < 4; m++) {
		uint o = beside[m], o1 = beside[m ^ 1];
		all_ = all_ && o != 0u;
		if (LENS_THROUGH(o) && wide) {
			bool same = (o ^ w) >> 31 == 0u;
			both = both || !same;
			turn[m] = same ? LENS_TURN(o) - l.turn : 20.0;
		} else if (LENS_THROUGH(o1) && wide && (o1 ^ w) >> 31 == 0u) turn[m] = l.turn - LENS_TURN(o1);
	}
	vec2 ahead = max(max(turn.xz, turn.yw), vec2(0.0)), back = max(-min(turn.xz, turn.yw), vec2(0.0));
	float on_ = ahead.x + ahead.y, off = back.x + back.y;
	// beside the photon sphere itself the turn grows without bound within the texel: rays tell more there
	bool even = max(on_, off) < 2.0 * min(on_, off) || min(on_, off) > 3.0 * GEO_PI;
	bool ring = wide && even && max(on_, off) > LENS_SWEEP;
	// how far on each side the texel's lines go, and a little more
	vec2 far1 = lens_sides(ahead), far0 = lens_sides(back);
	float reach = max(0.55 * max(on_, off), 0.8 * l.step_);
	float from = ring ? 0.5 * (far0.x + far0.y) : reach, to = ring ? 0.5 * (far1.x + far1.y) : reach, half_ = min(0.635 * l.wide, GEO_PI);
	uint left = bodies, dots = suns, here = 0u, suns_ = 0u;
	bool edge = false;
	while ((left | dots) != 0u) {
		uint j = lens_next(left, dots);
		vec4 more = lw.windows[LENS_ALL * v + j].more;
		// (rays that part to both universes may meet any body of either in their planes)
		bool other = both && !ring;
		if (!other && (more.w > 0.0) != (l.sheet > 0.0)) continue;
		vec2 seen, lean;
		vec3 col;
		float part = lens_window(j, v, l.chi, half_, l.b, seen, lean, col);
		if (part <= 0.0) continue;
		// (an outline that leans crosses a texel whose own plane shows it farther off)
		if (ring) lean = vec2(0.0);
		seen += 1.2 * lean * vec2(-1.0, 1.0);
		float len = seen.y - seen.x, over = mod(seen.x - l.turn + from, 2.0 * GEO_PI);
		if (!other && over > from + to && over + len < 2.0 * GEO_PI) continue;
		if (j < 32u) here |= 1u << j;
		else suns_ |= j == 32u ? 1u : 2u;
		// whether it ends in the texel, or all of the texel is on it
		edge = edge || ring || other || part < 1.0 || abs(lens_wrap(seen.x + 1.2 * lean.x - l.turn)) < from + 1.2 * lean.x || abs(lens_wrap(seen.y - 1.2 * lean.y - l.turn)) < to + 1.2 * lean.y;
	}
	// a thick image has another body, or none, beside its outline: of one near the zone the windows tell that less well
	for (int m = 0; m < 5 && !ring; m++) {
		uint id = LENS_BODY_OF(m < 4 ? beside[m] : w);
		edge = edge || id != LENS_BODY_OF(w);
		if (id != 0u && id != LENS_SUN) here |= 1u << (id - 1u);
	}
	// (a ray that just grazes one, as the soft edge of the sun's disc does, may have no share of it)
	if (!edge && !(ring && LENS_BODY_OF(w) != 0u)) return;
	// what is behind: the texel's own, or, if that is a body or the sun, one's beside it
	vec3 behind = vec3(-1.0);
	if (LENS_BODY_OF(w) == 0u) behind = imageLoad(out_img, ivec3(at, v)).rgb;
	for (int m = 0; m < 9 && behind.x < 0.0; m++) {
		ivec2 b = at + ivec2(m % 3, m / 3) - 1;
		uint o = lens_at(b, v);
		if (LENS_THROUGH(o) == wide && (o ^ w) >> 31 == 0u && LENS_BODY_OF(o) == 0u && o != 0u) behind = imageLoad(out_img, ivec3(b, v)).rgb;
	}
	uint texel = uint(at.x) | (uint(at.y) << 12) | (v << 24);
	if (ring && behind.x >= 0.0) {
		LIST_ADD(le.rings, 64u, m);
		if (m < LENS_ROOM) {
			uint a = LENS_RINGS_AT(m);
			le.data[a] = texel | (suns_ << 25);
			le.data[a + 1u] = here;
			le.data[a + 2u] = lens_packed(behind);
			le.data[a + 3u] = packHalf2x16(ahead);
			le.data[a + 4u] = packHalf2x16(back);
		}
		return;
	}
	// Where the lines of the texels round it turn little and evenly from one to the next, those between them are known
	if (all_ && !both && !ring && max(on_, off) < 4.0 * LENS_SWEEP) {
		LIST_ADD(le.sides, 64u, m);
		if (m < LENS_ROOM) {
			uint a = LENS_SIDES_AT(m);
			le.data[a] = texel;
			le.data[a + 1u] = here;
			le.data[a + 2u] = lens_packed(behind.x < 0.0 ? imageLoad(out_img, ivec3(at, v)).rgb : behind);
		}
		return;
	}
	LIST_ADD(le.edges, 64u / LENS_RAYS, m);
	if (m < LENS_ROOM) le.data[LENS_EDGES_AT(m)] = texel;
}
#elif defined(LENS_RINGS)
// A listed texel at thin images: its share of each of them, from the turns there and the bodies' windows, and their colours over
// what is behind. The texel's rays go evenly from one neighbour's direction to the other's. An invocation a texel.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint n = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (n >= min(le.rings[3], LENS_ROOM)) return;
	n = LENS_RINGS_AT(n);
	uint texel = le.data[n], bodies = le.data[n + 1u], v = (texel >> 24) & 1u, suns = texel >> 25;
	vec3 behind = lens_unpacked(le.data[n + 2u]);
	vec2 ahead = unpackHalf2x16(le.data[n + 3u]), back = unpackHalf2x16(le.data[n + 4u]);
	ivec2 at = ivec2(texel & 0xfffu, (texel >> 12) & 0xfffu);
	LensLine l = lens_line(vec2(at), v, lens_at(at, v));
	// (its planes, across and down it together, turn by 1.27 of l.wide on the average)
	float half_ = min(0.635 * l.wide, GEO_PI);
	vec4 sum = vec4(0.0);
	while ((bodies | suns) != 0u) {
		vec2 seen, lean;
		vec3 col;
		float part = lens_window(lens_next(bodies, suns), v, l.chi, half_, l.b, seen, lean, col);
		sum += part * lens_share(seen.x - l.turn, seen.y - l.turn, ahead, back) * vec4(col, 1.0);
	}
	sum /= max(sum.w, 1.0);
	imageStore(out_img, ivec3(at, v), fov_pixel(fov_shown(sum.rgb + (1.0 - sum.w) * behind, l.s), imageLoad(out_img, ivec3(at, v)).a));
}
#else
// A listed texel at the outline of an image as thick as a texel or more: the mean of LENS_RAYS lines all over it. Its
// neighbours' lines are at hand, and it is a small part of the way from its own to theirs, so none is worked out through the
// zone again. An invocation a texel.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint n = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (n >= min(le.sides[3], LENS_ROOM)) return;
	n = LENS_SIDES_AT(n);
	uint texel = le.data[n], bodies = le.data[n + 1u], v = texel >> 24;
	vec3 behind = lens_unpacked(le.data[n + 2u]);
	ivec2 at = ivec2(texel & 0xfffu, (texel >> 12) & 0xfffu);
	LensLine l = lens_line(vec2(at), v, lens_at(at, v));
	vec3 p0 = -l.b * l.e, p[4], d[4];
	vec4 turn;
	for (int m = 0; m < 4; m++) {
		ivec2 b = at + LENS_SIDE[m];
		LensLine o = lens_line(vec2(b), v, lens_at(b, v));
		p[m] = -o.b * o.e - p0;
		d[m] = o.d - l.d;
		turn[m] = o.turn;
	}
	vec4 sun4 = vec4(look_sun4(100.0 * l.sheet).xyz, 100.0 * l.sheet);
	vec2 own = lens_own(at, v), g = vec2(turn.x - turn.y, turn.z - turn.w);
	vec3 sum = vec3(0.0), sun = LENS_SUN_AT(l.sheet > 0.0) / LENS_FAR, colour = vec3(0.0);
	// how many lines meet a body, and of how many of them the colour is taken: of each fourth line, or, if none of those does,
	// in one more round of the last that does
	float met = 0.0, shaded = 0.0;
	uint last = LENS_RAYS;
	for (uint m = 0u; m <= LENS_RAYS; m++) {
		uint k = m < LENS_RAYS ? m : last;
		if (m == LENS_RAYS && (shaded > 0.0 || last == LENS_RAYS)) break;
		vec2 f = lens_ray_at(g, k, own);
		int a = f.x > 0.0 ? 0 : 1, b = f.y > 0.0 ? 2 : 3;
		vec3 from = p0 + abs(f.x) * p[a] + abs(f.y) * p[b], to = normalize(l.d + abs(f.x) * d[a] + abs(f.y) * d[b]);
		float near = to.z < 0.0 ? (-g_lift - from.z) / to.z : 1e30;
		int hit = -1;
		for (uint left = bodies; left != 0u; left &= left - 1u) {
			int j = findLSB(left);
			float way = float(j) < lens_n.x == l.sheet > 0.0 ? lens_meet(lens_rows(j), from, to, 1e30) : 1e30;
			if (way < near) {
				near = way;
				hit = j;
			}
		}
		if (hit >= 0) {
			met += m < LENS_RAYS ? 1.0 : 0.0;
			last = k;
		} else sum += dot(to, sun) > LOOK_SUN_COS ? min(LOOK_SUN * 1.2, vec3(1.0)) : behind;
		if (hit >= 0 && ((m & 3u) == 1u || m == LENS_RAYS)) {
			colour += lens_shade(lens_rows(hit), from, to, near, sun4);
			shaded += 1.0;
		}
	}
	sum += met * colour / max(shaded, 1.0);
	imageStore(out_img, ivec3(at, v), fov_pixel(fov_shown(sum / float(LENS_RAYS), l.s), imageLoad(out_img, ivec3(at, v)).a));
}
#endif
#endif
#endif
#elif defined(LENS_EDGES)
// The listed texels where only rays through the zone tell: next to the photon sphere, or where the floor hides a part. Such a
// texel takes the mean of LENS_RAYS rays all over it.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_a[64];        // the floor's pattern where a ray meets it
shared vec3 s_c[64];
shared bool s_floor[64];
void main() {
	uint i = gl_LocalInvocationIndex, j = i % LENS_RAYS, at = 64u / LENS_RAYS * LIST_GROUP + i / LENS_RAYS;
	bool on = at < min(le.edges[3], LENS_ROOM);
	uint texel = on ? le.data[LENS_EDGES_AT(at)] : 0u, v = texel >> 24;
	uvec2 id = uvec2(texel & 0xfffu, (texel >> 12) & 0xfffu);
	vec2 p;
	float rho, s, k;
	fov_texel(vec2(id), v, p, rho, s, k);
	LensSeen sn;
	sn.kind = 0;
	if (on) {
		vec2 along = p - EYE_OF(fovp.warp0, v).xy;
		along *= inversesqrt(max(dot(along, along), 1e-6));
		vec2 own = lens_own(ivec2(id), v);
		vec2 side = s * along, down = k * vec2(-along.y, along.x);
		vec3 up = vec3(EYE(1, v).x, EYE(2, v).x, EYE(3, v).x);        // toward or from the middle, along the camera's axes
		#define LENS_COS(at) dot(normalize(fov_ray((at) / fovp.pic.xy * 2.0 - 1.0, v)), up)
		vec2 f = lens_ray_at(vec2(LENS_COS(p + 0.5 * side) - LENS_COS(p - 0.5 * side), LENS_COS(p + 0.5 * down) - LENS_COS(p - 0.5 * down)), j, own);
		vec2 clip = (p + f.x * side + f.y * down) / fovp.pic.xy * 2.0 - 1.0;
		vec3 d = normalize(fov_ray(clip, v)), eye = EYE(4, v).xyz, tr, w = vec3(0.0);
		vec4 e = EYE(0, v), D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
		float ca, sa, b, gap, sigma;
		bool lensed = geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, tr, b, gap, sigma), bodies = lensed;
		if (lensed) {
			int xk, xrow = 2 * int(v) + (ca >= 0.0 ? 0 : 1);
			float x = geo_xt_place(abs(e.x), b, gap, sigma, EYE(5, v).xy, xk);
			vec4 xa = imageLoad(xt_img, ivec2(xk, xrow));
			w = xa.w < 0.5 ? geo_exit_way(abs(e.x), eye, b, sigma, gap, ca >= 0.0)
					: geo_xt_way(xa, imageLoad(xt_img, ivec2(xk + 1, xrow)), x, abs(e.x), b, sigma, ca >= 0.0);
		} else bodies = lens_near(e.x, eye.x, D, length(normalize(fov_ray(clip + vec2(4.0 * s / fovp.pic.x, 0.0), v)) - d));
		sn = lens_seen(e.x, eye, e.yzw, tr, ca, sa, b, gap, sigma, lensed, w, bodies);
	}
	s_floor[i] = sn.kind == 1;
	s_a[i] = sn.a;
	barrier();
	// the texel's share of the floor by all its rays there: how far its pattern changes over them
	vec4 lo = vec4(1e9), hi = vec4(-1e9);
	for (uint m = i - j; m < i - j + LENS_RAYS; m++) if (s_floor[m]) {
		lo = min(lo, s_a[m]);
		hi = max(hi, s_a[m]);
	}
	float edge = sn.kind >= 2 && dot(sn.box, sn.box) > 0.0 ? look_box_edge(sn.box) : -1.0;
	s_c[i] = !on ? vec3(0.0) : min(lens_colour(sn, max(hi - lo, vec4(0.0)), vec4(0.0), vec2(edge, 0.0), sqrt(s * k)), vec3(1.0));
	barrier();
	if (!on || j != 0u) return;
	vec3 sum = vec3(0.0);
	for (uint m = 0u; m < LENS_RAYS; m++) sum += s_c[i + m];
	imageStore(out_img, ivec3(id, v), fov_pixel(fov_shown(sum / float(LENS_RAYS), s), imageLoad(out_img, ivec3(id, v)).a));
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
	if (used && fov_hidden(p * (2.0 / fovp.pic.xy) - 1.0, v, s)) {
		used = false;
		// (nothing there is before what the meshes draw)
		imageStore(out_img, ivec3(id), vec4(vec3(0.0), FOV_SKY));
	}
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
	uint line = 0u;
	if (used) {
		// (it leaves at the arcsine off the radius there)
		if (!lensed) line = LENS_BESIDE;
		else if (clear) line = LENS_LINE(w.x + geo_asin(min(b / g_prof2.x, 1.0)), (w.z > 0.5) == (e.x < 0.0) ? 1.0 : -1.0);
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
#ifdef FLOOR_IN_ZONE
	if (lensed && sn.kind == 1 && sn.way <= w.y) line = 0u;
#endif
	if (line != 0u && sn.kind > 1) line |= uint(sn.kind - 1);
	if (line != 0u && sn.kind == 0) {
		vec3 sky = normalize(sn.d);
		if (dot(vec3(sn.sheet * sky.x, sky.yz), sn.sheet > 0.0 ? LOOK_SUN_A : LOOK_SUN_B) > LOOK_SUN_COS - 0.00005) line |= LENS_SUN;
	}
	imageStore(line_img, ivec3(id), uvec4(line));
	barrier();
	if (!used) return;
	uint row = lq.y * 8u + (lq.x & ~1u), col = (lq.y & ~1u) * 8u + lq.x;
	vec4 dx = s_a[row + 1u] - s_a[row];
	vec4 dy = s_a[col + 8u] - s_a[col];
	float de = abs(s_edge[row + 1u] - s_edge[row]) + abs(s_edge[col + 8u] - s_edge[col]);
	vec3 c = lens_colour(sn, dx, dy, vec2(edge, de), sqrt(s * k));
	if (MARKS && fovp.pic.z > 0.5 && rho > r0) c = mix(c, fov_tint(s), 0.35);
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
