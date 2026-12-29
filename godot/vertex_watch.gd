class_name VertexWatch
extends CompositorEffect
## Are the zone's bodies drawn where their light comes from, each of them, in both eyes? Every vertex the zone's
## meshes are about to draw, each frame, on this GPU: taken from all that ZoneSections has just made (the lists and
## their draw commands, the nodes, the ways, the ribbons) as the vertex shader takes it (body.gdshaderinc,
## ZONE), then judged by what the game was given and none of that: the bodies and the head by who placed them
## (expect), the eyes by Godot's own view of the frame, carried from the head along geodesics on the CPU.
##
## A vertex thrown aside draws a huge sharp shape across the view for a frame. That was issue #77: a
## section's steps that did not settle, where the eye's line to the throat's centre passes by a cube's corner
## or edge. The shape has the body's own colour, so PixelWatch can't tell it from a body, and how often it
## happens differs from GPU to GPU. A good node with a bad way to it draws the same shape, so what is judged
## is the place in the view, not only the node:
##   its point lies on the surface of the body, also by the axes it is shaded with, and
##   the light that leaves that point for the eye comes in along the vertex's direction: of the rays launched
##   ANGLE to either side of it one passes the point on one side and one on the other (their turns by the
##   closed forms and the sweep table, geo_between: no search, nothing of ZoneSections'). So the
##   vertex is within ANGLE of its true place;
##   its distance, by which bodies hide one another, is that way's length.
## A body that is not drawn has no bad vertex. So for each image of each body the watch also finds where the light
## from its middle, and from points inside it round the middle, comes in (AIM: by halving the angle, on the same
## closed forms), and if that is in the picture and the image is as thick as the game draws them from, a triangle has to be
## there.
## And the triangles: vertices each in its place and joined wrong draw the same shape, across a ring of an image.
## What the game's own vertex program then makes of the same numbers it can't tell. That is asked of the pixels: PixelWatch, with the
## places from here (AIM), and zone_mark.gdshaderinc.
## Not judged: the bodies in the flat universes, the tail of the images (zone_tail.gdshader), the beams and the
## field lines; nor looked for, a body that peeks into the picture by its edge alone, none of those points in it.

