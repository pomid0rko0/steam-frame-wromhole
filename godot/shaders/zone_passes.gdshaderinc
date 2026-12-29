// The bodies in the curved zone, before they are drawn: more of foveation.gdshaderinc's passes, which takes this in after its
// own buffers. docs/geometry.md, «Предметы в кривой зоне».
//
// All the rays of an eye at the same angle chi off its radial direction go one way, each in its own plane round that direction.
// So the throat's shape comes in by the ways of a few hundred rays, whatever is in it. chi is cut into spans
// (zone_spans.gdshaderinc), and once a frame
//   ZONE_RAYS works out three rays of each span, at its ends and between,
//   ZONE_NEAR lists where they come near a body: a stretch for each piece of the way and each time the way comes round by it,
//   ZONE_WAYS takes each stretch's three ways next to the body, each a cubic,
//   ZONE_CELLS cuts what they may show of the body into cells: a piece of a ring of the picture round the eye's direction. At its
//     four corners it has the way of the ray there from the body's centre, by the body's own axes.
// zone_bodies.gdshader draws those. In a pixel the way comes evenly from the corners, and a short closed calculation
// (zone_cell.gdshaderinc) finds where it enters the body. No ray is left out: the cells of a body share their edges.
//
// What the headset's GPU takes its time for, measured on it: past some three thousand instructions a core fetches a program over
// and over, and it takes twice as long; and a vector read, from a buffer, a texture or a workgroup's memory alike, costs a ray as
// much as a hundred multiplications.

