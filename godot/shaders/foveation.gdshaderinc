// The floor, the sky and what is seen through the curved zone, for the texture the floor's quad shows, and the ways next to the bodies in it
// (foveation.gd): a compute shader's body, not a Godot shader's; foveation.gd puts the header (the version and
// what pass it is, the names in capitals below) before it and geo.gdshaderinc, look.gdshaderinc and lens.gdshaderinc or
// zone_way.gdshaderinc where it says. CLEAR_BINS, FILL_ROWS, LISTS, HIDDEN_SIDE, HIDDEN_REACH and Shows' names are foveation.gd's, in that header too.
//
// Map texels back to pixels with the inverse warp in docs/geometry.md, «Фовеация». Without foveation a texel is a pixel.
// The floor filter needs each texel's footprint before floor_sample.gdshader interpolates.
//
// What is the same for all of an eye's rays, once a frame:
// ENDS: one invocation per eye: the ends of its rows of the way out (geo_xt_range), and where the bodies' spans part (zone_parts, zone_places).
// TABLE: one invocation per texel of those rows (geo.gdshaderinc, «the way out by a
// table»): each eye's way out of the zone by a ray's sigma, outward and inward. A ray then takes
// its way out from there (geo_xt_way), not from geo_exit's closed forms.
// CLEAR: a row an eye by its rays' angle off the outward radial
// direction: which of them are clear of the floor all through the zone (zone_span_clear).
// Then the texture: each texel's colour, and in its alpha the light's way to what it shows (the sky's FOV_SKY; a body's below nought), for
// what is drawn over it (behind.gdshaderinc). Neighbouring rays mostly meet neighbouring places, so few are followed: nine of every
// tile of 16 x 16 texels, nine of each quarter of those that are no one thing, a ray a texel of the quarters that are none either.
// SORT: a tile's cone of rays, by CLEAR's rows and without a ray: whether one of them may meet the floor in the curved zone.
// In a small texture the tiles that none may are not probed (foveation.gd's probe_room); if there are no others, a ray goes from every texel at once.
// PROBE: where nine rays of each tile come to, and whether the whole tile sees one smooth piece of the floor or the sky. Such
// tiles' texels take their places from the nine (FILL), the others are split or go to RAYS.
// PROBE and RAYS are each built with FLOOR_IN_ZONE too: then they search for the floor in the zone (geo_floor). That search, even unused, takes
// twice the registers on the headset and does not fit its cache of instructions: a ray through such a program costs it six times as much. So
// a tile takes it only if one of its rays may need it, at any height of the throat. RAYS with FLOOR_MAY does not search but finds that out by
// the tile's own rays. What SORT knows to need neither goes to a RAYS that does not ask: a program half as long again, though it skips what it has
// more, takes a third longer on the headset.
// And the bodies in the zone (ZONE_PASS): zone_passes.gdshaderinc, which foveation.gd puts in here with theirs.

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
	vec4 room;          // tiles of 8 x 8 texels the buffers have room for, foveation.gd's probe_room, stretches of the bodies' ways; the frame's stamp, for their cells
} fovp;
#ifdef ENDS
layout(set = 0, binding = 3, std430) buffer Ends {
	vec4 ends[4];       // each eye's: (its rows' ends (geo_xt_range); zone_parts), zone_places
};
#else
layout(set = 0, binding = 3, std140) uniform Ends {
	vec4 ends[4];
};
#endif
// A uniform buffer's constant places are in the headset's registers before a shader starts: an eye's numbers are
// chosen of the two there, not loaded by the eye, for which the rays would wait.
#define EYE_OF(a, v) ((v) == 0u ? a[0] : a[1])
#define EYE(k, v) ((v) == 0u ? fovp.eyes[k] : fovp.eyes[5 + k])
#define EYE_ENDS(k, v) ((v) == 0u ? ends[k] : ends[2 + k])
// how wide a pixel of the picture is, radians
#define FOV_PIXEL (2.0 * fovp.ray[0][0].x / fovp.pic.x)
vec3 fov_ray(vec2 clip, uint v) {
	return EYE_OF(fovp.ray, v)[0].xyz * clip.x + EYE_OF(fovp.ray, v)[1].xyz * clip.y + EYE_OF(fovp.ray, v)[2].xyz;
}
#ifndef ZONE_PASS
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
// may. For RAYS a group each, those left to it: without the search, three lists an eye, by what PROBE found out of the bodies past the zone (nothing, for SORT
// left them; some; that there are none); those of which it is not known whether a ray needs the search; those where one does. For FILL a
// group of 8 x 8 texels each: the quarters of wide tiles, and tiles
#define WIDE 0u
#define NARROW 2u
#define LEFT 4u             // and the other eye's
#define LEFT_MAY 6u
#define LEFT_FLOOR 7u
#define LEFT_LISTED 8u
#define LEFT_BARE 10u
#define FILLS_WIDE 12u
#define FILLS 13u
#define NONE uint(LISTS)
layout(set = 0, binding = 7, std430) buffer Tiles {
	uint list[LISTS][4];
	uint tiles[];
} cut;
#define ROOM uint(fovp.room.x)
// The bodies the rays of the tiles of LEFT_LISTED may meet (lens_some), beside them: in the place of FILL's lists, whose tiles are with their rows
#define TILE_BODIES(l, n) cut.tiles[((l) + FILLS_WIDE - LEFT_LISTED) * ROOM + (n)]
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
#if defined(PROBE) || defined(RAYS) || defined(FILL)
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