# Off the body's surface at most, of its radius or half size: a ball's, a cube's. Where the eye's line to the throat's centre
# runs just under a cube's face, the nodes beside that line stay on it, up to 3 mm under the face (zc_on_cube says why)
const SURFACE := [0.005, 0.01]
const ANGLE := 5e-4             # rad: under half a pixel at the middle of the headset's picture (ref/test_gpu.py, DIRECTION)
const OWN := """
	vec4 eye[2];            // l, n
	vec4 axes[6];           // the camera's right, up, back carried to each eye
	mat4 inv_view;
	vec4 eye_off[2];
	mat4 proj[2];
	vec4 px;                // a pixel's angle at the middle of each eye's picture
	vec4 count;             // balls, cubes
"""                             # then the bodies (JUDGE)
const PLACE := 0.002            # or as far aside at the body, of its radius or half size: beside a near one the angle is nothing
const LENGTH := 0.01            # of the length
const AIMS := 7                 # JUDGE's
const AIMS_ALL := AIMS * 2 * Renderer.BODY_SLOTS * Renderer.ZONE_IMAGES     # both eyes'
const TABLES := """
#version 450
// counted by group: balls in the left eye, in the right, cubes likewise
layout(set = 0, binding = 8, std430) buffer Out { uint id, want, seen, held, gone_held, worst[2], pad;
	uint vertices[4], nan[4], off[4], doubt[4], images[4], gone[4]; float first[16]; float gone_first[5]; } o;
// The lists' instances (the draw commands' second number: the general program's lists, the cylinder's),
// LISTS_N first instances of each list among all, and the dispatch
layout(set = 0, binding = 9, std430) buffer Args { uint count[2 * LISTS_N]; uint first[2 * LISTS_N + 1]; uint x, y, z; } a;
// a list's mesh: columns, rows, both in the nodes' steps, and its first row in a slot (Renderer.ZONE_LODS)
const int COLUMNS[] = int[](%s), ROWS[] = int[](%s), COLUMN[] = int[](%s), ROW[] = int[](%s), ROW0[] = int[](%s);
"""
const COUNT := """
layout(local_size_x = 1) in;
void main() {
	uint n = 0u, vertices = 0u;
	for (int k = 0; k < 2 * LISTS_N; k++) {
		a.first[k] = n;
		n += a.count[k];
		vertices += a.count[k] * uint((COLUMNS[k % LISTS_N] + 1) * (ROWS[k % LISTS_N] + 1));
	}
	a.first[2 * LISTS_N] = n;
	a.x = n;
	a.y = 1u;
	a.z = 2u;
	o.want = 2u * vertices;
}
"""
# What AIM, CHECK and TALLY share.
const JUDGE := """
layout(set = 0, binding = 0) uniform sampler2D g_tab;
// ZoneSections' Params (zone_sections.gdshaderinc), as far as this reads them: the space, and the head as
// the materials have it
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 prof, prof2, tabx, head_nl, head_p, head_fr[3], floor_;
} zp;
// what the watch was told (expect), and the eyes as Godot draws them
layout(set = 0, binding = 2, std140) uniform Own { %s	vec4 body[4 * BODY_SLOTS];  // centre, two axes, (size)
} own;
layout(set = 0, binding = 10, std430) buffer Aims { vec4 aim[]; };      // AIMS an image: where the light comes in from, by the camera; w: a triangle has to be there, 2: and its body has to be seen there
layout(set = 0, binding = 11, std430) buffer Covers { uint cover[]; };  // a bit an aim, and from PIECES on one an eighth of the mesh drawn
const int PIECES = 8;
const int AIMS = 7;
int aims_of(int z, int slot, int image) { return (z * BODY_SLOTS + slot) * ZONE_IMAGES + image; }
// the vertex shader's, by its names (body.gdshaderinc)
layout(set = 0, binding = 3) uniform sampler2D zone_list;
layout(set = 0, binding = 4) uniform sampler2DArray zone_nodes;
layout(set = 0, binding = 5) uniform sampler2DArray zone_cull;
layout(set = 0, binding = 6) uniform sampler2DArray zone_paths;
layout(set = 0, binding = 7) uniform sampler2DArray zone_ribbons;
layout(push_constant, std430) uniform Push { int slot_rows; float angle, place, length_, surface[2], pad0, pad1; } p;
#define g_prof zp.prof
#define g_prof2 zp.prof2
#define g_tabx zp.tabx
#define head_l zp.head_nl.w
#define head_n zp.head_nl.xyz
#define head_f zp.head_fr
#define head_pos zp.head_p.xyz
#define g_lift zp.floor_.x
%s
%s

// Not own.eye[z]: the branches go by |l| so many at a time that the headset's compiler took the eye's at the
// body's index for some, and whole bodies were missing for the judge (tools/ir3_wrong_index.patch)
vec4 own_eye(int z) { return z == 0 ? own.eye[0] : own.eye[1]; }

// ---------------------------------------------------------------- the judge's own: the eye and the point
float side, le, dre, re;            // the eye's side, |l|, r - rho0, r
float lp, alp, drp, rp;             // the point's l as the eye's side counts it, |l|, r - rho0, r
float a_min, A1;                    // the launch off the radial inward that grazes the throat, and the point's sphere
bool outward, across;               // the point is farther out than the eye; every ray to it passes it once (geo_see_to's cross_)
bool doubt;                         // a ray's numbers came out none
vec4 j_turn, j_len;                 // what it went by, for the log: the rays' turns about target, their lengths about len

void judge_point(float l) {
	lp = side * l;
	alp = abs(lp);
	drp = geo_dr(alp);
	rp = g_prof.x + drp;
	outward = lp >= le;
	float dr0 = 2.0 * g_prof.y * g_prof2.y, rmin = g_prof2.z;
	across = lp <= 0.0 || drp <= dr0;
	a_min = geo_atan2(rmin, sqrt(max((dre - dr0) * (re + rmin), 0.0)));
	A1 = across ? a_min : geo_atan2(rp, sqrt(max((dre - drp) * (re + rp), 0.0)));
}

// The rays from the eye to the point's |l|, by their turn round the centre on the way, which grows with q:
// q is the angle off the radial toward that sphere; inward, those that pass it on their way in, then from q = A1 on
// those that turn at the throat and come back to it, launched 2 A1 - q off the radial. The turn, the
// length and the impact at q; false where no ray gets there, the turn being past any bound.
bool judge_ray(float q, out vec3 way) {
	way = vec3(0.0);
	q = max(q, 0.0);
	float ang = q;
	bool turned = false;
	if (outward) {
		if (q >= (dre > 2.0 * g_prof.y * g_prof2.y ? GEO_PI - a_min : 0.5 * GEO_PI)) return false;
		turned = q > 0.5 * GEO_PI;
	} else if (q >= A1) {
		ang = 2.0 * A1 - q;
		if (across || ang <= a_min) return false;
		turned = true;
	}
	vec2 sc = geo_sincos(ang);
	float b = re * sc.x;
	float gap_e = re * sc.y * sc.y / (1.0 + sc.x);      // re - b
	float bmr = dre - gap_e;                            // b - rho0
	float sigma = geo_sigma(bmr);
	if (turned && sigma < g_prof2.y || !turned && !outward && across && sigma >= g_prof2.y) return false;
	float gap_p = max(abs(drp) < abs(dre) ? drp - bmr : (drp - dre) + gap_e, 0.0);
	vec2 s;
	if (turned || !outward && lp < 0.0) {
		float o_ = geo_origin(b, sigma);
		s = geo_between(b, sigma, o_, 0.0, le, gap_e, true) + geo_between(b, sigma, o_, 0.0, alp, gap_p, true);
	} else if (outward) {
		s = geo_between(b, sigma, le, gap_e, alp, gap_p, false);
	} else {
		s = geo_between(b, sigma, alp, gap_p, le, gap_e, false);
	}
	if (!geo_finite(s.x + s.y)) doubt = true;
	way = vec3(s, b);
	return true;
}

// Whether the rays within the tolerance of q pass the point, turned by target, on either side, and the way's
// length is len. By Clairaut a ray's length to a sphere grows by b for each radian its turn does.
bool judge_between(float q, float target, float slack, float len) {
	vec3 lo, hi;
	bool bounded = true, under = false, over_ = false;
	// one of them that grazes the zone's edge by float32's last digit has a turn off by a thousandth: then one nearer
	for (int i = 0; i < 3 && !under; i++) under = judge_ray(q - p.angle / float(1 << i), lo) && lo.x - slack <= target;
	for (int i = 0; i < 3 && !over_; i++) {
		bounded = judge_ray(q + p.angle / float(1 << i), hi);
		over_ = !bounded || hi.x + slack >= target;
	}
	j_turn = vec4(lo.x, target, bounded ? hi.x : -1.0, q);
	j_len = vec4(lo.y, len, hi.y, slack);
	if (!under || !over_) return false;
	float more = max(target - lo.x, 0.0), over = p.length_ * len + slack * rp;
	float b1 = bounded ? hi.z : g_prof2.z;
	float top = outward && abs(q - 0.5 * GEO_PI) < p.angle ? re : max(lo.z, b1);
	return len >= lo.y + more * min(lo.z, b1) - over && len <= lo.y + more * top + over;
}

// D: the vertex's direction at the eye en, a unit tangent vector; P its point, image j of it, len away.
// How far off the surface a point q off the centre is, of the size: a cube's by its axes, the largest slab.
float off_surface(vec4 q, float size, bool cube, vec4 E1, vec4 E2, vec4 E3) {
	vec3 box = abs(vec3(dot(q, E1), dot(q, E2), dot(q, E3)));
	return abs((cube ? max(box.x, max(box.y, box.z)) : length(q)) / size - 1.0);
}

bool judge(vec4 D, vec3 en, vec4 P, vec3 t, int j, float len, float size) {
	vec3 n;
	judge_point(geo_l_of(P, n));
	float c = dot(en, n);
	vec3 off = n - c * en;
	off -= dot(off, en) * en;                           // beside the axis the first difference keeps few digits
	float sd = length(off);
	vec3 u = sd > 1e-6 ? off / sd : t;                  // on the axis every azimuth is the point's
	float alpha = geo_atan2(sd, c);
	float target = alpha + 2.0 * GEO_PI * float(j / 2);
	if ((j & 1) == 1) {
		u = -u;
		target = 2.0 * GEO_PI * float(j / 2 + 1) - alpha;
	}
	vec3 round_ = D.yzw - dot(D.yzw, en) * en;
	float aside = abs(dot(round_, cross(en, u))), along = dot(round_, u);
	float place = p.place * size;
	// out of the plane through the centre: as an angle, or as far as it takes the ray aside where the point is
	j_turn = vec4(aside, along, side * D.x, sd);
	j_len = vec4(rp, len, size, -9.0);
	if (aside > p.angle && aside * rp * sd > place * length(round_)) return false;
	// within that it goes round the centre with all of its part across the radial, whichever way u points
	along = (along < 0.0 ? -1.0 : 1.0) * length(round_);
	float slack = place / rp;
	if (le <= g_prof.z && alp <= g_prof.z) {
		// on the cylinder unrolled the ray is straight
		vec2 to = vec2(lp - le, g_prof.x * target);
		float d = length(to), forth = side * D.x;
		return forth * to.x + along * to.y >= 0.0 && abs(forth * to.y - along * to.x) <= p.angle * d + place
				&& abs(len - d) <= p.length_ * d + place;
	}
	float q = geo_atan2(along, outward ? side * D.x : -side * D.x);
	return judge_between(q, target, slack, len) || !outward && !across && judge_between(2.0 * A1 - q, target, slack, len);
}

void judge_eye(int z) {
	float el = own_eye(z).x;
	side = el < 0.0 ? -1.0 : 1.0;
	le = abs(el);
	dre = geo_dr(le);
	re = g_prof.x + dre;
}

// The other way about: where the light comes in from the point at l, lq as the eye's side counts it, by the image that
// turns round the centre by target toward u. The direction at the eye, a unit tangent vector; the way's length;
// at the point, the part of the ray across the radius and whether l grows along it (going, as the eye's side counts l).
int lost_ = 0;                      // directions judge_aim could not make sure of
vec4 judge_aim(float lq, float target, vec3 u, out float len, out float sine, out float going) {
	if (target < 0.0) {
		target = -target;
		u = -u;
	}
	judge_point(side * lq);
	if (le <= g_prof.z && alp <= g_prof.z) {
		vec2 to = vec2(lp - le, g_prof.x * target);
		len = length(to);
		sine = to.y / len;
		going = to.x < 0.0 ? -1.0 : 1.0;
		return vec4(side * to.x, to.y * u) / len;
	}
	// A ray that grazes a sphere it is asked about can come out wrong in float32, and one such on the way down would send
	// the search to the wrong half. So what it finds has to be between two rays that pass the point on either side;
	// if it is not, again by other rays; else not known (doubt)
	float lo = 0.0;
	vec3 way = vec3(0.0), w;
	bool found = false;
	for (int k = 0; k < 6 && !found; k++) {
		float hi = (outward ? GEO_PI : (across ? a_min : 2.0 * A1 - a_min)) * (1.0 + 0.0137 * float(k));
		lo = 0.0;
		for (int i = 0; i < 32; i++) {
			float mid = 0.5 * (lo + hi);
			if (judge_ray(mid, w) && w.x < target) {
				lo = mid;
				way = w;
			} else {
				hi = mid;
			}
		}
		if (way.y == 0.0 && judge_ray(hi, w)) way = w;     // all but on the axis
		for (int i = 0; i < 3 && !found; i++) {
			float d = 4e-5 / float(1 << i);             // rad: a twentieth of a pixel, the thickness hangs on it
			vec3 a, b;
			found = (lo <= d || judge_ray(lo - d, a) && a.x <= target) && (!judge_ray(lo + d, b) || b.x >= target) && geo_finite(way.x + way.y);
		}
	}
	if (!found) lost_++;
	bool back = !outward && lo >= A1;
	vec2 sc = geo_sincos(back ? 2.0 * A1 - lo : lo);
	len = way.y;
	sine = min(way.z / rp, 1.0);
	going = outward || back ? 1.0 : -1.0;
	return vec4(side * (outward ? sc.y : -sc.y), sc.x * u);
}
"""
# A lane an image of a body given and an eye.
const AIM := """
layout(local_size_x = 16) in;
const float PART = 0.7;         // of the size: this far from the middle a point is still inside, a cube too
const float ALONG[] = float[](-0.95, -0.5, 0.5, 0.95);      // and these, the way an image is longest: only an end of it may be in the picture
const float SEEN_PX = 6.0;      // an image so thick shows pixels wherever the points to either side of its middle are
const float SURE = 1.2;         // of the thickness the game draws an image from (ZoneSections.CULL_PX): by this measure, this much more
void main() {
	int s = int(gl_GlobalInvocationID.x) / ZONE_IMAGES, j = int(gl_GlobalInvocationID.x) % ZONE_IMAGES, z = int(gl_GlobalInvocationID.y);
	if (s >= BODY_SLOTS || z > 1) return;
	int at = aims_of(z, s, j);
	cover[at] = 0u;
	for (int k = 0; k < AIMS; k++) aim[AIMS * at + k] = vec4(0.0);
	if (s >= int(own.count.x + own.count.y)) return;
	judge_eye(z);
	vec3 en = own_eye(z).yzw, n;
	vec4 C = own.body[4 * s];
	float size = own.body[4 * s + 3].x, part = PART * size;
	// from inside a body, or beside it, its images are no patches of the view
	if (length(zone_point(own_eye(z).x, 0.0, en, en) - C) < 0.05 + (s >= int(own.count.x) ? 1.8 : 1.05) * size) return;
	float lq = side * geo_l_of(C, n);
	vec3 off = n - dot(n, en) * en;
	float sd = length(off);
	vec3 u = sd > 1e-6 ? off / sd : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	bool odd = (j & 1) == 1;
	float turns = 2.0 * GEO_PI * float(odd ? j / 2 + 1 : j / 2), alpha = geo_atan2(sd, dot(n, en)), target = odd ? turns - alpha : turns + alpha;
	float len[AIMS], sine, going, l_, s_, g_;
	vec4 D[AIMS];
	D[0] = judge_aim(lq, target, odd ? -u : u, len[0], sine, going);
	float r = rp;
	// to either side of the ray, in its plane: across it, for along it nothing moves in the view
	vec2 across_ = part * vec2(-sine, going * sqrt(max(1.0 - sine * sine, 0.0)) / r);
	D[1] = judge_aim(lq + across_.x, target + across_.y, odd ? -u : u, len[1], s_, g_);
	D[2] = judge_aim(lq - across_.x, target - across_.y, odd ? -u : u, len[2], s_, g_);
	// and out of it
	for (int k = 3; k < AIMS; k++) {
		vec3 n2 = normalize(r * n + ALONG[k - 3] * size * cross(en, u));
		vec3 off2 = n2 - dot(n2, en) * en;
		float sd2 = length(off2), alpha2 = geo_atan2(sd2, dot(n2, en));
		vec3 u2 = sd2 > 1e-6 ? off2 / sd2 : u;
		D[k] = judge_aim(lq, odd ? turns - alpha2 : turns + alpha2, odd ? -u2 : u2, len[k], s_, g_);
	}
	// how thick the image is, as the game takes it (zone_sections.gdshaderinc, IMAGES): across the way round the centre, and
	// along l
	float reach = (s >= int(own.count.x) ? sqrt(3.0) : 1.0) * size, da = min(reach / r, 0.5 * GEO_PI);
	float thick = max(distance(judge_aim(lq, target + da, odd ? -u : u, l_, s_, g_), judge_aim(lq, target - da, odd ? -u : u, l_, s_, g_)),
			distance(judge_aim(lq + reach, target, odd ? -u : u, l_, s_, g_), judge_aim(lq - reach, target, odd ? -u : u, l_, s_, g_)));
	float ahead = dot(D[0], own.axes[3 * z + 2]);
	if (lost_ > 0) {
		atomicAdd(o.doubt[(s >= int(own.count.x) ? 2 : 0) + z], 1u);
		return;
	}
	float pixel = (z == 0 ? own.px.x : own.px.y) * ahead * ahead;
	bool drawn = thick >= SURE * CULL_PX * pixel;
	// light that leaves the zone never comes back: to an eye in it nothing out in a flat universe is before a body all in it, nor is
	// the floor where it is not in the zone. So such a body has to be seen, or another of the zone before it
	bool seen = drawn && thick >= SEEN_PX * pixel && le < g_prof.w && abs(lq) + reach < g_prof.w && g_lift > g_prof2.x;
	for (int k = 0; k < AIMS; k++) {
		vec3 d = vec3(dot(D[k], own.axes[3 * z]), dot(D[k], own.axes[3 * z + 1]), dot(D[k], own.axes[3 * z + 2]));
		vec4 c = own.proj[z] * vec4(own.eye_off[z].xyz + len[k] * d, 1.0);
		bool there = geo_finite(c.x + c.y + c.w) && c.w > 0.0 && max(abs(c.x), abs(c.y)) < 0.99 * c.w;
		if (there && drawn) aim[AIMS * at + k] = vec4(d, seen && k != 3 && k != AIMS - 1 ? 2.0 : 1.0);     // not those by its ends
	}
}
"""
# A workgroup an instance and eye, its lanes the vertices, then the quads between them.
const CHECK := """
layout(local_size_x = 64) in;
shared vec3 s_t[VERTICES];      // its half-surface's direction across the axis
shared vec4 s_p[VERTICES];      // where a vertex is drawn, from the eye by the camera; w: 1 if it is, + 2 if its row is dropped, + 8 (a knot's side + 1)
const float TURN = 0.7;         // the cosine: 45 degrees, columns are some 6 apart, 20 at most
const float SLACK = 1.5;        // pixels: a knot's columns are pulled aside by one at most, a mesh is within a quarter of the outline

bool edge(vec3 a, vec3 b, vec3 d, float way, float slack) {
	vec3 n = cross(a, b - a);
	return way * dot(n, d) >= -slack * length(n);
}

// whether the direction d is within the triangle, or that near it
bool holds(vec3 a, vec3 b, vec3 c, vec3 d, float slack) {
	vec3 m = normalize(a + b + c);
	if (distance(d, m) > slack + max(distance(a, m), max(distance(b, m), distance(c, m)))) return false;
	float way = dot(a, cross(b - a, c - a)) < 0.0 ? -1.0 : 1.0;
	return edge(a, b, d, way, slack) && edge(b, c, d, way, slack) && edge(c, a, d, way, slack);
}

void main() {
	uint i = gl_WorkGroupID.x;
	int z = int(gl_WorkGroupID.z), list = 0;
	while (list < 2 * LISTS_N - 1 && i >= a.first[list + 1]) list++;
	bool cylinder = list >= LISTS_N;                    // ZONE_CYLINDER
	i -= a.first[list];
	list %= LISTS_N;
	int vertices = (COLUMNS[list] + 1) * (ROWS[list] + 1);
	bool cube = list >= CUBES_FROM;
	int eye_row = textureSize(zone_cull, 0).y - 1, body_row = textureSize(zone_list, 0).y - 1;
	// the eye as the judge has it, and as the vertex shader does
	float el = own_eye(z).x, vel;
	vec3 en = own_eye(z).yzw, ven;
	vec4 ex = own.axes[3 * z], ey = own.axes[3 * z + 1], ez = own.axes[3 * z + 2], vx, vy, vz;
	judge_eye(z);
	geo_eye(own.inv_view, own.eye_off[z].xyz, vel, ven, vx, vy, vz);
	if (cylinder) {
		vec4 e = texelFetch(zone_cull, ivec3(0, eye_row, z), 0);
		vel = e.x;
		ven = e.yzw;
		vx = texelFetch(zone_cull, ivec3(1, eye_row, z), 0);
		vy = texelFetch(zone_cull, ivec3(2, eye_row, z), 0);
		vz = texelFetch(zone_cull, ivec3(3, eye_row, z), 0);
	}
	vec4 li = texelFetch(zone_list, ivec2(int(i), list), 0);
	int slot = int(li.x + 0.5), image = int(li.y + 0.5);
	bool known = slot >= (cube ? int(own.count.x) : 0) && slot < int(own.count.x + (cube ? own.count.y : 0.0)) && image >= 0 && image < ZONE_IMAGES && geo_finite(li.x + li.y + li.z);
	if (!known) slot = image = 0;
	vec4 C = texelFetch(zone_list, ivec2(4 * slot, body_row), 0);
	vec4 cull = texelFetch(zone_cull, ivec3(image, slot, z), 0);
	bool drawn = cull.w > 0.5 && all(equal(cull.xyz, C.xyz));
	// one eye's image may be left out for its size, but not for its body being another's
	bool lost = cull.w > 0.5 && !drawn;
	vec4 centre = own.body[4 * slot], b1 = own.body[4 * slot + 1], b2 = own.body[4 * slot + 2];
	float size = own.body[4 * slot + 3].x;
	vec4 b3 = cube ? -geo_cross4(b1, b2, geo_normal(centre)) : vec4(0.0);
	// and as the vertex shader has it
	vec4 e1 = texelFetch(zone_list, ivec2(4 * slot + 1, body_row), 0), e2 = texelFetch(zone_list, ivec2(4 * slot + 2, body_row), 0);
	vec4 e3 = texelFetch(zone_cull, ivec3(4 + slot, eye_row, z), 0);
	float vsize = texelFetch(zone_list, ivec2(4 * slot + 3, body_row), 0).x;
	uint seen = 0u, nan = 0u, off = 0u, doubts = 0u;
	float worst = 0.0;
	for (int v = int(gl_LocalInvocationIndex); v < vertices; v += 64) {
		seen++;
		s_p[v] = vec4(0.0);
		if (!known || lost) { off++; continue; }
		if (!drawn) continue;
		ivec2 node = ivec2(v / (ROWS[list] + 1) * COLUMN[list], v % (ROWS[list] + 1) * ROW[list]);
		node.x += int(li.z);
		if (list == RIBBON) {
			vec4 rr = texelFetch(zone_ribbons, ivec3(node.x, image + ZONE_IMAGES * slot, z), 0);
			int k = v % (ROWS[list] + 1);
			node.y = int((k == 2 ? rr.y : (k == 1 ? rr.z : rr.x)) + 0.5);
		}
		int row = slot * p.slot_rows + ROW0[list] + node.y;
		vec4 na = texelFetch(zone_nodes, ivec3(2 * node.x, row, z), 0);
		vec4 nb = texelFetch(zone_nodes, ivec3(2 * node.x + 1, row, z), 0);
		vec3 t = vec3(na.zw, nb.x);
		float alpha = clamp(na.y, 0.0, GEO_PI);
		vec2 sca = geo_sincos(alpha);
		vec3 pn = sca.y * ven + sca.x * t;
		vec4 P = zone_point(na.x, alpha, ven, t);
		float len, fell_;
		vec4 arrive;
		vec4 dir;
		if (cylinder) {
			bool far = (image & 1) == 1;
			float turn = far ? 2.0 * GEO_PI * float(image / 2 + 1) - alpha : alpha + 2.0 * GEO_PI * float(image / 2);
			float vs = vel < 0.0 ? -1.0 : 1.0;
			dir = geo_see_unrolled(vs, abs(vel), vs * na.x, g_prof.x, ven, far ? -t : t, turn, geo_sincos(turn), len, arrive);
		} else {
			dir = zone_path_see(zone_paths, slot * ZONE_PL, z, vel, ven, na.x, pn, t, alpha, image, len, arrive, fell_);
		}
		vec3 pv = len * vec3(dot(dir, vx), dot(dir, vy), dot(dir, vz));   // from the eye
		float far_ = length(pv);
		float d = max(off_surface(P - centre, size, cube, b1, b2, b3), off_surface(P - C, vsize, cube, e1, e2, e3));
		if (nb.y > 0.5 || !geo_finite(pv.x + pv.y + pv.z + far_ + d + nb.w)) { nan++; continue; }
		worst = max(worst, d);
		pv /= max(far_, GEO_TINY20);
		s_t[v] = t;
		s_p[v] = vec4(pv, 1.0 + (nb.z > 0.5 ? 2.0 : 0.0) + 8.0 * (sign(nb.w) + 1.0));
		doubt = false;
		// a knot's side pulls its vertex aside by as many ZONE_KNOT_PX: more than one is no side
		bool good = d <= p.surface[cube ? 1 : 0] && abs(nb.w) <= 1.0
				&& judge(pv.x * ex + pv.y * ey + pv.z * ez, en, P, t, image, far_, size);
		if (doubt) doubts++;
		else if (!good) off++;
		if (!good && atomicCompSwap(o.held, 0u, 1u) == 0u) {
			vec4 w[4] = vec4[](vec4(float(list + (cylinder ? LISTS_N : 0)), float(slot), float(image), float(z)),
					vec4(vec2(node), el, na.x), j_turn, j_len);
			for (int k = 0; k < 16; k++) o.first[k] = w[k / 4][k % 4];
		}
	}
	atomicAdd(o.seen, seen);
	int group = (cube ? 2 : 0) + z;
	atomicAdd(o.vertices[group], drawn ? seen : 0u);
	atomicAdd(o.nan[group], nan);
	atomicAdd(o.off[group], off);
	atomicAdd(o.doubt[group], doubts);
	atomicMax(o.worst[cube ? 1 : 0], floatBitsToUint(worst));
	barrier();
	if (!known || !drawn) return;
	atomicOr(cover[aims_of(z, slot, image)], 1u << (PIECES + int(li.z) / 8));
	int rows = ROWS[list];
	float slack = SLACK * (z == 0 ? own.px.x : own.px.y);
	// Vertices may each be right and joined wrong. A body's images past the first are rings round the axis, and a triangle
	// to a vertex on the other side of the ring goes across the whole view. So two neighbours, in a column or in the
	// next, are neighbours round the axis too: not TURN apart. (Joined wrong within that they stay in the body's image.)
	uint astray = 0u;
	for (int q = int(gl_LocalInvocationIndex); q < COLUMNS[list] * rows; q += 64) {
		int v = q / rows * (rows + 1) + q % rows;
		ivec4 is = ivec4(int(s_p[v].w), int(s_p[v + 1].w), int(s_p[v + rows + 1].w), int(s_p[v + rows + 2].w));
		if (min(min(is.x, is.y), min(is.z, is.w)) < 1 || ((is.x & is.y & is.z & is.w) & 2) != 0 || is.x / 8 == 2 && is.z / 8 == 0) continue;
		float near_ = min(min(dot(s_t[v], s_t[v + 1]), dot(s_t[v], s_t[v + rows + 1])), dot(s_t[v + 1], s_t[v + rows + 2]));
		if (near_ > TURN) continue;
		astray++;
		if (atomicCompSwap(o.held, 0u, 1u) == 0u) {
			vec4 w[4] = vec4[](vec4(float(list + (cylinder ? LISTS_N : 0)), float(slot), float(image), float(z)), vec4(float(q / rows), float(q % rows), near_, -7.0), vec4(0.0), vec4(0.0));
			for (int i = 0; i < 16; i++) o.first[i] = w[i / 4][i % 4];
		}
	}
	atomicAdd(o.off[group], astray);
	// what of the body's image these triangles cover
	int at = aims_of(z, slot, image);
	vec4 aims[AIMS];
	bool any_ = false;
	for (int k = 0; k < AIMS; k++) {
		aims[k] = aim[AIMS * at + k];
		any_ = any_ || aims[k].w > 0.0;
	}
	if (!any_) return;
	uint bits = 0u;
	for (int q = int(gl_LocalInvocationIndex); q < COLUMNS[list] * rows; q += 64) {
		int v = q / rows * (rows + 1) + q % rows;
		vec4 a = s_p[v], b = s_p[v + 1], c = s_p[v + rows + 1], d = s_p[v + rows + 2];
		if (min(min(a.w, b.w), min(c.w, d.w)) < 0.5) continue;
		ivec4 is = ivec4(int(a.w), int(b.w), int(c.w), int(d.w));
		// the fragment shader's: between a section's parts, and between a knot's two columns
		if (((is.x & is.y & is.z & is.w) & 2) != 0 || is.x / 8 == 2 && is.z / 8 == 0) continue;
		for (int k = 0; k < AIMS; k++) {
			if (aims[k].w > 0.0 && (holds(a.xyz, b.xyz, c.xyz, aims[k].xyz, slack) || holds(b.xyz, d.xyz, c.xyz, aims[k].xyz, slack))) bits |= 1u << k;
		}
	}
	if (bits != 0u) atomicOr(cover[at], bits);
}
"""
# An image looked for and not there.
const TALLY := """
layout(local_size_x = 16) in;
void main() {
	int s = int(gl_GlobalInvocationID.x) / ZONE_IMAGES, j = int(gl_GlobalInvocationID.x) % ZONE_IMAGES, z = int(gl_GlobalInvocationID.y);
	if (s >= BODY_SLOTS || z > 1) return;
	int at = aims_of(z, s, j), group = (s >= int(own.count.x) ? 2 : 0) + z;
	uint asked = 0u;
	for (int k = 0; k < AIMS; k++) asked |= aim[AIMS * at + k].w > 0.0 ? 1u << k : 0u;
	if (asked == 0u) return;
	atomicAdd(o.images[group], 1u);
	uint gone = asked & ~cover[at];
	if (gone == 0u) return;
	atomicAdd(o.gone[group], 1u);
	if (atomicCompSwap(o.gone_held, 0u, 1u) == 0u) {
		o.gone_first[0] = float(s);
		o.gone_first[1] = float(j);
		o.gone_first[2] = float(z);
		o.gone_first[3] = float(gone);
		o.gone_first[4] = float(cover[at] >> PIECES);
	}
}
"""
# Out's words (TABLES)
enum { ID, WANT, SEEN, HELD, GONE_HELD, WORST, VERTICES = 8, NAN_ = 12, OFF = 16, DOUBT = 20, IMAGES = 24, GONE = 28, FIRST = 32, GONE_FIRST = 48, OUT = 53 }
const GROUPS := ["balls left", "balls right", "cubes left", "cubes right"]


