// The bodies in the curved zone, before they are drawn: more of foveation.gdshaderinc's passes, which takes this in after its
// own buffers. docs/geometry.md, «Предметы в кривой зоне».
//
// All the rays of an eye at the same angle chi off its radial direction go one way, each in its own plane round that direction.
// So the throat's shape comes in by the ways of a few hundred rays, whatever is in it. chi is cut into spans
// (zone_spans.gdshaderinc), and once a frame
//   ZONE_RAYS works out three rays of each span, at its ends and between, and which places of its ring are out of the picture,
//   ZONE_NEAR lists where they come near a body: a stretch for each piece of the way and each time the way comes round by it, and which rays of
//     the span do,
//   ZONE_WAYS takes three ways of each stretch next to the body, each a parabola, by whose powers any of its rays goes there,
//   ZONE_PLACES finds the places of the picture of a body next to the eye that need no cells, and how each is drawn (zone_middles.gdshaderinc), the cubes' and the balls' by a program each,
//   ZONE_WALLS notes where in the picture every ray surely comes into a body, and by how many metres on,
//   ZONE_HIDES by those walls notes what of the floor's texture is behind a body next to the eye;
//   ZONE_CUT leaves the stretches that are wholly behind walls or need no cells, and says of the others how finely to ask,
//   ZONE_CELLS cuts what the stretch may show of the body, and no other is surely before, into cells: pieces of a ring of the picture round the eye's direction.
// zone_bodies.gdshaderinc draws those. A pixel finds its own ray's way by the body, and a short closed calculation where that enters the body
// (zone_cell.gdshaderinc).
//
// What the headset's GPU takes its time for, measured on it: past some three thousand instructions a core fetches a program over
// and over, and it takes twice as long; 64 invocations go together, and all wait for the one with the most to do; and a vector read, from a buffer, a texture or a workgroup's memory alike, costs a ray as
// much as a hundred multiplications.

