// The bodies in the curved zone, before they are drawn: more of foveation.gdshaderinc's passes, which takes this in after its
// own buffers. docs/geometry.md, «Предметы в кривой зоне».
//
// All the rays of an eye at the same angle chi off its radial direction go one way, each in its own plane round that direction.
// So the throat's shape comes in by the ways of a few hundred rays, whatever is in it. chi is cut into spans
// (zone_spans.gdshaderinc), and once a frame
//   ZONE_RAYS works out three rays of each span, at its ends and between,
//   ZONE_NEAR lists where they come near a body: a stretch for each piece of the way and each time the way comes round by it, and which rays of
//     the span do,
//   ZONE_WAYS takes three ways of each stretch next to the body, each a parabola, by whose powers any of its rays goes there,
//   ZONE_CELLS cuts what the stretch may show of the body into cells: pieces of a ring of the picture round the eye's direction.
// zone_bodies.gdshaderinc draws those. A pixel finds its own ray's way by the body, and a short closed calculation where that enters the body
// (zone_cell.gdshaderinc).
//
// What the headset's GPU takes its time for, measured on it: past some three thousand instructions a core fetches a program over
// and over, and it takes twice as long; and a vector read, from a buffer, a texture or a workgroup's memory alike, costs a ray as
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
// ZONE_WAYS' rows, ZONE_WAYS_ROWS a stretch, the last the middle ray's third power of t, and before it five for each ray: the powers of the place t next to the body, -1..1, of the point (along the
// eye's direction, across it, w) and the metres on; then the metres its piece starts and ends at, how far off the body it passes, and
// on the cylinder how far along that it goes each turn, else 0. (The metres have no power 2: there is how much further that is off for a metre the centre is further off the
// eye's direction. And in the fourth row how far it has turned at the least when it comes to the body, in y at the most, and in w by how much the piece ends short of the body, or on the cylinder, which has no end
// there, the share of a step along it that the way is further off by)
layout(set = 0, binding = 18, std430) buffer ZoneWays { vec4 ways[]; };
#ifdef ZONE_CELLS
// What zone_bodies.gdshaderinc reads of a stretch, ZONE_WAY texels, ZONE_ROW stretches a row: the powers 0, 1 and 2 of the ray's place across its span, x = -1..1,
// of where the way is next to the body (t = 0): from the body's centre along the eye's direction, to the body's side of that and along w, and how many
// metres on; (the span's middle and half its width, the slot + 16 the eye + 32 if the body is on the other side of the eye's direction, how many places round there are for cells);
// (between which x the body may be, how far round there, how far a ray has turned at the most when it comes to the body, a turn on the cylinder more for each); of a stretch that spins the powers of x of one over how far a ray has turned, and how far for the middle of its part; of any other nought, and the powers of x of how far the way goes along the cylinder each turn (in full: a turn is up to some hundred metres, and many come)
// and how the way goes there, by t: that is the power 1 of t, with 0 of x
layout(set = 0, binding = 13, rgba32f) uniform restrict writeonly image2D ways_img;
// and in half floats, ZONE_WAY_HALF texels: of the powers of t, 1 with 1 and 2 of x, 2 with 0 and 1, by the last about where on the way it enters the body; the powers of x of where the piece starts less the metres on, and zone_here's piece; and in w of these
// two and of the power 2 with 0 the power 3 of t. That one of a stretch that spins, which goes without: one over half its part of the turn
layout(set = 0, binding = 14, rgba16f) uniform restrict writeonly image2D halves_img;
// The cells, CELL_ROW a row: the stretch, from which of its places round the eye's direction on, the frame's stamp, and over how many of those. And the draw command of the mesh that has ZONE_QUADS of them an instance
layout(set = 0, binding = 15, rgba32f) uniform restrict writeonly image2D cells_img;
layout(set = 0, binding = 16, std430) buffer ZoneBalls { uint balls_cmd[]; };
layout(set = 0, binding = 19, std430) buffer ZoneCubes { uint cubes_cmd[]; };
// (how many in all, those that had no room too; and in each list: one goes from the start of cells_img, the other from its end back)
// And of both the most there were in a frame, stretches and cells, since the game began (Foveation._room_told)
layout(set = 0, binding = 17, std430) buffer ZoneCount { uint cells, listed[2], most_stretches, most_cells; };
#endif

#include_zone

// eye v's ray through pixel p, a tangent vector at the eye
vec4 zone_ray(uint v, vec2 p) {
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	return d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
}

// (a loop unrolled may leave a program no room in the GPU's cache)
#ifdef GL_EXT_control_flow_attributes
#define NEAR_LOOP [[dont_unroll]]
#else
#define NEAR_LOOP
#endif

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
	z.g = GeoLeg(a.x, a.y, a.z, 0.5 - a.z, b.xy, b.z, b.w);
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
const uint ZONE_BY_TURN = 1u << 19, ZONE_BY_LEVEL = 1u << 20;
const float ZONE_MANY = 1024.0;          // no span lists more at once of anything: what a loop there goes by is a turn or a length, and one that is not finite would keep the GPU at it for ever. (The most there is
                                         // is some hundreds of parts, along a fillet of 3 cm by which a ray winds; in the game's own throats 52. ref/test_bodies.py sees that none comes near)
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
	q.side = length(q.C.xyz - q.along * en);
	// (the two sides next to each other, a hair over)
	q.round_ = q.side <= q.reach ? 0.5 * GEO_PI + 0.003 : geo_asin(q.reach / q.side);
	q.slack = q.side <= q.reach ? q.side : q.side - sqrt((q.side - q.reach) * (q.side + q.reach));
	q.slack_round = geo_atan2(q.side - q.slack, q.along) - geo_atan2(q.side, q.along);
	return q;
}
// where the eye is from a point
#define EYE_FROM(v, P) (vec4(EYE(4, v).x * EYE(0, v).yzw, geo_eye_w(EYE(0, v).x, EYE(4, v).y)) - (P))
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
// of some that go by the zone went into it, and all three were taken for ones that do: a cube seen past the throat had a gap of a span)
vec2 zone_hair(vec2 span) { return vec2(0.0, 1.0) + vec2(1.0, -1.0) * clamp(2e-6 / max(span.y - span.x, 1e-9), 2e-4, 0.25); }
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
	vec2 hair = zone_hair(span);
	ZonePath z = zone_launch(v, mix(span.x, span.y, clamp(0.5 * float(j), hair.x, hair.y)), span);
	uint at = ZONE_RAY * (3u * (ZONE_BINS * v + bin) + j);
	rays[at] = vec4(z.g.b, z.g.sigma, z.g.ul, z.eye.y);
	rays[at + 1u] = vec4(z.g.f0, z.g.Dw, z.g.xL);
	rays[at + 2u] = vec4(z.dir, z.to1, float(z.first) + (z.passes ? 8.0 : 0.0));
	rays[at + 3u] = vec4(z.side, z.away, z.l2, z.dl2);
	rays[at + 4u] = vec4(z.m2, z.cyl, 0.0);
	rays[at + 5u] = vec4(z.at2, z.at4);
}