## What a frame's check found; the arrays by GROUPS.
class Seen:
	var id: int
	var whole := false              # every vertex drawn was looked at, of all the bodies given
	var vertices := PackedInt32Array([0, 0, 0, 0])      # drawn in that eye
	var no_number := PackedInt32Array([0, 0, 0, 0])     # whose place is not a number: their triangles are missing
	var off := PackedInt32Array([0, 0, 0, 0])           # off their body, or off where the light from it comes in
	var doubt := PackedInt32Array([0, 0, 0, 0])         # not judged: the judge's own numbers failed
	var images := PackedInt32Array([0, 0, 0, 0])        # of the bodies, that have to be in the picture
	var gone := PackedInt32Array([0, 0, 0, 0])          # of them, with no triangle where one has to be
	var eyes := 0.0                 # m: the eyes Godot draws with, one from the other, off the headset's
	var farthest := Vector2.ZERO    # a node from its body's surface, of the body's radius (x: balls) or half size (y: cubes)
	var first := PackedFloat32Array()   # a vertex not good: list (8 on: the cylinder's program), slot, image, eye; node x, y, the
									# eye's l, the node's; the turns: a ray beside it, the point's, a ray on the other side (-1: none gets
									# there), its angle; the lengths likewise, and the slack in turn
	var first_gone := PackedFloat32Array()  # an image not there: slot, image, eye, AIM's points without a triangle as bits,
									# the eighths of its mesh drawn as bits

	func bad() -> bool:
		return sum(no_number) + sum(off) + sum(gone) > 0 or eyes > EYES

	func judged() -> bool:
		return whole and sum(doubt) == 0

	static func sum(n: PackedInt32Array) -> int:
		return n[0] + n[1] + n[2] + n[3]