// the bodies (Renderer.set_objects), ZONE_BODY rows each: C, (size, a cube's below 0; colour), and four axes of R^4: a cube's own
// three and the space's normal at C, a ball's just R^4's. No uniform buffer: the headset's compiler may take another body's row
// from one (tools/ir3_wrong_index.patch)
layout(set = 0, binding = 10, std430) readonly buffer ZoneBodies {
	vec4 body[ZONE_BODY * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
// ZONE_RAYS' ways, ZONE_RAY rows a ray (zone_ray_get), three a span, of eye 0 and then of eye 1
layout(set = 0, binding = 11, std430) buffer ZoneRays { vec4 rays[]; };
// The list of the stretches: a pass's dispatch by ZONE_GROUP of them, and how many
const uint ZONE_GROUP = 16u;
// (a stretch into the list, n its place, LIST_ROW groups a row, `per` stretches a group)
#define LIST_ADD(list, per, n) uint n = atomicAdd(list[3], 1u); if (n % (LIST_ROW * per) == 0u) atomicAdd(list[1], 1u)
layout(set = 0, binding = 12, std430) buffer ZoneNears {
	uint list[4];
	uvec4 at[];         // two a stretch: zone_stretch_code; then bits of floats: between which places across the span, -1..1, its rays are, and the turn there. Of one
	                    // that spins (ZONE_NEAR) that turn's part it is for: its middle less the turn, and half of it; and how far the span's three rays have turned.
	                    // Last which part of the way next to the body it is, and of how many << 16
} zn;
// ZONE_WAYS' rows, ZONE_WAYS_ROWS a stretch, the last where its rays are (below), the one before it the middle ray's third power of t, and before those five for each ray: the powers of the place t next to the body, -1..1, of the point (along the
// eye's direction, across it, w) and the metres on; then the metres its piece starts and ends at, how far off the body it passes, and
// on the cylinder how far along that it goes each turn, else 0. (The metres have no power 2: there is how much further that is off for a metre the centre is further off the
// eye's direction. And in the fourth row how far it has turned at the least when it comes to the body, in y at the most, and in w by how much the piece ends short of the body, or on the cylinder, which has no end
// there, the share of a step along it that the way is further off by)
layout(set = 0, binding = 18, std430) buffer ZoneWays { vec4 ways[]; };
#if defined(ZONE_RAYS) || defined(ZONE_WALLS) || defined(ZONE_CUT) || defined(ZONE_CELLS) || defined(ZONE_HIDES) || defined(ZONE_PLACES)
// By how many metres on every ray of a place of the picture has surely come into some body (ZONE_WALLS), for ZONE_CELLS to leave out what comes only after that: of each eye, span, place round the eye's
// direction and part of the span, as 0x7f800000, infinity's bits, less those of that number: so nought is that there is none. OUT_OF_PICTURE is less infinity: a place no pixel is in (ZONE_RAYS)
layout(set = 0, binding = 20, std430) buffer ZoneWalls { uint walls[2u * (uint(ZONE_BINS) + 2u) * uint(WALL_ROUND) * uint(WALL_ACROSS)]; };
// (after both eyes' spans a row for each side of each one's zone_core, for what hides all of its spans at once)
#define WALL_CORE(v, side, round_) walls[((2u * (uint(ZONE_BINS) + (v)) + uint(side)) * uint(WALL_ROUND) + (round_)) * uint(WALL_ACROSS)]
const float PER_WALL = 2.0 * GEO_PI / float(WALL_ROUND);
const uint OUT_OF_PICTURE = 0x80000000u;
// In its last eight bits, that are less than any margin here: whether the place is the middle of a body's face, drawn by its corners (zone_middles.gdshaderinc), and then which body's. Its rays come in there, and
// have not been in it before: a body has no hollows, and a way that bends by less than it is aslant to the face was before that outside it. So no stretch of that body has cells there, but one whose part of the
// way ends before: an image nearer by a turn
const uint WALL_MIDDLE = 128u;
#define WALL_WHEN(word) uintBitsToFloat(0x7f800000u - ((word) & ~255u))
#define WALL_WHOSE(body) (WALL_MIDDLE | (body))
// The walls' places round the eye's direction are from this one on, a direction that all bodies have the same
#define WALLS_FROM(en) normalize(cross(en, abs((en).z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)))
#endif
#ifdef ZONE_CELLS
// What zone_bodies.gdshaderinc reads of a stretch, ZONE_WAY texels, ZONE_ROW stretches a row: the powers 0, 1 and 2 of the ray's place across its span, x = -1..1,
// of where the way is next to the body (t = 0): from the body's centre along the eye's direction, to the body's side of that and along w, and how many
// metres on; (the span's middle and half its width, the slot + 16 the eye + 32 if the body is on the other side of the eye's direction + 64 what zone_floor has to know of it, the first of its turns on the cylinder that have cells of their own);
// (between which x the body may be if that is known, how far round there); of a stretch that spins the powers of x of one over how far a ray has turned, and how far for the middle of its part; of any other nought, and the powers of x of how far the way goes along the cylinder each turn (in full: a turn is up to some hundred metres, and many come)
// and how the way goes there, by t: that is the power 1 of t, with 0 of x
// and in half floats, ZONE_WAY_HALF texels: of the powers of t, 1 with 1 and 2 of x, 2 with 0 and 1, by the last about where on the way it enters the body; the powers of x of where the piece starts less the metres on, and zone_here's piece; and in w of these
// two and of the power 2 with 0 the power 3 of t. That one of a stretch that spins, which goes without: one over half its part of the turn
// The cells, CELL_ROW a row (zone_cell_ends): the stretch and its turn, from where to where round the eye's direction, the frame's stamp, and between which rays of the span. And the draw command of the mesh that has ZONE_QUADS of them an instance
layout(set = 0, binding = 15, rgba32f) uniform restrict writeonly image2D cells_img;
layout(set = 0, binding = 16, std430) buffer ZoneBalls { uint balls_cmd[]; };
layout(set = 0, binding = 19, std430) buffer ZoneCubes { uint cubes_cmd[]; };
layout(set = 0, binding = 21, std430) buffer ZoneBallsTurns { uint balls_turns_cmd[]; };
layout(set = 0, binding = 22, std430) buffer ZoneCubesTurns { uint cubes_turns_cmd[]; };
// (how many in all in either half of cells_img, those that had no room too; and in each list: zone_cell_at)
// And the most there were in a frame, stretches, and cells in either half, since the game began (Foveation._room_told)
#endif
#ifdef ZONE_CUT
layout(set = 0, binding = 13, rgba32f) uniform restrict writeonly image2D ways_img;
layout(set = 0, binding = 14, rgba16f) uniform restrict writeonly image2D halves_img;
#endif
#if defined(ZONE_CUT) || defined(ZONE_CELLS)
// What ZONE_CUT leaves to ZONE_CELLS: runs of places to ask about, no more than ZONE_RUNS a stretch: the stretch, how many they are, the power of two of all its places round | where the first of those begins, of 4096 steps, << 8, and
// which of them the run begins with. Before them, as ZoneNears,
// the workgroups of that and how many stretches
layout(set = 0, binding = 29, std430) buffer ZoneCut {
	uint cut_list[4];
	uvec4 cut_at[];
};
#endif
#if defined(ZONE_NEAR) || defined(ZONE_PLACES)
// Which of the stretches are of a body by the eye (zone_by_eye), for ZONE_PLACES: they are some fifth of all, and in the list of all the GPU kept a wave of 64 for a dozen. The cubes', and a room on the balls'; before them the
// workgroups for either and how many
layout(set = 0, binding = 30, std430) buffer ZoneHeld { uint held[8], held_at[]; };
#endif
#if defined(ZONE_CUT) || defined(ZONE_CELLS) || defined(ZONE_PLACES)
// (and how many middles, of balls and of cubes, and places of the near cubes with an edge)
layout(set = 0, binding = 17, std430) buffer ZoneCount { uint cells[2], listed[4], most_stretches, most_cells, middles_n[4]; };
#endif

#include_zone

// eye v's ray through pixel p, a tangent vector at the eye
vec4 zone_ray(uint v, vec2 p) {
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	return d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
}

float zone_size(uint i) { return abs(zb.body[ZONE_BODY * i + 1u].x); }
bool zone_cube(uint i) { return zb.body[ZONE_BODY * i + 1u].x < 0.0; }
// How far from its centre in R^4 a body reaches, a hair more. Of a cube's 4D box [-s, s]^4 the space's points along the
// normal are no further off than it bends over the corners' sqrt(3) s
float zone_reach(uint i) {
	float size = zone_size(i);
	if (!zone_cube(i)) return 1.02 * size;
	float R = min(g_prof.y, g_prof2.z), d = 1.7320508 * size;
	float t = min(d < R ? d * d / (R + sqrt((R - d) * (R + d))) : size, size);
	return 1.02 * sqrt(d * d + t * t);
}

#ifndef ZONE_RAYS
// Ray j (0..2) of a span
ZonePath zone_ray_get(uint v, uint bin, uint j) {
	uint at = ZONE_RAY * (3u * (ZONE_BINS * v + bin) + j);
	vec4 a = rays[at], b = rays[at + 1u], c = rays[at + 2u], d = rays[at + 3u], f = rays[at + 4u], g = rays[at + 5u];
	ZonePath z;
	z.g = GeoLeg(a.x, a.y, a.z, f.w, b.xy, b.z, b.w);
	z.eye = vec3(EYE(4, v).x, a.w, geo_eye_w(EYE(0, v).x, EYE(4, v).y));
	z.dir = c.xy;
	z.to1 = c.z;
	z.first = int(c.w) & 7;
	z.passes = c.w > 7.5;
	z.side = d.x;
	z.away = d.y;
	z.l2 = d.z;
	z.dl2 = d.w;
	z.m2 = f.x;
	z.cyl = f.yz;
	z.at2 = g.xy;
	z.at4 = g.zw;
	return z;
}
// Its angles
vec2 zone_span_chi(uint v, uint bin) {
	vec2 parts = EYE_ENDS(0, v).zw;
	vec4 places = EYE_ENDS(1, v);
	return vec2(zone_chi(float(bin), bin, parts, places), zone_chi(float(bin + 1u), bin, parts, places));
}
// Of which side of zone_core a span is: from which span on that is, before which, the one of them that is next to the ray that winds for ever, and 0 or 1; below nought: of none
ivec4 zone_core_of(uint v, uint bin) {
	int all_ = int(EYE_ENDS(2, v).w), b = int(bin), from = all_ & 255, edge = all_ >> 8 & 255, to = all_ >> 16;
	if (b < from || b >= to) return ivec4(0, 0, 0, -1);
	return b < edge ? ivec4(from, edge, min(from + CORE_SPANS, edge - 1), 0) : ivec4(edge, to, max(to - CORE_SPANS, edge), 1);
}
// A stretch: its body, piece, eye and span; whether the body is on the other side of the eye's direction as the way comes by; whether it spins (ZONE_NEAR); and which
// part of the way next to the body it is, of how many
uint zone_stretch_code(uint i, int k, uint v, uint bin, bool other, bool spins) {
	return i | uint(k) << 4u | v << 7u | (other ? 1u : 0u) << 8u | (spins ? 1u : 0u) << 9u | bin << 10u;
}
#define ZONE_BIN(code) (code >> 10 & 255u)
// (a stretch of all its piece's way within reach by the profile: ZONE_NEAR)
const uint ZONE_THROUGH = 1u << 18;
// (and of a stretch on the cylinder, some of whose rays come by the body about half a turn from it, and so next to it on this turn or on that: ZONE_WAYS asks for it from one place for all of them, where
// they have turned by its angle, or if they go more along the throat than round it, where they are as high up as it is. From either the way to where a ray is next to it is no longer than
// a quarter of the way round. By the angle alone a ray along the axis was asked for it kilometres past the throat's end, and a ball that filled a throat of some centimetres had a hole there)
const float ZONE_STRAIGHT = 1e6;       // what ZONE_WAYS says it has turned, below nought, of a way that is the straight line from the eye
const uint ZONE_BY_TURN = 1u << 19, ZONE_BY_LEVEL = 1u << 20;
// (and on the cylinder next to a body that the eye is by: of the two stretches it has one is of the way from the eye on before it has gone round, and the other of all the turns after. Together they began as far behind the eye as a
// body reaches, for the sake of those turns: twice as long as the first needs, in two parts that met where the rays of a cube in the hand come into it; and next to right across the throat no pixel knew its turn)
const uint ZONE_FIRST = 1u << 21, ZONE_LATER = 1u << 22;
// (and one of all the spans of one side of zone_core)
const uint ZONE_CORE = 1u << 23;
// Between which angles off the radial direction a stretch's rays are, part: between which places across its span
vec2 zone_stretch_chi(uint v, uint code, vec2 part) {
	if ((code & ZONE_CORE) != 0u) return zone_core_of(v, ZONE_BIN(code)).w == 0 ? EYE_ENDS(2, v).xy : EYE_ENDS(2, v).yz;
	vec2 whole = zone_span_chi(v, ZONE_BIN(code));
	return mix(whole.xx, whole.yy, 0.5 + 0.5 * part);
}
// Whether the places of a stretch of a body by the eyes show all of it (ZONE_PLACES says the first of these, and the second of one that had no room for a place)
#define BY_PLACES(n) (zn.at[2u * (n) + 1u].x == ~0u && zn.at[2u * (n) + 1u].y != ~0u)
const uint MOST_STRIPS = 64u, MOST_POWER = 6u;        // of turns asked one by one, and the power of two of the places round of each
const float ZONE_MANY = 1024.0;          // no span lists more at once of anything: what a loop there goes by is a turn or a length, and one that is not finite would keep the GPU at it for ever. (The most there is
                                         // is some 490 parts, along a fillet of 3 cm in a throat of 3 m, by which a ray winds; in the game's own throats some 70. ref/test_bodies.py fails from half of this on)
const float ZONE_LONGER = 1.2;           // so much longer than what is within reach is the way that one of those is asked along
// The body as the rays' planes have it: how far its centre is along the eye's direction and off it. Of its two sides, that of its centre and the other, each stretch is of
// one: how far round that the planes that meet it go at the most, and how much nearer to the direction its centre comes in those
struct ZoneBody {
	vec4 C;
	float reach;
	float along;
	float side;
	float round_;
	float slack;
	float slack_round;      // and how much further round the throat's middle it is in those
};
ZoneBody zone_body(uint i, vec3 en) {
	ZoneBody q;
	q.C = zb.body[ZONE_BODY * i];
	q.reach = zone_reach(i);
	q.along = dot(q.C.xyz, en);
	q.side = geo_aside(q.C.xyz, en).w;
	// (the two sides next to each other, a hair over)
	q.round_ = q.side <= q.reach ? 0.5 * GEO_PI + 0.003 : geo_asin(q.reach / q.side);
	q.slack = q.side <= q.reach ? q.side : q.side - sqrt((q.side - q.reach) * (q.side + q.reach));
	q.slack_round = geo_atan2(q.side - q.slack, q.along) - geo_atan2(q.side, q.along);
	return q;
}
// where the eye is from a point
#define EYE_FROM(v, P) (vec4(EYE(4, v).x * EYE(0, v).yzw, geo_eye_w(EYE(0, v).x, EYE(4, v).y)) - (P))
// On the cylinder a body is by the eye so near for its radius, at the most. A way that has turned by phi is longer than the straight line by phi^2 / 24 of it, here a 375th, and the place next to the body is taken for no farther on
// than 1.02 of the distance to its centre: that holds to 0.69. Less is right too, and dearer (docs/geometry.md, «Середины»)
const float HELD_WITHIN = 0.25;
// Whether the eye is in a body, or no farther out of it than that
bool zone_round_eye(uint i, vec4 to_eye, float out_) {
	uint row = ZONE_BODY * i;
	float size = zone_size(i) + out_;
	return zone_cube(i) ? all(lessThan(abs(to_eye * mat4(zb.body[row + 2u], zb.body[row + 3u], zb.body[row + 4u], zb.body[row + 5u])), vec4(size))) : dot(to_eye, to_eye) < size * size;
}
// How much the space bends at the most anywhere, 1/m. (At a crease, h < R, that is at once)
float zone_all_bend() { return g_prof2.w > 0.0 ? 1e9 : max(max(1.0 / g_prof.x, 1.0 / g_prof.y), 1.0 / g_prof2.z); }
// Whether a body is so near the eye and so small for how much the space bends, by bends on the way to it, that ZONE_PLACES takes it. to_eye: the eye from its centre
bool zone_by_eye(ZoneBody q, float size, vec4 to_eye, bool winds, float bends, float all_bend) {
	float least = max(length(to_eye) - q.reach, 0.0);
	// No ray that has gone out of the body's slab by the side away from the eye comes back to it: with a way s and a half size h that takes s^2 > 2 h R. Nor is a body so large for how the space bends that its faces across the
	// space's own normal matter: as far from its centre as its corners, 3^0.5 h, a circle of radius R is R - (R^2 - 3 h^2)^0.5 off it, and that is less than h if h < R / 2. That is R all over the body: of one that the cylinder ends under it is the fillet's, and of one over a crease it is none
	bool over_end = winds ? abs(q.C.w) + q.reach > g_prof.z : g_prof2.w > 0.0 && abs(q.C.w) < q.reach;
	return bends * least * least < 2.0 * size && (over_end ? all_bend : bends) * size < 0.5;
}
// And whether it has one stretch for all of a side of zone_core: a span's rays by themselves have no say in that, or some would leave to it what it does not know of. theta: how far round it is off the eye's direction, near: how far round it reaches.
// (With none of its stretches along all of a fillet, ZONE_THROUGH)
bool zone_has_core(ZoneBody q, float size, vec4 to_eye, bool winds, float theta, float near) {
	float bends = winds ? 1.0 / g_prof.x : max(1.0 / g_prof.y, 1.0 / g_prof2.z);
	return zone_by_eye(q, size, to_eye, winds, bends, zone_all_bend()) && theta <= near && q.reach * (1.0 / g_prof.y + 1.0 / g_prof2.z) < 1.0 && (!winds || length(to_eye) < HELD_WITHIN * g_prof.x);
}
// How far before and after the place next to its centre a way may enter a body (metres): a ball before it, and a cube past it too, by a face
// along the way at that face's far corner: 2^0.5 of half its side, and its reach is 3^0.5; if the eye is within it, it leaves it, and that is as far after. (So a ball's outline, where that place is, comes to one of the three where a
// parabola is right: ZONE_WAYS)
vec2 zone_window(uint i, ZoneBody q, uint v) {
	vec4 off = EYE_FROM(v, q.C);
	// (the reach is straight across, and the way may go round a circle to there)
	float x = clamp(0.5 * q.reach / min(min(g_prof.y, g_prof2.z), g_prof.x), 1e-3, 1.0);
	return q.reach * geo_asin(x) / x * vec2(1.05, dot(off, off) < q.reach * q.reach ? 1.05 : (zone_cube(i) ? 0.86 : 0.075));
}
// The same on the cylinder (window: zone_window's), of a ray that goes along it by tilt a metre, from the place next to the body on the unrolled cylinder, or if by_turn from where
// it has turned to the body's angle. x metres off that the way is phi = x sin chi / rho0 further round, and off the body's centre by at least the root of
// k (rho0 phi)^2 + (e + x cos chi)^2, e how far along it was (if by_level that is nought, whatever phi is): a chord is less than its arc, and of the centre only what lies in the ray's plane is nearer or further by the turn. So where it is within
// reach is between two places, and the last the nearest there may be. (A small body has k = 1: the unrolled cylinder. One all round the throat has nought, and may be entered at any turn.)
vec2 zone_window_round(ZoneBody q, vec2 window, float tilt, uint by_) {
	bool by_turn = by_ == ZONE_BY_TURN;
	float rho = g_prof.x, along = tilt * tilt, sn = sqrt(max(1.0 - along, 1e-8)), plane = min(length(vec2(q.along, q.side - q.slack)) / rho, 1.0);
	float half_round = max(geo_asin(sqrt(clamp((plane - 1.0 + 0.5 * q.reach * q.reach / (rho * rho)) / max(2.0 * plane, 1e-6), 0.0, 1.0))), 1e-3);
	vec2 of = geo_sincos(half_round);
	float chord = of.x / half_round;
	vec2 k = max(plane * vec2(chord * chord, chord * of.y), 1e-6), by = k * (1.0 - along) + along;
	float e = min(q.reach * sqrt(by.x / k.x), GEO_PI * rho * tilt);          // (times sin chi: and no more than half a turn's way along)
	vec2 off = e * tilt * (by_turn ? 1.0 / (sn * by) : sn * (1.0 - k) / by);
	float before = 1.05 * q.reach / sqrt(by.x) + off.x;
	if (by_ == ZONE_BY_LEVEL) window = vec2(1.05 * q.reach / tilt);
	else window = vec2(before, window.y < window.x ? window.y + off.y : before);
	return min(window, 1.1 * GEO_PI * rho / sn);
}
#endif
// How far from a span's ends, by its width, its first and last ray are: where a span ends rays may part, to another piece of the way, and a ray that float32 has past there is of the next span. (So the last
// of some that go by the zone went into it, and all three were taken for ones that do: a cube seen past the throat had a gap of a span. That is at one end of all, where they part by the piece that they start on, parted: zone_parts. At the others it was next to the ray that winds for ever a
// twentieth of the span, and the three were taken to lie at its ends: how fast a place goes from ray to ray was a tenth less than it does, and so wide a cube's dark edge)
// Off the outward direction, the ray that winds for ever
float zone_winding(uint v) { return EYE_ENDS(0, v).z; }
vec2 zone_hair(uint v, vec2 span) {
	float parted = EYE_ENDS(0, v).w, by = clamp(2e-6 / max(span.y - span.x, 1e-9), 2e-4, 0.25);
	return vec2(abs(span.x - parted) < 4e-6 ? by : 2e-4, 1.0 - (abs(span.y - parted) < 4e-6 ? by : 2e-4));
}
// The ray chi off the radial direction, of a span between from and to: none nearer to the one that winds for ever than its images are wide
ZonePath zone_launch(uint v, float chi, vec2 span) {
	vec4 e = EYE(0, v);
	float parts = EYE_ENDS(0, v).z, least = 0.25 * ZONE_LEAST;
	if (abs(chi - parts) < least) chi = parts + (span.x + span.y < 2.0 * parts ? -least : least);
	return zone_way(e.x, EYE(4, v).xyz, e.yzw, chi);
}

#if defined(ZONE_RAYS)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint r = gl_GlobalInvocationID.x, v = gl_WorkGroupID.y;
	if (r >= 3u * ZONE_BINS) return;
	uint bin = r / 3u, j = r - 3u * bin;
	vec4 places = EYE_ENDS(1, v);
	vec2 parts = EYE_ENDS(0, v).zw, span = vec2(zone_chi(float(bin), bin, parts, places), zone_chi(float(bin + 1u), bin, parts, places));
	vec2 hair = zone_hair(v, span);
	ZonePath z = zone_launch(v, mix(span.x, span.y, clamp(0.5 * float(j), hair.x, hair.y)), span);
	uint at = ZONE_RAY * (3u * (ZONE_BINS * v + bin) + j);
	rays[at] = vec4(z.g.b, z.g.sigma, z.g.ul, z.eye.y);
	rays[at + 1u] = vec4(z.g.f0, z.g.Dw, z.g.xL);
	rays[at + 2u] = vec4(z.dir, z.to1, float(z.first) + (z.passes ? 8.0 : 0.0));
	rays[at + 3u] = vec4(z.side, z.away, z.l2, z.dl2);
	rays[at + 4u] = vec4(z.m2, z.cyl, z.g.span);
	rays[at + 5u] = vec4(z.at2, z.at4);
	// And a third each of the span's places for walls: which are out of the picture. A place is within the four corners that a cell of it would have (zone_corner), and it is out if they all are past one side of the picture, a plane through the eye: by the
	// cosine and the sine of chi, and of how far round, how far past each of the four
	vec3 n = EYE(0, v).yzw, f1 = WALLS_FROM(n), f2 = cross(n, f1), by0 = EYE_OF(fovp.ray, v)[0].xyz, by1 = EYE_OF(fovp.ray, v)[1].xyz, by2 = EYE_OF(fovp.ray, v)[2].xyz;
	mat3 past = mat3(cross(by1, by2), cross(by2, by0), cross(by0, by1)) * (dot(by0, cross(by1, by2)) < 0.0 ? -1.0 : 1.0);
	mat4 sides = mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat4x3(past[0] - past[2], -past[0] - past[2], past[1] - past[2], -past[1] - past[2]);
	vec4 out_ = (EYE(0, v).x < 0.0 ? -1.0 : 1.0) * vec4(1.0, 0.0, 0.0, 0.0) * sides, round1 = vec4(0.0, f1) * sides, round2 = vec4(0.0, f2) * sides;
	float outer = 1.0 / geo_cos(0.5 * PER_WALL);
	for (uint k = j; k < uint(WALL_ROUND); k += 3u) {
		vec2 from = geo_sincos(PER_WALL * float(k)), to = geo_sincos(PER_WALL * float(k + 1u));
		vec4 from_ = from.y * round1 + from.x * round2, to_ = to.y * round1 + to.x * round2;
		for (int i = 0; i < int(WALL_ACROSS); i++) {
			vec2 low = geo_sincos(mix(span.x, span.y, float(i) / float(WALL_ACROSS))), high = geo_sincos(mix(span.x, span.y, float(i + 1) / float(WALL_ACROSS)));
			if (low.y <= 0.0) low.x *= outer;
			if (high.y > 0.0) high.x *= outer;
			vec4 least = min(low.y * out_ + low.x * min(from_, to_), high.y * out_ + high.x * min(from_, to_));
			if (bin < 2u && i == 0) WALL_CORE(v, bin, k) = 0u;
			walls[((v * uint(ZONE_BINS) + bin) * uint(WALL_ROUND) + k) * uint(WALL_ACROSS) + uint(i)] = max(max(least.x, least.y), max(least.z, least.w)) > 1e-5 ? OUT_OF_PICTURE : 0u;
		}
	}
}

#elif defined(ZONE_HIDES)
// Of each square of the lenses' mask (Hidden), whether they hide it or a wall does, before all that the floor's texture shows: nothing of that is worked out there. An invocation a square
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
layout(set = 0, binding = 27, std430) buffer ZoneBehind { uint behind[2u * uint(HIDDEN_SIDE * HIDDEN_SIDE) / 32u]; };
float zone_place_at(float chi, vec2 parts, vec4 k) {
	vec2 at = chi < parts.y ? k.xy : k.zw;
	return at.x + at.y * zone_fold(chi - parts.x);
}
bool zone_hides(uint v, vec2 square) {
	float half_ = HIDDEN_REACH / float(HIDDEN_SIDE);
	vec2 at = half_ * (2.0 * square + 1.0) - HIDDEN_REACH;
	// A cone round all of it: between which angles off the eye's direction that is, and how far round it
	float off = inversesqrt(1.0 + dot(at, at)), rad = 1.45 * half_ * off;
	vec4 D = off * (at.x * EYE(1, v) + at.y * EYE(2, v) - EYE(3, v));
	vec3 en = EYE(0, v).yzw, f1 = WALLS_FROM(en);
	float across = length(D.yzw), chi = geo_atan2(across, EYE(0, v).x < 0.0 ? -D.x : D.x), turn = across > 1.1 * rad ? 1.01 * geo_asin(rad / across) : GEO_PI, round_ = geo_atan2(dot(D.yzw, cross(en, f1)), dot(D.yzw, f1));
	vec2 parts = EYE_ENDS(0, v).zw;
	vec4 places = EYE_ENDS(1, v);
	int b0 = int(zone_place_at(max(chi - rad, 0.0), parts, places)), b1 = min(int(zone_place_at(min(chi + rad, GEO_PI), parts, places)), ZONE_BINS - 1);
	int r0 = int(floor((round_ - turn) / PER_WALL)), r1 = min(int(floor((round_ + turn) / PER_WALL)), r0 + WALL_ROUND - 1);
	float open_ = v == 0u ? fovp.open.x : fovp.open.y;
	if (fovp.open.w > 0.5) {
		// The field lines are on the surface n_x = 0. A ray in its plane, by e and t, comes to that turned by atan(-e_x / t_x), and as far on as the throat's narrowest circle is for that turn at the least. How soon that is for the soonest of the
		// square's planes: t_x is the largest way from e_x's side next to the one right across to the surface (docs/geometry.md, «Середины»)
		float off = length(en.yz), to = geo_atan2(dot(vec3(1.0, 0.0, 0.0), cross(en, f1)), f1.x) + (en.x > 0.0 ? GEO_PI : 0.0), past = max(abs(round_ - to - 2.0 * GEO_PI * floor((round_ - to) / (2.0 * GEO_PI) + 0.5)) - turn, 0.0);
		open_ = min(open_, 0.99 * g_prof2.z * geo_atan2(abs(en.x), off * geo_sincos(min(past, GEO_PI)).y));
	}
	LOOP for (int b = b0, side; b <= b1; b++) LOOP for (int r = r0; r <= r1; r++) {
		if (r == r0) side = zone_core_of(v, uint(b)).w;
		uint first = ((v * uint(ZONE_BINS) + uint(b)) * uint(WALL_ROUND) + uint(r & WALL_ROUND - 1)) * uint(WALL_ACROSS);
		for (uint j = 0u; j < uint(WALL_ACROSS); j++) {
			uint word = max(walls[first + j], side < 0 ? 0u : WALL_CORE(v, side, uint(r & WALL_ROUND - 1)));
			if (word < OUT_OF_PICTURE && !(WALL_WHEN(word) < open_)) return false;
		}
	}
	return true;
}
void main() {
	uint n = gl_GlobalInvocationID.x, side = uint(HIDDEN_SIDE), square = n % (side * side);
	if (n >= 2u * side * side) return;
	uint lens = hidden.squares[n >> 7][(n >> 5) & 3u] >> (n & 31u) & 1u;
	if (lens != 0u || zone_hides(n / (side * side), vec2(square % side, square / side))) atomicOr(behind[n >> 5], 1u << (n & 31u));
}
#elif defined(ZONE_NEAR)
// An invocation a span, for body y and, of each eye, the first straight piece of the way and then pieces 1 to 4: z
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void zone_list(uint code, vec3 a, vec3 b, uint parts, bool by_eye) {
	LOOP for (uint m = 0u; m < parts; m++) {
		LIST_ADD(zn.list, ZONE_GROUP, n);
		if (n >= uint(fovp.room.z)) return;
		zn.at[2u * n] = uvec4(code, floatBitsToUint(a));
		zn.at[2u * n + 1u] = uvec4(floatBitsToUint(b), m | parts << 16u);
		if (by_eye) {
			uint kind = zone_cube(code & 15u) ? 0u : 4u, at = atomicAdd(held[kind + 3u], 1u);
			if (at % (64u * LIST_ROW) == 0u) atomicAdd(held[kind + 1u], 1u);
			held_at[(kind >> 2u) * uint(fovp.room.z) + at] = n;
		}
	}
}
// Whether the picture has rays of the span between from and to in planes no further than off round from the one that t is in: by a cone round
// its middle's ray with its corners' in it
bool zone_shown(uint v, vec3 t, float off, float from, float to) {
	vec4 e = EYE(0, v), D = zone_ray(v, 0.5 * fovp.pic.xy);
	float c = 1.0;
	for (int i = 0; i < 4; i++) c = min(c, dot(D, zone_ray(v, vec2(i & 1, i >> 1) * fovp.pic.xy)));
	vec3 T = D.yzw;
	float across = length(T), turned = geo_acos(clamp(dot(T, t) / max(across, GEO_TINY20), -1.0, 1.0));
	vec2 m = vec2(e.x < 0.0 ? -D.x : D.x, across * (across < 1e-3 ? 1.0 : geo_cos(max(turned - off, 0.0))));
	float chi = clamp(m.y < 0.0 ? (m.x < 0.0 ? GEO_PI : 0.0) : geo_atan2(m.y, m.x), from, to);
	return max(dot(m, geo_sincos(chi).yx), max(dot(m, geo_sincos(from).yx), dot(m, geo_sincos(to).yx))) >= geo_cos(min(geo_acos(clamp(c, -1.0, 1.0)) + 0.02, GEO_PI));
}
// Three rays' numbers, and between what they are for the rays between them
vec2 zone_between(vec3 a) {
	float bow = 0.3 * abs(a.x + a.z - 2.0 * a.y);
	return vec2(min(min(a.x, a.y), a.z) - bow, max(max(a.x, a.y), a.z) + bow);
}
// How a straight way from o along d goes by the body's centre on side s of the eye's direction: how far off, and how far on
vec2 zone_straight(vec2 o, vec2 d, vec2 c, float s) {
	vec2 to = vec2(c.x, s * c.y) - o;
	return vec2(to.x * d.y - to.y * d.x, dot(to, d));
}
// A parabola through a's three, at -1, 0 and 1
float zone_through(vec3 a, float x) { return a.y + x * (0.5 * (a.z - a.x) + x * (0.5 * (a.x + a.z) - a.y)); }
// Where it is v: or if it is all to one side, that end
float zone_place_of(vec3 a, float v) {
	float b = 0.5 * (a.z - a.x), c = 0.5 * (a.x + a.z) - a.y, e = a.y - v, root = sqrt(max(b * b - 4.0 * c * e, 0.0));
	return clamp(-2.0 * e / (abs(b) + root + 1e-9) * (b < 0.0 ? -1.0 : 1.0), -1.0, 1.0);
}
// Where it is over v, if it grows across the span or falls; else anywhere
vec2 zone_over(vec3 a, float v) {
	if (abs(a.z - a.x) < 0.3 || (a.y - a.x) * (a.z - a.y) < 0.0) return vec2(-1.0, 1.0);
	float x = zone_place_of(a, v);
	return a.z > a.x ? vec2(x, 1.0) : vec2(-1.0, x);
}
// The rays of the span that in reach of the body have turned by between a and b: from and to are its three rays' turns there. (Of those that turn back on the piece
// the one may grow across the span and the other fall)
vec2 zone_places_of(float a, float b, vec3 from, vec3 to) {
	vec2 x = zone_over(to, a), y = zone_over(-from, -b);
	return clamp(vec2(max(x.x, y.x) - 0.02, min(x.y, y.y) + 0.02), -1.0, 1.0);
}
void main() {
	uint bin = gl_GlobalInvocationID.x, i = gl_WorkGroupID.y, v = gl_WorkGroupID.z / 5u;
	int k = int(gl_WorkGroupID.z - 5u * v);
	if (bin >= ZONE_BINS || int(i) >= zb.n.x + zb.n.y) return;
	vec4 e = EYE(0, v);
	ZoneBody q = zone_body(i, e.yzw);
	vec2 span = zone_span_chi(v, bin);
	if (span.x >= span.y) return;
	ivec4 core = zone_core_of(v, bin);
	vec3 t = q.side > 1e-6 * q.reach ? geo_aside(q.C.xyz, e.yzw).xyz : vec3(0.0);
	bvec2 shown = bvec2(zone_shown(v, t, q.round_, span.x, span.y), zone_shown(v, -t, q.round_, span.x, span.y));
	if (!shown.x && !shown.y) return;
	// (whether ZONE_PLACES takes what is listed here: near_get)
	bool own = k == 0 || k == zone_ray_get(v, bin, 1u).first, by_eye = zone_by_eye(q, zone_size(i), EYE_FROM(v, q.C), k == 2, !own ? zone_all_bend() : k == 2 ? 1.0 / g_prof.x : max(1.0 / g_prof.y, 1.0 / g_prof2.z), zone_all_bend());
	if (k == 0) {
		// straight from the eye: how far off the body its rays pass, and off its place on the other side of the eye's direction; and how far on at the most
		vec3 off = vec3(0.0), off_other = vec3(0.0);
		vec2 on = vec2(-1e9);
		float sheet = 1e9;
		int first = 4;
		LOOP for (uint j = 0u; j < 3u; j++) {
			ZonePath z = zone_ray_get(v, bin, j);
			if (z.first != 0 && z.first != 4) return;
			vec2 o = vec2(z.eye.x, 0.0), a = zone_straight(o, z.dir, vec2(q.along, q.side), 1.0), b = zone_straight(o, z.dir, vec2(q.along, q.side), -1.0);
			vec3 ray = vec3(j == 0u, j == 1u, j == 2u);
			off += ray * a.x;
			off_other += ray * b.x;
			on = max(on, vec2(a.y, b.y));
			sheet = q.C.w - z.side * geo_h();
			first = z.first;
		}
		if (abs(sheet) >= q.reach) return;
		float r = sqrt((q.reach - sheet) * (q.reach + sheet)) + q.slack;
		vec2 by = zone_between(off), by_other = zone_between(off_other);
		if (shown.x && by.x < r && by.y > -r && on.x > -r) zone_list(zone_stretch_code(i, first, v, bin, false, false), vec3(-1.0, 1.0, 0.0), vec3(0.0), 1u, by_eye);
		if (shown.y && by_other.x < r && by_other.y > -r && on.y > -r) zone_list(zone_stretch_code(i, first, v, bin, true, false), vec3(-1.0, 1.0, 0.0), vec3(0.0), 1u, by_eye);
		return;
	}
	float c = length(q.C.xyz), theta = geo_atan2(q.side, q.along);
	// how far the body reaches round the centre, where the throat is narrowest
	float wide = 2.0 * geo_asin(min(0.5 * q.reach / sqrt(max(g_prof2.z * c, GEO_TINY20)), 1.0));
	// between what turns each of the three rays is in reach by the profile, and how many of the six ends are past it to one side
	vec3 from = vec3(0.0), to = vec3(0.0);
	float past = 0.0, tilt = 0.0, along = 0.0, bends = 0.0, goes_on = 0.0;
	bool short_of = false;
	vec3 winding = vec3(0.0), at_l = vec3(0.0);
	LOOP for (uint j = 0u; j < 3u; j++) {
		ZonePath z = zone_ray_get(v, bin, j);
		vec2 st = z.first == 4 || k < z.first ? vec2(1.0, 0.0) : zone_stretch(z, k, c, q.C.w, q.reach);
		if (st.x > st.y) return;
		vec3 a = zone_turn_at(z, k, st.x), b = zone_turn_at(z, k, st.y);
		goes_on = max(goes_on, abs(a.z - b.z));
		vec3 ray = vec3(j == 0u, j == 1u, j == 2u);
		from += ray * min(a.x, b.x);
		to += ray * max(a.x, b.x);
		short_of = short_of || !z.passes && z.g.b > c - q.reach;
		past += a.y + b.y;
		tilt = max(tilt, 1.0 / sqrt(g_prof.x * g_prof.x * z.cyl.x * z.cyl.x + 1.0));
		// (how much it bends a metre, at the most: along a fillet's circle by one over its radius, and round the throat by the sine of what it is off that, b / r, squared, over r)
		float at = max(g_prof2.x - g_prof.y * geo_sincos(st.x).y, max(z.g.b, g_prof2.z));
		bends = max(bends, 1.0 / g_prof.y + z.g.b * z.g.b / (at * at * at));
		winding += ray * z.cyl.x;
		// (where the ray has turned to as it passes the body along the cylinder)
		at_l += ray * (z.at2.x + z.dl2 * (q.C.w - z.l2) * z.cyl.x);
		along = max(along, abs(q.C.w - z.l2));
	}
	if (abs(past) > 5.5) return;
	// The ways come by where they have turned by the body's angle off the eye's direction, or by a whole turn less that, and by whole turns more
	const float each = 2.0 * GEO_PI;
	// Between the span's three rays that is by a parabola. How far a ray turns as it goes round the throat is as the logarithm or the root of how far off the one that winds for ever it is, and of that a parabola leaves out no more than a three hundredth of
	// what the span's rays differ by. But a ray that turns back short of where the body is has no such turn, and from the first that comes so far on that is as the root of how far past that one it is: of what begins like that a parabola may
	// leave out all they differ by (docs/geometry.md, «Запас поворота»)
	float turns = max(abs(from.z - from.x), abs(to.z - to.x)), near = wide + 2e-3 + (short_of ? turns : 0.0), reach = near + 0.01 * min(turns, 30.0);
	vec2 ends = vec2(min(min(from.x, from.y), from.z), max(max(to.x, to.y), to.z));
	// A cubic through a way that turns by h radians to each side round a circle of radius r is r h^4 / 192 off it: that may be a sixth of a pixel as far off as the
	// body is from the eye, and no more than at arm's length. A way that bends more next to the body goes in parts, each of as many metres.
	// On a fillet it goes no more than its quarter of a circle and what it turns
	vec2 window = zone_window(i, q, v);
	// (on the cylinder the place next to it by the turn is off the one next to it by as much as the way goes along the cylinder in its reach (ZONE_WAYS))
	float half_ = 0.5 * (window.x + window.y + q.slack);
	// (and round a throat of some centimetres it goes off its direction there sooner than off its place)
	float bend = k == 2 ? g_prof.x : 1.0 / bends, off = FOV_PIXEL / 6.0 * clamp(length(EYE_FROM(v, q.C)) - q.reach, 0.05, 0.32), each_ = sqrt(sqrt(max(bend, 2.0 - bend) / (192.0 * off)));
	bool spin = turns > 4.0 && turns * 2.0 * FOV_PIXEL > each * (span.y - span.x);
	// How far off the body's centre a way goes by has one least place while the way bends within its reach by less than a radian. Next to a wider body for the bend it has more, on
	// this turn or that, and of the span's three rays each may be next to it at another. Such a one is asked for all along the way that is within reach by the profile
	bool through = (k == 1 || k == 3) && !spin && q.reach * bends >= 1.0;
	float all_ = k == 4 ? 0.0 : through ? ZONE_LONGER * goes_on * bends : min(2.0 * half_, 0.5 * GEO_PI * g_prof.y + (c + q.reach) * max(max(to.x - from.x, to.y - from.y), to.z - from.z)) * bends;
	uint bent = uint(clamp(ceil(0.5 * each_ * all_), 1.0, ZONE_MANY));
	// (of a body next to the eye the first way to it is one stretch for all spans next to the ray that winds for ever: zone_core. So is one some way round from the eye's direction, a tenth of a radian: that decides the cost alone, by spans the
	// picture is the same: test_bodies.py's SAME has it from nought and from a radian on)
	bool has_core = core.w >= 0 && k == zone_ray_get(v, uint(core.z), 1u).first && zone_has_core(q, zone_size(i), EYE_FROM(v, q.C), k == 2, theta, wide + 0.1);
	LOOP for (int s = 0; s < 2; s++) {
		if (!(s == 0 ? shown.x : shown.y)) continue;
		bool other = s == 1;
		// (the first is within half a turn: to the body's other side that is back from nought, and all the way round is a later one)
		float first = other ? -theta : theta;
		if (has_core && int(bin) == core.z) zone_list(zone_stretch_code(i, k, v, bin, other, false) | ZONE_CORE | (k == 2 ? ZONE_FIRST : 0u), vec3(-1.0, 1.0, first), vec3(0.0),
				uint(clamp(ceil(each_ * 0.5 * (1.02 * length(EYE_FROM(v, q.C)) + zone_window(i, q, v).y) / bend), 1.0, ZONE_MANY)), true);
		if (has_core && k == 2) {
			// And on the cylinder one for all the turns after: each pixel finds its own, and all that goes by the ray there is straight across so few pixels, if they are asked where they have turned by the body's angle. (By spans they were
			// some four hundred cells, most of a hundredth of a pixel, and the headset took longer for those than for all of the far bodies)
			if (int(bin) == core.z) {
				window = zone_window_round(q, zone_window(i, q, v), tilt, ZONE_BY_TURN);
				float round_ = (0.5 * (window.x + window.y) + abs(q.slack_round) * g_prof.x * inversesqrt(max(1.0 - tilt * tilt, 1e-4))) / g_prof.x;
				zone_list(zone_stretch_code(i, k, v, bin, other, false) | ZONE_CORE | ZONE_LATER | ZONE_BY_TURN, vec3(-1.0, 1.0, first + each), vec3(0.0), uint(clamp(ceil(each_ * min(round_, 1.1 * GEO_PI)), 1.0, ZONE_MANY)), false);
			}
			continue;
		}
		// (in the planes to its sides the body's angle is another: between these two of that)
		float body_at = other ? each - theta : theta, aside = other ? -q.slack_round : q.slack_round, less = min(aside, 0.0) - reach, over = max(aside, 0.0) + reach;
		float turn = body_at + each * ceil((ends.x - over - body_at) / each);
		if (!(turn + less <= ends.y)) continue;
		if (through) {
			// (by how far round a part's rays go: a parabola is 0.064 of the radius off by the cube of half that, and an eighth of a pixel may be, far on. No more than so many of what there is room for)
			float apart = 2.0 * clamp(exp2(log2(2.0 * FOV_PIXEL * min(from.x, min(from.y, from.z)) * g_prof2.z / (c + q.reach) + 1e-6) / 3.0), 0.12, 0.6), parts = clamp(ceil(turns / apart), 1.0, 64.0);
			LOOP for (float m = 0.0; m < parts; m++) zone_list(zone_stretch_code(i, k, v, bin, other, false) | ZONE_THROUGH, vec3(2.0 * m / parts - 1.0, 2.0 * (m + 1.0) / parts - 1.0, 0.0), vec3(0.0), bent, false);
		} else if (k == 2) {
			// On the cylinder the turns are all alike: the way only moves along by as much each. So there is one stretch for all, by one of them, and each pixel takes its own (zone_cell)
			// But how far along the cylinder a ray is after a turn goes as one over how fast it winds, and next to the one along the axis that is no parabola: so by how
			// much of itself that changes over the span, and by how far along the body is of all the way there (to a quarter of a pixel). And from one of the span's rays to
			// another the place next to the body goes round the cylinder: that is a parabola to 0.064 of its radius by the cube of the angle to each side. (If one of them comes by
			// at another turn it is taken by the turn, the same for all: ZONE_WAYS. But of a span with the axis next to it that is no place, some would have it kilometres off: there as far
			// round as they go)
			float uneven = abs(winding.z - winding.x) / max(winding.x + winding.z, 1e-6), far = max(length(vec2(along, from.y * g_prof.x)), 1e-3), round_share = 320.0 * g_prof.x / (far + 0.1);
			vec3 from_it = at_l - body_at - each * floor((from.y - body_at) / each + 0.5), round3 = uneven > 0.5 ? from_it : from_it / (g_prof.x * g_prof.x * winding * winding + 1.0);
			float goes = 0.5 * max(abs(round3.z - round3.x), max(abs(round3.y - round3.x), abs(round3.z - round3.y)));
			if (uneven <= 0.5 && any(greaterThanEqual(abs(from_it) + q.reach * winding, vec3(GEO_PI)))) goes = 0.0;
			// (each goes by the third power of how many parts there are, and the two add up)
			float parts = exp2(log2(uneven * uneven * uneven * (2000.0 * along / far + 1.0) + goes * goes * goes * round_share + 1e-6) / 3.0);
			parts = clamp(ceil(parts), 1.0, 48.0);
			LOOP for (float m = 0.0; m < parts; m++) {
				// The turn that is next to where the middle one of the part's rays comes within reach; and whether all its rays are the nearest to the body on that
				float turn2 = body_at + each * floor((zone_through(from, 2.0 * (m + 0.5) / parts - 1.0) - body_at) / each + 0.5);
				vec2 xs = 2.0 * vec2(m, m + 1.0) / parts - 1.0;
				bool only = true;
				float round_by = zone_through(winding, 0.5 * (xs.x + xs.y)) * g_prof.x, turns_by = 0.5 * abs(zone_through(at_l, xs.y) - zone_through(at_l, xs.x));
				LOOP for (int c = 0; c < 3; c++) {
					float x = mix(xs.x, xs.y, 0.5 * float(c));
					only = only && abs(zone_through(at_l, x) - turn2) + q.reach * zone_through(winding, x) < GEO_PI;
				}
				// (from where to ask for it: the nearer to the body the better, but by no more than the same quarter of a pixel for how far round that goes from ray to ray)
				float share = turns_by / (round_by * round_by + 1.0);
				uint by_ = only && share * share * share * round_share < 1.5 ? 0u : (round_by < 1.0 && turns_by * turns_by * turns_by * round_share < 1.5 ? ZONE_BY_LEVEL : ZONE_BY_TURN);
				// (as far as ZONE_WAYS takes the way then)
				window = zone_window_round(q, zone_window(i, q, v), tilt, by_);
				float round_ = (0.5 * (window.x + window.y) + (by_ == ZONE_BY_LEVEL ? 0.0 : abs(q.slack_round) * g_prof.x * (by_ == ZONE_BY_TURN ? inversesqrt(max(1.0 - tilt * tilt, 1e-4)) : 1.0))) / g_prof.x;
				bent = uint(clamp(ceil(each_ * min(round_, 1.1 * GEO_PI)), 1.0, ZONE_MANY));
				float to_it = length(EYE_FROM(v, q.C));
				// (of a body so near all rays have a first turn by themselves, and where more than one turn may come by it the rest too, if any ray of the span has gone round that far before it is past the body along the throat)
				bool by_it = zone_ray_get(v, bin, 1u).first == 2 && to_it < max(window.x, HELD_WITHIN * g_prof.x), others = !by_it || first + each + less <= ends.y && (!only || to_it < window.x || abs(turn2 - first) > 1.0);
				if (by_it) zone_list(zone_stretch_code(i, k, v, bin, other, false) | by_ | ZONE_FIRST, vec3(xs, first), vec3(0.0), to_it < HELD_WITHIN * g_prof.x ? uint(clamp(ceil(each_ * 0.5 * (1.02 * to_it + zone_window(i, q, v).y) / g_prof.x), 1.0, ZONE_MANY)) : bent, by_eye);
				if (others) zone_list(zone_stretch_code(i, k, v, bin, other, false) | by_ | (by_it ? ZONE_LATER : 0u), vec3(xs, turn2), vec3(0.0), bent, false);
			}
		} else if (spin) {
			// Past a long cylinder the ways next to the ray that winds for ever are alike too but for how far they have turned. Where whole turns take less
			// than two pixels a stretch is for a part of the turn, and spins: a pixel is on it by how far its ray has turned (zone_pixel)
			// (Round a throat that is narrow for its fillet it may be within reach for more than a turn, and so come by it more than once: each time is a part of its own)
			float around = near + abs(aside) + 0.5 * max(to.x - from.x, max(to.y - from.y, to.z - from.z)), parts = min(ceil(around / 0.5), ZONE_MANY);
			LOOP for (float m = 0.0; m < parts; m++) zone_list(zone_stretch_code(i, k, v, bin, other, true), vec3(around * ((2.0 * m + 1.0) / parts - 1.0), around / parts, body_at), 0.5 * (from + to), bent, false);
		} else LOOP for (float gone = 0.0; gone < ZONE_MANY && turn + less <= ends.y; gone++, turn += each) {
			// Which of the span's rays have turned like that there, in parts by no more than a radian or so
			vec2 xs = zone_places_of(turn + less, turn + over, from, to);
			if (xs.x >= xs.y || has_core && abs(turn - first) < 1.0) continue;
			// And how far on the place next to the body is goes as the square of how far round that is off it, theta = tau x + kappa x^2: a parabola leaves out of c theta^2 its third power and its fourth, by half a part no more than these two terms.
			// Of a ball some hundred metres on that was centimetres, more than the known way begins before it (zone_window's twentieth of the reach): it was shown from there, as where two pieces meet
			float h = 0.5 * (xs.y - xs.x), kappa = abs(0.5 * (from.x + from.z) - from.y), tau = h * (0.5 * abs(from.z - from.x) + 2.0 * kappa);
			kappa *= h * h;
			float parts = clamp(ceil(max(4.0 * (xs.y - xs.x) * turns / 1.2, exp2(log2(c * kappa * (0.77 * tau + 0.25 * kappa) / (0.05 * q.reach) + 1e-9) / 3.0))), 1.0, 64.0);
			LOOP for (float m = 0.0; m < parts; m++) zone_list(zone_stretch_code(i, k, v, bin, other, false), vec3(mix(xs.x, xs.y, m / parts), mix(xs.x, xs.y, (m + 1.0) / parts), turn), vec3(0.0), bent, by_eye);
		}
	}
}

#elif defined(ZONE_WAYS)
// ZONE_GROUP stretches a workgroup, three rays each
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint n = ZONE_GROUP * LIST_GROUP + (gl_LocalInvocationIndex >> 2), j = gl_LocalInvocationIndex & 3u;
	if (j == 3u || n >= min(zn.list[3], uint(fovp.room.z))) return;
	uint code = zn.at[2u * n].x, i = code & 15u, v = code >> 7 & 1u, bin = ZONE_BIN(code);
	vec3 of = uintBitsToFloat(zn.at[2u * n].yzw);
	int k = int(code >> 4 & 7u);
	bool spins = (code >> 9 & 1u) != 0u;
	ZoneBody q = zone_body(i, EYE(0, v).yzw);
	ZonePath z;
	float winds = 0.0;
	if (spins) {
		// the middle one of the span, turned as far as the stretch's part of the turn asks
		z = zone_ray_get(v, bin, 1u);
		float more = of.z + of.x + of.y * (float(j) - 1.0) - uintBitsToFloat(zn.at[2u * n + 1u].y);
		z.at2.x += more;
		z.at4.x += more;
	} else {
		vec2 span = zone_span_chi(v, bin), hair = zone_hair(v, span);
		if ((code & ZONE_CORE) != 0u) {
			span = zone_stretch_chi(v, code, of.xy);
			// (a hair within too: right across the eye's direction a ray's cosine is nought but for float32's last digits, and by those it began on the other piece)
			hair = zone_hair(v, span);
			span = vec2(mix(span.x, span.y, clamp(0.5 * float(j), hair.x, hair.y)));
			z = zone_launch(v, span.x, span);
		} else z = zone_launch(v, mix(span.x, span.y, clamp(0.5 + 0.5 * mix(of.x, of.y, 0.5 * float(j)), hair.x, hair.y)), span);
	}
	bool leg = k == 1 || k == 3;
	// from where to where the ray is on the piece
	vec2 run = k == 0 ? vec2(0.0, z.to1) : (k == 4 ? vec2(0.0, 6e4) : (k == 2 ? vec2(0.0, z.m2)
			: (k == 1 ? vec2(z.first == 1 ? z.eye.y : z.g.xL, 0.0) : vec2(z.first == 3 ? z.eye.y : 0.0, z.g.xL))));
	float least = -6e4, most = 6e4, go = k == 1 ? -1.0 : 1.0;
	// The way next to the body goes on past where the ray turns back and past the eye, as it comes there: were it cut short there, of the span's three rays each would be
	// at another place, and no parabola goes through such a corner. A pixel takes only what is on the piece (zone_here). So it does past either end
	// of a fillet: a ball over that place had holes, of rays that one piece no longer has and the next only farther off than its way is known. (Out it does to where half its
	// angle has the sine 0.9^0.5, and back beyond where it turns or begins as far: a ray that only just touches the zone has next to nothing of the piece, and cut short where that began the ways next to it were
	// a pixel off)
	bool through = (code & ZONE_THROUGH) != 0u;
	if (leg) {
		most = log((0.948683298 + sqrt(0.9 - z.g.sigma)) / z.g.Dw);
		least = -most;
	}
	// The nearest place of it to the body's centre, turned round into the ray's plane. On a fillet first where the way is within reach by the profile and has turned
	// the most like it. The cylinder unrolls: there the way is a straight line, and the place that turn on
	vec3 to = vec3(q.along, (code >> 8 & 1u) != 0u ? -q.side : q.side, q.C.w), p, dp;
	float s = 0.0, len;
	float turn = of.z, tilt = 1.0;
	uint by_ = code & (ZONE_BY_TURN | ZONE_BY_LEVEL);
	vec2 ends = vec2(least, most);
	if (k == 2) {
		winds = clamp(2.0 * GEO_PI / max(z.cyl.x, 1e-6), 0.0, 1e4) * z.dl2;
		// where it is next to the body, unrolled, on that turn; or for all the stretch's rays where they have turned by that, or are as high up
		float round_ = g_prof.x * z.cyl.x;
		tilt = 1.0 / sqrt(round_ * round_ + 1.0);
		s = by_ == ZONE_BY_TURN ? (turn - z.at2.x) / max(z.cyl.x, 1e-6) : (by_ == ZONE_BY_LEVEL ? z.dl2 * (q.C.w - z.l2) : (round_ * g_prof.x * (turn - z.at2.x) + z.dl2 * (q.C.w - z.l2)) * tilt * tilt);
	} else if (leg) {
		vec2 st = zone_stretch(z, k, length(q.C.xyz), q.C.w, q.reach);
		st = st.x > st.y ? run : vec2(zone_leg_theta(z.g, st.x), zone_leg_theta(z.g, st.y));
		float psi = k == 1 ? z.at2.x - turn : turn - zone_at3(z).x;
		vec2 pl, se;
		s = psi / (2.0 * z.g.f0.x);
		LOOP for (int m = 0; m < 5; m++) {
			// (past either end as if it went on so: a stretch that spins is asked for on every turn, and one of its three rays may have that turn past the end. Were it kept from there it was at the
			// body's other side, and what goes through the three went through the throat's middle)
			s = clamp(s, least, most);
			geo_leg_at(z.g, min(abs(s), z.g.xL), pl, se);
			float speed = 2.0 * geo_F(z.g.b, min(se.x * se.x, 0.5)).x;
			s -= (sign(s) * (pl.x + max(abs(s) - z.g.xL, 0.0) * speed) - psi) / speed;
		}
		if (!spins) s = clamp(clamp(s, 0.0, z.g.xL), min(st.x, st.y), max(st.x, st.y));
		if (through) ends = clamp(vec2(min(st.x, st.y), max(st.x, st.y)), min(run.x, run.y), max(run.x, run.y));
	}
	if (k != 2) s = clamp(s, least, most);
	// In the planes to the sides its centre comes nearer to the eye's direction, and so the place next to it is further on, or further back: first that of the furthest of those
	float nearer = (code >> 8 & 1u) != 0u ? q.slack : -q.slack, len_nearer = 0.0;
	LOOP for (int m = 0; m < 11; m++) {
		zone_point(z, k, s, p, dp, len);
		if (m == 5) len_nearer = len;
		if (m < 10 && k != 2) s = clamp(s + go * dot(to + vec3(0.0, m < 5 ? nearer : 0.0, 0.0) - p, dp) / max(dot(dp, dp), GEO_TINY20), least, most);
	}
	// (on the cylinder, unrolled, by how much further round that is)
	if (k == 2) len_nearer = len + (by_ == ZONE_BY_LEVEL ? 0.0 : ((code >> 8 & 1u) != 0u ? -1.0 : 1.0) * q.slack_round * g_prof.x * (by_ == ZONE_BY_TURN ? 1.0 / max(g_prof.x * z.cyl.x * tilt, 1e-4) : g_prof.x * z.cyl.x * tilt));
	// (the cylinder goes on straight past its end, where that place may be)
	vec3 beside = normalize(cross(k == 2 ? vec3(p.xy, 0.0) : geo_normal(vec4(p.xy, 0.0, p.z)).xyw, dp));
	float passes = dot(to - p, beside), short_ = k == 2 ? beside.z : abs(dot(to - p, dp)) / length(dp);
	// Where the body may be entered from there (zone_window): that is t = -1..1, by the metres of the way. (What those are of a fillet's x changes many times over
	// next to a narrow throat)
	float per = 1.0 / length(dp), part = float(zn.at[2u * n + 1u].w & 0xffffu), parts = float(zn.at[2u * n + 1u].w >> 16);
	vec2 window = zone_window(i, q, v);
	if (k == 2) window = zone_window_round(q, window, tilt, by_);
	window += vec2(max(len - len_nearer, 0.0), max(len_nearer - len, 0.0));
	// (on the cylinder half a turn: what is further round is another turn's)
	if (k == 2) window = min(window, 1.1 * GEO_PI / max(z.cyl.x * per, 1e-6));
	vec3 lens = vec3(0.0);
	vec2 whole = vec2(0.0);
	float next = s;
	// (one call in a loop, here and below: the program has to be short, zone_point is long)
	LOOP for (int m = 0; m < (leg ? 5 : 3); m++) {
		zone_point(z, k, m == 0 ? run.x : (m == 1 ? run.y : (m == 2 ? s : ((m == 3) == (k == 1) ? ends.y : ends.x))), p, dp, len);
		lens += len * vec3(m == 0, m == 1, m == 2);
		whole += len * vec2(m == 3, m == 4);
	}
	vec2 on = lens.z + vec2(-window.x, window.y);
	// (All along the way, and from some way before to some way past: where a fillet begins and ends goes from ray to ray as no parabola does, and that may be longer than a part. ZONE_LONGER)
	if (leg) on = through ? whole + (0.5 * FOV_PIXEL * whole.y + 0.5 * (ZONE_LONGER - 1.0) * (whole.y - whole.x)) * vec2(-1.0, 1.0) : clamp(on, whole.x, whole.y);
	// (the place next to the centre is no farther on than the centre is from the eye: by the straight line, and so of a body that is near for how the cylinder bends alone)
	if ((code & ZONE_FIRST) != 0u) {
		float to_it = length(EYE_FROM(v, q.C));
		on = vec2(max(on.x, 0.0), to_it < HELD_WITHIN * g_prof.x ? min(on.y, 1.02 * to_it + zone_window(i, q, v).y) : on.y);
	}
	// The others begin where no way has gone round yet: so none of them is that one. (And that one goes on to there if the body is so wide round the throat that it is met so soon the other way round too: a ball that stopped
	// up a throat of some centimetres was seen only from there on)
	float wide = 2.0 * geo_asin(min(0.5 * q.reach / sqrt(max(g_prof2.z * length(q.C.xyz), GEO_TINY20)), 1.0)), goes_round = 0.5 * GEO_PI * g_prof.x;
	if ((code & ZONE_FIRST) != 0u && abs(of.z) + wide > 1.5 * GEO_PI) on.y = max(on.y, goes_round);
	if ((code & ZONE_LATER) != 0u) lens.x = goes_round;
	// (Of a body round the eye all three rays begin at the eye, and have as much of their ways: out of it each goes no farther on than its centre and as far again as it reaches. By the place next to its centre one's first part had the eye and
	// another's had not. So do those of zone_core on a fillet: next to the one that winds for ever they come up to the body's height after some turns, each after its own, and those are other stretches')
	vec4 to_eye_ = EYE_FROM(v, q.C);
	// (How near that is has to be the same for all three, or of a stretch one ray began at the eye and the next before it: a part is no longer than all of its way by the body, or through a wide one than the space's radius there)
	float by_it = zone_window(i, q, v).x * (1.0 + length(to_eye_) / q.reach), hair_off = (by_it + min(g_prof.y, g_prof2.z)) / 1024.0, far_side = through ? on.y : min(by_it, leg ? whole.y : 1e9);
	bool from_eye = !spins && (code & ZONE_LATER) == 0u && k == z.first && (leg && (code & ZONE_CORE) != 0u || zone_round_eye(i, to_eye_, hair_off));
	if (from_eye) on = vec2(0.0, far_side);
	on.y = max(on.y, on.x + 2e-6 * parts);
	// Through the way at Chebyshev's four places of the part
	vec4 c0, c1, c2, c3;
	vec2 turned = vec2(0.0);
	zone_up = k == 2 ? z.l2 : (leg ? (k == 1 ? z.side : z.away) * g_prof.z : 0.0);
	LOOP for (int m = 0; m < 4; m++) {
		float t = m == 0 ? -0.9238795 : (m == 1 ? -0.3826834 : (m == 2 ? 0.3826834 : 0.9238795)), aim = mix(on.x, on.y, (part + 0.5 + 0.5 * t) / parts);
		s = leg ? s : next + (aim - lens.z) * per;
		LOOP for (int l = 0; l < 7; l++) {
			zone_point(z, k, s, p, dp, len);
			if (!leg || l == 6) break;
			s = clamp(s - go * (len - aim) / max(zone_leg_speed(z, s), GEO_TINY20), least, most);
		}
		vec4 at = vec4(p, len);
		if (m % 3 == 0) turned = m == 0 ? vec2(zone_turned) : vec2(min(turned.x, zone_turned), max(turned.y, zone_turned));
		if (m == 0) c0 = at;
		else if (m == 1) c1 = at;
		else if (m == 2) c2 = at;
		else c3 = at;
	}
	vec4 far = 0.5 * (c3 + c0), near = 0.5 * (c2 + c1), dfar = 0.5 * (c3 - c0) / 0.9238795, dnear = 0.5 * (c2 - c1) / 0.3826834;
	vec4 a2 = (far - near) * 1.41421356, a3 = (dfar - dnear) * 1.41421356, a0 = near - 0.1464466 * a2, a1 = dnear - 0.1464466 * a3;
	a0.z += zone_up;
	// A pixel has a0 in full and the rest in half floats, to one in 2048: so the middle of the part it knows exactly, and the eye at its beginning to some hundredths of a millimetre. An eye in a body, or so near, was to either side of a side of it by that.
	// The very same powers are told from the eye on then: t = 2 u - 1, u from nought there to one at the part's end. And there the way is where the eye is (the powers have that to some hundredths of a millimetre too: how far it has turned comes of a table)
	if (from_eye && part == 0.0) {
		a0 = vec4(z.eye.x, 0.0, z.eye.z, 0.0);
		a1 = 2.0 * a1 - 4.0 * a2 + 6.0 * a3;
		a2 = 4.0 * a2 - 12.0 * a3;
		a3 *= 8.0;
	}
	uint at = uint(ZONE_WAYS_ROWS) * n + 5u * j;
	ways[at] = a0;
	// (with the third power as nearly as a line can: a quarter of it is left out here, and each pixel has it in full. The way of a plane goes off along itself by it, but on
	// the cylinder one goes round and along, and by the third power goes only round)
	ways[at + 1u] = a1 + 0.75 * a3;
	if (j == 1u) {
		ways[uint(ZONE_WAYS_ROWS) * n + 15u] = a3;
		// (the middle of its rays and half of how far apart they are, and where that is among the span's columns of walls. Worked out by each of the four passes that take it, it was a tenth of their programs)
		vec2 whole_span = zone_span_chi(v, bin), chi = spins ? whole_span : zone_stretch_chi(v, code, of.xy), among = (code & ZONE_CORE) != 0u ? vec2(0.5) : vec2(0.5 * (chi.x + chi.y) - whole_span.x, 0.5 * (chi.y - chi.x)) / max(whole_span.y - whole_span.x, GEO_TINY20);
		ways[uint(ZONE_WAYS_ROWS) * n + 16u] = vec4(0.5 * (chi.x + chi.y), 0.5 * (chi.y - chi.x), among * float(WALL_ACROSS));
	}
	ways[at + 2u] = vec4(a2.xyz, (code >> 8 & 1u) != 0u ? -beside.y : beside.y);
	// (at the least so far it has turned when it comes to the body)
	vec2 comes = of.z + vec2(-wide, wide), more_round = vec2(0.0, (code >> 8 & 1u) != 0u ? -q.slack_round : q.slack_round);
	comes += vec2(min(more_round.x, more_round.y), max(more_round.x, more_round.y));
	// (Round a fillet whole turns more, if this part of its way has gone so far by then: round a throat narrower than the body a stretch goes on past the next turn. Its rays had come to the body as far round as on the one that it is for, and a ball behind
	// the floor was said to be clear of it. As far past the two places that turned is of as through does)
	if (leg && !through) {
		vec2 within = (turned + vec2(-1.0, 1.0) * (0.1 * (turned.y - turned.x) + 0.01) - comes.yx) / (2.0 * GEO_PI), more = vec2(ceil(within.x), floor(within.y));
		if (more.x <= more.y) comes += 2.0 * GEO_PI * more;
	}
	float came = comes.x;
	if (k == 2) {
		// (the first turn that is not before the way comes there along the cylinder)
		float there = z.at2.x + max(z.dl2 * (q.C.w - z.l2) - q.reach, 0.0) * z.cyl.x;
		came = max(there, comes.x + 2.0 * GEO_PI * ceil((there - comes.y) / (2.0 * GEO_PI)));
	}
	float latest = comes.y, soonest_ = comes.x;
	// (where it is asked for by how high up the body is, that may be anywhere round: by where what is known of the way ends)
	if (by_ == ZONE_BY_LEVEL) {
		latest = z.at2.x + (next + window.y * per) * z.cyl.x;
		soonest_ = z.at2.x + (next - window.x * per) * z.cyl.x;
	}
	if (spins) {
		came = uintBitsToFloat(zn.at[2u * n + 1u][j]);
		latest = came + max(GEO_PI, -of.x);
		came -= max(GEO_PI, of.x);
	}
	if (through) {
		// (anywhere on this part of the fillet, and as far past those two places as it is asked for: round no r less than the throat's)
		float past = 0.1 * (on.y - on.x) / parts * z.g.b / (g_prof2.z * g_prof2.z) + 0.01;
		came = turned.x - past;
		latest = turned.y + past;
	}
	// (straight from the eye there is no floor between two points over it. Not nought: a turn before the stretch's own is below that)
	if (k == z.first && (k == 0 || k == 4)) latest = -ZONE_STRAIGHT;
	// (of its end which side of w it is on, and twice that if the ray starts there and leaves for good, or goes on over a crease: zone_here's piece; the cylinder has none, and there it is the least it has turned on the turn that is its nought: ZONE_CELLS)
	ways[at + 3u] = vec4(came, latest, k == 2 ? soonest_ : (k < 2 ? z.side : z.away) * (k == 4 && z.first == 4 || leg && z.passes && g_prof2.w > 0.0 ? 2.0 : 1.0), through ? 0.0 : short_);
	// (Of zone_core's stretch the ray that winds for ever may be between two of the three: an eye a hair past the cylinder's end. They come to the piece's end soon, and those next to that one go on to any place of it. So the middle one has no end)
	if ((code & ZONE_CORE) != 0u && j == 1u) {
		vec2 side = zone_stretch_chi(v, code, vec2(-1.0, 1.0));
		if (zone_winding(v) > side.x && zone_winding(v) < side.y) lens.y = 6e4;
	}
	ways[at + 4u] = vec4(lens.xy, passes, winds);
}