#elif defined(ZONE_NEAR)
// An invocation a span, for body y and, of each eye, the first straight piece of the way and then pieces 1 to 4: z
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void zone_list(uint code, vec3 a, vec3 b, uint parts) {
	NEAR_LOOP for (uint m = 0u; m < parts; m++) {
		LIST_ADD(zn.list, ZONE_GROUP, n);
		if (n >= uint(fovp.room.z)) return;
		zn.at[2u * n] = uvec4(code, floatBitsToUint(a));
		zn.at[2u * n + 1u] = uvec4(floatBitsToUint(b), m | parts << 16u);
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
	vec3 t = q.side > 1e-6 * q.reach ? (q.C.xyz - q.along * e.yzw) / q.side : vec3(0.0);
	bvec2 shown = bvec2(zone_shown(v, t, q.round_, span.x, span.y), zone_shown(v, -t, q.round_, span.x, span.y));
	if (!shown.x && !shown.y) return;
	if (k == 0) {
		// straight from the eye: how far off the body its rays pass, and off its place on the other side of the eye's direction; and how far on at the most
		vec3 off = vec3(0.0), off_other = vec3(0.0);
		vec2 on = vec2(-1e9);
		float sheet = 1e9;
		int first = 4;
		NEAR_LOOP for (uint j = 0u; j < 3u; j++) {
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
		if (shown.x && by.x < r && by.y > -r && on.x > -r) zone_list(zone_stretch_code(i, first, v, bin, false, false), vec3(-1.0, 1.0, 0.0), vec3(0.0), 1u);
		if (shown.y && by_other.x < r && by_other.y > -r && on.y > -r) zone_list(zone_stretch_code(i, first, v, bin, true, false), vec3(-1.0, 1.0, 0.0), vec3(0.0), 1u);
		return;
	}
	float c = length(q.C.xyz), theta = geo_atan2(q.side, q.along);
	// how far the body reaches round the centre, where the throat is narrowest
	float wide = 2.0 * geo_asin(min(0.5 * q.reach / sqrt(max(g_prof2.z * c, GEO_TINY20)), 1.0));
	// between what turns each of the three rays is in reach by the profile, and how many of the six ends are past it to one side
	vec3 from = vec3(0.0), to = vec3(0.0);
	float past = 0.0, tilt = 0.0, along = 0.0, bends = 0.0, goes_on = 0.0;
	vec3 winding = vec3(0.0), at_l = vec3(0.0);
	NEAR_LOOP for (uint j = 0u; j < 3u; j++) {
		ZonePath z = zone_ray_get(v, bin, j);
		vec2 st = z.first == 4 || k < z.first ? vec2(1.0, 0.0) : zone_stretch(z, k, c, q.C.w, q.reach);
		if (st.x > st.y) return;
		vec3 a = zone_turn_at(z, k, st.x), b = zone_turn_at(z, k, st.y);
		goes_on = max(goes_on, abs(a.z - b.z));
		vec3 ray = vec3(j == 0u, j == 1u, j == 2u);
		from += ray * min(a.x, b.x);
		to += ray * max(a.x, b.x);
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
	float turns = max(abs(from.z - from.x), abs(to.z - to.x)), near = wide + 0.1, reach = near + 0.01 * min(turns, 30.0);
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
	NEAR_LOOP for (int s = 0; s < 2; s++) {
		if (!(s == 0 ? shown.x : shown.y)) continue;
		bool other = s == 1;
		// (in the planes to its sides the body's angle is another: between these two of that)
		float body_at = other ? each - theta : theta, aside = other ? -q.slack_round : q.slack_round, less = min(aside, 0.0) - reach, over = max(aside, 0.0) + reach;
		float turn = body_at + each * ceil((ends.x - over - body_at) / each);
		if (!(turn + less <= ends.y)) continue;
		if (through) {
			// (by how far round a part's rays go: a parabola is 0.064 of the radius off by the cube of half that, and an eighth of a pixel may be, far on. No more than so many of what there is room for)
			float apart = 2.0 * clamp(exp2(log2(2.0 * FOV_PIXEL * min(from.x, min(from.y, from.z)) * g_prof2.z / (c + q.reach) + 1e-6) / 3.0), 0.12, 0.6), parts = clamp(ceil(turns / apart), 1.0, 64.0);
			NEAR_LOOP for (float m = 0.0; m < parts; m++) zone_list(zone_stretch_code(i, k, v, bin, other, false) | ZONE_THROUGH, vec3(2.0 * m / parts - 1.0, 2.0 * (m + 1.0) / parts - 1.0, 0.0), vec3(0.0), bent);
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
			NEAR_LOOP for (float m = 0.0; m < parts; m++) {
				// The turn that is next to where the middle one of the part's rays comes within reach; and whether all its rays are the nearest to the body on that
				float turn2 = body_at + each * floor((zone_through(from, 2.0 * (m + 0.5) / parts - 1.0) - body_at) / each + 0.5);
				vec2 xs = 2.0 * vec2(m, m + 1.0) / parts - 1.0;
				bool only = true;
				float round_by = zone_through(winding, 0.5 * (xs.x + xs.y)) * g_prof.x, turns_by = 0.5 * abs(zone_through(at_l, xs.y) - zone_through(at_l, xs.x));
				NEAR_LOOP for (int c = 0; c < 3; c++) {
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
				zone_list(zone_stretch_code(i, k, v, bin, other, false) | by_, vec3(xs, turn2), vec3(0.0), bent);
			}
		} else if (spin) {
			// Past a long cylinder the ways next to the ray that winds for ever are alike too but for how far they have turned. Where whole turns take less
			// than two pixels a stretch is for a part of the turn, and spins: a pixel is on it by how far its ray has turned (zone_pixel)
			// (Round a throat that is narrow for its fillet it may be within reach for more than a turn, and so come by it more than once: each time is a part of its own)
			float around = near + abs(aside) + 0.5 * max(to.x - from.x, max(to.y - from.y, to.z - from.z)), parts = min(ceil(around / 0.5), ZONE_MANY);
			NEAR_LOOP for (float m = 0.0; m < parts; m++) zone_list(zone_stretch_code(i, k, v, bin, other, true), vec3(around * ((2.0 * m + 1.0) / parts - 1.0), around / parts, body_at), 0.5 * (from + to), bent);
		} else NEAR_LOOP for (float gone = 0.0; gone < ZONE_MANY && turn + less <= ends.y; gone++, turn += each) {
			// Which of the span's rays have turned like that there, in parts by no more than a radian or so
			vec2 xs = zone_places_of(turn + less, turn + over, from, to);
			if (xs.x >= xs.y) continue;
			float parts = clamp(ceil(4.0 * (xs.y - xs.x) * turns / 1.2), 1.0, 64.0);
			NEAR_LOOP for (float m = 0.0; m < parts; m++) zone_list(zone_stretch_code(i, k, v, bin, other, false), vec3(mix(xs.x, xs.y, m / parts), mix(xs.x, xs.y, (m + 1.0) / parts), turn), vec3(0.0), bent);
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
		vec2 span = zone_span_chi(v, bin), hair = zone_hair(span);
		z = zone_launch(v, mix(span.x, span.y, clamp(0.5 + 0.5 * mix(of.x, of.y, 0.5 * float(j)), hair.x, hair.y)), span);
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
		NEAR_LOOP for (int m = 0; m < 5; m++) {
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
	NEAR_LOOP for (int m = 0; m < 11; m++) {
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
	NEAR_LOOP for (int m = 0; m < (leg ? 5 : 3); m++) {
		zone_point(z, k, m == 0 ? run.x : (m == 1 ? run.y : (m == 2 ? s : ((m == 3) == (k == 1) ? ends.y : ends.x))), p, dp, len);
		lens += len * vec3(m == 0, m == 1, m == 2);
		whole += len * vec2(m == 3, m == 4);
	}
	vec2 on = lens.z + vec2(-window.x, window.y);
	// (All along the way, and from some way before to some way past: where a fillet begins and ends goes from ray to ray as no parabola does, and that may be longer than a part. ZONE_LONGER)
	if (leg) on = through ? whole + (0.5 * FOV_PIXEL * whole.y + 0.5 * (ZONE_LONGER - 1.0) * (whole.y - whole.x)) * vec2(-1.0, 1.0) : clamp(on, whole.x, whole.y);
	on.y = max(on.y, on.x + 2e-6 * parts);
	// Through the way at Chebyshev's four places of the part
	vec4 c0, c1, c2, c3;
	NEAR_LOOP for (int m = 0; m < 4; m++) {
		float t = m == 0 ? -0.9238795 : (m == 1 ? -0.3826834 : (m == 2 ? 0.3826834 : 0.9238795)), aim = mix(on.x, on.y, (part + 0.5 + 0.5 * t) / parts);
		s = leg ? s : next + (aim - lens.z) * per;
		NEAR_LOOP for (int l = 0; l < 7; l++) {
			zone_point(z, k, s, p, dp, len);
			if (!leg || l == 6) break;
			s = clamp(s - go * (len - aim) / max(zone_leg_speed(z, s), GEO_TINY20), least, most);
		}
		vec4 at = vec4(p, len);
		if (m == 0) c0 = at;
		else if (m == 1) c1 = at;
		else if (m == 2) c2 = at;
		else c3 = at;
	}
	vec4 far = 0.5 * (c3 + c0), near = 0.5 * (c2 + c1), dfar = 0.5 * (c3 - c0) / 0.9238795, dnear = 0.5 * (c2 - c1) / 0.3826834;
	vec4 a2 = (far - near) * 1.41421356, a3 = (dfar - dnear) * 1.41421356;
	uint at = uint(ZONE_WAYS_ROWS) * n + 5u * j;
	ways[at] = near - 0.1464466 * a2;
	// (with the third power as nearly as a line can: a quarter of it is left out here, and each pixel has it in full. The way of a plane goes off along itself by it, but on
	// the cylinder one goes round and along, and by the third power goes only round)
	ways[at + 1u] = dnear + 0.6035534 * a3;
	if (j == 1u) ways[uint(ZONE_WAYS_ROWS) * n + 15u] = a3;
	ways[at + 2u] = vec4(a2.xyz, (code >> 8 & 1u) != 0u ? -beside.y : beside.y);
	// (at the least so far it has turned when it comes to the body)
	float wide = 2.0 * geo_asin(min(0.5 * q.reach / sqrt(max(g_prof2.z * length(q.C.xyz), GEO_TINY20)), 1.0));
	vec2 comes = of.z + vec2(-wide, wide), more_round = vec2(0.0, (code >> 8 & 1u) != 0u ? -q.slack_round : q.slack_round);
	comes += vec2(min(more_round.x, more_round.y), max(more_round.x, more_round.y));
	float came = comes.x;
	if (k == 2) {
		// (the first turn that is not before the way comes there along the cylinder)
		float there = z.at2.x + max(z.dl2 * (q.C.w - z.l2) - q.reach, 0.0) * z.cyl.x;
		came = max(there, comes.x + 2.0 * GEO_PI * ceil((there - comes.y) / (2.0 * GEO_PI)));
	}
	float latest = comes.y;
	if (spins) {
		came = uintBitsToFloat(zn.at[2u * n + 1u][j]);
		latest = came + max(GEO_PI, -of.x);
		came -= max(GEO_PI, of.x);
	}
	if (through) {
		came = 0.0;
		latest = 1e3;
	}
	// (straight from the eye there is no floor between two points over it)
	if (k == z.first && (k == 0 || k == 4)) latest = 0.0;
	// (of its end which side of w it is on, and twice that if the ray starts there and leaves for good: ZONE_CELLS)
	ways[at + 3u] = vec4(came, max(latest, 0.0), k == 2 ? 0.0 : (k < 2 ? z.side : z.away) * (k == 4 && z.first == 4 ? 2.0 : 1.0), through ? 0.0 : short_);
	ways[at + 4u] = vec4(lens.xy, passes, winds);
}

#elif defined(ZONE_CELLS)
// An invocation a stretch
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
const uint RUN = uint(ZONE_RUN);        // places round to a cell at the most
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
void main() {
	uint n = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (n == 0u) atomicMax(most_stretches, zn.list[3]);
	if (n >= min(zn.list[3], uint(fovp.room.z))) return;
	uint code = zn.at[2u * n].x, i = code & 15u, v = code >> 7 & 1u, bin = ZONE_BIN(code);
	vec3 part = uintBitsToFloat(zn.at[2u * n].yzw);
	bool spins = (code >> 9 & 1u) != 0u;
	ZoneBody q = zone_body(i, EYE(0, v).yzw);
	vec2 chi = zone_span_chi(v, bin);
	if (!spins) chi = mix(chi.xx, chi.yy, 0.5 + 0.5 * part.xy);
	float middle = 0.5 * (chi.x + chi.y), half_ = 0.5 * (chi.y - chi.x), other = (code >> 8 & 1u) != 0u ? -1.0 : 1.0;
	// (float32 may leave nothing of a part of a span next to the ray that winds for ever)
	if (half_ <= 0.0) return;
	vec4 a, b, c;
	zone_across(n, 4u, a, b, c);
	// Between which of its rays the body may be. A way that winds comes by again a turn on: more than half of that apart between the places asked, and any may
	vec4 spin = vec4(0.0);
	if (spins) {
		// One over how far it has turned is about straight across a span: that goes as one over how far off the ray is from the one that winds for ever
		vec3 over = 1.0 / uintBitsToFloat(zn.at[2u * n + 1u].xyz);
		spin = vec4(over.y, 0.5 * (over.z - over.x), 0.5 * (over.x + over.z) - over.y, part.z + part.x);
	}
	// (how much further off the way each turn is)
	bool winds = (code >> 4 & 7u) == 2u, alone = fovp.pic.w == ALONE;
	vec3 further = winds ? vec3(ways[uint(ZONE_WAYS_ROWS) * n + 4u].w * ways[uint(ZONE_WAYS_ROWS) * n + 3u].w, a.w * ways[uint(ZONE_WAYS_ROWS) * n + 8u].w, ways[uint(ZONE_WAYS_ROWS) * n + 14u].w * ways[uint(ZONE_WAYS_ROWS) * n + 13u].w) : vec3(0.0);
	a.w = further.y;
	b.w = 0.5 * (further.z - further.x);
	c.w = 0.5 * (further.x + further.z) - further.y;
	float turns = min(abs(further.x), min(abs(further.y), abs(further.z)));
	// (the piece may end short of the body)
	float short_ = winds ? 0.0 : max(min(ways[uint(ZONE_WAYS_ROWS) * n + 3u].w, min(ways[uint(ZONE_WAYS_ROWS) * n + 8u].w, ways[uint(ZONE_WAYS_ROWS) * n + 13u].w)) - q.slack, 0.0);
	// (Then not even for Shows.ALONE: past what is known of the way its polynomials go anywhere, and into the body too. So it is if of all its rays what is known is before the piece begins or after it
	// ends, by the metres: one of them may be a turn from the others there)
	bvec2 past = bvec2(!winds);
	NEAR_LOOP for (uint j = 0u; j < 3u; j++) {
		uint of_ = uint(ZONE_WAYS_ROWS) * n + 5u * j;
		float way = ways[of_].w, known = 1.2 * ways[of_ + 1u].w + 0.01 + 1e-3 * way;
		past = bvec2(past.x && ways[of_ + 4u].x - way > known, past.y && ways[of_ + 4u].y - way < -known);
	}
	if (short_ >= q.reach || any(past)) return;
	// Its middle is side sn off a plane turned round by an angle of sine sn and cosine cs, and in that plane side (1 - cs) nearer to the eye's direction: so much
	// further off the way by its share of that, but for what the way bends
	float moved = min(q.side, q.reach * q.reach / max(q.side, GEO_TINY20)), reach = sqrt(max((q.reach - short_) * (q.reach + short_), 0.0)) + min(0.5 * moved * moved * max(1.0 / g_prof.y, 1.0 / g_prof2.z), moved);
	// (on the cylinder how far off a way goes by is measured along it, and that is more than straight through the throat)
	if (winds) {
		float chord = min(0.5 * reach / g_prof2.z, 1.0);
		reach *= geo_asin(chord) / chord;
	}
	vec4 l0, l1, l2;
	zone_across(n, 2u, l0, l1, l2);
	// Whichever turn it is: the one next to the body is no more than half a turn off it, half one of the middle ray's, so the others may meet it only if of the least turn of the span's rays that and what
	// they differ by leave them within reach
	float base = turns > 0.0 ? floor(a.z / a.w + 0.5) : 0.0, vary = abs(b.z - base * b.w) + abs(c.z - base * c.w), bow = 0.03 * vary;
	bool others = (code & ZONE_THROUGH) != 0u || turns > 0.0 && vary + bow + reach > turns - 0.5 * abs(a.w);
	vec2 xs = others ? vec2(-1.0, 1.0) : zone_within(a.z - base * a.w, b.z - base * b.w, c.z - base * c.w, reach + bow);
	float wide = 0.0;
	for (int m = 0; m < 9; m++) {
		float x = 0.25 * float(m) - 1.0, off = a.z - base * a.w + x * (b.z - base * b.w + x * (c.z - base * c.w)), share = clamp(l0.w + x * (l1.w + x * l2.w), -1.0, 1.0) * q.side;
		// (between the places asked it may be nearer)
		float more = reach + bow + 0.13 * (abs(b.z - base * b.w) + 2.0 * abs((c.z - base * c.w) * x)), right = off - share, d = right * right + (q.side - more) * (q.side + more);
		bool there = abs(off) < more;
		// in the plane at a right angle it is right off, in that of the centre off
		if (others || there || d < 0.0) {
			// (one that no ray of the span has near in its own plane it may have in those round)
			if (!others && d < 0.0) xs = vec2(min(xs.x, max(x - 0.25, -1.0)), max(xs.y, min(x + 0.25, 1.0)));
			float e = share * right, cs = there && d > 0.0 && !others ? d / max(sqrt(e * e + (q.side - share) * (q.side + share) * d) - e, GEO_TINY20) : 0.0;
			wide = max(wide, geo_acos(clamp(cs, 0.0, 1.0)));
		}
	}
	if (alone) xs = vec2(-1.0, 1.0);
	if (xs.x > xs.y) return;
	xs = clamp(xs + vec2(-0.01, 0.01), -1.0, 1.0);
	wide = alone ? q.round_ : min(wide + 0.01, q.round_);
	ivec2 to = ivec2(ZONE_WAY * int(n % uint(ZONE_ROW)), n / uint(ZONE_ROW)), half_to = ivec2(ZONE_WAY_HALF * int(n % uint(ZONE_ROW)), n / uint(ZONE_ROW));
	vec4 side = vec4(1.0, other, 1.0, 1.0);
	// (half floats have no more than 65504, and past 15 km a body is not to be seen)
	vec2 e0 = clamp(ways[uint(ZONE_WAYS_ROWS) * n + 4u].xy - ways[uint(ZONE_WAYS_ROWS) * n].w, -15e3, 15e3), e1 = clamp(ways[uint(ZONE_WAYS_ROWS) * n + 9u].xy - ways[uint(ZONE_WAYS_ROWS) * n + 5u].w, -15e3, 15e3);
	vec2 e2 = clamp(ways[uint(ZONE_WAYS_ROWS) * n + 14u].xy - ways[uint(ZONE_WAYS_ROWS) * n + 10u].w, -15e3, 15e3), eb = 0.5 * (e2 - e0), ec = 0.5 * (e0 + e2) - e1;
	// (and the powers of x of how far the way goes along the cylinder each turn, else 0)
	vec3 wound = winds ? vec3(ways[uint(ZONE_WAYS_ROWS) * n + 4u].w, ways[uint(ZONE_WAYS_ROWS) * n + 9u].w, ways[uint(ZONE_WAYS_ROWS) * n + 14u].w) : vec3(0.0);
	wound = vec3(wound.y, 0.5 * (wound.z - wound.x), 0.5 * (wound.x + wound.z) - wound.y);
	vec4 lo = vec4(e1.x, eb.x, ec.x, wound.x), hi = vec4(e1.y, eb.y, ec.y, wound.y);
	// zone_here's piece
	float on_side = ways[uint(ZONE_WAYS_ROWS) * n + 8u].z;
	uint k = code >> 4 & 7u;
	vec3 piece = k == 2u ? vec3(0.0) : vec3(sign(on_side), (k & 1u) != 0u ? 1.0 : -1.0, k == 0u ? -1.0 : (k == 4u && abs(on_side) < 1.5 ? 1.0 : 0.0));
	zone_across(n, 0u, a, b, c);
	a = side * a - vec4(q.along, q.side, q.C.w, 0.0);
	b *= side;
	c *= side;
	vec4 a1, b1, c1, a2, b2, c2;
	zone_across(n, 1u, a1, b1, c1);
	zone_across(n, 2u, a2, b2, c2);
	a1 *= side;
	b1 *= side;
	c1 *= side;
	// about where the ways that meet the body enter it (zone_meets), whichever turn it is
	vec3 from = a.xyz;
	if (lo.w != 0.0) from.z -= lo.w * floor(from.z / lo.w + 0.5);
	float enters = clamp(-(dot(from, a1.xyz) + 0.6 * q.reach * length(a1.xyz)) / dot(a1.xyz, a1.xyz), -0.7, 0.7);
	// The cells' edges round are straight: the outer one goes past the ring it is of by no more than a twenty-fifth of what that is wide, or a pixel: what a pixel there costs is many times what a cell does
	if (spins) xs = vec2(-1.0, 1.0);
	vec2 sc = geo_sincos(middle);
	// So long a cell may be. Of those that may show the body the ones next to one that may not are cut into quarters (ZONE_RUN) and those asked: so at the body's
	// outline few pixels are drawn in vain, and within it few edges. (Not to less than some pixels)
	uint whole = uint(clamp(ceil(2.0 * wide / min(sqrt(8.0 * max(0.04 * half_ * (xs.y - xs.x), FOV_PIXEL) / max(abs(sc.x * sc.y), 0.05)), 0.8)), 1.0, 32.0)), many = RUN * whole;
	uint lit = whole == 32u ? ~0u : (1u << whole) - 1u;
	uvec4 cut = uvec4(0u);         // the quarters that may not
	vec3 en = EYE(0, v).yzw, t = q.side > 1e-6 ? (q.C.xyz - q.along * en) / q.side : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), u = other * cross(en, t);
	float came = min(ways[uint(ZONE_WAYS_ROWS) * n + 3u].x, min(ways[uint(ZONE_WAYS_ROWS) * n + 8u].x, ways[uint(ZONE_WAYS_ROWS) * n + 13u].x));
	if (!alone) {
		// Which of them the body may be entered in: by three axes along the space at its centre, a cube's own, about the way of a cell's middle ray, at the place next to the
		// centre, what the cell's rays are off that way is between two edges to each side, and a cube three. Seen along the way these are two shapes without hollows,
		// and those that do not meet lie to two sides of a line along an edge of one of them. And of the parts of a way each has only what is entered in it: not what its
		// rays are in as it starts, nor what they are all to one side of as long as it lasts. That is by all four axes of R^4, as past a sharp bend a way goes along the fourth
		bool cube = zone_cube(i);
		vec3 to_en, to_t, to_u, to_w;
		vec4 en4 = vec4(1.0, 0.0, 0.0, 0.0), t4 = vec4(0.0, 1.0, 0.0, 0.0), u4 = vec4(0.0, 0.0, 1.0, 0.0), w4 = vec4(0.0, 0.0, 0.0, 1.0);
		if (cube) {
			mat4 axes = mat4(zb.body[ZONE_BODY * i + 2u], zb.body[ZONE_BODY * i + 3u], zb.body[ZONE_BODY * i + 4u], zb.body[ZONE_BODY * i + 5u]);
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
		float size = 1.01 * zone_size(i), x = 0.5 * (xs.x + xs.y), hx = 0.5 * (xs.y - xs.x), turn = lo.w != 0.0 ? base : 0.0;
		vec4 p0 = a + x * (b + x * c), x0 = hx * (b + 2.0 * x * c), p1 = a1 + x * (b1 + x * c1), x1 = hx * (b1 + 2.0 * x * c1);
		vec3 p2 = side.xyz * (a2.xyz + x * b2.xyz);
		// (the cylinder's other turns that may meet it: those are off the way by no more than its reach, and so along the cylinder off this one by so much)
		float free = 0.0, round_ = 0.0;
		if (lo.w != 0.0) {
			round_ = turn * length(vec2(2.0 * GEO_PI * g_prof.x, wound.x));
			p0.z += turn * (wound.x + x * (wound.y + x * wound.z));
			x0.z += turn * hx * (wound.y + 2.0 * x * wound.z);
			free = others ? (reach + vary + 0.5 * max(abs(further.x), max(abs(further.y), abs(further.z)))) * (abs(wound.x) + abs(wound.y) + abs(wound.z)) / turns : 0.0;
		}
		// from where to where of the way next to it a pixel takes it for entered (zone_meets), for any of the cell's rays; and how far they are there by x: off a parabola's
		// line, and the way off the line between the two
		float more = hx * (2.0 * abs(x) + hx);
		// (where the piece ends goes as one over how far off the rays are from the one that winds for ever, and the parabolas by x leave out the third power and on. Those are by the
		// second as the second is by the first; and a stretch that spins has them all of the span's middle ray)
		vec2 bows = spins ? abs(vec2(lo.x, hi.x)) * half_ / max(abs(middle - EYE_ENDS(0, v).z), half_) : vec2(lo.z * lo.z, hi.z * hi.z) / max(max(abs(vec2(lo.y, hi.y)), abs(vec2(lo.z, hi.z))), 1e-6);
		vec2 ends = vec2(lo.x + x * (lo.y + x * lo.z) - hx * abs(lo.y) - more * abs(lo.z), hi.x + x * (hi.y + x * hi.z) + hx * abs(hi.y) + more * abs(hi.z)) - round_ + vec2(-0.01, 0.01) + vec2(-1.0, 1.0) * bows;
		ends = free > 0.0 ? vec2(-1.1, 1.1) : clamp(ends / max(p1.w, 1e-6), -1.1, 1.1);
		// (all of it past the piece's end: it is another stretch's)
		if (ends.x >= 1.1 || ends.y <= -1.1) return;
		vec3 start = p0.xyz + ends.x * (p1.xyz + ends.x * p2), end = p0.xyz + ends.y * (p1.xyz + ends.y * p2), start_x = x0.xyz + ends.x * x1.xyz, end_x = x0.xyz + ends.y * x1.xyz;
		float bow = hx * hx * (length(c.xyz) + 1.1 * length(c1.xyz) + abs(turn * wound.z)) + 1.21 * hx * length(b2.xyz), sag = 0.25 * (ends.y - ends.x) * (ends.y - ends.x) * length(p2);
		// (from within it is the way out)
		vec4 eye = EYE_FROM(v, q.C);
		bool out_of = dot(eye, eye) > q.reach * q.reach && free == 0.0;
		bool over_floor = g_lift + EYE(4, v).x * en.z > 0.0, quarters = false;
		uint left = lit, part_ = 0u;
		NEAR_LOOP for (int n_ = 0; n_ < 160; n_++) {
			if (left == 0u) {
				if (quarters || wide * abs(sc.x) < 3.0 * FOV_PIXEL * float(many)) break;
				quarters = true;
				left = lit & ~(lit << 1u & lit >> 1u);
				if (left == 0u) break;
			}
			uint which = uint(findLSB(left)), m = quarters ? RUN * which + part_ : which;
			float h = wide / float(quarters ? many : whole);
			vec2 at = geo_sincos(h * (2.0 * float(m) + 1.0) - wide);
			vec3 T = at.y * to_t + at.x * to_u, F = at.y * to_u - at.x * to_t;
			vec3 o = p0.x * to_en + p0.y * T + q.side * (T - to_t) + p0.z * to_w, o1 = p1.x * to_en + p1.y * T + p1.z * to_w, o2 = p2.x * to_en + p2.y * T + p2.z * to_w;
			float s = clamp(-dot(o, o1) / dot(o1, o1), -1.5, 1.5);          // (the part of the way may be all to one side of that place)
			vec3 P = o + s * (o1 + s * o2), d = o1 + 2.0 * s * o2;
			vec3 across = x0.xyz + s * x1.xyz;
			// (the rays to the span's edges are turned about the eye's direction too, and are further off it)
			float off = q.side + p0.y + s * (p1.y + s * p2.y), wider = abs(off) + abs(across.y), per = 1.0 / dot(d, d), over = 1.7320508 * size * sqrt(per);
			// the edges of what the rays are off, and how much more that may be to the cube's ends: the ways part there, and bend
			vec3 g[8];
			g[0] = across.x * to_en + across.y * T + across.z * to_w;
			g[1] = h * wider * F;
			g[2] = over * (x1.x * to_en + x1.y * T + x1.z * to_w);
			// (and as they are turned about the eye's direction so is how they go)
			float turned_ = over * (abs(p1.y + 2.0 * s * p2.y) + abs(x1.y));
			g[3] = h * turned_ * F;
			g[4] = over * over * o2;
			g[5] = 0.5 * h * h * (wider + turned_) * T;
			g[6] = free * to_w;
			// (a line across the way that is made of numbers with no digits left goes along it too, and there the way itself is long: of a span a ten thousandth of a radian wide such a one hid the cube)
			g[7] = over * d;
			vec3 lines[5];
			lines[0] = cube ? vec3(0.0, d.z, -d.y) : P - dot(P, d) * per * d;
			lines[1] = vec3(-d.z, 0.0, d.x);
			lines[2] = vec3(d.y, -d.x, 0.0);
			lines[3] = cross(d, g[0]);
			lines[4] = cross(d, g[1]);
			// Or that the floor has stopped before: turned by psi and r from the throat's middle, a ray in the plane of the cell is lift + r (en.z cos(psi) + up sin(psi)) high, and r is
			// not less than the throat's radius. So past the turn where that is the lowest it has been under the floor, if it is there and the eye is over it. (Next to the ray that
			// winds for ever a texel of the floor is as much of what winds less, and would not hide them)
			float up = other * (at.y * t.z + at.x * u.z), least = length(vec2(en.z, max(abs(up) - h, 0.0))), lowest = geo_atan2(-up, -en.z);
			bool apart = over_floor && least * g_prof2.z > g_lift && came > (lowest < 0.0 ? lowest + 2.0 * GEO_PI : lowest) + h / max(least, 1e-3);
			for (int j = 0; j < 5; j++) {
				float r = size * (cube ? abs(lines[j].x) + abs(lines[j].y) + abs(lines[j].z) : length(lines[j])) + bow * length(lines[j]);
				for (int l = 0; l < 8; l++) r += abs(dot(g[l], lines[j]));
				apart = apart || abs(dot(P, lines[j])) > r;
			}
			// where the middle ray is at the two ends, and how far off that the others are
			vec4 T4 = at.y * t4 + at.x * u4, F4 = at.y * u4 - at.x * t4;
			vec4 turned = h * abs(F4) + 0.5 * h * h * abs(T4);
			float off0 = q.side + start.y, off1 = q.side + end.y;
			vec4 A = start.x * en4 + off0 * T4 - q.side * t4 + start.z * w4, B = end.x * en4 + off1 * T4 - q.side * t4 + end.z * w4;
			vec4 A_by = abs(start_x.x * en4 + start_x.y * T4 + start_x.z * w4) + (abs(off0) + abs(start_x.y)) * turned + bow;
			vec4 B_by = abs(end_x.x * en4 + end_x.y * T4 + end_x.z * w4) + (abs(off1) + abs(end_x.y)) * turned + bow, by = max(A_by, B_by) + sag + free * abs(w4);
			if (cube) apart = apart || (out_of && all(lessThan(abs(A) + A_by, vec4(0.98 * size)))) || any(greaterThan(max(min(A, B), -max(A, B)) - by, vec4(size)));
			else {
				vec4 go = B - A;
				apart = apart || (out_of && length(A) + length(A_by) < 0.98 * size) || length(A + clamp(-dot(A, go) / max(dot(go, go), 1e-12), 0.0, 1.0) * go) > size + length(by);
			}
			if (quarters) {
				if (apart) cut[m >> 5u] |= 1u << (m & 31u);
				part_ = part_ + 1u & RUN - 1u;
			} else if (apart) lit &= ~(1u << m);
			if (part_ == 0u) left &= left - 1u;
		}
	}
	if (!alone) {
		// Nor those behind another body: one that flies by before the eyes is all over the picture, and each pixel of what it hides would be worked out too. An eye in a body sees nothing
		// past where it is out of it. And every ray up to some angle off the way straight to a ball's centre goes into it (and into a cube, as there is a ball in that): a way is no more than s^2 / 2R off its
		// straight line in R^4 after s metres, R what bends the space the most. No way to this body is shorter than straight to it. (A cell's edges are straight in the picture: it is in such
		// a circle if its corners are)
		vec4 to_eye = EYE_FROM(v, q.C);
		float el = EYE(0, v).x, near = length(to_eye) - q.reach, bent = g_prof2.w > 0.0 ? 1e9 : 1.0 / min(g_prof.y, g_prof2.z);          // (an edge bends it at once)
		vec2 outward = (el < 0.0 ? -1.0 : 1.0) * geo_drdw(el);
		if (!winds && !spins) near = max(near, min(ways[uint(ZONE_WAYS_ROWS) * n].w - 1.2 * ways[uint(ZONE_WAYS_ROWS) * n + 1u].w, min(ways[uint(ZONE_WAYS_ROWS) * n + 5u].w - 1.2 * ways[uint(ZONE_WAYS_ROWS) * n + 6u].w,
				ways[uint(ZONE_WAYS_ROWS) * n + 10u].w - 1.2 * ways[uint(ZONE_WAYS_ROWS) * n + 11u].w)) - 0.1);
		vec2 lo_ = geo_sincos(middle + half_ * xs.x), hi_ = geo_sincos(middle + half_ * xs.y);
		NEAR_LOOP for (uint k_ = 0u; k_ < uint(zb.n.x + zb.n.y) && lit != 0u; k_++) {
			uint of = ZONE_BODY * k_;
			vec4 V = -EYE_FROM(v, zb.body[of]);
			float far = dot(V, V), size = zone_size(k_), inner = size - 0.5 * far * bent;
			if (zone_cube(k_) ? all(lessThan(abs(V * mat4(zb.body[of + 2u], zb.body[of + 3u], zb.body[of + 4u], zb.body[of + 5u])), vec4(size))) : far < size * size) {
				// (it is out of it once its straight line less s^2 / 2R is as long as the body is wide; where it bends more, who knows)
				float room_ = 1.0 - 4.0 * bent * zone_reach(k_);
				if (room_ > 0.0 && near * bent > 1.0 - sqrt(room_)) return;
				continue;
			}
			vec3 on = vec3(dot(V.xyz, en) * outward.x + V.w * outward.y, other * dot(V.xyz, t), dot(V.xyz, cross(en, t)));
			// (the cosine of that angle, times how far the centre is)
			float least = sqrt(max(far - inner * inner, 0.0)) + 1e-4;
			if (inner <= 0.0 || least > 0.995 * length(on) || far >= near * near || near < 0.0) continue;
			for (uint m = 0u; m < whole; m++) {
				bool in_ = true;
				for (uint e = 0u; e < 2u; e++) {
					vec2 at = geo_sincos(wide * (2.0 * float(m + e) / float(whole) - 1.0));
					float across = at.y * on.y + at.x * on.z;
					in_ = in_ && min(lo_.y * on.x + lo_.x * across, hi_.y * on.x + hi_.x * across) > least;
				}
				if (in_) lit &= ~(1u << m);
			}
		}
		if (lit == 0u) return;
	}
	const uint per = uint(ZONE_QUADS), room = uint(CELL_ROOM);
	uint first = 0u, fit = 0u, cube = zone_cube(i) ? 1u : 0u;
	NEAR_LOOP for (uint pass_ = 0u; pass_ < 2u; pass_++) {
		// first how many, then what they are
		uint run = 0u, at = first, count = 0u;
		NEAR_LOOP for (uint m = 0u; m <= many; m++) {
			bool on = m < many && (lit >> m / RUN & 1u) != 0u && (cut[m >> 5u] >> (m & 31u) & 1u) == 0u;
			if (run == RUN || (!on && run > 0u)) {
				uint place = cube == 0u ? at : room - 1u - at;
				if (pass_ == 1u && at - first < fit) imageStore(cells_img, ivec2(place % uint(CELL_ROW), place / uint(CELL_ROW)), vec4(float(n), float(m - run), fovp.room.w, float(run)));
				at++;
				count++;
				run = 0u;
			}
			if (on) run++;
		}
		if (count == 0u) return;
		if (pass_ == 0u) {
			uint taken = atomicAdd(cells, count);
			atomicMax(most_cells, taken + count);
			fit = min(count, room - min(taken, room));
			first = atomicAdd(listed[cube], fit);
			uint more = (first + fit + per - 1u) / per - (first + per - 1u) / per;
			if (cube == 0u) atomicAdd(balls_cmd[1], more);
			else atomicAdd(cubes_cmd[1], more);
		}
	}
	imageStore(ways_img, to, a);
	imageStore(ways_img, to + ivec2(1, 0), b);
	imageStore(ways_img, to + ivec2(2, 0), c);
	imageStore(ways_img, to + ivec2(3, 0), vec4(middle, half_, float(i + 16u * v + (other < 0.0 ? 32u : 0u)), float(many)));
	float latest = max(ways[uint(ZONE_WAYS_ROWS) * n + 3u].y, max(ways[uint(ZONE_WAYS_ROWS) * n + 8u].y, ways[uint(ZONE_WAYS_ROWS) * n + 13u].y));
	imageStore(ways_img, to + ivec2(4, 0), vec4(xs, wide, latest));
	imageStore(ways_img, to + ivec2(5, 0), spins ? spin : vec4(0.0, wound));
	vec4 a3 = spins ? vec4(0.0) : ways[uint(ZONE_WAYS_ROWS) * n + 15u];
	a3 = vec4(side.xyz * a3.xyz, 0.0);
	imageStore(ways_img, to + ivec2(6, 0), a1 - 0.75 * a3);
	imageStore(halves_img, half_to, b1);
	imageStore(halves_img, half_to + ivec2(1, 0), c1);
	imageStore(halves_img, half_to + ivec2(2, 0), vec4(side.xyz * a2.xyz, spins ? 1.0 / part.y : a3.z));
	imageStore(halves_img, half_to + ivec2(3, 0), vec4(side.xyz * b2.xyz, enters));
	imageStore(halves_img, half_to + ivec2(4, 0), vec4(lo.xyz, a3.x));
	imageStore(halves_img, half_to + ivec2(5, 0), vec4(piece, a3.y));
}
#endif