const EYES := 0.002                 # m
var id := 0                     # the frame's, by whoever drives the scene
var angle := ANGLE
var report: Callable            # (Seen), on the main thread, each frame

var _camera: Camera3D
var _sections: ZoneSections
var _main: Main
var _head := []                 # what expect was told: the head's pose, its place in the room
var _head_at := Vector3.ZERO
var _apart := Vector3.ZERO      # from the left eye to the right, in the room, by the headset
var _count := Vector2i.ZERO     # balls and cubes in the zone
var _bodies := PackedFloat32Array()
var _rd: RenderingDevice
var _shaders := {}
var _pipes := {}
var _nearest: RID
var _linear: RID
var _out: RID
var _args: RID
var _own: RID
var _aims: RID
var _covers: RID


## Each frame from now on, right after ZoneSections (and what spoils its textures: ZoneSpoil).
func watch(main: Main) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_main = main
	_camera = main.camera
	_sections = main.renderer.zone_sections
	var effects := _camera.compositor.compositor_effects
	effects.insert(effects.find(_sections) + 1, self)
	_camera.compositor.compositor_effects = effects


func stop() -> void:
	if _camera == null:
		return
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)
	_camera = null


## What the next frame shows, by whoever places it: the head's pose (l, n, axes) and its place in the room,
## and the bodies, as Bench.extras gives them and in the order the renderer's slots take them.
func expect(head: Array, head_at: Vector3, bodies: Dictionary) -> void:
	_head = head
	_head_at = head_at
	var xr: XRInterface = _main.xr
	_apart = xr.get_transform_for_view(1, Transform3D.IDENTITY).origin - xr.get_transform_for_view(0, Transform3D.IDENTITY).origin
	# which of them are drawn as the zone's (tests/zone_test.gd checks that)
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for b: Array in bodies.balls:
		pos.append(b[0])
		col.append(b[1])
	for c: Array in bodies.cubes:
		cpos.append(c[0])
		axes.append_array([c[1], c[2]])
		ccol.append(c[3])
	var zoned := _main.renderer._zone_bodies(pos, col, cpos, axes, ccol)
	_count = Vector2i.ZERO
	_bodies.clear()
	for i in pos.size():
		if zoned[i] != 0:
			_put([pos[i], Vector4.ZERO, Vector4.ZERO, Vector4(col[i].w, 0.0, 0.0, 0.0)])
			_count.x += 1
	for i in cpos.size():
		if zoned[pos.size() + i] != 0:
			_put([cpos[i], axes[2 * i], axes[2 * i + 1], Vector4(ccol[i].w, 0.0, 0.0, 0.0)])
			_count.y += 1