#elif defined(ZONE_WALLS) || defined(ZONE_CUT) || defined(ZONE_CELLS) || defined(ZONE_PLACES)
// What both ask of a stretch, and of a place of its picture: so far round the eye's direction, and for the rays of the span that come by the body on one turn of the cylinder, a strip of it. ZONE_WALLS: where
// every ray surely comes into the body. ZONE_CELLS: where one may, and the cells of that
#ifdef ZONE_PLACES
// (each goes through a part of its places round: near bodies have some hundred stretches, and that is few for the GPU at once)
const uint PLACE_PARTS = 8u;
layout(local_size_x = 64, local_size_y = 1, local_size_z = 8) in;
#else
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
#endif
// What one cell more costs, in pixels: the vertices' program goes for its corners, and pixels are worked out in fours along its edges. All that is decided here goes by it: how finely it is asked where the
// body is, which of the cells next to each other are one, and whether each turn has its own
const float ZONE_CELL_PX = 32.0;
// The powers of x through what the three rays have
void zone_across(uint n, uint of, out vec4 a, out vec4 b, out vec4 c) {
	vec4 u = ways[uint(ZONE_WAYS_ROWS) * n + of], v = ways[uint(ZONE_WAYS_ROWS) * n + 5u + of], w = ways[uint(ZONE_WAYS_ROWS) * n + 10u + of];
	a = v;
	b = 0.5 * (w - u);
	c = 0.5 * (u + w) - v;
}
// Between which places x = -1..1 the parabola a + x (b + x c) is within r of nought: x > y if nowhere
vec2 zone_within(float a, float b, float c, float r) {
	vec2 at = vec2(2.0, -2.0);
	if (abs(a - b + c) < r) at = vec2(-1.0);
	if (abs(a + b + c) < r) at = vec2(min(at.x, 1.0), 1.0);
	for (int i = 0; i < 2; i++) {
		float e = a + (i == 0 ? r : -r), d = b * b - 4.0 * c * e;
		if (d < 0.0) continue;
		float q = -0.5 * (b + (b < 0.0 ? -sqrt(d) : sqrt(d)));
		vec2 x = vec2(q / (abs(c) > 1e-12 ? c : 1e-12), e / (abs(q) > GEO_TINY20 ? q : GEO_TINY20));
		if (abs(x.x) < 1.0) at = vec2(min(at.x, x.x), max(at.y, x.x));
		if (abs(x.y) < 1.0) at = vec2(min(at.x, x.y), max(at.y, x.y));
	}
	return at;
}