#ifdef RAYS
// RAYS in three more ways, each a pipeline of its own (foveation.gd's _build): over every tile there is, no list; over those of LEFT_LISTED; and of LEFT_BARE,
// without the bodies' part of the program, a third of it
layout(constant_id = 1) const bool ALL = false;
layout(constant_id = 2) const bool LISTED = false;
layout(constant_id = 3) const bool BARE = false;
#define LENS_LISTED LISTED
#define LENS_NONE BARE
#endif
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
	vec3 eye = EYE(4, v).xyz;
	float ale = abs(EYE(0, v).x);
	vec2 parts = zone_parts(ale, eye);
	ends[2u * v] = vec4(geo_xt_range(ale, eye), parts);
	ends[2u * v + 1u] = zone_places(parts);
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
	imageStore(xt_img, ivec2(k, row), geo_xt_texel(ale, EYE(4, v).xyz, outward, EYE_ENDS(0, v).xy, k));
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
#elif defined(ZONE_PASS)
#include_zone_passes
#else
// The parabola of u and v, -1..1 across a tile: q[0] + q[1] u + q[2] v + q[3] u v + q[4] u^2 + q[5] v^2
vec4 tile_value(vec4 q[6], vec2 u) {
	return q[0] + u.x * (q[1] + u.y * q[3] + u.x * q[4]) + u.y * (q[2] + u.y * q[5]);
}

// The way across the zone of a ray that enters it (geo_exit_ray), by its eye's row, if that holds it
bool fov_way(uint v, vec4 e, float b, float gap, float sigma, bool outward, out vec3 w) {
	int k, row = 2 * int(v) + (outward ? 0 : 1);
	float ale = abs(e.x), x = geo_xt_place(ale, b, gap, sigma, EYE_ENDS(0, v).xy, k);
	vec4 a = imageLoad(xt_img, ivec2(k, row));
	w = geo_xt_way(a, imageLoad(xt_img, ivec2(k + 1, row)), x, ale, b, sigma, outward);
	return a.w > 0.5;
}

// from a place in the picture straight into the tangent space at the eye (geo_exit_ray takes the ray of any length)
mat3x4 fov_rays(uint v) { return mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat3(EYE_OF(fovp.ray, v)); }

#if defined(SORT) || defined(PROBE)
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