// the bodies (Renderer.set_objects), ZONE_BODY rows each: C, (size, a cube's below 0; colour), and four axes of R^4: a cube's own
// three and the space's normal at C, a ball's just R^4's. No uniform buffer: the headset's compiler may take another body's row
// from one (tools/ir3_wrong_index.patch)
#define ZONE_BODY 6
layout(set = 0, binding = 9, std430) readonly buffer ZoneBodies {
	vec4 body[ZONE_BODY * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
// ZONE_RAYS' ways, ZONE_RAY rows a ray (zone_ray_get), three a span, of eye 0 and then of eye 1
const uint ZONE_RAY = 6u;
layout(set = 0, binding = 10, std430) buffer ZoneRays { vec4 rays[]; };
// The list of the stretches: a pass's dispatch by ZONE_GROUP of them, and how many
const uint ZONE_GROUP = 16u;
layout(set = 0, binding = 11, std430) buffer ZoneNears {
	uint list[4];
	uvec2 at[];         // zone_stretch_code; the turn there, a float's bits
} zn;
// ZONE_WAYS' rows, ZONE_WAY a stretch: for each ray the powers of the place t next to the body, -1..1, of the point (along the
// eye's direction, across it, w) and the metres on; then the metres its piece starts and ends at, how far off the body it passes, and
// on the cylinder how far along that it goes each turn, else 0
const uint ZONE_WAY = 15u;
layout(set = 0, binding = 12, std430) buffer ZoneWays { vec4 ways[]; };
#ifdef ZONE_CELLS
// The cells (zone_bodies.gdshader reads them), ZONE_QUADS a row, ZONE_CELL texels each:
//   for each corner: (its direction in the camera's space, how far round the cell); the powers 0 and 1 of the way there by the
//     body's axes; the metres on at 0, where its piece starts and ends, and per t
//   the slot, the eye, the frame's stamp
// what may be in half floats, ZONE_HALVES texels each:
//   for each corner the powers 2 and 3
//   by how much power 0 bows between the corners round the cell, and across it; the same of the metres' first three, and at the lower
//     and the upper corners how far the way goes along the cylinder each turn
// and the draw command of the mesh that has ZONE_QUADS of them an instance
layout(set = 0, binding = 13, rgba32f) uniform restrict writeonly image2D cells_img;
layout(set = 0, binding = 14, rgba16f) uniform restrict writeonly image2D halves_img;
layout(set = 0, binding = 15, std430) buffer ZoneCommand { uint cmd[]; };
layout(set = 0, binding = 16, std430) buffer ZoneCount { uint cells; };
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
	z.eye = vec3(EYE(4, v).x, a.w, zone_eye_w(EYE(0, v).x, EYE(4, v).y));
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
// A stretch: its body, piece, eye and span; on which side of the eye's direction the body is as the way comes by, or, one, the body
// is round that direction itself
uint zone_stretch_code(uint i, int k, uint v, uint bin, bool other, bool one) {
	return i | uint(k) << 4u | v << 7u | (other ? 1u : 0u) << 8u | (one ? 1u : 0u) << 9u | bin << 10u;
}
// The body as the rays' planes have it: how far its centre is along the eye's direction and off it; how far round that the planes that
// meet it go from its centre's; and how much nearer to the direction its centre comes in those
struct ZoneBody {
	vec4 C;
	float reach;
	float along;
	float side;
	bool one;
	float round_;
	float slack;
};
ZoneBody zone_body(uint i, vec3 en) {
	ZoneBody q;
	q.C = zb.body[ZONE_BODY * i];
	q.reach = zone_reach(i);
	q.along = dot(q.C.xyz, en);
	q.side = length(q.C.xyz - q.along * en);
	q.one = q.side <= q.reach;
	q.round_ = q.one ? GEO_PI : geo_asin(q.reach / q.side);
	q.slack = q.one ? q.side : q.side * (1.0 - geo_cos(q.round_));
	return q;
}
#endif

#if defined(ZONE_RAYS)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint r = gl_GlobalInvocationID.x, v = gl_WorkGroupID.y;
	if (r >= 3u * ZONE_BINS) return;
	uint bin = r / 3u, j = r - 3u * bin;
	vec4 e = EYE(0, v), places = EYE_ENDS(1, v);
	vec2 parts = EYE_ENDS(0, v).zw;
	float from = zone_chi(float(bin), bin, parts, places), to = zone_chi(float(bin + 1u), bin, parts, places);
	// a hair within the span's ends, where the rays may part; and none nearer to the one that winds for ever than its images are wide
	float chi = mix(from, to, clamp(0.5 * float(j), 2e-4, 1.0 - 2e-4)), least = 0.25 * ZONE_LEAST;
	if (abs(chi - parts.x) < least) chi = parts.x + (from + to < 2.0 * parts.x ? -least : least);
	ZonePath z = zone_way(e.x, EYE(4, v).xyz, e.yzw, chi);
	uint at = ZONE_RAY * (3u * (ZONE_BINS * v + bin) + j);
	rays[at] = vec4(z.g.b, z.g.sigma, z.g.ul, z.eye.y);
	rays[at + 1u] = vec4(z.g.f0, z.g.Dw, z.g.xL);
	rays[at + 2u] = vec4(z.dir, z.to1, float(z.first) + (z.passes ? 8.0 : 0.0));
	rays[at + 3u] = vec4(z.side, z.away, z.l2, z.dl2);
	rays[at + 4u] = vec4(z.m2, z.cyl, 0.0);
	rays[at + 5u] = vec4(z.at2, z.at4);
}

#elif defined(ZONE_NEAR)
// An invocation a span, for body y and eye z
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void zone_list(uint code, float turn) {
	LIST_ADD(zn.list, ZONE_GROUP, n);
	if (n < uint(fovp.room.z)) zn.at[n] = uvec2(code, floatBitsToUint(turn));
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
void main() {
	uint bin = gl_GlobalInvocationID.x, i = gl_WorkGroupID.y, v = gl_WorkGroupID.z;
	if (bin >= ZONE_BINS || int(i) >= zb.n.x + zb.n.y) return;
	vec4 e = EYE(0, v);
	ZoneBody q = zone_body(i, e.yzw);
	vec2 span = zone_span_chi(v, bin);
	if (span.x >= span.y) return;
	vec3 t = q.side > 1e-6 * q.reach ? (q.C.xyz - q.along * e.yzw) / q.side : vec3(0.0);
	bvec2 shown = bvec2(zone_shown(v, t, q.round_, span.x, span.y), zone_shown(v, -t, q.round_, span.x, span.y));
	if (q.one) shown.y = false;
	if (!shown.x && !shown.y) return;
	float c = length(q.C.xyz), theta = geo_atan2(q.side, q.along);
	// how far the body reaches round the centre, where the throat is narrowest
	float wide = 2.0 * geo_asin(min(0.5 * q.reach / sqrt(max(g_prof2.z * c, GEO_TINY20)), 1.0));
	int first = 4;
	// of pieces 1, 2 and 3: between what turns their rays are in reach by the profile, and how many of their six ends are past it to one side
	vec3 lo = vec3(1e9), hi = vec3(-1e9), past = vec3(0.0);
	// of the straight ones: the first, and the last if that is another
	mat4 off = mat4(0.0);       // how far off the body's two sides (columns 0 and 1, 2 and 3) the rays pass
	vec4 on = vec4(-1e9);       // and how far on at the most
	vec4 sheet = vec4(1e9);
	float beside = 0.0;         // how far the middle ray has turned on the cylinder where it is beside the body
	NEAR_LOOP for (uint j = 0u; j < 3u; j++) {
		ZonePath z = zone_ray_get(v, bin, j);
		first = z.first;
		NEAR_LOOP for (int k = 1; k <= 3; k++) {
			vec2 st = k < first ? vec2(1.0, 0.0) : zone_stretch(z, k, c, q.C.w, q.reach);
			if (st.x > st.y) continue;
			vec2 a = zone_turn_at(z, k, st.x), b = zone_turn_at(z, k, st.y);
			vec3 at = vec3(k == 1, k == 2, k == 3);
			lo = min(lo, mix(vec3(1e9), vec3(min(a.x, b.x)), at));
			hi = max(hi, mix(vec3(-1e9), vec3(max(a.x, b.x)), at));
			past += at * (a.y + b.y);
			if (k == 2 && j == 1u) beside = zone_turn_at(z, 2, clamp(q.C.w, -g_prof.z, g_prof.z)).x;
		}
		vec2 far = vec2(q.along, q.side);
		if (first == 0 || first == 4) {
			vec2 a = zone_straight(vec2(z.eye.x, 0.0), z.dir, far, 1.0), b = zone_straight(vec2(z.eye.x, 0.0), z.dir, far, -1.0);
			off[0][j] = a.x;
			off[1][j] = b.x;
			on.xy = max(on.xy, vec2(a.y, b.y));
			sheet.xy = vec2(q.C.w - z.side * zone_h());
		}
		if (first != 4) {
			vec3 o, d;
			float len;
			zone_point(z, 4, 0.0, o, d, len);
			vec2 a = zone_straight(o.xy, d.xy, far, 1.0), b = zone_straight(o.xy, d.xy, far, -1.0);
			off[2][j] = a.x;
			off[3][j] = b.x;
			on.zw = max(on.zw, vec2(a.y, b.y));
			sheet.zw = vec2(q.C.w - z.away * zone_h());
		}
	}
	for (int s = 0; s < 4; s++) {
		bool other = (s & 1) == 1;
		if (!(other ? shown.y : shown.x)) continue;
		vec2 by = zone_between(off[s].xyz);
		float r = max((q.reach - sheet[s]) * (q.reach + sheet[s]), 0.0);
		r = sqrt(r);
		if (r > 0.0 && by.x < r + q.slack && by.y > -r - q.slack && on[s] > -r - q.slack) zone_list(zone_stretch_code(i, s < 2 ? first : 4, v, bin, other, q.one), 0.0);
	}
	// The ways come by where they have turned by the body's angle off the eye's direction, or by a whole turn less that, and by whole turns more. On a fillet there is
	// a stretch for each: next to the ray that winds for ever they turn by the logarithm of the distance off it. On the cylinder the turns are without number, but
	// all alike: the way only moves along by as much each. So there is one stretch for all, by the turn that comes the nearest, and each pixel takes its own (zone_cell)
	for (int k = max(first, 1); k <= 3; k++) {
		float from = k == 1 ? lo.x : (k == 2 ? lo.y : lo.z), to = k == 1 ? hi.x : (k == 2 ? hi.y : hi.z), aside = k == 1 ? past.x : (k == 2 ? past.y : past.z);
		if (!(from <= to) || abs(aside) > 5.5) continue;
		for (int s = 0; s < 2; s++) {
			if (!(s == 0 ? shown.x : shown.y)) continue;
			float at = q.one ? (q.along < 0.0 ? GEO_PI : 0.0) : (s == 0 ? theta : 2.0 * GEO_PI - theta), each = 2.0 * GEO_PI, reach = q.one ? wide + min(theta, GEO_PI - theta) : wide;
			float turn = at + each * ceil((from - reach - at) / each);
			uint code = zone_stretch_code(i, k, v, bin, s == 1, q.one);
			if (k == 2 && turn <= to + reach) zone_list(code, at + each * floor((beside - at) / each + 0.5));
			else if (k != 2) for (; turn <= to + reach; turn += each) zone_list(code, turn);
		}
	}
}

#elif defined(ZONE_WAYS)
// ZONE_GROUP stretches a workgroup, three rays each
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint n = ZONE_GROUP * LIST_GROUP + (gl_LocalInvocationIndex >> 2), j = gl_LocalInvocationIndex & 3u;
	if (j == 3u || n >= min(zn.list[3], uint(fovp.room.z))) return;
	uint code = zn.at[n].x, i = code & 15u, v = code >> 7 & 1u;
	int k = int(code >> 4 & 7u);
	ZonePath z = zone_ray_get(v, code >> 10, j);
	ZoneBody q = zone_body(i, EYE(0, v).yzw);
	bool leg = k == 1 || k == 3;
	// from where to where the ray is on the piece
	vec2 run = k == 0 ? vec2(0.0, z.to1) : (k == 4 ? vec2(0.0, 6e4) : (k == 2 ? vec2(0.0, z.m2)
			: (k == 1 ? vec2(z.first == 1 ? z.eye.y : z.g.xL, 0.0) : vec2(z.first == 3 ? z.eye.y : 0.0, z.g.xL))));
	float least = min(run.x, run.y), most = max(run.x, run.y), go = k == 1 ? -1.0 : 1.0;
	// The nearest place of it to the body's centre, turned round into the ray's plane. On a fillet first where the way is within reach by the profile and has turned
	// the most like it. The cylinder unrolls: there the way is a straight line, and the place that turn on
	vec3 to = vec3(q.along, q.one ? 0.0 : ((code >> 8 & 1u) != 0u ? -q.side : q.side), q.C.w), p, dp;
	float s = 0.0, len;
	float turn = uintBitsToFloat(zn.at[n].y), round_ = g_prof.x * z.cyl.x, winds = 0.0;
	if (k == 2) {
		s = (round_ * g_prof.x * (turn - z.at2.x) + z.dl2 * (q.C.w - z.l2)) / (round_ * round_ + 1.0);
		winds = clamp(2.0 * GEO_PI / max(z.cyl.x, 1e-6), 0.0, 1e4) * z.dl2;
	} else if (leg) {
		vec2 st = zone_stretch(z, k, length(q.C.xyz), q.C.w, q.reach);
		st = st.x > st.y ? run : vec2(zone_leg_theta(z.g, st.x), zone_leg_theta(z.g, st.y));
		float psi = k == 1 ? z.at2.x - turn : turn - zone_at3(z).x;
		vec2 pl, se;
		s = psi / (2.0 * z.g.f0.x);
		NEAR_LOOP for (int m = 0; m < 5; m++) {
			s = clamp(s, 0.0, z.g.xL);
			geo_leg_at(z.g, s, pl, se);
			s -= (pl.x - psi) / (2.0 * geo_F(z.g.b, min(se.x * se.x, 0.5)).x);
		}
		s = clamp(s, min(st.x, st.y), max(st.x, st.y));
	}
	if (k != 2) s = clamp(s, least, most);
	NEAR_LOOP for (int m = 0; m < 6; m++) {
		zone_point(z, k, s, p, dp, len);
		if (m < 5 && k != 2) s = clamp(s + dot(to - p, dp) / max(dot(dp, dp), GEO_TINY20), least, most);
	}
	float passes = dot(to - p, normalize(cross(geo_normal(vec4(p.xy, 0.0, p.z)).xyw, dp)));
	// the body is no further along the way from there, whatever the plane: that is t = -1..1
	float half_ = (1.15 * q.reach + q.slack) / length(dp), bent = 0.0;
	if (leg) {
		vec2 w = clamp(vec2(s - half_, s + half_), 0.0, z.g.xL);
		s = 0.5 * (w.x + w.y);
		half_ = max(0.5 * (w.y - w.x), 1e-6);
		// so that the metres go evenly with t
		bent = -0.5 * half_ * (zone_leg_speed(z, s + 0.5 * half_) - zone_leg_speed(z, s - 0.5 * half_)) / zone_leg_speed(z, s);
	}
	// through the way at Chebyshev's four places
	vec4 c0, c1, c2, c3;
	NEAR_LOOP for (int m = 0; m < 4; m++) {
		float t = m == 0 ? -0.9238795 : (m == 1 ? -0.3826834 : (m == 2 ? 0.3826834 : 0.9238795));
		zone_point(z, k, s + t * (go * half_ + t * bent), p, dp, len);
		vec4 at = vec4(p, len);
		if (m == 0) c0 = at;
		else if (m == 1) c1 = at;
		else if (m == 2) c2 = at;
		else c3 = at;
	}
	vec4 far = 0.5 * (c3 + c0), near = 0.5 * (c2 + c1), dfar = 0.5 * (c3 - c0) / 0.9238795, dnear = 0.5 * (c2 - c1) / 0.3826834;
	vec4 a2 = (far - near) * 1.41421356, a3 = (dfar - dnear) * 1.41421356;
	vec2 ends;
	zone_point(z, k, run.x, p, dp, ends.x);
	zone_point(z, k, run.y, p, dp, ends.y);
	uint at = ZONE_WAY * n + 5u * j;
	ways[at] = near - 0.1464466 * a2;
	ways[at + 1u] = dnear - 0.1464466 * a3;
	ways[at + 2u] = a2;
	ways[at + 3u] = a3;
	ways[at + 4u] = vec4(ends, passes, winds);
}

#elif defined(ZONE_CELLS)
// ZONE_GROUP stretches a workgroup, an invocation each corner of their cells
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared uint s_first[ZONE_GROUP];
// Round the eye's direction a cell is so wide at the most, and by its span's level half as wide, a quarter and so on: its edges round are straight and bow
// in from the ring, by less than half a pixel or a third of how far its span is from where the rays part
const float ZONE_ROUND = 0.392699082;
const int ZONE_LEVELS = 3;
int zone_level(vec2 chi, vec2 parts) {
	vec2 lo = abs(chi.x - parts), hi = abs(chi.y - parts), sc = geo_sincos(0.5 * (chi.x + chi.y));
	float off = min(min(lo.x, lo.y), min(hi.x, hi.y));
	return clamp(int(ceil(0.5 * log2(ZONE_ROUND * ZONE_ROUND * max(abs(sc.x * sc.y), 0.02) / (8.0 * max(0.3 * off, 5e-4))))), 0, ZONE_LEVELS - 1);
}
// What the three rays have, by the powers of x, the place across the span, -1..1
vec4 p0[4], p1[4], p2[4], o0, o1, o2;
float middle, half_;
mat4 to_body;           // the eye's direction, the body's side of it, the third one and w, by the body's axes
vec4 centre;
// The ray in the direction D (along the eye's direction, to the body's side of it, and the third way; of any length): x, and how far round that is
float zone_across(vec3 D, out vec2 round_) {
	float r = length(D.yz);
	round_ = r > 1e-7 ? D.yz / r : vec2(1.0, 0.0);
	return (geo_atan2(r, D.x) - middle) / half_;
}
// The way there: its place next to the body, from the centre, by the body's axes; the metres on there and where its piece starts and ends
void zone_there(vec3 D, out vec4 a, out vec3 m) {
	vec2 cs;
	float x = zone_across(D, cs);
	vec4 k = p0[0] + x * (p1[0] + x * p2[0]);
	a = to_body * vec4(k.x, cs * k.y, k.z) - centre;
	m = vec3(k.w, (o0 + x * (o1 + x * o2)).xy);
}
float zone_winds(float x) { return o0.w + x * (o1.w + x * o2.w); }
// How far off the body's centre the way passes there, whichever turn it is
float zone_beside(float x) {
	float by = o0.z + x * (o1.z + x * o2.z), each = abs(zone_winds(x));
	return abs(each > 0.0 ? by - each * floor(by / each + 0.5) : by);
}
void main() {
	uint q_ = gl_LocalInvocationIndex >> 2, n = ZONE_GROUP * LIST_GROUP + q_;
	int j = int(gl_LocalInvocationIndex & 3u), across = 0, level = 0;
	bool here = n < min(zn.list[3], uint(fovp.room.z));
	uint code = here ? zn.at[n].x : 0u, i = code & 15u, v = code >> 7 & 1u, bin = code >> 10;
	vec4 e = EYE(0, v);
	ZoneBody q = zone_body(i, e.yzw);
	bvec2 coarser = bvec2(false);
	vec2 xs = vec2(1.0, -1.0), wide = vec2(0.0);
	float each = ZONE_ROUND;
	if (here) {
		vec2 parts = EYE_ENDS(0, v).zw, chi = zone_span_chi(v, bin);
		for (uint m = 0u; m < 4u; m++) {
			vec4 a = ways[ZONE_WAY * n + m], b = ways[ZONE_WAY * n + 5u + m], c = ways[ZONE_WAY * n + 10u + m];
			p0[m] = b;
			p1[m] = 0.5 * (c - a);
			p2[m] = 0.5 * (a + c) - b;
		}
		vec4 a = ways[ZONE_WAY * n + 4u], b = ways[ZONE_WAY * n + 9u], c = ways[ZONE_WAY * n + 14u];
		o0 = b;
		o1 = 0.5 * (c - a);
		o2 = 0.5 * (a + c) - b;
		middle = 0.5 * (chi.x + chi.y);
		half_ = 0.5 * (chi.y - chi.x);
		level = zone_level(chi, parts);
		if (level > 0) coarser = bvec2(bin > 0u && zone_level(zone_span_chi(v, bin - 1u), parts) < level, bin + 1u < ZONE_BINS && zone_level(zone_span_chi(v, bin + 1u), parts) < level);
		each = ZONE_ROUND * exp2(-float(level));
		// between which of its rays the body may be
		vec2 sc = geo_sincos(middle), found = vec2(2.0, -2.0);
		float bow = abs(sc.x * sc.y) * each * each * 0.125 / half_, turns = min(abs(a.w), min(abs(b.w), abs(c.w)));
		// (a way that winds comes by again a turn on: more than half of that apart between the places asked, and any may)
		bool any_ = turns > 0.0 && 0.5 * (abs(o1.z) + 2.0 * abs(o2.z)) > turns;
		for (int m = -1; m <= 8; m++) {
			float x = float(m) * 0.25 - 1.0;
			if (any_ || zone_beside(x) - q.slack - 0.13 * (abs(o1.z) + 2.0 * abs(o2.z)) < q.reach) found = vec2(min(found.x, x), max(found.y, x));
		}
		if (found.x <= found.y) xs = clamp(found + vec2(-0.25 - bow, 0.25 + bow), -1.0, 1.0);
		if (xs.x < xs.y) {
			across = 8 << level;
			wide = vec2(GEO_PI);
			if (!q.one) {
				// and how far round there: by a line over what that is at its ends and between
				vec3 w = vec3(0.0);
				for (int m = 0; m < 3; m++) {
					float x = mix(xs.x, xs.y, 0.5 * float(m)), by = any_ ? 0.0 : min(max(zone_beside(x) - q.slack, 0.0), q.reach);
					float a = geo_asin(min(sqrt((q.reach - by) * (q.reach + by)) / q.side, 1.0));
					w += a * vec3(m == 0, m == 1, m == 2);
				}
				wide = min(w.xz + 1.3 * max(w.y - 0.5 * (w.x + w.z), 0.0) + 0.01, vec2(GEO_PI));
				across = min(across, int(ceil(max(wide.x, wide.y) / each)));
			}
			if (j == 0) {
				const uint per = uint(ZONE_QUADS);
				uint first = atomicAdd(cells, 2u * uint(across));
				atomicAdd(cmd[1], (min(first + 2u * uint(across), uint(CELL_ROOM)) + per - 1u) / per - (min(first, uint(CELL_ROOM)) + per - 1u) / per);
				s_first[q_] = first;
			}
		}
	}
	barrier();
	if (across == 0) return;
	vec3 t = q.C.xyz - q.along * e.yzw;
	t = q.side > 1e-6 * q.reach ? t / ((code >> 8 & 1u) != 0u ? -q.side : q.side) : normalize(cross(e.yzw, abs(e.w) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	vec3 u = cross(e.yzw, t);
	mat4 axes = mat4(zb.body[ZONE_BODY * i + 2u], zb.body[ZONE_BODY * i + 3u], zb.body[ZONE_BODY * i + 4u], zb.body[ZONE_BODY * i + 5u]);
	to_body = transpose(axes) * mat4(vec4(e.yzw, 0.0), vec4(t, 0.0), vec4(u, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	centre = q.C * axes;
	// Each row's rays are as long as from the eye to what they see, if space were flat: so a cell is flat, and what they see goes evenly over it
	vec2 low = geo_sincos(middle + xs.x * half_), high = geo_sincos(middle + xs.y * half_);
	vec2 off = vec2(abs(p0[0].y + xs.x * (p1[0].y + xs.x * p2[0].y)), abs(p0[0].y + xs.y * (p1[0].y + xs.y * p2[0].y)));
	high *= clamp(off.y * max(low.x, 1e-6) / max(off.x * high.x, 1e-9), 0.25, 4.0);
	bool upper = j >= 2;
	NEAR_LOOP for (int m = -across; m < across; m++) {
		uint at = s_first[q_] + uint(m + across);
		if (at >= uint(CELL_ROOM)) break;
		// The corners if it goes on to the round's places on both sides. Of a finer one every other is on its neighbour's straight edge
		vec2 a = geo_sincos(float(m) * each).yx, b = geo_sincos(float(m + 1) * each).yx;
		vec2 in_ = (m & 1) != 0 ? vec2(geo_cos(each), 1.0) : vec2(1.0, geo_cos(each)), lower_in = coarser.x && xs.x == -1.0 ? in_ : vec2(1.0), upper_in = coarser.y && xs.y == 1.0 ? in_ : vec2(1.0);
		vec3 c0 = vec3(low.y, low.x * a * lower_in.x), c1 = vec3(low.y, low.x * b * lower_in.y), c2 = vec3(high.y, high.x * a * upper_in.x), c3 = vec3(high.y, high.x * b * upper_in.y);
		// how far off even it goes: half way round, and half way across
		vec4 a0, a1, a2, a3, al, ah, am;
		vec3 m0, m1, m2, m3, ml, mh, mm;
		zone_there(c0, a0, m0);
		zone_there(c1, a1, m1);
		zone_there(c2, a2, m2);
		zone_there(c3, a3, m3);
		zone_there(c0 + c1, al, ml);
		zone_there(c2 + c3, ah, mh);
		zone_there(c0 + c1 + c2 + c3, am, mm);
		vec4 round_a = 0.5 * (al + ah - 0.5 * (a0 + a1 + a2 + a3)), across_a = am - 0.25 * (a0 + a1 + a2 + a3) - round_a;
		vec3 round_m = 0.5 * (ml + mh - 0.5 * (m0 + m1 + m2 + m3)), across_m = mm - 0.25 * (m0 + m1 + m2 + m3) - round_m;
		// This corner is on that edge where the body's reach ends
		float w = upper ? wide.y : wide.x, uu = clamp(((j & 1) == 0 ? -w : w) / each - float(m), 0.0, 1.0);
		vec3 D = upper ? mix(c2, c3, uu) : mix(c0, c1, uu), ms;
		vec4 as;
		vec2 cs;
		zone_there(D, as, ms);
		as -= 4.0 * uu * (1.0 - uu) * round_a;
		ms -= 4.0 * uu * (1.0 - uu) * round_m;
		float x = zone_across(D, cs);
		vec4 k1 = p0[1] + x * (p1[1] + x * p2[1]), k2 = p0[2] + x * (p1[2] + x * p2[2]), k3 = p0[3] + x * (p1[3] + x * p2[3]);
		vec4 b1 = to_body * vec4(k1.x, cs * k1.y, k1.z), b2 = to_body * vec4(k2.x, cs * k2.y, k2.z), b3 = to_body * vec4(k3.x, cs * k3.y, k3.z);
		vec4 ray = vec4((e.x < 0.0 ? -1.0 : 1.0) * D.x, D.y * t + D.z * u);
		int col = int(at % uint(ZONE_QUADS)), of_row = int(at / uint(ZONE_QUADS));
		ivec2 to = ivec2(ZONE_CELL * col + 4 * j, of_row), half_to = ivec2(ZONE_HALVES * col, of_row);
		imageStore(cells_img, to, vec4(dot(ray, EYE(1, v)), dot(ray, EYE(2, v)), dot(ray, EYE(3, v)), uu));
		imageStore(cells_img, to + ivec2(1, 0), as);
		imageStore(cells_img, to + ivec2(2, 0), b1);
		imageStore(cells_img, to + ivec2(3, 0), vec4(ms, k1.w));
		imageStore(halves_img, half_to + ivec2(2 * j, 0), b2);
		imageStore(halves_img, half_to + ivec2(2 * j + 1, 0), b3);
		imageStore(halves_img, half_to + ivec2(8 + j, 0), j == 0 ? round_a : (j == 1 ? across_a : j == 2 ? vec4(round_m, zone_winds(xs.x)) : vec4(across_m, zone_winds(xs.y))));
		if (j == 0) imageStore(cells_img, to + ivec2(16, 0), vec4(float(i), float(v), fovp.frame.x, 0.0));
	}
}
#endif