// The stretch (stretch_get)
ZoneBody q;
uint code, body_, eye_;
bool spins, winds, cube, others, ends_short, inside;        // inside: the eye is in the body itself, and its rays leave it. others: any of its turns may come by the body anywhere in the span, and they are asked for together
float middle, half_, other, reach, turns, widest;       // its rays; on which side of the eye's direction the body is; how near the body a way may come into it; the least and the most a turn goes along
float first_turn;
uint strips;                            // how many of its turns are asked for by themselves, from that one on (every loop here is by whole numbers, and of so many at the most: one by a number the GPU got wrong would not end)
vec3 by, pitch, share;                  // by the powers of x: how far along the cylinder, or off the way, each of its rays goes by the body; how much farther along a turn is; and how much nearer it is in a plane turned right round
vec4 a, b, c, a1, b1, c1, a2, b2, c2;   // ZONE_WAYS' rows by the powers of x, from the body's centre
vec4 lo, hi;                            // where its piece begins and ends, and the powers of x of a turn along w
float wound2;
vec3 en, t, u, metres, a_turn, come_by;    // how many metres on its three rays are, on the turn that is its nought; those of a turn; and how many turns from that one they come by the body, if they are all asked for together
vec3 to_en, to_t, to_u, to_w;
vec4 en4, t4, u4, w4, to_eye;
float round_at, soonest, latest_;       // where round the eye's direction its middle is, in places of uint(WALL_ROUND); the metres on that any ray may come to the body at, and by which all have gone by
vec2 of_span;                           // a ray's part of the span, of WALL_ACROSS: x + y times its place in the stretch
// Between which columns of the span's walls two of a stretch's rays are. No stretch is out of its span, whatever a GPU wrote for of_span: from a number like 1e25 on, a loop by one column more never came anywhere (godot/tests/zone_black_test.gd)
vec2 columns_of(vec2 x) { return clamp(of_span.x + of_span.y * x, vec2(0.0), vec2(float(WALL_ACROSS))); }
uint wall_at;
#define ROW(k) ways[uint(ZONE_WAYS_ROWS) * n + (k)]
#ifndef ZONE_PLACES
bool stretch_get(uint n) {
	code = zn.at[2u * n].x;
	body_ = code & 15u;
	eye_ = code >> 7 & 1u;
	uint bin = ZONE_BIN(code);
	vec3 part = uintBitsToFloat(zn.at[2u * n].yzw);
	spins = (code >> 9 & 1u) != 0u;
	winds = (code >> 4 & 7u) == 2u;
	cube = zone_cube(body_);
	en = EYE(0, eye_).yzw;
	q = zone_body(body_, en);
	middle = ROW(16u).x;
	half_ = ROW(16u).y;
	other = (code >> 8 & 1u) != 0u ? -1.0 : 1.0;
	// (float32 may leave nothing of a part of a span next to the ray that winds for ever)
	if (half_ <= 0.0) return false;
	// (how much further off the way each turn is)
	vec3 further = winds ? vec3(ROW(4u).w * ROW(3u).w, ROW(9u).w * ROW(8u).w, ROW(14u).w * ROW(13u).w) : vec3(0.0);
	turns = min(abs(further.x), min(abs(further.y), abs(further.z)));
	widest = max(abs(further.x), max(abs(further.y), abs(further.z)));
	// (the piece may end short of the body)
	float short_ = winds ? 0.0 : max(min(ROW(3u).w, min(ROW(8u).w, ROW(13u).w)) - q.slack, 0.0);
	ends_short = short_ > 0.0;
	// (Then not even for Shows.CELLS: past what is known of the way its polynomials go anywhere, and into the body too. So it is if of all its rays what is known is before the piece begins or after it
	// ends, by the metres: one of them may be a turn from the others there)
	metres = vec3(ROW(0u).w, ROW(5u).w, ROW(10u).w);
	vec3 known = 1.2 * vec3(ROW(1u).w, ROW(6u).w, ROW(11u).w) + 0.01 + 1e-3 * metres, begins = vec3(ROW(4u).x, ROW(9u).x, ROW(14u).x), ends = vec3(ROW(4u).y, ROW(9u).y, ROW(14u).y);
	if (short_ >= q.reach || !winds && (all(greaterThan(begins - metres, known)) || all(lessThan(ends - metres, -known)))) return false;
	// Its middle is side sn off a plane turned round by an angle of sine sn and cosine cs, and in that plane side (1 - cs) nearer to the eye's direction: so much
	// further off the way by its share of that, but for what the way bends
	float moved = min(q.side, q.reach * q.reach / max(q.side, GEO_TINY20));
	reach = sqrt(max((q.reach - short_) * (q.reach + short_), 0.0)) + min(0.5 * moved * moved * max(1.0 / g_prof.y, 1.0 / g_prof2.z), moved);
	// (on the cylinder how far off a way goes by is measured along it, and that is more than straight through the throat)
	if (winds) {
		float chord = min(0.5 * reach / g_prof2.z, 1.0);
		reach *= geo_asin(chord) / chord;
	}
	vec3 off = vec3(ROW(4u).z, ROW(9u).z, ROW(14u).z), turned = vec3(ROW(2u).w, ROW(7u).w, ROW(12u).w);
	by = vec3(off.y, 0.5 * (off.z - off.x), 0.5 * (off.x + off.z) - off.y);
	pitch = vec3(further.y, 0.5 * (further.z - further.x), 0.5 * (further.x + further.z) - further.y);
	share = q.side * vec3(turned.y, 0.5 * (turned.z - turned.x), 0.5 * (turned.x + turned.z) - turned.y);
	// Whichever turn it is: the one next to the body is no more than half a turn off it, half one of the middle ray's, so the others may meet it only if of the least turn of the span's rays that and what
	// they differ by leave them within reach
	first_turn = turns > 0.0 ? floor(by.x / pitch.x + 0.5) : 0.0;
	float vary = abs(by.y - first_turn * pitch.y) + abs(by.z - first_turn * pitch.z);
	strips = 1u;
	if ((code & ZONE_FIRST) != 0u) first_turn = 0.0;
	others = (code & ZONE_THROUGH) != 0u || (code & ZONE_FIRST) == 0u && turns > 0.0 && 1.03 * vary + reach > turns - 0.5 * abs(pitch.x);
	to_eye = EYE_FROM(eye_, q.C);
	// (By the body itself: a ball round a cube of 30 cm is 26 cm, and with the cube held so near all that is known of its first turn was given up, and every pixel had to search)
	float whole_size = 1.001 * zone_size(body_);
	uint row = ZONE_BODY * body_;
	mat4 axes = mat4(zb.body[row + 2u], zb.body[row + 3u], zb.body[row + 4u], zb.body[row + 5u]);
	inside = cube ? all(lessThan(abs(to_eye * axes), vec4(whole_size))) : dot(to_eye, to_eye) < whole_size * whole_size;
	// Each turn then has a strip of the span, and where there is something between two of them it is asked for by itself. (An eye in the body sees the turn that leaves it: ZONE_MEETS looks for that)
	come_by = turns > 0.0 ? off / further : vec3(0.0);
	float low = min(come_by.x, min(come_by.y, come_by.z)), high = max(come_by.x, max(come_by.y, come_by.z)), strip = turns > 0.0 ? reach / turns : 0.0, gap = 2.0 * half_ * (1.0 - 2.0 * strip) / max(high - low, 1e-3);
	vec2 from_to = vec2(ceil(low - strip - 0.03 * vary / max(turns, 1e-9)), floor(high + strip + 0.03 * vary / max(turns, 1e-9)));
	if (others && turns > 0.0 && !spins && fovp.pic.w != CELLS && !inside && from_to.y - from_to.x < 63.0 && ((code & ZONE_LATER) != 0u && from_to.y - from_to.x < 16.5 || gap * 2.0 * q.round_ * geo_sincos(middle).x > ZONE_CELL_PX * FOV_PIXEL * FOV_PIXEL)) {
		first_turn = from_to.x;
		strips = uint(clamp(from_to.y - from_to.x + 1.0, 1.0, float(MOST_STRIPS)));
		others = false;
	}
	// (half floats have no more than 65504, and past 15 km a body is not to be seen)
	vec3 e0 = clamp(begins - metres, -15e3, 15e3), e1 = clamp(ends - metres, -15e3, 15e3), wound = winds ? vec3(ROW(4u).w, ROW(9u).w, ROW(14u).w) : vec3(0.0);
	lo = vec4(e0.y, 0.5 * (e0.z - e0.x), 0.5 * (e0.x + e0.z) - e0.y, wound.y);
	hi = vec4(e1.y, 0.5 * (e1.z - e1.x), 0.5 * (e1.x + e1.z) - e1.y, 0.5 * (wound.z - wound.x));
	// (the ray that winds for ever goes on for ever: no parabola does. All of its neighbours may)
	if ((code & ZONE_CORE) != 0u) hi.xyz = vec3(max(e1.x, max(e1.y, e1.z)), 0.0, 0.0);
	wound2 = 0.5 * (wound.x + wound.z) - wound.y;
	vec4 side = vec4(1.0, other, 1.0, 1.0);
	zone_across(n, 0u, a, b, c);
	zone_across(n, 1u, a1, b1, c1);
	zone_across(n, 2u, a2, b2, c2);
	a = side * a - vec4(q.along, q.side, q.C.w, 0.0);
	b *= side;
	c *= side;
	a1 *= side;
	b1 *= side;
	c1 *= side;
	t = geo_aside(q.C.xyz, en).xyz;
	u = other * cross(en, t);
	// By three axes along the space at its centre, a cube's own, and by all four axes of R^4
	en4 = vec4(1.0, 0.0, 0.0, 0.0);
	t4 = vec4(0.0, 1.0, 0.0, 0.0);
	u4 = vec4(0.0, 0.0, 1.0, 0.0);
	w4 = vec4(0.0, 0.0, 0.0, 1.0);
	if (cube) {
		en4 = vec4(en, 0.0) * axes;
		t4 = vec4(t, 0.0) * axes;
		u4 = vec4(u, 0.0) * axes;
		w4 = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w);
		to_en = en4.xyz;
		to_t = t4.xyz;
		to_u = u4.xyz;
		to_w = w4.xyz;
	} else {
		vec4 N = geo_normal(q.C);
		vec3 n3 = vec3(dot(N.xyz, en), dot(N.xyz, t), N.w), e = normalize(cross(n3, abs(n3.z) < 0.7 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), h = cross(n3, e);
		to_en = vec3(0.0, e.x, h.x);
		to_t = vec3(0.0, e.y, h.y);
		to_u = vec3(1.0, 0.0, 0.0);
		to_w = vec3(0.0, e.z, h.z);
	}
	vec3 f1 = WALLS_FROM(en);
	round_at = (geo_atan2(dot(t, cross(en, f1)), dot(t, f1)) + (other < 0.0 ? GEO_PI : 0.0)) / PER_WALL;
	of_span = ROW(16u).zw;
	wall_at = (eye_ * uint(ZONE_BINS) + bin) * uint(WALL_ROUND) * uint(WALL_ACROSS);
	// Of each of its three rays: how many metres a turn is; and so when the first that may come by the body does, and the last
	a_turn = sqrt(vec3(39.4784176 * g_prof.x * g_prof.x) + wound * wound);
	float some = turns > 0.0 ? reach / turns + 1.0 : 0.0;
	vec3 soon = metres + (come_by - some) * a_turn, late = metres + (come_by + 0.5) * a_turn;
	if (spins) {
		// (its rows are all of the middle ray; how far each has turned says the rest: a way is that round the throat, and its turn goes along it by so much less)
		vec3 all_ = uintBitsToFloat(zn.at[2u * n + 1u].xyz);
		soon = metres.y + g_prof2.z * (all_ - all_.y) - a_turn.y;
		late = metres.y + 1.02 * g_prof2.z * (all_ - all_.y) + a_turn.y;
		widest *= all_.y / min(all_.x, min(all_.y, all_.z));
	}
	soonest = min(soon.x, min(soon.y, soon.z)) - q.reach;
	latest_ = max(late.x, max(late.y, late.z)) + q.reach;
	return true;
}