func _put(rows: Array) -> void:
	for v: Vector4 in rows:
		_bodies.append_array([v.x, v.y, v.z, v.w])


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r: RID in _shaders.values() + [_nearest, _linear, _out, _args, _own, _aims, _covers]:
			if r.is_valid():
				_rd.free_rid(r)


func _build() -> bool:
	_rd = RenderingServer.get_rendering_device()
	var text := func(name: String) -> String: return (load("res://shaders/%s.gdshaderinc" % name) as ShaderInclude).code
	var lods := Renderer.ZONE_LODS
	var ints := func(f: Callable) -> String: return ", ".join(lods.map(func(l: Array) -> String: return str(int(f.call(l)))))
	var kinds := lods.map(func(l: Array) -> int: return l[0])
	var fine := func(l: Array) -> bool: return l[2] == Renderer.ZONE_ROUND
	var across := func(l: Array) -> int: return l[1] / ZoneSections.pieces(lods.find(l))
	var tables := TABLES % [
			ints.call(across),
			ints.call(func(l: Array) -> int: return l[2]),
			ints.call(func(l: Array) -> int: return Renderer.ZONE_AZIMUTHS[l[0]] / l[1]),
			ints.call(func(l: Array) -> int: return 1 if fine.call(l) else Renderer.ZONE_ROUND_COARSE / l[2]),
			ints.call(func(l: Array) -> int: return 0 if fine.call(l) else Renderer.ZONE_ROUND + 1)]
	var most: int = lods.map(func(l: Array) -> int: return (across.call(l) + 1) * (l[2] + 1)).max()
	var defs := "#version 450\n#define LISTS_N %d\n#define CUBES_FROM %d\n#define RIBBON %d\n#define VERTICES %d\n#define CULL_PX %f\n" % [
			lods.size(), kinds.find(1), Renderer.ZONE_RIBBON, most, ZoneSections.CULL_PX]
	tables = tables.replace("#version 450\n", defs + text.call("layout")) + "\n"
	var judge: String = tables + JUDGE % [OWN, text.call("geo"), text.call("zone")]
	var sources := {"count": tables + COUNT, "aim": judge + AIM, "check": judge + CHECK, "tally": judge + TALLY}
	for kind: String in sources:
		var src := RDShaderSource.new()
		src.source_compute = sources[kind]
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("vertex watch (%s): %s" % [kind, spirv.compile_error_compute])
			enabled = false
			return false
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	_nearest = _rd.sampler_create(RDSamplerState.new())
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_linear = _rd.sampler_create(s)
	_out = _rd.storage_buffer_create(4 * OUT)
	var args := PackedByteArray()
	args.resize(4 * (4 * lods.size() + 4))
	_args = _rd.storage_buffer_create(args.size(), args, RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	_own = _rd.uniform_buffer_create(16 * OWN_ROWS)
	_aims = _rd.storage_buffer_create(16 * AIMS_ALL)
	_covers = _rd.storage_buffer_create(4 * AIMS_ALL / AIMS)
	return true


const OWN_ROWS := 2 + 6 + 4 + 2 + 8 + 2 + 4 * Renderer.BODY_SLOTS    # vec4s of Own (JUDGE)

## Own's: the eyes as Godot draws this frame, each carried from the head along the geodesic of its place in the
## room, in float64 (the shaders go by geo_eye's second order), and what expect was told.
func _tell(data: RenderSceneData, size: Vector2) -> float:
	var cam := data.get_cam_transform()
	var eyes := PackedFloat32Array()
	var axes := PackedFloat32Array()
	var offs := PackedFloat32Array()
	var projs := PackedFloat32Array()
	var px := PackedFloat32Array()
	for v in 2:
		var off := data.get_view_eye_offset(v)
		var d := cam * off - _head_at
		var f: Array = _head[2]
		var T: Vector4 = d.x * f[0] + d.y * f[1] + d.z * f[2]
		var at := _main.space.geodesic(_head[0], _head[1], T.normalized(), T.length(), f)
		eyes.append_array([at[0], at[1].x, at[1].y, at[1].z])
		for c: Vector3 in [cam.basis.x, cam.basis.y, cam.basis.z]:
			var A: Vector4 = c.x * at[2][0] + c.y * at[2][1] + c.z * at[2][2]
			axes.append_array([A.x, A.y, A.z, A.w])
		offs.append_array([off.x, off.y, off.z, 0.0])
		var p := data.get_view_projection(v)
		for c: Vector4 in [p.x, p.y, p.z, p.w]:
			projs.append_array([c.x, c.y, c.z, c.w])
		px.append(minf(absf(2.0 / (p.x.x * size.x)), absf(2.0 / (p.y.y * size.y))))
	var view := PackedFloat32Array()
	for c: Vector3 in [cam.basis.x, cam.basis.y, cam.basis.z]:
		view.append_array([c.x, c.y, c.z, 0.0])
	view.append_array([cam.origin.x, cam.origin.y, cam.origin.z, 1.0])
	var own := eyes + axes + view + offs + projs
	own.append_array([px[0], px[1], 0.0, 0.0, _count.x, _count.y, 0.0, 0.0])
	own.append_array(_bodies)
	own.resize(4 * OWN_ROWS)
	_rd.buffer_update(_own, 0, 16 * OWN_ROWS, own.to_byte_array())
	return (cam.basis * (data.get_view_eye_offset(1) - data.get_view_eye_offset(0)) - _apart).length()


func _render_callback(_type: int, render: RenderData) -> void:
	var seen := Seen.new()
	seen.id = id
	var counts := _sections._counts
	if _count == Vector2i.ZERO and counts == _count:
		seen.whole = true
		report.call_deferred(seen)
		return
	var cmds := _sections._cmds
	var buffers := render.get_render_scene_buffers() as RenderSceneBuffersRD
	if _shaders.is_empty() and not _build() or cmds.is_empty() or counts != _count or buffers.get_view_count() != 2:
		report.call_deferred(seen)      # not whole
		return
	var eyes := _tell(render.get_render_scene_data(), Vector2(buffers.get_internal_size()))
	var out := PackedInt32Array([id])
	out.resize(OUT)
	_rd.buffer_update(_out, 0, 4 * OUT, out.to_byte_array())
	for k in cmds.size():
		_rd.buffer_copy(cmds[k], _args, 4, 4 * k, 4)
	var images := Vector3i(Renderer.BODY_SLOTS * Renderer.ZONE_IMAGES / 16, 2, 1)
	_pass("count")
	_pass("aim", images)
	_pass("check")
	_pass("tally", images)
	_rd.buffer_get_data_async(_out, _read.bind(eyes))


## groups: zero: as "count" has written them.
func _pass(kind: String, groups := Vector3i.ZERO) -> void:
	var us: Array[RDUniform] = []
	var add := func(binding: int, type: RenderingDevice.UniformType, ids: Array) -> void:
		var u := RDUniform.new()
		u.binding = binding
		u.uniform_type = type
		for x: RID in ids:
			u.add_id(x)
		us.append(u)
	add.call(8, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [_out])
	add.call(9, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [_args])
	if kind != "count":
		var s := _sections
		add.call(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_linear, s._tab])
		add.call(1, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, [s._ubo])
		add.call(2, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, [_own])
		var textures: Array[RID] = [s._list, s._tex, s._cull, s._path, s._ribbon]
		for k in textures.size():
			add.call(3 + k, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_nearest, textures[k]])
		add.call(10, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [_aims])
		add.call(11, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [_covers])
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[kind], 0, us), 0)
	if kind != "count":
		var push := PackedInt32Array([int(_sections._grid.w)]).to_byte_array()
		push.append_array(PackedFloat32Array([angle, PLACE, LENGTH, SURFACE[0], SURFACE[1], 0.0, 0.0]).to_byte_array())
		_rd.compute_list_set_push_constant(cl, push, push.size())
	if kind == "count":
		_rd.compute_list_dispatch(cl, 1, 1, 1)
	elif groups != Vector3i.ZERO:
		_rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	else:
		_rd.compute_list_dispatch_indirect(cl, _args, 4 * (4 * Renderer.ZONE_LODS.size() + 1))
	_rd.compute_list_end()


func _read(bytes: PackedByteArray, eyes: float) -> void:
	var n := bytes.to_int32_array()
	var seen := Seen.new()
	seen.id = n[ID]
	seen.whole = n[SEEN] == n[WANT]
	seen.eyes = eyes
	seen.vertices = n.slice(VERTICES, VERTICES + 4)
	seen.no_number = n.slice(NAN_, NAN_ + 4)
	seen.off = n.slice(OFF, OFF + 4)
	seen.doubt = n.slice(DOUBT, DOUBT + 4)
	seen.images = n.slice(IMAGES, IMAGES + 4)
	seen.gone = n.slice(GONE, GONE + 4)
	seen.farthest = Vector2(bytes.decode_float(4 * WORST), bytes.decode_float(4 * WORST + 4))
	var f := bytes.to_float32_array()
	seen.first = f.slice(FIRST, FIRST + 16)
	seen.first_gone = f.slice(GONE_FIRST, GONE_FIRST + 5)
	report.call_deferred(seen)