#if defined(SORT)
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
// edge, no nearer floor, no body, no image after another turn round the throat. A plane seen in perspective, and so the flat floor, has its place over
// the way and 1 over the way linear across the picture: such ratios of parabolas fit it at any slant. In the zone they fit it where it bends little
// over the tile. It is the place that is smooth, w too, not the pattern (|w| has a crease in the middle of the throat).
// An invocation a tile. (An invocation a ray, the nine put together through shared memory, takes the headset three times as long where no floor is
// searched for, and no less where it is.)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// what a ray came to
#define MET_WHERE 3u        // geo_floor's: 0 past the zone, 1 in it, 2 before it or without it
#define MET_FLOOR 4u        // the floor, else the sky
#define MET_A 8u            // on universe A's side
// radians: the rays of a tile that is one thing turn by TURN at most off the middle one's. So the quarters of a wide one that turn by four times that and more
// seldom are, and go to RAYS untried
#define TURN 0.5
#define WHIRL (4.0 * TURN)
// between how many lines, less one, all of a tile's past the zone are held, and radians between two of them at most
#define FAN 2
#define FAN_STEP 1.0
// The bodies (lens_cull) that the rays of a tile may meet past the zone, a bit each: those near the plane of its lines that the lines do not all pass on one
// side. e: the eye (EYE(0, v)); t0: the middle ray's t; the rest as in main. Each line touches a circle round the centre, of the radius b its ray passes at. For a body's
// middle at C from the centre, in the plane, the line at the angle a from it passes C sin a - b from it. Over an angle less than pi that is nowhere less than at both ends
// if they are past the body on the outer side. On the inner side the most between two lines FAN_STEP apart is the ends' C sin a over cos(FAN_STEP / 2).
// What the list promises, for whoever draws by it. No body that a ray of one of the tile's texels meets after it comes out of the zone is missing. It
// holds more: a body is a ball of its reach here (a pillar's is four times as broad as the pillar), it may be under the horizon or behind another, and the nine's
// spread is taken a quarter wider. A tile has a list only if all nine rays come out of the zone on one side and SORT knows that none meets the floor in it. The rest
// may show any body of either universe: those SORT leaves to RAYS (the edge of the zone or the photon sphere goes through them, or there are no probes in so small
// a texture), those whose rays part, and those of the passes with the search. Nor does it tell of bodies in the zone, nor of those on the line of a ray that
// passes the zone by (lens_near).
uint tile_bodies(vec4 e, vec3 t0, bool other, float whole0, vec2 turned, vec2 pass_, float apart) {
	// (the tile's other rays go no more than a quarter past what the nine differ by)
	float from = whole0 + 1.25 * turned.x, fan = 1.25 * (turned.y - turned.x), b0 = 0.5 * (pass_.x + pass_.y), db = 0.625 * (pass_.y - pass_.x);
	vec2 d[FAN + 1];            // (sine, cosine) of the lines' angles off the eye's radial direction
	for (int k = 0; k <= FAN; k++) d[k] = geo_sincos(mod(from + fan * float(k) / float(FAN), 2.0 * GEO_PI));
	bool narrow = fan <= float(FAN) * FAN_STEP;
	vec3 n = e.yzw, N = cross(n, t0);
	bool in_a = (e.x >= 0.0) != other;
	int i0 = in_a ? 0 : int(lens_n.x), i1 = i0 + int(in_a ? lens_n.x : lens_n.y);
	uint some = 0u;
	for (int g = i0 & ~3; g < i1; g += 4) {
		vec4 x = lens_cull[g], y = lens_cull[g + 1], z = lens_cull[g + 2];
		vec4 up = x * n.x + y * n.y + z * n.z, across = x * t0.x + y * t0.y + z * t0.z, off = x * N.x + y * N.y + z * N.z;
		// how near a body the lines may be and miss it: by the plane, its slice there
		vec4 reach = lens_cull[g + 3] + db + 1.25 * apart * sqrt(x * x + y * y + z * z), slice = reach * reach - off * off;
		ivec4 i = g + ivec4(0, 1, 2, 3);
		uvec4 may = uvec4(greaterThanEqual(slice, vec4(0.0))) * uvec4(greaterThanEqual(i, ivec4(i0))) * uvec4(lessThan(i, ivec4(i1)));
		if (narrow) {
			reach = sqrt(max(slice, vec4(0.0)));
			vec4 inner = min(b0 - reach, (b0 - reach) * cos(0.5 * FAN_STEP));
			uvec4 past = uvec4(1u), before = uvec4(1u), behind = uvec4(1u);
			for (int k = 0; k <= FAN; k++) {
				vec4 c = up * d[k].x - across * d[k].y;
				past *= uvec4(greaterThan(c, b0 + reach));
				before *= uvec4(lessThan(c, inner));
				behind *= uvec4(lessThan(up * d[k].y + across * d[k].x, -reach));
			}
			may *= uvec4(1u) - max(past, max(before, behind));
		}
		some |= (may.x | (may.y << 1) | (may.z << 2) | (may.w << 3)) << g;
	}
	return some;
}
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
	vec3 first = vec3(0.0);
	float side0 = 1.0, turn0 = 0.0;
	vec2 lows = vec2(1e9, -1e9);
	uint met0 = 0u;
	bool one = true, deep = false;
	// their lines past the zone, if all come out of it on one side: by what angle each is turned off the middle one's (whole), between what distances from the centre
	// they pass, and how far their planes are off its (each has the eye's radial direction in it and its own t)
	bool through = true;
	vec3 t0 = vec3(0.0);
	float whole0 = 0.0, apart = 0.0;
	vec2 turned = vec2(0.0), pass_ = vec2(1e9, -1e9);
	bool other0 = false;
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
			float whole = w.x + geo_atan2(b, sqrt(max((g_prof2.x - b) * (g_prof2.x + b), 0.0)));      // (geo_exit_at)
			if (k == 0) {
				t0 = t;
				whole0 = whole;
				other0 = w.z > 0.5;
			}
			through = through && told && (w.z > 0.5) == other0;
			turned = vec2(min(turned.x, whole - whole0), max(turned.y, whole - whole0));
			pass_ = vec2(min(pass_.x, b), max(pass_.y, b));
			apart = max(apart, length(t - t0));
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
		} else through = false;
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
		}
		one = one && met == met0 && abs(turn - turn0) <= TURN;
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
	// changes so slowly that a twentieth shows nowhere but at the edge of the sun.
	vec4 most = abs(c1 - 8.0 * (a1 + b1) + 28.0 * middle) * (28.0 / 1044.0);
	vec4 miss = max(most, (8.0 / 28.0) * most + max(abs(cu - 4.0 * au), abs(cv - 4.0 * bv)) / 9.0);
	vec3 reach = (abs(fit[1].xyz) + abs(fit[2].xyz)) / middle.w;       // half its change over the tile
	float haze = ground ? exp(min(1.0 / (middle.w * LOOK_HAZE), 20.0)) : 1.0;
	bool fine = ground || dot(vec3(side0 * first.x, first.yz), side0 > 0.0 ? LOOK_SUN_A : LOOK_SUN_B) > 0.9;
	vec3 may = (fine ? 0.01 : 0.05) * max(reach / half_, vec3(1e-4)) * haze + 1e-6 * abs(first);
	one = one && all(lessThanEqual((miss.xyz + 0.5 * reach * miss.w) / middle.w, may)) && miss.w <= 2e-3 * middle.w * (ground ? 1.0 + 0.02 * haze : 1.0);
	// Not where another ray of the tile may meet the floor first: these pass over it on their way by no more than they differ. (Where only some of
	// them come over it at all, the nearer floor and what is past it run together: a slip there shows nowhere)
	one = one && (lows.x > 1e8 || lows.x > 0.5 * (lows.y - lows.x) + 1e-3);
	// Which bodies may be in the light's way past the zone, a bit each
	bool may_search = (from_list & 1u) != 0u, whirl = wide && !may_search && turned.y - turned.x > WHIRL;
	uint some = through && (one || !may_search && (whirl || !wide)) ? tile_bodies(e, t0, other0, whole0, turned, pass_, apart) : ~0u;
	if ((met0 & MET_WHERE) == 0u) one = one && some == 0u;
	// A wide tile's quarters are tried by themselves. A narrow one's texels take a ray each, with the search if one of the nine met the floor in the zone
	uint many = wide ? 4u : 1u, l = !on ? NONE : one ? (wide ? FILLS_WIDE : FILLS) : wide && !(whirl && through) ? NARROW + (from_list & 1u) : deep ? LEFT_FLOOR
			: may_search ? LEFT_MAY : (!through ? LEFT : some == 0u ? LEFT_BARE : LEFT_LISTED) + v;
	uint n = list_join(l, many);
	if (l < FILLS_WIDE) for (uint j = 0u; j < many; j++) cut.tiles[l * ROOM + n + j] = (tile & ~TILE_WIDE) + (j & 1u) + ((j >> 1) << 10);
	if (l == LEFT_LISTED + v) for (uint j = 0u; j < many; j++) TILE_BODIES(l, n + j) = some;
	if (l != FILLS_WIDE && l != FILLS) return;
	uint r = FILL_ROW(l, n);
	for (uint j = 0u; j < 6u; j++) fills[r + j] = floatBitsToUint(fit[j]);
	fills[r + 6u] = uvec4(floatBitsToUint(first), tile | (ground ? FILL_FLOOR : 0u) | (side0 > 0.0 ? FILL_A : 0u));
	fills[r + 7u] = uvec4(floatBitsToUint(px), 0u);
}
#else
// show and what the tests ask for are in programs of their own (foveation.gd, "_marks"): even switched off they
// would cost every texel of every frame.
layout(constant_id = 0) const bool MARKS = false;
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
// The floor at a texel of a tile, by at, the tile's parabolas there (tile_value), and the tile's last-but-one row (look_ground_in's)
vec4 fill_floor(vec4 at, vec3 first, float sheet) {
	at.xyz /= at.w;
	// w from the middle ray's sheet, and past the middle of the throat from the other
	float up = sheet * at.z, h = geo_h(), wd = min(first.z - up, 2.0 * h - first.z + up), r = length(vec3(at.xy + first.xy, g_lift));
	return look_ground_in(at.xy + first.xy, wd, (h - first.z + up < 0.0 ? -sheet : sheet) * geo_l_at(r, wd));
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
		sn.a = fill_floor(at, first, sn.sheet);
		sn.ab = look_side(sn.a.w);
		// the differences to the neighbours in its 2 x 2 square of texels, as RAYS has them: the parabola a step on
		vec2 to = step_ * (1.0 - 2.0 * vec2(lq & 1u));
		dx = fill_floor(at + to.x * (fit[1] + u.y * fit[3] + (2.0 * u.x + to.x) * fit[4]), first, sn.sheet) - sn.a;
		dy = fill_floor(at + to.y * (fit[2] + u.x * fit[3] + (2.0 * u.y + to.y) * fit[5]), first, sn.sheet) - sn.a;
	}
	fov_store(uvec3(8u * TILE_AT(tile) + lq, TILE_EYE(tile)), lens_ground(sn, dx, dy, px.x + dot(px.yz, u)), sn.kind == 0 ? FOV_SKY : sn.way, false);
}
#else
shared vec4 s_a[64];
shared float s_edge[64];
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
		if (LISTED) lens_some = subgroupBroadcastFirst(subgroupElect() ? TILE_BODIES(l, n) : 0u);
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
	float rho, s, k, edge = -1.0;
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
	if (used) {
		bool near = false;
		if (!lensed) {
			// a ray that misses the zone: two texels' turn, as the quad filters between neighbouring
			// texels (lens_near). How far the ray turns with the point two texels along x: its change there, less what
			// of it only makes the ray longer
			vec4 to = rays[0] * (4.0 / fovp.pic.x);
			float DD = dot(D, D);
			vec4 turn = to - (dot(to, D) / DD) * D;
			near = lens_near(e.x, eye.x, D, s * sqrt(dot(turn, turn) / DD));
		}
		sn = lens_seen(e.x, eye, e.yzw, t, ca, sa, b, gap, sigma, through, w, near);
		edge = dot(sn.box, sn.box) > 0.0 ? look_box_edge(sn.box) : -1.0;
	}
	// a fragment shader's dFdxFine and dFdyFine: the differences within each 2 x 2 square of texels
	s_a[i] = sn.a;
	s_edge[i] = edge;
	barrier();
	if (!used) return;
	uint row = i & ~1u, col = i & ~8u;
	float de = abs(s_edge[row + 1u] - s_edge[row]) + abs(s_edge[col + 8u] - s_edge[col]);
	vec3 c = sn.kind == 2 ? lens_body_colour(sn, vec2(edge, de)) : lens_ground(sn, s_a[row + 1u] - s_a[row], s_a[col + 8u] - s_a[col], sqrt(s * k));
	fov_store(id, c, sn.kind == 0 ? FOV_SKY : (sn.kind == 2 ? -1.0 : 1.0) * min(sn.way, FOV_SKY), lensed);
}
#endif
#endif
#endif