// Its strip of a turn (strip_get), and how the middle one of those rays goes there, and by how much the others are off that: by half the strip's width
float x, hx, round_, bow, bow_, more;
vec3 p0, x0, p1, x1, p2;
vec2 metre0, metre1;                    // how many metres on, and how far the others are off that; and by t
vec2 t_ends, bows;
float turn_;
bool strip_get(float turn) {
	float vary = abs(by.y - turn * pitch.y) + abs(by.z - turn * pitch.z);
	bow_ = 0.03 * vary;
	// In a plane turned round by an angle of cosine cs the way goes by share (1 - cs) nearer: so of all planes no ray comes to the body but those that are between nought and share off, or within reach of that
	vec3 off = by - turn * pitch;
	vec2 xs = others || spins || fovp.pic.w == CELLS ? vec2(-1.0, 1.0) : zone_within(off.x - 0.5 * share.x, off.y - 0.5 * share.y, off.z - 0.5 * share.z, reach + bow_ + 0.5 * min(abs(share.x) + abs(share.y) + abs(share.z), q.side));
	if (xs.x > xs.y) return false;
	xs = clamp(xs + vec2(-0.01, 0.01), -1.0, 1.0);
	x = 0.5 * (xs.x + xs.y);
	hx = max(0.5 * (xs.y - xs.x), 1e-4);
	float nth = winds ? turn : 0.0;
	turn_ = turn;
	p0 = a.xyz + x * (b.xyz + x * c.xyz);
	x0 = hx * (b.xyz + 2.0 * x * c.xyz);
	p1 = a1.xyz + x * (b1.xyz + x * c1.xyz);
	x1 = hx * (b1.xyz + 2.0 * x * c1.xyz);
	p2 = vec3(1.0, other, 1.0) * (a2.xyz + x * b2.xyz);
	metre1 = vec2(a1.w + x * (b1.w + x * c1.w), hx * abs(b1.w + 2.0 * x * c1.w));
	vec3 wound = vec3(lo.w, hi.w, wound2);
	// (a turn's own length, at this strip: many turns on, that of the span's middle ray was metres off)
	float rises = wound.x + x * (wound.y + x * wound.z), rises_by = wound.y + 2.0 * x * wound.z, long_ = length(vec2(2.0 * GEO_PI * g_prof.x, rises));
	round_ = nth * long_;
	p0.z += nth * rises;
	x0.z += nth * hx * rises_by;
	metre0 = vec2(a.w + x * (b.w + x * c.w), hx * abs(b.w + 2.0 * x * c.w + nth * rises / long_ * rises_by) + hx * hx * (abs(c.w) + abs(nth * wound.z)));
	// from where to where of the way next to it a pixel takes it for entered (zone_meets), for any of these rays; and how far they are there by x: off a parabola's
	// line, and the way off the line between the two
	more = hx * (2.0 * abs(x) + hx);
	// (where the piece ends goes as one over how far off the rays are from the one that winds for ever, and the parabolas by x leave out the third power and on. Those are by the
	// second as the second is by the first; and a stretch that spins has them all of the span's middle ray)
	bows = spins ? abs(vec2(lo.x, hi.x)) * half_ / max(abs(middle - EYE_ENDS(0, eye_).z), half_) : vec2(lo.z * lo.z, hi.z * hi.z) / max(max(abs(vec2(lo.y, hi.y)), abs(vec2(lo.z, hi.z))), 1e-6);
	t_ends = vec2(lo.x + x * (lo.y + x * lo.z) - hx * abs(lo.y) - more * abs(lo.z), hi.x + x * (hi.y + x * hi.z) + hx * abs(hi.y) + more * abs(hi.z)) - round_ + vec2(-0.01, 0.01) + vec2(-1.0, 1.0) * bows;
	t_ends = winds && (others || spins) ? vec2(-1.1, 1.1) : clamp(t_ends / max(metre1.x, 1e-6), -1.1, 1.1);
	bow = hx * hx * (length(c.xyz) + 1.1 * length(c1.xyz) + abs(nth * wound.z)) + 1.21 * hx * length(b2.xyz);
	return true;
}

// And that round by an angle, for all rays half a place (h) to either side: next to the body's centre, a place s of the way, by three axes along the space there
float s, per, wider;
vec3 T, F, P, d, across, along2;
void place_get(float angle, float h) {
	vec2 at = geo_sincos(angle);
	T = at.y * to_t + at.x * to_u;
	F = at.y * to_u - at.x * to_t;
	vec3 o = p0.x * to_en + p0.y * T + q.side * (T - to_t) + p0.z * to_w, o1 = p1.x * to_en + p1.y * T + p1.z * to_w;
	along2 = p2.x * to_en + p2.y * T + p2.z * to_w;
	s = clamp(-dot(o, o1) / dot(o1, o1), -1.5, 1.5);          // (the part of the way may be all to one side of that place)
	P = o + s * (o1 + s * along2);
	d = o1 + 2.0 * s * along2;
	across = x0 + s * x1;
	// (the rays to the span's edges are turned about the eye's direction too, and are further off it)
	wider = abs(q.side + p0.y + s * (p1.y + s * p2.y)) + abs(across.y);
	per = 1.0 / dot(d, d);
}
#endif
#define WALL(s_, j) walls[wall_at + min(uint(mod(s_, float(WALL_ROUND))), uint(WALL_ROUND) - 1u) * uint(WALL_ACROSS) + uint(j)]
#define WALL_ROUND_AT(s_) min(uint(mod(s_, float(WALL_ROUND))), uint(WALL_ROUND) - 1u)
// (what hides a stretch's rays there: its span's own, and that of all of zone_core's if it is one)
#define WALL_HIDES(s_, j) (is_core ? wall_core(s_) : max(WALL(s_, j), core_.w < 0 ? 0u : WALL_CORE(eye_, core_.w, WALL_ROUND_AT(s_))))
bool is_core;
uint wall_core(float s_);
ivec4 core_;         // zone_core_of its span
// (one of all of zone_core's: out of the picture if both spans at its ends are)
uint wall_core(float s_) {
	uint at = WALL_ROUND_AT(s_), first = ((eye_ * uint(ZONE_BINS) + uint(core_.x)) * uint(WALL_ROUND) + at) * uint(WALL_ACROSS), last = ((eye_ * uint(ZONE_BINS) + uint(core_.y - 1)) * uint(WALL_ROUND) + at) * uint(WALL_ACROSS);
	return max(WALL_CORE(eye_, core_.w, at), min(walls[first], walls[last + uint(WALL_ACROSS) - 1u]) >= OUT_OF_PICTURE ? OUT_OF_PICTURE : 0u);
}

#ifdef ZONE_PLACES
// The middles, CELL_ROW a row, the balls' and from half of it on the cubes': the stretch and its turn as a cell has them; the place round the eye's direction, from WALLS_FROM on, and MIDDLE_FACE times the face: the axis
// across it, and 4 more if it is on that axis' upper side; and the frame's stamp. And the draw commands of their meshes
layout(set = 0, binding = 23, rgba32f) uniform restrict writeonly image2D middles_img;
layout(set = 0, binding = 24, std430) buffer ZoneBallsMiddles { uint balls_middles_cmd[]; };
layout(set = 0, binding = 25, std430) buffer ZoneCubesMiddles { uint cubes_middles_cmd[]; };
layout(set = 0, binding = 26, std430) buffer ZoneCubesEdges { uint cubes_edges_cmd[]; };
layout(set = 0, binding = 28, std430) buffer ZoneBallsEdges { uint balls_edges_cmd[]; };
float face_;        // near_ray's: which face that ray comes in by, if it does in the middle of one; else below nought
// A ray between two stretches, X = -1 or 1 and a hair: of the powers of t how the way goes next to the body (en, off the eye's direction, and w), its metres on and those by t; between which t a middle of it may be (reached); by
// how much a ray between two such may be off the line between them (off)
struct Edge { vec3 g0, g1, g2; vec2 reached, metres; float off; };
float bent_;        // and for how it goes from one to the other alone, by the metre of the way
const float MIDDLE_OFF = 2e-3;      // m along the way
const float MIDDLE_ASIDE = 0.1;     // and of a pixel across it
const float MIDDLE_ARC = 0.125;      // rad of a ball between two corners: its light is what goes evenly from one to the other, and half way that is off by the square of this over 8, half a step of 255
float parts_;       // in how many parts round the place of edge_within's ray has to be drawn for that
// In how many, if what goes evenly between two corners is off by round_ for how the rays turn round the eye's direction, that by the square of a part, and by bent for how they go from one end of the span to the other. More than
// four are not worth it
float parts_for(float way, float round_, float bent) {
	float most = MIDDLE_ASIDE * FOV_PIXEL * way - bent;
	return most > 0.0 ? max(ceil(sqrt(round_ / most)), 1.0) : 9.0;
}
float bend_, open_;
vec4 up4;
float last_end;         // the metres, from the place next to the body on, that any of the stretch's rays ends its piece by
vec2 from_to_;          // where the part of the way begins and ends, of any of the stretch's rays: the same for all that are held against each other
// The stretch, if the eye is by the body: with no turn round the throat on the way, on a piece that the way has come to all but straight, and nothing of the floor's texture before the body (docs/geometry.md, «Середины»)
Edge near_edge(float X, vec3 third) {
	Edge e;
	e.g0 = a.xyz + X * (b.xyz + X * c.xyz);
	e.g1 = a1.xyz + X * (b1.xyz + X * c1.xyz);
	e.g2 = vec3(1.0, other, 1.0) * (a2.xyz + X * b2.xyz);
	e.metres = vec2(a.w + X * (b.w + X * c.w), max(a1.w + X * (b1.w + X * c1.w), 1e-6));
	vec2 bow = 0.01 * e.metres.y + vec2(lo.z * lo.z, hi.z * hi.z) / max(max(abs(vec2(lo.y, hi.y)), abs(vec2(lo.z, hi.z))), 1e-6);
	e.reached = clamp(vec2(lo.x + X * (lo.y + X * lo.z) + bow.x, hi.x + X * (hi.y + X * hi.z) - bow.y) / e.metres.y, -1.08, 1.08);
	// The rays of a place are between its four corners', each coordinate by two straight lines, but for a fourth of its bend by X and an eighth of the circle's round the eye's direction
	e.off = length(c.xyz) + length(c1.xyz) + 0.25 * length(third) + 0.125 * PER_WALL * PER_WALL * (abs(q.side + e.g0.y) + abs(e.g1.y) + abs(e.g2.y));
	// (across the way alone: along it straight rays bend by X too, and those a picture in perspective has exactly)
	vec3 to = normalize(a1.xyz);
	vec3 far = c.xyz + 1.1 * c1.xyz;
	bent_ = length(far - dot(far, to) * to) / (e.metres.x + 1.1 * e.metres.y);
	return e;
}
// Whether the ray that comes in at t, high over the body's centre, is one of a middle's: on this part of the way, over the floor and before all that the floor's texture shows, and where what its corners leave out is
// less than a pixel can tell. Those are exact, and between them it is a flat piece of a straight picture. In a space that bends by bend_ a ray is off a straight one by bend_ way^2 / 2, and across a place of an angle
// A that differs by A^2 as much; a ball is off the flat piece by the square of half of that over twice its radius. Aslant on the surface that is so much more along the way, and for a ball across it too: a pixel has the place
// next to its own on the flat piece (docs/geometry.md, «Середины»)
// beside: how far from the face's middle, of the way to its edge. (A way turns by bend_ a metre: as steep as it has turned since the eye, it has come through that plane once. All of a face a hand's breadth off is seen
// that much aslant at its far side)
void middle_at(float t, Edge e, float high, float slant, float curved, float face, float beside) {
	float way = e.metres.x + t * e.metres.y, across = way * PER_WALL, off = across * across * (0.5 * bend_ + 0.125 * curved) / max(slant, 1e-3);
	if (t > e.reached.x + 0.01 && t < e.reached.y - 0.01 && way > 1e-3 && way < open_ && g_lift + q.C.z + high > 0.01 && off < MIDDLE_OFF && slant > bend_ * way && beside < 0.995) {
		parts_ = parts_for(way, 0.125 * across * across * (bend_ + curved * sqrt(max(1.0 - slant * slant, 0.0)) / slant), bent_ * way);
		if (parts_ <= 4.0) face_ = face;
	}
}
#ifdef ZONE_OF_CUBES
// When a ray comes by each side of the cube, by t: when it comes through the plane of each face that is on the eye's side, no later (soon) and no sooner (late) than any ray between four such may, and from when on it is past the
// face on either side of an axis (past_up, past_low). If all four corners of a place are past one side before any of them comes to a near face's plane no ray between them comes in by that face; nor if all come there only after
// this part of the way, or all have before it. (Of two that have and have not yet those between come to it in this part.) Nor if all come there past the same side of the face, or not at all and end up past that
// side (beyond: a bit for each of the six sides, for each face): rays from one point, they are all to one side of the plane through it and that edge of the cube, and the cube is to the other. But for how they bend: that
// plane is then off the rays that touch the edge by as much as a way bends over the cube's length
struct Sides { vec3 soon, late, past_up, past_low; uint beyond; bool within; };     // (within: it may begin in the cube)
vec3 eye_by;            // the eye from the cube's centre, by the cube's axes
Sides cube_sides(Edge e, vec3 c0, vec3 c1, vec3 c2) {
	float real = zone_size(body_), begin = -e.metres.x / e.metres.y, from = max(from_to_.x, begin);
	// (by how much the rays between are off goes as the way does)
	vec2 more = (e.off + 1e-3 * real) * max(vec2(e.metres.x + from * e.metres.y, e.metres.y), 0.0) / (e.metres.x + e.metres.y) + vec2(1e-5, 0.0);
	// (a ray that begins on this part begins at the eye itself, as zone_face_meets has it)
	vec3 a0 = from == begin ? eye_by : c0 + from * (c1 + from * c2), a1 = c1 + 2.0 * from * c2, near = mix(vec3(1.0), vec3(-1.0), lessThan(eye_by, vec3(0.0)));
	vec3 up0 = a0 - real - more.x, low0 = -a0 - real - more.x, up = from + geo_leaves(up0, a1 - more.y, c2), low = from + geo_leaves(low0, -a1 - more.y, -c2);
	// (One that begins under a plane has come to it before: -GEO_NEVER if it stays under it, and one more if it leaves it for good. Of two of which one does the one and one the other those between may leave it and come back, as the
	// way bends, and so they may if one does: the eye sees a face from a little under its plane too)
	vec3 over = near * a0 - real, under = from + geo_leaves(over + more.x, near * a1 + more.y, near * c2), always = vec3(-GEO_NEVER), never = vec3(GEO_NEVER), to = vec3(from_to_.y);
	Sides of;
	vec3 end_ = near * (c0 + from_to_.y * (c1 + from_to_.y * c2)) - real - more.x - more.y * (from_to_.y - from), stays = mix(mix(never, always + 1.0, greaterThan(end_, vec3(0.0))), always, greaterThan(under, to));
	of.soon = mix(min(stays, always + 1.0), mix(low, up, greaterThan(near, vec3(0.0))), greaterThan(over, vec3(more.x)));
	of.late = mix(stays, never, greaterThan(over, vec3(-more.x)));
	of.past_up = mix(up, mix(never, always, greaterThan(up, to)), greaterThan(up0, vec3(0.0)));
	of.past_low = mix(low, mix(never, always, greaterThan(low, to)), greaterThan(low0, vec3(0.0)));
	float out_ = real + more.x + more.y * (from_to_.y - from) + 0.5 * bend_ * 3.0 * real * real;
	of.beyond = 0u;
	of.within = all(lessThan(max(up0, low0), vec3(0.0)));
	vec3 at_end = c0 + from_to_.y * (c1 + from_to_.y * c2);
	for (int j = 0; j < 3; j++) {
		float when = of.soon[j];
		vec3 P = when < from_to_.y ? c0 + when * (c1 + when * c2) : at_end;
		if (when > from) of.beyond |= uint(dot(mix(vec3(0.0), vec3(1.0, 2.0, 4.0), greaterThan(P, vec3(out_))) + mix(vec3(0.0), vec3(8.0, 16.0, 32.0), lessThan(P, vec3(-out_))), vec3(1.0))) << (6 * j);
	}
	return of;
}
Sides sides_;           // near_ray's
#else
vec4 next_;             // near_ray's: where the ray is next to the ball's centre
vec4 on_;               // and where it comes into it
#endif
vec2 within_;           // and from where to where on the way, by t, it is in the body by more than any ray between four such may be off
void near_ray(Edge e, vec2 at) {
	float real = zone_size(body_), size = 0.99 * real - e.off;
	face_ = -1.0;
	parts_ = 1.0;
	vec4 o = vec4(e.g0.x, (q.side + e.g0.y) * at.y - q.side, (q.side + e.g0.y) * at.x, e.g0.z), o1 = vec4(e.g1.x, e.g1.y * at.yx, e.g1.z), o2 = vec4(e.g2.x, e.g2.y * at.yx, e.g2.z);
#ifdef ZONE_OF_CUBES
	vec4 c0 = o.x * en4 + o.y * t4 + o.z * u4 + o.w * w4, c1 = o1.x * en4 + o1.y * t4 + o1.z * u4 + o1.w * w4, c2 = o2.x * en4 + o2.y * t4 + o2.z * u4 + o2.w * w4;
	// Between two planes across each of its axes. Of t^2, from nought to one on a piece, the way is a straight line but for half of c2
	vec3 up3 = mix(vec3(1.0), vec3(-1.0), lessThan(c1.xyz, vec3(0.0))), per = 1.0 / max(abs(c1.xyz), vec3(1e-9)), mid = up3 * (c0.xyz + 0.5 * c2.xyz) * per, room_ = (size - 0.5 * abs(c2.xyz)) * per, in3 = -mid - room_, out3 = room_ - mid;
	within_ = min(room_.x, min(room_.y, room_.z)) <= 0.0 ? vec2(9.0, -9.0) : vec2(max(max(in3.x, max(in3.y, in3.z)), max(e.reached.x, -1.0)), min(min(out3.x, min(out3.y, out3.z)), min(e.reached.y, 1.0)));
	if (!inside) sides_ = cube_sides(e, c0.xyz, c1.xyz, c2.xyz);
	// Which face it comes in by, the last of three, and there by that of the cube itself: where, and how far from the face's edges
	vec3 by3 = inside ? -out3 : in3;
	int by_face = by3.x > max(by3.y, by3.z) ? 0 : (by3.y > by3.z ? 1 : 2);
	float up = up3[by_face], B = abs(c1[by_face]), A = up * c2[by_face], to = up * c0[by_face] + (inside ? -real : real), D_ = B * B - 4.0 * A * to, t = D_ > 0.0 ? -2.0 * to / (B + sqrt(D_) + 1e-9) : 9.0;
	vec4 P = c0 + t * (c1 + t * c2);
	vec3 beside = abs(P.xyz);
	beside[by_face] = 0.0;
	middle_at(t, e, dot(P, up4), B * inversesqrt(dot(c1, c1)), 0.0, float(by_face) + ((up > 0.0) == inside ? 4.0 : 0.0), max(beside.x, max(beside.y, beside.z)) / real);
#else
	float s = clamp(-dot(o, o1) / dot(o1, o1), -1.5, 1.5);
	vec4 P = o + s * (o1 + s * o2), d = o1 + 2.0 * s * o2;
	next_ = P;
	float per = 1.0 / dot(d, d), B = dot(P, d) * per, r2 = dot(P, P);
	size -= length(o2) * size * size * per;
	float D_ = B * B - (r2 - size * size) * per, root = sqrt(max(D_, 0.0)), t = s - B + (inside ? 1.0 : -1.0) * sqrt(max(B * B - (r2 - real * real) * per, 0.0));
	within_ = size <= 0.0 || D_ <= 0.0 ? vec2(9.0, -9.0) : vec2(max(s - B - root, max(e.reached.x, -1.0)), min(s - B + root, min(e.reached.y, 1.0)));
	P = o + t * (o1 + t * o2);
	on_ = P;
	if (D_ > 0.0) middle_at(t, e, dot(P, up4), abs(dot(P, o1)) * inversesqrt(dot(P, P) * dot(o1, o1)), 1.0 / real, 0.0, 0.0);
#endif
}
// A place more for a list (0: the balls' middles, 1: the cubes', 2: the cubes' edges, 3: the balls'): a stretch and which of its turns, where the place begins round and the face. It is drawn in so many parts round: what the space bends a ray by
// is taken on a straight line between the corners, and the edges of a place at the eye are off by that. many: how many of those, from place on
bool middle_add(uint list, uint n, float place, float face, uint parts, uint many) {
	uint at = atomicAdd(middles_n[list], many);
	uint from = (at + uint(ZONE_QUADS) - 1u) / uint(ZONE_QUADS), more_ = (at + many + uint(ZONE_QUADS) - 1u) / uint(ZONE_QUADS) - from;
	if (at + many > uint(MIDDLE_ROOM)) {
		// (one that has no room is none: then the stretch is drawn by its cells too, as that of any other body, and they have eight times as much)
		zn.at[2u * n + 1u].y = ~0u;
		return false;
	}
	if (more_ > 0u) {
		if (list == 0u) atomicAdd(balls_middles_cmd[1], more_);
		else if (list == 1u) atomicAdd(cubes_middles_cmd[1], more_);
		else if (list == 2u) atomicAdd(cubes_edges_cmd[1], more_);
		else atomicAdd(balls_edges_cmd[1], more_);
	}
	for (uint m = 0u; m < many; m++) imageStore(middles_img, ivec2((at + m) % uint(CELL_ROW), (at + m) / uint(CELL_ROW) + list * uint(MIDDLE_ROOM / CELL_ROW)),
			vec4(float(n + (winds ? uint(WAY_ROOM) : 0u)), mod(place, float(WALL_ROUND)) + float(m) / float(parts), face + 8.0 * float(parts), fovp.room.w));
	return true;
}
// Is any of the place that begins at s_ in the picture, and not behind a body that is nearer than this can be? strip: between which of the span's columns
bool place_open(float s_, vec2 strip) {
	for (float l = floor(strip.x + 1e-3); l < strip.y - 1e-3; l++) {
		uint word = WALL_HIDES(s_, l);
		if (word < OUT_OF_PICTURE && !(WALL_WHEN(word) < soonest)) return true;
	}
	return false;
}
// The stretch's rays, as stretch_get has them, and no more of them than this takes
bool near_get(uint n) {
	code = zn.at[2u * n].x;
	body_ = code & 15u;
	eye_ = code >> 7 & 1u;
	winds = (code >> 4 & 7u) == 2u;
	cube = zone_cube(body_);
#ifdef ZONE_OF_CUBES
	if (!cube) return false;
#else
	if (cube) return false;
#endif
	// (one that spins, one of a whole piece of the way, and on the cylinder one that may have gone round it: none of those)
	if ((code >> 9 & 1u) != 0u || (code & (ZONE_THROUGH | ZONE_LATER)) != 0u || winds && (code & ZONE_FIRST) == 0u) return false;
	uint bin = ZONE_BIN(code), row = ZONE_BODY * body_;
	float size = zone_size(body_), all_bend = zone_all_bend();
	bool own = (code >> 4 & 7u) == (uint(rays[ZONE_RAY * (3u * (uint(ZONE_BINS) * eye_ + bin) + 1u) + 2u].w) & 7u);
	bend_ = winds ? 1.0 / g_prof.x : max(1.0 / g_prof.y, 1.0 / g_prof2.z);
	// All by how much the space bends all the way from the eye: where that is on another piece, by the most it does anywhere. (At a crease, h < R, that is at once)
	float bends = own ? bend_ : all_bend;
	en = EYE(0, eye_).yzw;
	q = zone_body(body_, en);
	to_eye = EYE_FROM(eye_, q.C);
	float least = max(length(to_eye) - q.reach, 0.0);
	if (!zone_by_eye(q, size, to_eye, winds, bends, all_bend)) return false;
	vec3 begins = vec3(ROW(4u).x, ROW(9u).x, ROW(14u).x), ends = vec3(ROW(4u).y, ROW(9u).y, ROW(14u).y);
	middle = ROW(16u).x;
	half_ = ROW(16u).y;
	other = (code >> 8 & 1u) != 0u ? -1.0 : 1.0;
	// (stretch_get's: nothing is known of its way next to the body, or it ends short of it)
	metres = vec3(ROW(0u).w, ROW(5u).w, ROW(10u).w);
	vec3 known = 1.2 * vec3(ROW(1u).w, ROW(6u).w, ROW(11u).w) + 0.01 + 1e-3 * metres;
	// (Nor a span no wider than its corners go past its ends, zone_face_corner: next to the ray that winds for ever, out of zone_core's one stretch. What goes evenly between two corners some widths off it is not its own)
	vec2 mid_ = geo_sincos(middle);
	if (half_ <= 0.01 * FOV_PIXEL || half_ < 0.125 * PER_WALL * PER_WALL * mid_.x * abs(mid_.y) || !winds && (min(ROW(3u).w, min(ROW(8u).w, ROW(13u).w)) > q.slack || all(greaterThan(begins - metres, known)) || all(lessThan(ends - metres, -known)))) return false;
	vec3 e0 = begins - metres, e1 = ends - metres;
	lo = vec4(e0.y, 0.5 * (e0.z - e0.x), 0.5 * (e0.x + e0.z) - e0.y, 0.0);
	hi = vec4(e1.y, 0.5 * (e1.z - e1.x), 0.5 * (e1.x + e1.z) - e1.y, 0.0);
	last_end = max(hi.x + abs(hi.y), hi.x + abs(hi.y) + hi.z);
	// (the ray that winds for ever goes on for ever: no parabola does. Each of its neighbours ends no sooner than the sooner of the two outer ones, and no later than the last)
	if ((code & ZONE_CORE) != 0u) {
		last_end = max(e1.x, max(e1.y, e1.z));
		hi = vec4(min(e1.x, min(e1.y, e1.z)), vec3(0.0));
	}
	vec4 side = vec4(1.0, other, 1.0, 1.0);
	zone_across(n, 0u, a, b, c);
	zone_across(n, 1u, a1, b1, c1);
	zone_across(n, 2u, a2, b2, c2);
	a = side * a - vec4(q.along, q.side, q.C.w, 0.0);
	b *= side;
	c *= side;
	a1 *= side;
	b1 *= side;
	c1 *= side;
	t = geo_aside(q.C.xyz, en).xyz;
	u = other * cross(en, t);
	en4 = vec4(1.0, 0.0, 0.0, 0.0);
	t4 = vec4(0.0, 1.0, 0.0, 0.0);
	u4 = vec4(0.0, 0.0, 1.0, 0.0);
	w4 = vec4(0.0, 0.0, 0.0, 1.0);
	inside = dot(to_eye, to_eye) < size * size;
#ifdef ZONE_OF_CUBES
	mat4 axes = mat4(zb.body[row + 2u], zb.body[row + 3u], zb.body[row + 4u], zb.body[row + 5u]);
	en4 = vec4(en, 0.0) * axes;
	t4 = vec4(t, 0.0) * axes;
	u4 = vec4(u, 0.0) * axes;
	w4 = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w);
	vec4 by_axes = to_eye * axes;
	eye_by = by_axes.xyz;
	inside = all(lessThan(abs(by_axes), vec4(size)));
#endif
	up4 = en.z * en4 + t.z * t4 + u.z * u4;
	vec3 f1 = WALLS_FROM(en);
	round_at = (geo_atan2(dot(t, cross(en, f1)), dot(t, f1)) + (other < 0.0 ? GEO_PI : 0.0)) / PER_WALL;
	of_span = ROW(16u).zw;
	wall_at = (eye_ * uint(ZONE_BINS) + bin) * uint(WALL_ROUND) * uint(WALL_ACROSS);
	open_ = eye_ == 0u ? fovp.open.x : fovp.open.y;
	soonest = least;
	widest = bends;
	return g_lift + q.C.z > q.reach + 0.01;
}
void main() {
	uint place = 64u * LIST_GROUP + gl_LocalInvocationID.x, part_of = gl_LocalInvocationID.z;
#ifdef ZONE_OF_CUBES
	const uint kind = 0u;
#else
	const uint kind = 1u;
#endif
	if (fovp.pic.w == CELLS || place >= min(held[4u * kind + 3u], uint(fovp.room.z))) return;
	uint n = held_at[kind * uint(fovp.room.z) + place];
	if (n >= min(zn.list[3], uint(fovp.room.z)) || !near_get(n)) return;
	vec2 sc = geo_sincos(middle);
	// (a straight edge round a place goes past its ring by so much of half the span: the outer one)
	float outer = 0.125 * PER_WALL * PER_WALL * sc.x * sc.y / half_, size = zone_size(body_), far = q.round_ / PER_WALL, bends = widest;
	Edge e0 = near_edge(-1.0 + min(outer, 0.0), ROW(15u).xyz), e1 = near_edge(1.0 + max(outer, 0.0), ROW(15u).xyz);
	float far_way = max(e0.metres.x + 1.1 * e0.metres.y, e1.metres.x + 1.1 * e1.metres.y), into = parts_for(far_way, 0.125 * bends * far_way * far_way * PER_WALL * PER_WALL, bent_ * far_way);
	// (no ray between a place's corners may be off by more than MIDDLE_ASIDE, and nothing of the floor's texture is before the body)
	if (!(max(e0.off, e1.off) < 0.9 * size && into <= 4.0 && bends * far_way * far_way < 2.0 * size && far_way < open_)) return;
	if (part_of == 0u) zn.at[2u * n + 1u].x = ~0u;
	bool begins = (code >> 4 & 7u) != (uint(rays[ZONE_RAY * (3u * (uint(ZONE_BINS) * eye_ + ZONE_BIN(code)) + 1u) + 2u].w) & 7u) && (zn.at[2u * n + 1u].w & 0xffffu) == 0u;
	// An eye in the body sees nothing past where its rays come out. That is once the straight line, less s^2 / 2R, is as long as the body is wide, R what bends the space the most; where that is more, who knows
	float bent = g_prof2.w > 0.0 ? 1e9 : 1.0 / min(g_prof.y, g_prof2.z), room_ = 1.0 - 4.0 * bent * zone_reach(body_), gone_by = inside && room_ > 0.0 ? (1.0 - sqrt(room_)) / bent : 1e9;
	is_core = (code & ZONE_CORE) != 0u;
	core_ = zone_core_of(eye_, ZONE_BIN(code));
	vec2 of_strip = is_core ? vec2(0.0, float(WALL_ACROSS)) : columns_of(vec2(-1.0, 1.0));
	// (from the earliest beginning of any of its rays to the latest end, and what a pixel shows past that)
	vec2 piece = vec2(min(lo.x - abs(lo.y), lo.x - abs(lo.y) + lo.z), last_end);
	from_to_ = clamp(vec2(piece.x / (piece.x < 0.0 ? min(e0.metres.y, e1.metres.y) : max(e0.metres.y, e1.metres.y)), piece.y / (piece.y > 0.0 ? min(e0.metres.y, e1.metres.y) : max(e0.metres.y, e1.metres.y))) + vec2(-0.01, 0.01), -1.1, 1.1);
	// The two rays across the span, of its two ends, so far round: between which t both are in the body, the face both come in by, and in how many parts a place has to be for them
	vec2 before = vec2(9.0, -9.0);
	float faces = -1.0, parts_before = 1.0;
#ifdef ZONE_OF_CUBES
	Sides sides = Sides(vec3(-GEO_NEVER), vec3(GEO_NEVER), vec3(GEO_NEVER), vec3(GEO_NEVER), 0u, false);
#else
	vec4 next0 = vec4(0.0), next1 = vec4(0.0), on0 = vec4(0.0), on1 = vec4(0.0);
#endif
	const int each = WALL_ROUND / int(PLACE_PARTS);
	// A place with an edge in it is asked once more by its quarters, and of those only the ones that have it are the edges': it is some 60 pixels across the span and 180 round, and for each of them that program is
	// five times as long as a middle's
	float start = floor(round_at - far) + float(int(part_of) * each), end = min(start + float(each), ceil(round_at + far)), s_ = start, step_ = 1.0;
	// (and no ray is asked that is not at the end of a place that is open: of a body in the hand two thirds of them are out of the picture)
	bool open_now = false, open_next = false;
	LOOP for (int k = 0; k < 5 * each + 1 && s_ <= end; k++) {
		if (step_ == 1.0) {
			open_next = s_ < end && place_open(s_, of_strip);
			if (!open_now && !open_next) {
				s_ += 1.0;
				continue;
			}
		}
		vec2 at = geo_sincos(other * (s_ - round_at) * PER_WALL), all_;
		float face, round_parts;
#ifdef ZONE_OF_CUBES
		Sides here;
#else
		vec4 first_, first_on;
#endif
		// (one call in a loop: the program has to be short, near_ray is half of it)
		LOOP for (int k2 = 0; k2 < 2; k2++) {
			Edge e = e0;
			if (k2 == 1) e = e1;
			near_ray(e, at);
			if (k2 == 0) {
				face = face_;
				round_parts = parts_;
				all_ = within_;
#ifdef ZONE_OF_CUBES
				here = sides_;
#else
				first_ = next_;
				first_on = on_;
#endif
			}
		}
		if (face_ != face) face = -1.0;
		round_parts = max(round_parts, parts_);
		all_ = vec2(max(all_.x, within_.x), min(all_.y, within_.y));
		vec2 both = vec2(max(all_.x, before.x), min(all_.y, before.y));
		bool whole_ = step_ == 1.0, is_middle = face >= 0.0 && face == faces, apart = false;
		float of_both = max(round_parts, parts_before);
#ifndef ZONE_OF_CUBES
		of_both = max(of_both, ceil(max(distance(on0, first_on), distance(on1, on_)) / (MIDDLE_ARC * size)));
		is_middle = is_middle && of_both <= 4.0 && distance(first_on, on_) < MIDDLE_ARC * size;
#endif
#ifdef ZONE_OF_CUBES
		if (!inside) {
			here = Sides(min(here.soon, sides_.soon), max(here.late, sides_.late), max(here.past_up, sides_.past_up), max(here.past_low, sides_.past_low), here.beyond & sides_.beyond, here.within || sides_.within);
			vec3 soon = min(here.soon, sides.soon), past = min(max(here.past_up, sides.past_up), max(here.past_low, sides.past_low)), other_ = vec3(min(past.y, past.z), min(past.x, past.z), min(past.x, past.y)), late = max(here.late, sides.late);
			uint beyond = here.beyond & sides.beyond;
			bvec3 past_ = bvec3((beyond & 63u) != 0u, (beyond & 63u << 6) != 0u, (beyond & 63u << 12) != 0u);
			// (past one side first, or not in this part, or all before it. But of another piece than the eye's own the first part shows the cube that a ray is in as it begins: zone_face_here)
			vec3 comes = min(min(other_, vec3(from_to_.y)) - soon, abs(late - soon) + late - from_to_.x);
			apart = all(lessThan(mix(comes, vec3(-1.0), past_), vec3(0.0))) && !(begins && (here.within || sides.within));
		}
#else
		if (!inside) {
			// A plane through the eye that touches the ball, on the place's side: if all four rays are past it so are those between. (They bend: cube_sides)
			vec4 eye = vec4(dot(to_eye.xyz, en), dot(to_eye.xyz, t), other * dot(to_eye.xyz, u), to_eye.w), to = eye * inversesqrt(dot(eye, eye)), mid = next0 + next1 + first_ + next_;
			float size_ = size + max(e0.off, e1.off) + 1e-3 * size + 0.5 * bend_ * size * size, sine = min(size_ * inversesqrt(dot(eye, eye)), 1.0);
			mid -= dot(mid, to) * to;
			vec4 past_by = sqrt(1.0 - sine * sine) * mid * inversesqrt(max(dot(mid, mid), 1e-12)) + sine * to;
			apart = min(min(dot(past_by, next0), dot(past_by, next1)), min(dot(past_by, first_), dot(past_by, next_))) > size_;
		}
#endif
		bool seen = open_now && !apart, by_quarters = seen && whole_ && !is_middle && cube;
		uint parts_in = whole_ ? uint(is_middle ? of_both : into) : 4u;
		// (the cells of its own body leave out what a middle shows: so none that has no room)
		if (seen && !by_quarters && !middle_add(is_middle ? (cube ? 1u : 0u) : (cube ? 2u : 3u), n, s_ - step_, is_middle ? face : 0.0, parts_in, whole_ ? parts_in : 1u)) is_middle = false;
		if (seen && whole_) {
			// The wall of it: where all have come into the body, or from within where they have gone out of it. (A middle's a hair before: the nearest is kept.
			// From within a place with an edge tells nothing of when: on this part of the way or on a later one)
			float when = inside ? (is_middle ? min(max(e0.metres.x + e0.metres.y, e1.metres.x + e1.metres.y), 0.9999 * gone_by) : gone_by) : max(e0.metres.x + both.x * e0.metres.y, e1.metres.x + both.x * e1.metres.y) + 0.25 * abs(ROW(15u).w) + abs(c.w) + abs(c1.w);
			if (inside ? is_middle || gone_by < 1e9 : both.x < both.y) {
				uint word = 0x7f800000u - floatBitsToUint(clamp(when, 0.0, 1e30)) & ~255u | (is_middle ? WALL_WHOSE(body_) : 0u);
				if (is_core) atomicMax(WALL_CORE(eye_, core_.w, WALL_ROUND_AT(s_ - 1.0)), word);
				else for (float l = ceil(of_strip.x - 1e-3); l + 1.0 <= of_strip.y + 1e-3; l++) atomicMax(WALL(s_ - 1.0, l), word);
			}
			if (by_quarters) {
				// (again from where it begins, whose two rays are still those before. Not of a ball: that has one edge, its program is shorter, and the headset was longer at the quarters than at all those pixels)
				step_ = 0.25;
				s_ -= 0.75;
				continue;
			}
		}
		before = all_;
		faces = face;
		parts_before = round_parts;
#ifdef ZONE_OF_CUBES
		if (!inside) sides = here;
#else
		next0 = first_;
		next1 = next_;
		on0 = first_on;
		on1 = on_;
#endif
		if (fract(s_) == 0.0) {
			step_ = 1.0;
			open_now = open_next;
		}
		s_ += step_;
	}
}
#elif defined(ZONE_WALLS)
// An invocation a stretch
void wall(float s_, vec2 sure, float when) {
	for (float j = ceil(max(sure.x, 0.0) - 1e-3); j + 1.0 <= min(sure.y, float(WALL_ACROSS)) + 1e-3; j++) atomicMax(WALL(s_, j), 0x7f800000u - floatBitsToUint(clamp(when, 0.0, 1e30)) & ~255u);
}
// The ray at a place of the strip's turn across the stretch, X: of the powers of t how the way goes next to the body (en, off the eye's direction, and w), where its piece begins and ends; its metres on, those by t,
// and by how much a ray between two such may be later; and how far within the body it has to be
struct Edge { vec3 g0, g1, g2; vec2 piece; vec3 metres; float size; };
Edge edge_get(float X, float part_, vec4 third) {
	Edge e;
	vec3 wound = winds ? vec3(lo.w, hi.w, wound2) : vec3(0.0);
	float nth = winds ? turn_ : 0.0, rises = wound.x + X * (wound.y + X * wound.z), on = nth * length(vec2(2.0 * GEO_PI * g_prof.x, rises));
	e.g0 = a.xyz + X * (b.xyz + X * c.xyz) + vec3(0.0, 0.0, nth * rises);
	e.g1 = a1.xyz + X * (b1.xyz + X * c1.xyz);
	e.g2 = vec3(1.0, other, 1.0) * (a2.xyz + X * b2.xyz);
	e.metres = vec3(a.w + X * (b.w + X * c.w) + on, max(a1.w + X * (b1.w + X * c1.w), 1e-6), 0.25 * (part_ * part_ * (abs(c.w) + abs(c1.w) + abs(nth * wound.z)) + abs(third.w)));
	e.piece = clamp((vec2(lo.x + X * (lo.y + X * lo.z) + bows.x, hi.x + X * (hi.y + X * hi.z) - bows.y) - on) / e.metres.y, -1.0, 1.0);
	// The rays of a place are between its four corners', each coordinate by two straight lines, but for a fourth of its bend by X and an eighth of the circle's round the eye's direction; and a fourth of the way's third power is
	// left out here (ZONE_WAYS). The hundredth is for the half floats that a pixel has. (Not for how far these numbers are off the light's own way: a pixel has the very same, and shows the body where they say)
	e.size = 0.99 * zone_size(body_) - 0.25 * (part_ * part_ * (length(c.xyz) + length(c1.xyz) + abs(nth * wound.z)) + length(third.xyz)) - 0.125 * PER_WALL * PER_WALL * (abs(q.side + e.g0.y) + abs(e.g1.y) + abs(e.g2.y));
	return e;
}
// From where to where on the way, by t, that ray in the plane so far round (sine, cosine) is in the body
vec2 edge_within(Edge e, vec2 at) {
	vec2 within = e.piece;
	if (e.size <= 0.0) return vec2(9.0, -9.0);
	vec4 o = vec4(e.g0.x, (q.side + e.g0.y) * at.y - q.side, (q.side + e.g0.y) * at.x, e.g0.z), o1 = vec4(e.g1.x, e.g1.y * at.yx, e.g1.z), o2 = vec4(e.g2.x, e.g2.y * at.yx, e.g2.z);
	if (!cube) {
		float s = clamp(-dot(o, o1) / dot(o1, o1), -1.5, 1.5);
		vec4 P = o + s * (o1 + s * o2), d = o1 + 2.0 * s * o2;
		float per = 1.0 / dot(d, d), size = e.size - length(o2) * e.size * e.size * per, B = dot(P, d) * per, D_ = B * B - (dot(P, P) - size * size) * per;
		if (size <= 0.0 || D_ <= 0.0) return vec2(9.0, -9.0);
		return vec2(max(within.x, s - B - sqrt(D_)), min(within.y, s - B + sqrt(D_)));
	}
	// Between two planes across each of its axes, c0 + t (c1 + t c2). Of t^2, from nought to one on a piece, that is a straight line but for half of c2
	vec4 c0 = o.x * en4 + o.y * t4 + o.z * u4 + o.w * w4, c1 = o1.x * en4 + o1.y * t4 + o1.z * u4 + o1.w * w4, c2 = o2.x * en4 + o2.y * t4 + o2.z * u4 + o2.w * w4;
	vec4 up_ = mix(vec4(1.0), vec4(-1.0), lessThan(c1, vec4(0.0))), per = 1.0 / max(abs(c1), vec4(1e-9)), mid = up_ * (c0 + 0.5 * c2) * per, room_ = (e.size - 0.5 * abs(c2)) * per, in4 = -mid - room_, out4 = room_ - mid;
	return any(lessThanEqual(room_, vec4(0.0))) ? vec2(9.0, -9.0) : vec2(max(within.x, max(max(in4.x, in4.y), max(in4.z, in4.w))), min(within.y, min(min(out4.x, out4.y), min(out4.z, out4.w))));
}
void main() {
	uint n = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	// (not of those that ZONE_PLACES has seen to)
	if (fovp.pic.w == CELLS || n >= min(zn.list[3], uint(fovp.room.z)) || (zn.at[2u * n].x >> 9 & 1u) == 0u && BY_PLACES(n) || !stretch_get(n)) return;
	float inner = 0.95 * zone_size(body_), quarter = 0.25 * float(WALL_ROUND);
	vec2 all_ = columns_of(vec2(-1.0, 1.0));
	float gone_by = 1e9;
	if (inside) {
		// An eye in the body: its rays are in it from there on, and see nothing past where they come out. That is once the straight line, less s^2 / 2R, is as long as the body is wide, R what bends the
		// space the most; where that is more, who knows. (By the way out, and not by where it comes in, as below: so none of those is asked where the eye is in it)
		float bent = g_prof2.w > 0.0 ? 1e9 : 1.0 / min(g_prof.y, g_prof2.z), room_ = 1.0 - 4.0 * bent * zone_reach(body_);
		if (room_ > 0.0) gone_by = (1.0 - sqrt(room_)) / bent;
		if (room_ > 0.0) for (int k = 0; k < int(WALL_ROUND) / 2 + 2; k++) wall(floor(round_at - quarter) + float(k), all_, (1.0 - sqrt(room_)) / bent);
	}
	// (A later turn of a body next to the eye hides nothing that the body does not; nor do the few stretches of the body itself that ZONE_PLACES has left, next to all those that it has not: and there are so few that the
	// headset waited for them alone)
	if ((code & (ZONE_LATER | ZONE_CORE)) != 0u || (code & ZONE_FIRST) != 0u && zone_by_eye(q, zone_size(body_), EYE_FROM(eye_, q.C), true, 1.0 / g_prof.x, zone_all_bend())) return;
	if (!inside && winds && (others || spins)) {
		// Where a turn goes along the throat by less than the body is long each ray meets it, whichever turn comes: that next to it is no more than half a turn off, if there is one before it and the
		// cylinder does not end there. (A ray that goes off from it came by it before the eye: turns counted from the stretch's nought alone had a wall there, and nothing was left in the picture)
		vec3 behind = (metres - vec3(ROW(4u).x, ROW(9u).x, ROW(14u).x)) / a_turn + (spins ? vec3(0.0) : come_by);
		float left_ = inner * inner - 0.2756 * widest * widest;
		if (left_ <= 0.0 || abs(q.C.w) + 0.5 * widest > g_prof.z || min(behind.x, min(behind.y, behind.z)) < 0.5) return;
		for (int k = 0; k < int(WALL_ROUND) / 2 + 2; k++) {
			float s_ = floor(round_at - quarter) + float(k);
			float off = max(abs(s_ - round_at), abs(s_ + 1.0 - round_at)) * PER_WALL;
			if (off >= 0.5 * GEO_PI) continue;
			vec2 at = geo_sincos(off);
			float from_plane = q.side * at.x, in_plane = length(vec2(q.along, q.side * at.y)) - g_prof.x, in_near = length(vec2(q.along, q.side)) - g_prof.x;
			if (from_plane * from_plane + max(in_plane * in_plane, in_near * in_near) < left_) wall(s_, all_, latest_);
		}
		return;
	}
	if (others || spins || ends_short || inside) return;
	float part_ = 1.0 / of_span.y, far = q.round_ / PER_WALL;
	LOOP for (uint i = 0u; i < strips; i++) {
		if (!strip_get(first_turn + float(i))) continue;
		vec2 of_strip = columns_of(vec2(max(x - hx, -1.0), min(x + hx, 1.0)));
		LOOP for (int j = 0; j < int(WALL_ACROSS); j++) {
			if (float(j) < of_strip.x - 1e-3 || float(j + 1) > of_strip.y + 1e-3) continue;
			Edge e0 = edge_get(clamp((float(j) - of_span.x) * part_, -1.0, 1.0), part_, ROW(15u)), e1 = edge_get(clamp((float(j + 1) - of_span.x) * part_, -1.0, 1.0), part_, ROW(15u));
			vec2 before = vec2(9.0, -9.0);
			LOOP for (int k = 0; k <= int(WALL_ROUND); k++) {
				float s_ = ceil(round_at - far) + float(k);
				if (s_ > round_at + far) break;
				vec2 at = geo_sincos(other * (s_ - round_at) * PER_WALL), one = edge_within(e0, at), two = edge_within(e1, at), all_ = vec2(max(one.x, two.x), min(one.y, two.y)), both = vec2(max(all_.x, before.x), min(all_.y, before.y));
				before = all_;
				if (k > 0 && both.x < both.y) atomicMax(WALL(s_ - 1.0, j), 0x7f800000u - floatBitsToUint(clamp(max(e0.metres.x + both.x * e0.metres.y, e1.metres.x + both.x * e1.metres.y) + e0.metres.z, 0.0, 1e30)) & ~255u);
			}
		}
	}
}
#elif defined(ZONE_CUT)
// An invocation a stretch. (By itself: with what it leaves to ZONE_CELLS in one program that was twice what the headset's cache of instructions holds)
void main() {
	uint n = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (gl_GlobalInvocationID.x + gl_GlobalInvocationID.y == 0u) atomicMax(most_stretches, zn.list[3]);
	if (n >= min(zn.list[3], uint(fovp.room.z))) return;
	bool alone = fovp.pic.w == CELLS, whole = stretch_get(n);
	core_ = zone_core_of(eye_, ZONE_BIN(code));
	is_core = (code & ZONE_CORE) != 0u;
	bool there = whole && (strip_get(first_turn) || alone || strips > 1u);
	// (its rows below are for the middles and the edges too: those have been told of by now, whatever is found here)
	float came = min(ROW(3u).x, min(ROW(8u).x, ROW(13u).x)), soonest_turned = winds ? min(ROW(3u).z, min(ROW(8u).z, ROW(13u).z)) : came;
	vec2 sc = geo_sincos(middle);
	float wide = q.round_, broad = 2.0 * half_ / FOV_PIXEL;
	vec2 xs = vec2(-1.0, 1.0);
	if (there && strips > 1u) broad *= min(2.0 * reach / turns * float(strips), 1.0) / float(strips);
	else if (there && !alone && !others && !spins) {
		// (of one turn it is known how far round it may be)
		xs = vec2(x - hx, x + hx);
		broad *= hx;
		wide = 0.0;
		vec3 off = by - first_turn * pitch;
		LOOP for (int m = 0; m < 9; m++) {
			float eighth = 0.25 * hx, x_ = xs.x + eighth * float(m), aside = off.x + x_ * (off.y + x_ * off.z), share_ = clamp(share.x + x_ * (share.y + x_ * share.z), -q.side, q.side);
			// (between the places asked it may be nearer)
			float near_ = reach + bow_ + 0.52 * eighth * (abs(off.y) + 2.0 * abs(off.z * x_)), right = aside - share_, d_ = right * right + (q.side - near_) * (q.side + near_);
			bool close_ = abs(aside) < near_;
			// in the plane at a right angle it is right off, in that of the centre aside
			if (close_ || d_ < 0.0) {
				float e = share_ * right, cs = close_ && d_ > 0.0 ? d_ / max(sqrt(e * e + (q.side - share_) * (q.side + share_) * d_) - e, GEO_TINY20) : 0.0;
				wide = max(wide, geo_acos(clamp(cs, 0.0, 1.0)));
			}
		}
		// (nor is it on this part of the way, if all are by it before or after: so it is of the later turns where the light goes along the throat)
		there = wide > 0.0 && t_ends.x < 1.1 && t_ends.y > -1.1;
		wide = min(wide + 0.01, q.round_);
	}
	uint count = 0u, power, low;
	if (whole) {
		// As many places as make cells about as long as wide, and no smaller than they are worth, nor so long that what their straight edges draw past a thin ring is more than another cell costs; by powers of two, for two next to each other to be made one. (They are of 4096 steps round, for two cells next to
		// each other to have the very same: zone_cell_ends)
		float long_ = 2.0 * wide * sc.x / FOV_PIXEL;
		// (A later turn of a body next to the eye is a ring about the same all round, as all ways round the throat come back to there: finer places find nothing to leave out)
		power = uint(clamp(ceil(max((code & ZONE_LATER) != 0u ? 0.0 : 0.5 * log2(max(long_ * max(broad, 1.0) / ZONE_CELL_PX, 1.0)), log2(max(long_ * sc.x * abs(sc.y) * wide * wide / FOV_PIXEL / (2.7 * ZONE_CELL_PX), 1.0)) / 3.0)), ceil(log2(max(2.5 * wide, 1.0))), float(MOST_POWER)));
		low = uint(clamp(floor(2048.0 * (1.0 - wide / q.round_)), 0.0, 2016.0));
		// (all its places may be the middles' and the edges': ZONE_WALLS)
		count = !there || !spins && !alone && BY_PLACES(n) ? 0u : strips << power;
		ivec2 to = ivec2(ZONE_WAY * int(n % uint(ZONE_ROW)), n / uint(ZONE_ROW)), half_to = ivec2(ZONE_WAY_HALF * int(n % uint(ZONE_ROW)), n / uint(ZONE_ROW));
		// about where the ways that meet the body enter it (zone_meets), whichever turn it is
		vec3 from = a.xyz;
		if (lo.w != 0.0) from.z -= lo.w * floor(from.z / lo.w + 0.5);
		float enters = clamp(-(dot(from, a1.xyz) + 0.6 * q.reach * length(a1.xyz)) / dot(a1.xyz, a1.xyz), -0.7, 0.7);
		// (but of a way that is told from the eye on, from the eye: whether that is in the ball is told by where the way came into it, by its second power from here, and an eye a hair under the surface was in it by no more than that is off)
		if (a.w == 0.0) enters = 0.0;
		// zone_here's piece
		float on_side = ROW(8u).z;
		uint k = code >> 4 & 7u;
		vec3 piece = k == 2u ? vec3(0.0) : vec3(sign(on_side), (k & 1u) != 0u ? 1.0 : -1.0, k == 0u || k == 1u && abs(on_side) > 1.5 ? -1.0 : (k == 4u && abs(on_side) < 1.5 || k == 3u && abs(on_side) > 1.5 ? 1.0 : 0.0));
		vec4 spin = vec4(0.0, lo.w, hi.w, wound2);
		vec3 part = uintBitsToFloat(zn.at[2u * n].yzw);
		if (spins) {
			// One over how far it has turned is about straight across a span: that goes as one over how far off the ray is from the one that winds for ever
			vec3 over = 1.0 / uintBitsToFloat(zn.at[2u * n + 1u].xyz);
			spin = vec4(over.y, 0.5 * (over.z - over.x), 0.5 * (over.x + over.z) - over.y, part.z + part.x);
		}
		imageStore(ways_img, to, a);
		imageStore(ways_img, to + ivec2(1, 0), b);
		imageStore(ways_img, to + ivec2(2, 0), c);
		// How far round the throat it has gone when it comes to the body, for zone_floor: from which turn on that may be all the way, how many more until it surely is (3: not to be told), if on the first of
		// them it is for the points to one side of the eye's direction and is not for those to the other; and if the light goes straight from the eye to there
		float turned = max(ROW(3u).y, max(ROW(8u).y, ROW(13u).y)), two_pi = 2.0 * GEO_PI, whole_ = clamp(ceil(1.0 - (turned + 0.01) / two_pi), -float(WHOLE_MOST), float(WHOLE_MOST));
		float least_ = came >= two_pi ? two_pi : soonest_turned + two_pi * whole_;
		uint round_bits = uint(whole_ + float(WHOLE_MOST)) << 4u | uint(clamp(ceil(1.0 - least_ / two_pi), 0.0, 3.0)) << 2u | (least_ > GEO_PI && turned + two_pi * whole_ < 3.0 * GEO_PI ? 2u : 0u) | (turned > -0.5 * ZONE_STRAIGHT ? 0u : 1u);
		imageStore(ways_img, to + ivec2(3, 0), vec4(middle, half_, float(body_ + 16u * eye_ + (other < 0.0 ? 32u : 0u) + 64u * round_bits), first_turn));
		// (and how many pieces of the way on from the eye's own, for the depth: zone_bodies.gdshaderinc. Twice that, and one for every other part of a piece: where two parts meet both have a pixel, and on a
		// cube's edge each its own face. Which of them was drawn last changed from frame to frame, with the order that the GPU listed them in)
		uint own = uint(rays[ZONE_RAY * (3u * (uint(ZONE_BINS) * eye_ + ZONE_BIN(code)) + 1u) + 2u].w) & 7u;
		imageStore(ways_img, to + ivec2(4, 0), vec4(xs, q.round_, float(2u * (k - min(own, k)) + (spins ? 0u : zn.at[2u * n + 1u].w & 1u))));
		imageStore(ways_img, to + ivec2(5, 0), spin);
		vec4 a3 = spins ? vec4(0.0) : ROW(15u);
		a3 = vec4(vec3(1.0, other, 1.0) * a3.xyz, 0.0);
		imageStore(ways_img, to + ivec2(6, 0), a1 - 0.75 * a3);
		imageStore(halves_img, half_to, b1);
		imageStore(halves_img, half_to + ivec2(1, 0), c1);
		imageStore(halves_img, half_to + ivec2(2, 0), vec4(vec3(1.0, other, 1.0) * a2.xyz, spins ? 1.0 / part.y : a3.z));
		imageStore(halves_img, half_to + ivec2(3, 0), vec4(vec3(1.0, other, 1.0) * b2.xyz, enters));
		imageStore(halves_img, half_to + ivec2(4, 0), vec4(lo.xyz, a3.x));
		imageStore(halves_img, half_to + ivec2(5, 0), vec4(piece, a3.y));
	}
	// Of those only what no wall hides is asked about: in no more than ZONE_RUNS runs, as what is next to the eye hides the middle of a ring round it. (Of more than one turn that is not asked here: to go
	// through them all takes the headset longer than ZONE_CELLS)
	uint many = 1u << power, blocks = count == many && !alone ? min(many, 16u) : 1u, each = count / blocks, run = 1u, from = 0u, to_ = 0u;
	vec2 a_ = columns_of(strips > 1u ? vec2(-1.0, 1.0) : xs);
	LOOP for (uint i = 0u; i < blocks && count > 0u; i++) {
		bool seen = alone;
		vec2 r_ = round_at + other * q.round_ / PER_WALL * (vec2(low + ((4096u - 2u * low) * uvec2(i, i + 1u) + blocks / 2u) / blocks) / 2048.0 - 1.0);
		if (other < 0.0) r_ = r_.yx;
		for (float r = floor(r_.x + 1e-3); r < r_.y - 1e-3 && !seen; r++) for (float j = floor(a_.x + 1e-3); j < a_.y - 1e-3; j++) seen = seen || !(WALL_WHEN(WALL_HIDES(r, j)) < soonest);
		if (!seen) continue;
		if (to_ > 0u && i * each > to_ && run < uint(ZONE_RUNS)) {
			LIST_ADD(cut_list, ZONE_GROUP, at);
			cut_at[at] = uvec4(n, to_ - from, power | low << 8u, from);
			run++;
			from = i * each;
		}
		if (to_ == 0u) from = i * each;
		to_ = (i + 1u) * each;
	}
	if (to_ > from) {
		LIST_ADD(cut_list, ZONE_GROUP, at);
		cut_at[at] = uvec4(n, to_ - from, power | low << 8u, from);
	}
}
#else
// A workgroup takes ZONE_GROUP stretches of ZONE_CUT's, and goes through all their places together, 64 at a time: a stretch has from one to some thousand, and by themselves all waited for the one with the
// most. (With 64 of them it was the group that did: next to a cube in the hand each has 64 places, and the headset waited for the last rounds of a few groups with little else to do)
const uint NO_CELL = ~0u;
shared uint listed_of[ZONE_GROUP], begins_at[ZONE_GROUP], places_of[ZONE_GROUP], first_of[ZONE_GROUP], grid[ZONE_GROUP];         // of each stretch: its first place among them all, how many it has, and what its places are: how many round, the power of two | where the first begins, of 4096 steps, << 8
shared uint own[64];            // the cell that begins at a place: between which rays, of 4095 steps, from | to << 12; how many places it is, the power of two, << 24
shared float drawn[64];         // and how many steps of the places that are in it the body may be in
shared uint said[8];            // which places have one, of each list: two words
shared uint all_places, cells_at[4], cells_fit[4];
void main() {
	uint lane = gl_LocalInvocationIndex, group_at = ZONE_GROUP * LIST_GROUP, listed_ = min(cut_list[3], uint(ZONE_RUNS) * uint(fovp.room.z));
	bool alone = fovp.pic.w == CELLS;
	if (group_at >= listed_) return;
	if (lane == 0u) {
		// (each begins at as many places as it has, to a power of two, or a turn of it, or so many times more: then two that may be one cell are always in one round)
		uint at = 0u;
		LOOP for (uint m = 0u; m < ZONE_GROUP; m++) {
			uvec4 of = group_at + m < listed_ ? cut_at[group_at + m] : uvec4(0u);
			// (no more than ZONE_CUT lists: what is asked here goes by that, and a GPU may have got it wrong)
			if (of.x >= uint(fovp.room.z) || of.y > MOST_STRIPS << MOST_POWER) of = uvec4(0u);
			uint each = min(1u << (of.z & 255u), 1u << uint(findMSB(max(2u * of.y, 2u) - 1u))) - 1u;
			at = at + each & ~each;
			begins_at[m] = at;
			places_of[m] = of.y;
			first_of[m] = of.w;
			grid[m] = of.z;
			listed_of[m] = of.x;
			at += of.y;
		}
		all_places = at;
	}
	barrier();
	LOOP for (uint from = 0u; from < all_places; from += 64u) {
		// (which stretch's: the last that begins no later)
		uint item = from + lane, of = 0u, place, mine = NO_CELL;
		for (uint half_way = ZONE_GROUP / 2u; half_way > 0u; half_way >>= 1u) if (begins_at[of + half_way] <= item) of += half_way;
		uint n = listed_of[of], power = grid[of] & 255u, low = grid[of] >> 8u, many = 1u << power, nth = first_of[of] + item - begins_at[of] >> power;
		bool there = item - begins_at[of] < places_of[of] && stretch_get(n) && (strip_get(first_turn + float(nth)) || alone);
		core_ = zone_core_of(eye_, ZONE_BIN(code));
		is_core = (code & ZONE_CORE) != 0u;
		float size = 1.01 * zone_size(body_), true_ = 0.0, came = min(ROW(3u).x, min(ROW(8u).x, ROW(13u).x)), soonest_turned = winds ? min(ROW(3u).z, min(ROW(8u).z, ROW(13u).z)) : came;
		vec2 sc = geo_sincos(middle);
		uint steps = 4096u - 2u * low;
		#define PLACE(m) (low + (steps * (m) + many / 2u) / many)
		// what a step of the one and a place of the other are in pixels, and how much more than its ring a cell of one place draws, its edges round being straight
		float wide = q.round_ * float(steps) / 4096.0, place_px = 2.0 * wide * sc.x / FOV_PIXEL / float(many), area = 2.0 * half_ / 4095.0 / FOV_PIXEL * place_px, chord = 0.5 * place_px * sc.x * abs(sc.y) * wide * wide / float(many * many) / FOV_PIXEL;
		bool first_ = (code & ZONE_FIRST) != 0u, known = !alone && !others && !spins && (!inside || first_);
		place = first_of[of] + item - begins_at[of] & many - 1u;
		if (there && alone) {
			mine = 4095u << 12u;
			true_ = 4095.0;
		} else if (there && t_ends.x < 1.1 && t_ends.y > -1.1) {
			float free = winds && (others || spins) ? (reach + abs(by.y) + abs(by.z) + 0.5 * widest) * (abs(lo.w) + abs(hi.w) + abs(wound2)) / max(turns, GEO_TINY20) : 0.0;
			bool over_floor = g_lift + EYE(4, eye_).x * en.z > 0.0;
			float h = q.round_ * float(PLACE(place + 1u) - PLACE(place)) / 4096.0, angle = q.round_ * (float(PLACE(place + 1u) + PLACE(place)) / 4096.0 - 1.0);
			place_get(angle, h);
			// Whether the body may be entered here: about the way of the middle ray, at the place next to the centre, what the others are off that way is between two edges to each side, and a cube three. Seen along
			// the way these are two shapes without hollows, and those that do not meet lie to two sides of a line along an edge of one of them
			vec3 start = p0 + t_ends.x * (p1 + t_ends.x * p2), end = p0 + t_ends.y * (p1 + t_ends.y * p2), start_x = x0 + t_ends.x * x1, end_x = x0 + t_ends.y * x1;
			float sag = 0.25 * (t_ends.y - t_ends.x) * (t_ends.y - t_ends.x) * length(p2), over = 1.7320508 * size * sqrt(per);
			// the edges of what the rays are off, and how much more that may be to the cube's ends: the ways part there, and bend
			vec3 over_x = across.x * to_en + across.y * T + across.z * to_w;
			vec3 g[7];
			g[0] = h * wider * F;
			g[1] = over * (x1.x * to_en + x1.y * T + x1.z * to_w);
			// (and as they are turned about the eye's direction so is how they go)
			float turned_ = over * (abs(p1.y + 2.0 * s * p2.y) + abs(x1.y));
			g[2] = h * turned_ * F;
			g[3] = over * over * along2;
			g[4] = 0.5 * h * h * (wider + turned_) * T;
			g[5] = free * to_w;
			// (a line across the way that is made of numbers with no digits left goes along it too, and there the way itself is long: of a span a ten thousandth of a radian wide such a one hid the cube)
			g[6] = over * d;
			vec3 lines[5];
			lines[0] = cube ? vec3(0.0, d.z, -d.y) : P - dot(P, d) * per * d;
			lines[1] = vec3(-d.z, 0.0, d.x);
			lines[2] = vec3(d.y, -d.x, 0.0);
			lines[3] = cross(d, over_x);
			lines[4] = cross(d, g[0]);
			// (what they are off across the span goes as x does, so each line says between which rays it is not past it)
			vec2 part_x = vec2(-1.0, 1.0);
			for (int j = 0; j < 5; j++) {
				float r = size * (cube ? abs(lines[j].x) + abs(lines[j].y) + abs(lines[j].z) : length(lines[j])) + bow * length(lines[j]), goes = dot(over_x, lines[j]), mid = dot(P, lines[j]);
				for (int l = 0; l < 7; l++) r += abs(dot(g[l], lines[j]));
				goes = abs(goes) < 1e-9 * r ? 1e-9 * r : goes;
				part_x = vec2(max(part_x.x, -mid / goes - r / abs(goes)), min(part_x.y, -mid / goes + r / abs(goes)));
			}
			bool apart = part_x.x > part_x.y;
			// A ray keeps to its plane through the eye's direction: so what is all to one side of the cell's two outer planes is not in it, however near. That is of the half of the plane that its way is on, across: 1 as the cell has it, and -1 the other.
			// Till it has gone half round that is the first, but of a body to the eye's direction's other side the cell has the plane turned over (other). From there on it goes by that direction, and a whole turn on by the eye, each time over to the
			// plane's other half: then by where it is, if all of it is on one. (A cube by the eye was open at its back, a turn on, and lost a strip of a pixel or two along its edge at once)
			// (on the cylinder how far round is told less the whole turns)
			vec2 from_ = geo_sincos(angle - h), to_ = geo_sincos(angle + h), across_ = q.side + vec2(min(start.y - abs(start_x.y), end.y - abs(end_x.y)) - bow - sag, max(start.y + abs(start_x.y), end.y + abs(end_x.y)) + bow + sag);
			float half_plane = (!winds || first_ || known && first_turn + float(nth) < 0.5) && max(ROW(3u).y, max(ROW(8u).y, ROW(13u).y)) < GEO_PI ? other : (across_.x > 0.0 ? 1.0 : (across_.y < 0.0 ? -1.0 : 0.0));
			apart = apart || half_plane != 0.0 && (half_plane * q.side * to_.x < -size * (cube ? dot(abs(to_.y * u4 - to_.x * t4), vec4(1.0)) : 1.0) || half_plane * q.side * from_.x > size * (cube ? dot(abs(from_.y * u4 - from_.x * t4), vec4(1.0)) : 1.0));
			// Or that the floor has stopped before: turned by psi and r from the throat's middle, a ray in the plane of the cell is lift + r (en.z cos(psi) + up sin(psi)) high, and r is
			// not less than the throat's radius. So past the turn where that is the lowest it has been under the floor, if it is there and the eye is over it. (Next to the ray that
			// winds for ever a texel of the floor is as much of what winds less, and would not hide them)
			vec2 at = geo_sincos(angle);
			float up = other * (at.y * t.z + at.x * u.z), least = length(vec2(en.z, max(abs(up) - h, 0.0))), lowest = geo_atan2(-up, -en.z);
			apart = apart || over_floor && least * g_prof2.z > g_lift && (known ? max(came, soonest_turned + 2.0 * GEO_PI * (first_turn + float(nth))) : came) > (lowest < 0.0 ? lowest + 2.0 * GEO_PI : lowest) + h / max(least, 1e-3);
			// And of the parts of a way each has only what is entered in it: not what its rays are in as it starts, nor what they are all to one side of as long as it lasts. That is by all four axes of
			// R^4, as past a sharp bend a way goes along the fourth: where the middle ray is at the two ends, and how far off that the others are. (From within the body it is the way out)
			bool out_of = known && !inside;
			vec4 T4 = at.y * t4 + at.x * u4, turned = h * abs(at.y * u4 - at.x * t4) + 0.5 * h * h * abs(T4);
			float off0 = q.side + start.y, off1 = q.side + end.y;
			vec4 A = start.x * en4 + off0 * T4 - q.side * t4 + start.z * w4, B = end.x * en4 + off1 * T4 - q.side * t4 + end.z * w4;
			vec4 A_by = abs(start_x.x * en4 + start_x.y * T4 + start_x.z * w4) + (abs(off0) + abs(start_x.y)) * turned + bow;
			vec4 B_by = abs(end_x.x * en4 + end_x.y * T4 + end_x.z * w4) + (abs(off1) + abs(end_x.y)) * turned + bow, most = max(A_by, B_by) + sag + free * abs(w4);
			if (cube) apart = apart || (out_of && all(lessThan(abs(A) + A_by, vec4(0.98 * size)))) || any(greaterThan(max(min(A, B), -max(A, B)) - most, vec4(size)));
			else {
				vec4 go = B - A;
				apart = apart || (out_of && length(A) + length(A_by) < 0.98 * size) || length(A + clamp(-dot(A, go) / max(dot(go, go), 1e-12), 0.0, 1.0) * go) > size + length(most);
			}
			// Nor what is behind a wall: from either side on, as far as all of it is
			if (!apart) {
				float first = known ? metre0.x + round_ + t_ends.x * metre1.x - metre0.y - 1.1 * metre1.y - 0.1 : soonest;
				float last_ = metre0.x + round_ + metre0.y + 1.6 * (metre1.x + metre1.y);
				vec2 r_ = round_at + other * (angle + vec2(-h, h)) / PER_WALL, a_ = columns_of(x + hx * part_x), open_ = vec2(1e9, -1e9);
				if (other < 0.0) r_ = r_.yx;
				LOOP for (int i = 0; i < int(WALL_ACROSS); i++) {
					float j = float(i);
					bool hidden = true;
					if (j + 1.0 <= a_.x || j >= a_.y) continue;
					for (int k = 0; k < int(WALL_ROUND) && hidden && floor(r_.x) + float(k) < r_.y; k++) {
						uint word = WALL_HIDES(floor(r_.x) + float(k), j);
						hidden = WALL_WHEN(word) < first || (word & 255u) == WALL_WHOSE(body_) && WALL_WHEN(word) < last_;
					}
					if (!hidden) open_ = vec2(min(open_.x, j), max(open_.y, j + 1.0));
				}
				apart = open_.x > open_.y;
				part_x = clamp(part_x, ((open_.x - of_span.x) / of_span.y - x) / hx, ((open_.y - of_span.x) / of_span.y - x) / hx);
			}
			if (!apart) {
				part_x = clamp(4095.0 * (0.5 + 0.5 * (x + hx * part_x)), 0.0, 4095.0);
				part_x = vec2(floor(part_x.x), ceil(part_x.y));
				mine = uint(part_x.x) | uint(part_x.y) << 12u;
				true_ = part_x.y - part_x.x;
			}
		}
		own[lane] = mine;
		drawn[lane] = true_;
		said[lane & 7u] = 0u;
		barrier();
		// Two of one turn and one run next to each other are one if what that draws in vain is less than what the cells it saves cost. (And none is longer than 0.8 radians: past that a straight edge is far off the ring)
		LOOP for (uint level = 0u; level < 6u; level++) {
			uint half_way = 1u << level;
			if ((lane & 2u * half_way - 1u) == 0u && level < power && item - begins_at[of] + 2u * half_way <= places_of[of] && 4.0 * wide * float(half_way) < 0.8 * float(many)) {
				uint one = own[lane], two = own[lane + half_way];
				if (one != NO_CELL && two != NO_CELL && one >> 24u == level && two >> 24u == level) {
					uint least = min(one & 4095u, two & 4095u), most = max(one >> 12u & 4095u, two >> 12u & 4095u);
					float places = float(2u * half_way), sum = drawn[lane] + drawn[lane + half_way];
					if ((float(most - least) * places - sum) * area + (places * places * places - places) * chord < ZONE_CELL_PX * (places - 1.0)) {
						own[lane] = least | most << 12u | level + 1u << 24u;
						drawn[lane] = sum;
						own[lane + half_way] = NO_CELL;
					}
				}
			}
			barrier();
		}
		mine = own[lane];
		uint kind = (cube ? 1u : 0u) + (known ? 0u : 2u), word = 2u * kind + (lane >> 5u);
		if (mine != NO_CELL) atomicOr(said[word], 1u << (lane & 31u));
		barrier();
		if (lane < 4u) {
			// (one for each list)
			const uint per_ = uint(ZONE_QUADS), room = uint(CELL_ROOM) / 2u;
			uint count = uint(bitCount(said[2u * lane]) + bitCount(said[2u * lane + 1u]));
			cells_fit[lane] = 0u;
			if (count > 0u) {
				uint taken = atomicAdd(cells[lane >> 1u], count), fit = min(count, room - min(taken, room)), first = atomicAdd(listed[lane], fit), more_ = (first + fit + per_ - 1u) / per_ - (first + per_ - 1u) / per_;
				atomicMax(most_cells, taken + count);
				if (lane == 0u) atomicAdd(balls_cmd[1], more_);
				else if (lane == 1u) atomicAdd(cubes_cmd[1], more_);
				else if (lane == 2u) atomicAdd(balls_turns_cmd[1], more_);
				else atomicAdd(cubes_turns_cmd[1], more_);
				cells_at[lane] = (lane >> 1u) * room + ((lane & 1u) == 1u ? room - 1u - first : first);
				cells_fit[lane] = fit;
			}
		}
		barrier();
		if (mine != NO_CELL) {
			uint before = uint(bitCount(said[word] & (1u << (lane & 31u)) - 1u)) + (lane > 31u ? uint(bitCount(said[2u * kind])) : 0u), at = cube ? cells_at[kind] - before : cells_at[kind] + before;
			if (before < cells_fit[kind]) imageStore(cells_img, ivec2(at % uint(CELL_ROW), at / uint(CELL_ROW)), vec4(float(n + (known ? uint(WAY_ROOM) * (nth + 1u) : 0u)),
					float(PLACE(place)) + 4096.0 * float(PLACE(place + (1u << (mine >> 24u))) - 1u), fovp.room.w, float(mine & 4095u) + 4096.0 * float(mine >> 12u & 4095u)));
		}
		barrier();
	}
}
#endif
#endif
