// The gravity view's field lines (docs/gravity.md, «Показ») over foveation's texture, for field_lines.gd: compute
// shaders' bodies, not a Godot shader's. It puts before it the header (the version and what pass it is: the names in
// capitals below) and the start of foveation.gdshaderinc, whose texture, eyes and warp these passes take.
//
// The lines lie on the surface n.x = 0. A ray keeps to its plane through the throat's centre, and that plane meets
// the surface along one direction +-n of the angular sphere, so the ray crosses the surface each half turn, at an
// angle known beforehand, and only how far along the throat it then is has to be found (line_cross). Every crossing
// is an image of the lines, and no line is drawn as a polygon, which a lens would bend.
// Nor is a line looked for there: they are the level lines of r^2 f' sin^2 a (its root is line_level below), so
// how far a point is from the nearest of them has a closed form. Only the way along a line, for its arrows,
// is an integral: LINE_ARCS works it out once for a shape of the throat, as LINE_LEGS does where a ray is on a fillet.
//
// Then each frame. LINE_RAYS: the crossings of the rays through the corners of the tiles of 8 x 8 texels. LINE_TILES: which of the
// tiles may show a line, and at which half turns, by those. LINE_TEXELS: two rays for each 2 x 2 texels of them, over what the
// texture shows, up to it.

layout(set = 1, binding = 0, std140) uniform Lines {
	vec4 size;          // FieldLines.set_space: their unit and the height of their starts (metres), how many there are
	                    // either side of the one on the axis, |l| the others keep out of
	vec4 s[2];          // line_level of each, the axis's 0 first
} lines;
// s + phi along each line (line_way), at LINE_NODES places even in line_node
#define LINE_NODES 256
layout(set = 1, binding = 1, std430) buffer LineArcs {
	float arcs[];
};
// Where a ray is on a fillet, by its sigma and by how much it still turns to the zone's edge: LEG_COLUMNS columns
// (geo_G_column) of LEG_ROWS, even in the logarithm of 1 + that turn over b / Rout, as is r there: far out the ray all but
// stops turning, over most of a wide fillet. |l| less the cylinder's, and the way to the zone's edge.
// A column's last is how many rows are to 1 of that logarithm: next to the photon sphere rays turn ever longer
#define LEG_COLUMNS uint(2 * GEO_GN + 1)
#define LEG_ROWS 257u
// And the field there, look_field's: at LEG_FIELD places from the cylinder's end on, closest there (line_field)
#define LEG_FIELD 257u
layout(set = 1, binding = 4, std430) buffer LineLegs {
	vec2 leg_field[LEG_FIELD];
	vec2 legs[];            // LEG_ROWS + 1 a column
};
// Half turns after which a crossing is no longer an image: a pixel is far wider there than a line, which fades out before
// (LINE_THIN), but for the axis's in a long throat (line_deep)
#define LINE_LAST 8
// The tiles that may show a line, after LINE_TEXELS' dispatch and their number: x | y << 9 | eye << 18, 1 << 19 if the rays may be
// out of the zone by then, from the 20th bit the half turns at which one may show, and 1 << 28 if the axis's may in the throat's deep part
#define LIST_TILES 4u       // LINE_TEXELS takes a group
layout(set = 1, binding = 2, std430) buffer LineTiles {
	uint texels[4];
	uint tiles[];
} lt;

// Sizes for the video's throat, in metres: on a wider one all of them grow with it (lines.size.x)
const float LINE_WIDTH = 0.03;      // half a line's
const float LINE_RIM = 0.008;       // the dark outline's, so that a line shows on a floor of its colour
const float ARROW_GAP = 1.0;        // along a line between its arrows
const float ARROW_HALF = 0.12;      // half an arrow's length, and half its width
const float LINE_REACH = ARROW_HALF + 2.3 * LINE_RIM;      // nothing of a line is further off it
const vec3 LINE_RIM_COLOUR = vec3(0.02);
const float LINE_GLOW = 1.15;       // how much brighter than the floor at the same g
const vec2 LINE_THIN = vec2(0.2, 0.35);    // m: in pixels this wide there a line fades out, a third of one across and less
const float LINE_NEAR = 0.05;       // m: Main.NEAR

// Where the potential phi = f cos a is among LINE_NODES, 0..1: all of it from the far floor up
float line_node(float phi) {
	float x = phi / (3.0 * lines.size.x);
	return 0.5 + 0.5 * x * inversesqrt(1.0 + x * x);
}

#ifdef LINE_ARCS
// A line (gl_WorkGroupID.x + 1; the axis's own way is |l|). Down it ds = -dphi / |F|, so s + phi changes only where the
// field is not 1 g and has an end however far the floor is.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared float s_rate[LINE_NODES];
void main() {
	uint line = gl_WorkGroupID.x + 1u;
	float c = lines.size.x, s = lines.s[line / 4u][line % 4u];
	for (uint k = gl_LocalInvocationIndex; k < uint(LINE_NODES); k += 64u) {
		float t = 2.0 * float(k) / float(LINE_NODES - 1) - 1.0, x = t / sqrt(max(1.0 - t * t, 1e-12));
		if (abs(x) > 6.0) {
			// the dipole's share of the pull far up and down
			s_rate[k] = -2.0 * g_beta / (9.0 * c * c);
			continue;
		}
		// |l| where the line is at that potential: r^2 f' (1 - (phi / f)^2) grows with it
		float phi = 3.0 * c * x, a = 0.0, b = g_prof.w + abs(phi) + 2.0 * s + g_prof2.x;
		vec2 g;
		float r;
		for (int it = 0; it < 32; it++) {
			float m = 0.5 * (a + b);
			r = geo_r(m);
			g = look_field(m, r);
			float f = exp(g.x);
			if (r * g.y * (f - phi * (phi / f)) < s * s) a = m;
			else b = m;
		}
		float f = exp(g.x), ca = clamp(phi / f, -1.0, 1.0);
		float pull = f / r * length(vec2(g.y * ca, sqrt((1.0 - ca) * (1.0 + ca))));
		s_rate[k] = 3.0 * c * (1.0 + x * x) * sqrt(1.0 + x * x) * (1.0 - 1.0 / pull);
	}
	barrier();
	if (gl_LocalInvocationIndex != 0u) return;
	uint row = uint(LINE_NODES) * (line - 1u);
	float sum = 0.0, y = float(line) * c, top = lines.size.y, r2 = y * y + top * top;
	arcs[row] = 0.0;
	for (uint k = 1u; k < uint(LINE_NODES); k++) {
		sum += (s_rate[k - 1u] + s_rate[k]) / float(LINE_NODES - 1);
		arcs[row + k] = sum;
	}
	// s = 0 at its start
	float start = top * (1.0 + g_beta / (r2 * sqrt(r2))), at = line_node(start) * float(LINE_NODES - 1);
	uint k0 = min(uint(at), uint(LINE_NODES) - 2u);
	float less = mix(arcs[row + k0], arcs[row + k0 + 1u], at - float(k0)) - start;
	for (uint k = 0u; k < uint(LINE_NODES); k++) arcs[row + k] -= less;
}
#else

// ---------------------------------------------------------------- a ray and the surface
struct LineRay {
	ZonePath z;
	float first;        // how far the ray turns to its first crossing
	float last;         // and at most
	bool leaves;        // whether where it leaves the zone is known (line_ray's may)
	vec2 n;             // n.yz there, at every other one minus that
	float column;       // geo_G_column of its sigma
	vec3 leg;           // its whole turn and way on a fillet, and b / Rout
};

// The way of a ray that leaves the eye at l = el, eye = (r, the root of u, r - rho0) there (geo_exit_ray), at the angle
// of cosine ca and sine sa off the outward radial. may: the pieces of it (zone_path's, bits) where it is asked about
LineRay line_ray(float el, vec3 eye, float ca, float sa, uint may) {
	LineRay q;
	float b, gap, sigma;
	geo_impact(eye, ca, sa, b, gap, sigma);
	bool lensed = abs(el) < g_prof.w || (ca < 0.0 && b < g_prof2.x);
	q.z = zone_path(el, eye, lensed, ca, sa, b, gap, sigma, may);
	q.leaves = may >> 4 != 0u;
	q.column = geo_G_column(sigma);
	q.leg.xy = q.z.g.f0 * (2.0 * q.z.g.xL) + geo_G_whole(sigma);
	q.leg.z = max(b / g_prof2.x, 1e-7);
	q.last = q.z.first == 4 ? geo_atan2(sa, ca) : (q.leaves ? q.z.at4.x + geo_asin(min(b / g_prof2.x, 1.0)) : 1e9);
	return q;
}
// How far the ray turns to its first crossing, that turn's sine and cosine in sc; t: across the eye's radial, unit
float line_first(vec3 en, vec3 t, out vec2 sc) {
	float first = geo_atan2(-en.x, t.x);
	sc = vec2(-en.x, t.x) / max(length(vec2(en.x, t.x)), 1e-9);
	if (first > 0.0) return first;
	sc = -sc;
	return first + GEO_PI;
}
// The ray D of the eye at e = (l, n)
LineRay line_ray_of(vec4 e, vec3 eye, vec4 D, uint may) {
	vec3 t;
	float ca, sa, b, gap, sigma;
	geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, t, b, gap, sigma);
	LineRay q = line_ray(e.x, eye, ca, sa, may);
	vec2 sc;
	q.first = line_first(e.yzw, t, sc);
	q.n = normalize(sc.y * e.zw + sc.x * t.yz);
	return q;
}

// A straight way that starts at r = r0 in the direction dir (outward, across; unit), turned by turn: r there and the
// length to it
bool line_straight(float r0, vec2 dir, float turn, out float r, out float len) {
	vec2 sc = geo_sincos(turn);
	float s = dir.y * sc.y - dir.x * sc.x;       // the sine of what is left of its turn
	r = r0 * dir.y / s;
	len = r0 * sc.x / s;
	return turn < GEO_PI && s > 1e-6;
}

// The piece of its way on which the ray has turned by psi
int line_piece(LineRay q, float psi) {
	ZonePath z = q.z;
	if (z.first == 4 || (q.leaves && psi >= z.at4.x)) return 4;
	if (z.first == 0 && psi < z.at2.x - q.leg.x) return 0;
	return psi < z.at2.x ? 1 : (psi < z.at2.x + z.m2 * z.cyl.x ? 2 : 3);
}

// Where a ray turned by turn since its turning point or the cylinder's end is on a fillet: |l| and the way since; |l| < 0
// past its end. x by Newton's steps from the sweep's leading part: two or three, but from a neck much narrower than its
// bend, where the turn slows down with the way, one for each e of its widening
vec2 line_leg(GeoLeg g, float turn) {
	float x = min(turn / max(2.0 * g.f0.x, GEO_TINY20), g.xL), dx;
	vec2 pl, se, F;
	for (int it = 0; it < 24; it++) {
		geo_leg_at(g, x, pl, se);
		F = 2.0 * geo_F(g.b, min(se.x * se.x, 0.5));
		dx = clamp((turn - pl.x) / max(F.x, GEO_TINY20), -x, g.xL - x);
		if (abs(dx) < 1e-3) break;
		x += dx;
	}
	// past the leg's end
	if (turn - pl.x - F.x * dx > 1e-4) return vec2(-1.0);
	// the last step along the slopes: x is that near
	float u = min(se.x * se.x, 0.5);
	float al = g_prof.z + g_prof.y * (2.0 * geo_asin(se.x) - g_prof2.w) + dx * 2.0 * g_prof.y * se.y * inversesqrt(1.0 - u);
	return vec2(clamp(al, g_prof.z, g_prof.w), pl.y + F.y * dx);
}

// The ray turned by psi, on piece on of its way: l there and the way there; false if it never turns so far
bool line_cross(LineRay q, float psi, int on, out float l, out float len) {
	ZonePath z = q.z;
	l = 0.0;
	len = 0.0;
	if (psi >= q.last) return false;
	float r;
	if (on == 4) {
		float b = z.g.b, Rout = g_prof2.x;
		bool eye = z.first == 4;
		if (!line_straight(eye ? z.eye.x : Rout, eye ? z.dir : vec2(sqrt(max((Rout - b) * (Rout + b), 0.0)), b) / Rout, psi - z.at4.x, r, len)) return false;
		l = z.away * (r - Rout + g_prof.w);
		len += z.at4.y;
		return true;
	}
	if (on == 0) {
		if (!line_straight(z.eye.x, z.dir, psi, r, len)) return false;
		l = z.side * (r - g_prof2.x + g_prof.w);
		return true;
	}
	if (on == 2) {
		float m = (psi - z.at2.x) / z.cyl.x;
		l = z.l2 + z.dl2 * m;
		len = z.at2.y + z.cyl.y * m;
		return true;
	}
	bool inward = on == 1;
	if (z.g.span <= 0.0) {
		// a ray that grazes the zone
		l = (inward ? z.side : z.away) * g_prof.w;
		len = z.at2.y;
		return true;
	}
	float turn = inward ? z.at2.x - psi : psi - z.at2.x - z.m2 * z.cyl.x;
#if !defined(LINE_ALONE) && !defined(LINE_LEGS)
	float left = q.leg.x - turn;
	if (left < -1e-4) return false;
	uint c = min(uint(q.column), LEG_COLUMNS - 2u) * (LEG_ROWS + 1u), d = c + LEG_ROWS + 1u;
	float aside = q.column - floor(min(q.column, float(LEG_COLUMNS - 2u)));
	vec2 row = vec2(legs[c + LEG_ROWS].x, legs[d + LEG_ROWS].x);
	// the columns' ends are its turning points, but next to the photon sphere, where they run away from one another
	if (abs(q.column - float(GEO_GN)) > 8.0) row = vec2(mix(row.x, row.y, aside));
	row = min(log(1.0 + max(left, 0.0) / q.leg.z) * row, float(LEG_ROWS - 1u) - 1e-3);
	uvec2 k = uvec2(row) + uvec2(c, d);
	vec2 f = fract(row), a = mix(mix(legs[k.x], legs[k.x + 1u], f.x), mix(legs[k.y], legs[k.y + 1u], f.y), aside);
	l = (inward ? z.side : z.away) * (g_prof.z + a.x);
	len = inward ? z.at2.y - q.leg.y + a.y : zone_at3(z).y + q.leg.y - a.y;
#else
	vec2 at = line_leg(z.g, turn);
	if (at.x < 0.0) return false;
	l = (inward ? z.side : z.away) * at.x;
	len = inward ? z.at2.y - at.y : zone_at3(z).y + at.y;
#endif
	return true;
}

// The half turns, from and up to, at which the ray crosses in the throat's deep part, the cylinder where no line but the axis's
// runs (lines.size.w). At half turn t of them l is start + by t
const float LINE_ROUND = 1024.0;    // a ray that turns longer, along a line a texel wide in the picture, keeps to these
void line_deep(LineRay q, out int from, out int to, out float start, out float by) {
	from = to = 1 << 20;
	start = by = 0.0;
	if (lines.size.w <= 0.0 || q.z.first > 2 || q.z.cyl.x <= 0.0) return;
	by = q.z.dl2 * GEO_PI / q.z.cyl.x;
	start = q.z.l2 + q.z.dl2 * (q.first - q.z.at2.x) / q.z.cyl.x;
	vec2 in_ = clamp(vec2(-lines.size.w, lines.size.w) - q.z.dl2 * q.z.l2, 0.0, q.z.m2) * q.z.cyl.x;
	vec2 turns = clamp(ceil((q.z.at2.x + in_ - q.first) / GEO_PI), 0.0, LINE_ROUND);
	if (turns.x >= turns.y) return;
	from = int(turns.x);
	to = int(turns.y);
}

// ---------------------------------------------------------------- the lines on the surface
float line_level(int i) {
	return lines.s[i / 4][i % 4];
}

// A place of the surface and what the field is there
struct LinePlace {
	float r, sina, phi;         // r, the sine of the angle from the top and the potential f cos a
	float pull;                 // the field, in g
	float level, rate;          // line_level there, and how much it grows a metre across the lines
	float slope;                // how much r grows a metre along |l|
	vec2 across, along;         // what way line_level grows, along |l| and round the throat from the top (unit), and down the line
	float bend;                 // how much more evenly than itself its square grows that way (0..1): line_near
};

// at r, n.yz = n, where g is (f, p = r f' / f)
LinePlace line_place_of(float r, vec2 n, vec2 g) {
	LinePlace o;
	o.r = r;
	o.sina = abs(n.x);
	o.phi = g.x * n.y;
	float q = max(length(vec2(g.y * n.y, o.sina)), 1e-6);
	o.pull = g.x / o.r * q;
	o.level = sqrt(o.r * g.y * g.x) * o.sina;
	o.rate = q * sqrt(g.x / max(o.r * g.y, GEO_TINY20));
	o.across = vec2(o.sina, g.y * n.y) / q;
	o.along = vec2(-o.across.y, o.across.x);
	// along |l| level'' / level' = (p^2 - 1) / (r p): towards the throat's middle it bends like a root
	o.bend = max((1.0 - g.y * g.y) * o.across.x * o.across.x, 0.0);
	return o;
}
// f and p = r f' / f: look_field, on a fillet by its table
vec2 line_field(float al, float r) {
	if (al >= g_prof.w) {
		float x = g_beta / (r * r * r);
		return vec2(r * (1.0 + x), (1.0 - 2.0 * x) / (1.0 + x));
	}
	if (al <= g_prof.z) {
		// look_field_tube
		float e = exp(-2.0 * g_grav.y * al);
		return vec2(exp(max(g_grav.x + g_grav.y * (al - g_prof.z), -80.0)) * (1.0 + e) / (1.0 + exp(-2.0 * g_grav.y * g_prof.z)), 1.414213562 * (1.0 - e) / (1.0 + e));
	}
#if !defined(LINE_ALONE) && !defined(LINE_LEGS)
	float t = sqrt((al - g_prof.z) / (g_prof.w - g_prof.z)) * float(LEG_FIELD - 1u);
	uint k = min(uint(t), LEG_FIELD - 2u);
	vec2 g = mix(leg_field[k], leg_field[k + 1u], t - float(k));
#else
	vec2 g = look_field(al, r);
#endif
	return vec2(exp(max(g.x, -80.0)), g.y);
}
// at |l| = al
LinePlace line_place(float al, vec2 n) {
	float r = geo_r(al), wide = clamp((r - g_prof.x) / max(g_prof.y, GEO_TINY20), 0.0, 1.0);
	LinePlace o = line_place_of(r, n, line_field(al, r));
	// the sine of the fillet's angle
	o.slope = al < g_prof.w ? sqrt(wide * (2.0 - wide)) : 1.0;
	return o;
}

// The line nearest to a place (0 the axis's), and how far off it that is, outward (metres); o.across and o.along are then how that
// grows there, and the way along the line
int line_near(inout LinePlace o, vec2 n, out float off) {
	// their levels are nearly that of a uniform field, but for the dipole's share (FieldLines.level)
	float root = o.level * o.level + lines.size.y * lines.size.y;
	int line = clamp(int(o.level * inversesqrt(max(1.0 - 2.0 * g_beta * inversesqrt(root) / root, 0.01)) / lines.size.x), 0, int(lines.size.z) - 1);
	float a = line_level(line + 1) + line_level(line), b = line_level(line + 1) - line_level(line);
	if (4.0 * o.level * o.level > a * a + o.bend * b * b) line++;
	off = o.r * o.sina;
	if (line == 0 && n.y > 0.0 && off <= LINE_REACH * lines.size.x) {
		o.across = vec2(o.slope * o.sina, n.y);
		o.along = vec2(-1.0, 0.0);
		return 0;
	}
	// round the throat's middle the level is next to nothing, however far the axis is
	line = max(line, 1);
	// what the level is off the line's over its rate, or what its square is over that one's
	float d = o.level - line_level(line), k = 1.0 / o.rate;
	off = d * k * (1.0 - 0.5 * o.bend * d / max(o.level, GEO_TINY20));
	return line;
}

// how far along line line from its start |l| = al is, where the potential f cos a is phi
vec4 line_axis_way(vec4 al) {
	return lines.size.y - g_prof2.x + g_prof.w - al;
}
float line_way(int line, float al, float phi) {
	if (line == 0) return line_axis_way(vec4(al)).x;
	float at = line_node(phi) * float(LINE_NODES - 1);
	int k = clamp(int(at), 0, LINE_NODES - 2), row = LINE_NODES * (line - 1);
	return mix(arcs[row + k], arcs[row + k + 1], at - float(k)) - phi;
}
#endif

#ifdef LINE_RAYS
// eye v's ray through pixel p
vec4 line_dir(uint v, vec2 p) {
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	return d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
}
#endif

#if defined(LINE_TEXELS) || defined(LINE_ALONE)
// The ray through a place of the texture, and how it changes from a texel to the next, right and down (vec2)
struct LineLook {
	bool used;          // fov_texel's, as size
	float size;
	float ca, sa;       // the cosine and sine of its angle off the eye's outward radial direction
	vec2 turn_;         // that angle
	float wide;         // by how much a texel's rays differ in it
	float first;        // how far it turns to its first crossing
	vec2 first_;
	vec2 n;             // n.yz there
	vec2 sweep;         // the angle round the throat there, its size where n.y > 0
};
LineLook line_look(vec2 id, uint v) {
	LineLook o;
	vec2 p;
	float rho, k;
	o.used = fov_texel(id, v, p, rho, o.size, k);
	vec2 q = (id + 0.5 - EYE_OF(fovp.warp0, v).zw) / max(rho, 1e-6);
	vec2 px = (vec2(k, 0.0) + (o.size - k) * q.x * q) * 2.0 / fovp.pic.xy, py = (vec2(0.0, k) + (o.size - k) * q.y * q) * 2.0 / fovp.pic.xy;
	vec3 d = fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v), d0 = EYE_OF(fovp.ray, v)[0].xyz, d1 = EYE_OF(fovp.ray, v)[1].xyz;
	vec3 d_x = d0 * px.x + d1 * px.y, d_y = d0 * py.x + d1 * py.y;
	vec4 e = EYE(0, v), D = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
	vec4 D_x = d_x.x * EYE(1, v) + d_x.y * EYE(2, v) + d_x.z * EYE(3, v), D_y = d_y.x * EYE(1, v) + d_y.y * EYE(2, v) + d_y.z * EYE(3, v);
	vec3 t;
	float b, gap, sigma, one = inversesqrt(dot(D, D));
	geo_exit_ray(e.x, EYE(4, v).xyz, e.yzw, D, o.ca, o.sa, t, b, gap, sigma);
	vec3 aside = cross(e.yzw, t);
	o.turn_ = (o.ca * vec2(dot(t, D_x.yzw), dot(t, D_y.yzw)) - o.sa * (e.x < 0.0 ? -1.0 : 1.0) * vec2(D_x.x, D_y.x)) * one;
	o.wide = max(min(abs(o.turn_.x) + abs(o.turn_.y), o.sa), 2e-5);
	// round the radial direction, and the turn to where n.x is 0
	vec2 spin = vec2(dot(aside, D_x.yzw), dot(aside, D_y.yzw)) * one / max(o.sa, 1e-6), sc;
	o.first = line_first(e.yzw, t, sc);
	float across = sc.y * t.x - sc.x * e.y;
	o.first_ = -sc.x * aside.x / (abs(across) < 1e-6 ? 1e-6 : across) * spin;
	o.n = normalize(sc.y * e.zw + sc.x * t.yz);
	vec2 on = sc.y * t.yz - sc.x * e.zw, n_x = on * o.first_.x + sc.x * aside.yz * spin.x, n_y = on * o.first_.y + sc.x * aside.yz * spin.y;
	o.sweep = o.n.y * vec2(n_x.x, n_y.x) - o.n.x * vec2(n_x.y, n_y.y);
	return o;
}
// the way of the ray so much further off the radial
LineRay line_look_ray(LineLook o, uint v, float off, uint may) {
	LineRay q = line_ray(EYE(0, v).x, EYE(4, v).xyz, o.ca - o.sa * off, o.sa + o.ca * off, may);
	q.first = o.first;
	q.n = o.n;
	return q;
}
// which way l goes as the ray turns, on piece on of its way, turned by psi
float line_sense(LineRay q, float psi, int on) {
	if (on < 2) return -q.z.side;
	if (on == 2) return q.z.dl2;
	return q.z.first == 4 && q.z.dir.x * geo_cos(psi) + q.z.dir.y * geo_sin(psi) < 0.0 ? -q.z.side : q.z.away;
}
#endif

#ifdef LINE_LEGS
// A column by gl_WorkGroupID.x, and in the last group the field
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint i = gl_WorkGroupID.x;
	if (i == LEG_COLUMNS) {
		for (uint j = gl_LocalInvocationIndex; j < LEG_FIELD; j += 64u) {
			float t = float(j) / float(LEG_FIELD - 1u), al = j == LEG_FIELD - 1u ? g_prof.w : mix(g_prof.z, g_prof.w, t * t);
			leg_field[j] = look_field(al, geo_r(al));
		}
		return;
	}
	// geo_G_column's inverse
	float t = clamp((float(i) - float(GEO_GN)) / float(GEO_GN), -1.0, 1.0), q = t * t * (2.0 - t * t);
	float off = q * q * (t < 0.0 ? -1.0 / g_tabx.x : 1.0 / g_tabx.y), sigma = g_prof2.y + off;
	if (abs(sigma) < 1e-14) sigma = off < 0.0 ? -1e-14 : 1e-14;
	GeoLeg g = geo_leg(g_prof.x + 2.0 * g_prof.y * sigma, sigma);
	vec2 whole = g.f0 * (2.0 * g.xL) + geo_G_whole(sigma);
	float scale = max(g.b / g_prof2.x, 1e-7), rows = log(1.0 + whole.x / scale) / float(LEG_ROWS - 1u);
	if (gl_LocalInvocationIndex == 0u) legs[i * (LEG_ROWS + 1u) + LEG_ROWS] = vec2(1.0 / max(rows, 1e-9), 0.0);
	for (uint j = gl_LocalInvocationIndex; j < LEG_ROWS; j += 64u) {
		vec2 at = vec2(g_prof.w, whole.y);
		if (g.span > 0.0 && j > 0u) at = line_leg(g, max(whole.x - scale * (exp(float(j) * rows) - 1.0), 0.0));
		legs[i * (LEG_ROWS + 1u) + j] = vec2(at.x - g_prof.z, whole.y - at.y);
	}
}
#endif

#if defined(LINE_RAYS) || defined(LINE_TILES)
// The rays through the tiles' corners, corner (x, y) at the texel 8 (x, y), CORNER_ROWS rows each. First how many crossings
// there are, 32 if the picture has it, from and up to which half turn it is in the throat's deep part (a byte each); LineRay.n (two
// half floats). Then each half turn's crossing: LinePlace's level, below 0 on one side of the axis, over r, and rate (half floats), 1 / r, phi / r,
// and l and the pull (half floats). 1 / r and what is over it are smooth across the picture where the rays cross ever further off,
// to infinity and past it: the rows after the last crossing are of such, 1 / r below 0
#define CORNER_ROWS uint(LINE_LAST + 1)
layout(set = 1, binding = 3, std430) buffer LineRays {
	uvec4 rays[];
};
uint corner_row(uvec2 at, uint v) {
	uvec2 n = (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u + 1u;
	return CORNER_ROWS * (n.x * (n.y * v + at.y) + at.x);
}
const float TILE_FAR = 3e4;         // l of a crossing at infinity or past it
#endif

#ifdef LINE_RAYS
// groups of 128, which the headset runs in waves of as many
layout(local_size_x = 16, local_size_y = 8, local_size_z = 1) in;
void main() {
	uvec2 at = gl_GlobalInvocationID.xy;
	uint v = gl_GlobalInvocationID.z;
	if (any(greaterThan(at, (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u))) return;
	uint row = corner_row(at, v);
	vec2 p;
	float rho, sz, k;
	bool used = fov_texel(vec2(8u * at), v, p, rho, sz, k);
	LineRay q = line_ray_of(EYE(0, v), EYE(4, v).xyz, line_dir(v, p), 31u);
	int from, to;
	float start, by, l, len;
	line_deep(q, from, to, start, by);
	uint n = 0u;
	for (; n < uint(LINE_LAST); n++) {
		float psi = q.first + GEO_PI * float(n);
		if (!line_cross(q, psi, line_piece(q, psi), l, len)) break;
		vec2 m = (n & 1u) == 0u ? q.n : -q.n;
		LinePlace o = line_place(abs(l), m);
		rays[row + 1u + n] = uvec4(packHalf2x16(vec2((m.x < 0.0 ? -o.level : o.level) / o.r, min(o.rate, 1e4))), floatBitsToUint(1.0 / o.r),
				floatBitsToUint(o.phi / o.r), packHalf2x16(vec2(l, o.pull)));
	}
	// r is the impact over the sine of what is left of the turn
	float past = -geo_sin(min(q.first + GEO_PI * float(n) - q.last, 0.5 * GEO_PI)) / max(q.z.g.b, 1e-3);
	for (uint k = n; k < uint(LINE_LAST); k++) {
		vec2 m = (k & 1u) == 0u ? q.n : -q.n;
		rays[row + 1u + k] = uvec4(packHalf2x16(vec2(m.x, 1.0)), floatBitsToUint(k == n ? min(past, 0.0) : -1.0 / g_prof2.x), floatBitsToUint(m.y), packHalf2x16(vec2(q.z.away * TILE_FAR, 1.0)));
	}
	rays[row] = uvec4(n | (used ? 32u : 0u) | uint(min(from, 255)) << 8 | uint(min(to, 255)) << 16, packHalf2x16(q.n), 0u, 0u);
}
#endif

#ifdef LINE_TILES
// An invocation a tile
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// Four corners' crossing: a tile's left and right ones, then those below
struct TileCorners {
	vec4 level, h, phi;         // level, 1 and phi, over r
	vec4 rate, l, pull;
};
TileCorners corners_at(uvec4 rows, int turn) {
	uvec4 k = rows + uint(turn) + 1u, a = rays[k.x], b = rays[k.y], c = rays[k.z], d = rays[k.w];
	vec2 xa = unpackHalf2x16(a.x), xb = unpackHalf2x16(b.x), xc = unpackHalf2x16(c.x), xd = unpackHalf2x16(d.x);
	vec2 wa = unpackHalf2x16(a.w), wb = unpackHalf2x16(b.w), wc = unpackHalf2x16(c.w), wd = unpackHalf2x16(d.w);
	return TileCorners(vec4(xa.x, xb.x, xc.x, xd.x), uintBitsToFloat(uvec4(a.y, b.y, c.y, d.y)), uintBitsToFloat(uvec4(a.z, b.z, c.z, d.z)),
			vec4(xa.y, xb.y, xc.y, xd.y), vec4(wa.x, wb.x, wc.x, wd.x), vec4(wa.y, wb.y, wc.y, wd.y));
}

vec2 tile_ends(vec4 a) {
	return vec2(min(min(a.x, a.y), min(a.z, a.w)), max(max(a.x, a.y), max(a.z, a.w)));
}

// Whether a line may show in a tile at a crossing of its corners e, y and z n.yz there: most tiles are far from any. l: from and up
// to where that is
bool tile_near(TileCorners e, vec4 y, vec4 z, out vec2 l) {
	l = tile_ends(e.l);
	float c = lines.size.x;
	vec2 h = tile_ends(e.h);
	if (h.y <= 0.0) return false;
	// under the floor, or out over the lines' starts: over r, which tells it of a tile that reaches to infinity too
	vec2 under = tile_ends(z + g_lift * e.h), over = tile_ends(z - lines.size.y * e.h);
	if (under.y + 0.3 * (under.y - under.x) + 0.02 * c * h.y < 0.0) return false;
	if (min(-l.x, l.y) < 0.0 && min(abs(l.x), abs(l.y)) > g_prof.w && over.x - 0.3 * (over.y - over.x) - 0.02 * c * h.y > 0.0) return false;
	if (h.x > 0.0) {
		vec4 r4 = 1.0 / e.h;
		vec2 h2 = tile_ends(z * r4);
		float some;
		if (l.x * l.y > 0.0) {
			// in shares of the way from a line to the next, the axis's at 0
			vec4 s4 = e.level * r4, root = s4 * s4 + lines.size.y * lines.size.y;
			vec4 slope = sqrt(max(1.0 - 2.0 * g_beta * inversesqrt(root) / root, vec4(0.01))) * c, i4 = s4 / slope;
			vec4 rate4 = e.rate / slope;
			vec2 i2 = tile_ends(i4), rate2 = tile_ends(rate4);
			some = 0.3 * (i2.y - i2.x) + 0.02 + LINE_REACH * c * rate2.y;
			i2 = vec2(ceil(i2.x - some), floor(i2.y + some));
			vec2 off = tile_ends(y * r4);
			if (h2.y + 0.3 * (h2.y - h2.x) < 0.0 || max(off.x, -off.y) - 0.3 * (off.y - off.x) > LINE_REACH * c) {
				// not the axis's
				if (i2.x == 0.0) i2.x = 1.0;
				if (i2.y == 0.0) i2.y = -1.0;
			}
			if (i2.x > i2.y) return false;
			if (i2.x > lines.size.z || i2.y < -lines.size.z) return false;
			// nor where a texel is so wide that a line fades out (line_at's thin)
			vec4 step4 = abs(vec4(i4.y - i4.x, i4.w - i4.z, i4.z - i4.x, i4.w - i4.y)) / 8.0;
			if (i2.x * i2.y > 0.0 && min(step4.x, step4.y) + min(step4.z, step4.w) > 3.0 * LINE_THIN.y * c * rate2.y) return false;
		}
	}
	return true;
}

void main() {
	uint v = gl_GlobalInvocationID.z;
	ivec2 nt = (ivec2(EYE_OF(fovp.warp1, v).zw) + 7) / 8;
	int t = int(gl_GlobalInvocationID.x);
	if (t >= nt.x * nt.y) return;
	ivec2 xy = ivec2(t % nt.x, t / nt.x);
	uvec4 at, h, dirs;
	for (int j = 0; j < 4; j++) {
		at[j] = corner_row(uvec2(xy + ivec2(j & 1, j >> 1)), v);
		uvec4 c = rays[at[j]];
		h[j] = c.x;
		dirs[j] = c.y;
	}
	if (((h.x | h.y | h.z | h.w) & 32u) == 0u) return;
	uvec4 from = h >> 8 & 255u, to = h >> 16 & 255u, n4 = h & 31u;
	int last = int(max(max(n4.x, n4.y), max(n4.z, n4.w)));
	// n.yz at the corners, the other way round each half turn
	vec2 na = unpackHalf2x16(dirs.x), nb = unpackHalf2x16(dirs.y), nc = unpackHalf2x16(dirs.z), nd = unpackHalf2x16(dirs.w);
	vec4 y = vec4(na.x, nb.x, nc.x, nd.x), z = vec4(na.y, nb.y, nc.y, nd.y);
	uint turns = 0u;
	bool leaves = false;
	for (int turn = 0; turn < last; turn++) {
		float side = (turn & 1) == 0 ? 1.0 : -1.0;
		vec2 l;
		bool may = tile_near(corners_at(at, turn), side * y, side * z, l);
		// but where the deep part's all over the tile
		if (all(greaterThanEqual(uvec4(turn), from)) && all(lessThan(uvec4(turn), to)) && max(-l.x, l.y) + 0.5 * (l.y - l.x) < lines.size.w) may = false;
		turns |= uint(may) << turn;
		leaves = leaves || (may && max(-l.x, l.y) > 0.9 * g_prof.w);
	}
	// in the throat's deep part a ray goes by the axis's line as far off each time
	if (any(lessThan(from, to))) {
		vec4 off = g_prof.x * y;
		vec2 ends = tile_ends(off);
		float texel = (min(abs(off.y - off.x), abs(off.w - off.z)) + min(abs(off.z - off.x), abs(off.w - off.y))) / 8.0;
		if (max(ends.x, -ends.y) < 1.1 * LINE_REACH * lines.size.x + (ends.y - ends.x) / 4.0 && texel < 1.3 * LINE_THIN.y * lines.size.x) turns |= 1u << LINE_LAST;
	}
	if (turns == 0u) return;
	LIST_ADD(lt.texels, LIST_TILES, n);
	lt.tiles[n] = uint(xy.x) | uint(xy.y) << 9 | v << 18 | uint(leaves) << 19 | turns << 20;
}
#endif

#if defined(LINE_TEXELS) || defined(LINE_ALONE)
// How much of [x - w/2, x + w/2] is within [a, b], and its middle there
vec4 line_share(vec4 x, float w, float a, float b, out vec4 mid) {
	vec4 lo = max(x - 0.5 * w, vec4(a)), hi = min(x + 0.5 * w, vec4(b));
	mid = clamp(0.5 * (lo + hi), vec4(a), vec4(b));
	return max(hi - lo, vec4(0.0)) / w;
}
// How much of a pixel w across a stripe of half width h covers, x off its middle
vec4 line_stripe(vec4 x, float w, vec4 h) {
	return max(min(x + 0.5 * w, h) - max(x - 0.5 * w, -h), vec4(0.0)) / w;
}
// Of a pixel w.x across and w.y along, x across and y along from an arrow's middle, how much its triangle grown by rim covers
vec4 line_arrow(vec4 x, vec4 y, vec2 w, float half_, float rim) {
	vec4 mid;
	float tip = half_ + 2.236068 * rim;
	vec4 along = line_share(y, w.y, -half_ - rim, tip, mid);
	return along * line_stripe(x, w.x + 0.5 * min(w.y, 2.0 * half_), 0.5 * (tip - mid));
}

// What the lines at (|l|, n.yz) cover of four texels, right and down of there by so many of dx and dy, a texel's sides:
// along |l|, and across round the throat (metres). Their colour, and the share of it in what is covered: the rest is the rim's;
// below 0 where the line is too far for all of its way or too thin
mediump vec4 line_at(float al, vec2 n, vec2 dx, vec2 dy, vec4 right, vec4 down, out mediump vec3 col, out mediump vec4 bright) {
	float c = lines.size.x;
	LinePlace o = line_place(al, n);
	float off;
	int line = line_near(o, n, off);
	vec2 gx = vec2(dot(dx, o.across), dot(dx, o.along)), gy = vec2(dot(dy, o.across), dot(dy, o.along));
	vec2 w = max(abs(gx) + abs(gy), vec2(1e-5));
	float thin = 1.0 - smoothstep(LINE_THIN.x, LINE_THIN.y, w.x / c);
	col = vec3(0.0);
	bright = vec4(-1.0);
	if (thin <= 0.0 || !(abs(off) <= LINE_REACH * c + w.x)) return vec4(0.0);
	vec4 x = off + right * gx.x + down * gy.x, y = line_way(line, al, o.phi) / (ARROW_GAP * c) + (right * gx.y + down * gy.y) / (ARROW_GAP * c);
	// a texel as long as from an arrow to the next has the share of one that all of them have
	w.y = min(w.y, ARROW_GAP * c);
	y = (fract(y) - 0.5) * min(2.0 * (ARROW_GAP * c - w.y), ARROW_GAP * c);
	vec4 all_ = max(line_stripe(x, w.x, vec4((LINE_WIDTH + LINE_RIM) * c)), line_arrow(x, y, w, ARROW_HALF * c, LINE_RIM * c));
	bright = vec4(0.0);
	if (all(lessThanEqual(all_, vec4(0.0)))) return all_;
	bright = min(max(line_stripe(x, w.x, vec4(LINE_WIDTH * c)), line_arrow(x, y, w, ARROW_HALF * c, 0.0)) / max(all_, vec4(1e-6)), vec4(1.0));
	col = min(LINE_GLOW * look_grav_colour(look_grav_level(o.pull)), vec3(1.0));
	// from a plane over the throat down to the floor
	vec2 up = vec2(n.y * o.slope, -abs(n.x));
	float ux = dot(dx, up), uy = dot(dy, up), tall = max(abs(ux) + abs(uy), 1e-5);
	vec4 high = o.r * n.y + right * ux + down * uy;
	all_ *= clamp((high + g_lift) / tall + 0.5, 0.0, 1.0);
	if (al >= g_prof.w) all_ *= clamp((lines.size.y - high) / tall + 0.5, 0.0, 1.0);
	return thin * all_;
}

void line_store(ivec3 id, mediump vec3 sum, mediump float left, float way, float sz) {
	if (left < 1.0) imageStore(out_img, id, fov_pixel(fov_shown(sum / (1.0 - left), sz) * (1.0 - left) + left * imageLoad(out_img, id).rgb, way));
}

// An invocation a square of 2 x 2 texels: a ray through its middle, or rather two next to it, for how the place where they cross
// the surface changes with their angle off the eye's radial direction. How it changes round that is known.
// LINE_ALONE, the tests' picture (Foveation.alone): a texel, by its own rays at each half turn there is
const uint LISTED = (1u << LINE_LAST) - 1u;
#ifdef LINE_ALONE
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
const int DEEP_MOST = int(LINE_ROUND), HITS = LINE_LAST;
const float MIDDLE = 0.0;
#else
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
const int DEEP_MOST = 32;               // crossings in the deep part one by one; then twice as many each time, as if like their middle one
const int HITS = 4;                     // and elsewhere: past so many images of the lines one behind another next to nothing is left uncovered
const float MIDDLE = 0.5;               // the square's, from its first texel's
#endif
const vec4 RIGHT = MIDDLE * vec4(-1.0, 1.0, -1.0, 1.0), DOWN = MIDDLE * vec4(-1.0, -1.0, 1.0, 1.0);

void main() {
#ifdef LINE_ALONE
	ivec3 id = ivec3(gl_GlobalInvocationID);
	const uint turns = 1u << LINE_LAST | LISTED;
	const bool leaves = true;
#else
	uint listed = LIST_TILES * LIST_GROUP + gl_LocalInvocationIndex / 16u, k = gl_LocalInvocationIndex % 16u;
	if (listed >= lt.texels[3]) return;
	uint tile = lt.tiles[listed], turns = tile >> 20;
	bool leaves = (tile >> 19 & 1u) == 1u;
	ivec3 id = ivec3(8u * (uvec2(tile, tile >> 9) & 0x1ffu) + 2u * uvec2(k & 3u, k >> 2), tile >> 18 & 1u);
#endif
	uint v = uint(id.z);
	LineLook o = line_look(vec2(id.xy) + MIDDLE, v);
#ifdef LINE_ALONE
	if (!o.used) return;
#endif
	uint may = leaves ? 31u : 15u;
	LineRay q1 = line_look_ray(o, v, -0.5 * o.wide, may), q2 = line_look_ray(o, v, 0.5 * o.wide, may);
	float first = o.first, b = 0.5 * (q1.z.g.b + q2.z.g.b), sigma = 0.5 * (q1.z.g.sigma + q2.z.g.sigma);
	vec2 n = o.n;
	int from, to, from2, to2;
	vec2 l1, l2;            // line_deep's start and by
	line_deep(q1, from, to, l1.x, l1.y);
	line_deep(q2, from2, to2, l2.x, l2.y);
	// Where the rays cross at the listed half turns, HITS of them at most: l, the way there below 0 where l falls as they turn, and how
	// both grow with the angle off the radial. The rays' own numbers are of no use then, and the shader runs in more waves
	vec4 hits[HITS];
	uint rest = 0u;
	int n_hits = 0;
	for (uint listed_ = turns & LISTED; listed_ != 0u && n_hits < HITS; listed_ &= listed_ - 1u) {
		int turn = findLSB(listed_);
		if (turns > LISTED && turn >= from && turn < to) continue;
		float psi = first + GEO_PI * float(turn);
		int on = line_piece(q1, psi);
		vec2 at1, at2;
		if (!line_cross(q1, psi, on, at1.x, at1.y) || !line_cross(q2, psi, line_piece(q2, psi), at2.x, at2.y)) continue;
		vec2 at = 0.5 * (at1 + at2);
		if (at.y < LINE_NEAR) continue;
		hits[n_hits] = vec4(at.x, line_sense(q1, psi, on) * at.y, (at2 - at1) / o.wide);
		n_hits++;
		rest |= 1u << turn;
	}
	n_hits = 0;
	// the four texels' (LINE_ALONE: the first is its own): how far what they show is, what of them is uncovered, how far the lines
	// over them are, and their red, green and blue
#ifdef LINE_ALONE
	vec4 back = vec4(imageLoad(out_img, id).a);
#else
	vec4 back = vec4(imageLoad(out_img, id).a, imageLoad(out_img, id + ivec3(1, 0, 0)).a, imageLoad(out_img, id + ivec3(0, 1, 0)).a, imageLoad(out_img, id + ivec3(1, 1, 0)).a);
#endif
	vec4 way = back;
	mediump vec4 left = vec4(1.0), red = vec4(0.0), green = vec4(0.0), blue = vec4(0.0);
	float far = max(max(back.x, back.y), max(back.z, back.w));
	// The nearest first: the listed half turns, and between those before the deep part and those after it the deep ones, over the axis
	// at each second one alone
	bool deeps = turns > LISTED;
	vec2 to_deep = vec2(q1.z.at2.y, 0.0) + q1.z.cyl.y / max(q1.z.cyl.x, GEO_TINY20) * vec2(first - q1.z.at2.x, GEO_PI);
	vec2 to_deep2 = vec2(q2.z.at2.y, 0.0) + q2.z.cyl.y / max(q2.z.cyl.x, GEO_TINY20) * vec2(first - q2.z.at2.x, GEO_PI);
	// of them up to what the texture shows
	int deep = from + int(((from & 1) == 0) != (n.y > 0.0)), many = 1, done = 0;
	int most = deeps ? int(min(float(to), (far - to_deep.x) / to_deep.y + 1.0)) : 0;
	while (max(max(left.x, left.y), max(left.z, left.w)) > 1.0 / 256.0 && (rest != 0u || deep < most)) {
		int turn = rest != 0u ? findLSB(rest) : 1 << 20;
		vec4 at;        // as hits
		float times = 1.0;
		if (deep < most && deep < turn) {
			int more = min(many, (most - deep + 1) / 2);
			// no more at once than an arrow's half is long
			if (done < 4 * DEEP_MOST) more = min(more, 1 + int(min(0.5 * ARROW_HALF * lines.size.x / max(abs(l1.y), 1e-6), 512.0)));
			turn = deep + 2 * ((more - 1) / 2);
			vec2 t = vec2(1.0, float(turn)), at1 = vec2(dot(l1, t), dot(to_deep, t)), at2 = vec2(dot(l2, t), dot(to_deep2, t));
			at = vec4(0.5 * (at1.x + at2.x), (l1.y < 0.0 ? -0.5 : 0.5) * (at1.y + at2.y), (at2 - at1) / o.wide);
			times = float(more);
			deep += 2 * more;
			if (++done >= DEEP_MOST) many = min(2 * many, 512);
		} else {
			rest &= rest - 1u;
			at = hits[n_hits];
			n_hits++;
		}
		float len = abs(at.y), l = at.x, al = abs(l), dr = geo_dr(al), r = g_prof.x + dr;
		// how much l and the way grow as the ray turns
		float rate = (at.y < 0.0 ? -r : r) * sqrt(max(dr - 2.0 * g_prof.y * sigma, 0.0) * (r + b)) / max(b, 1e-9);
		if (len < LINE_NEAR) continue;
		vec2 m = (turn & 1) == 0 ? n : -n, along = (rate * o.first_ + at.z * o.turn_) * (l < 0.0 ? -1.0 : 1.0);
		vec2 away = r * r / max(b, 1e-9) * o.first_ + at.w * o.turn_;
		vec2 round_ = o.sweep * (m.x < 0.0 ? -r : r);
		mediump vec3 col;
		mediump vec4 bright, a = line_at(al, m, vec2(along.x, round_.x), vec2(along.y, round_.y), RIGHT, DOWN, col, bright);
		// it is as far off the axis's line each time
		if (deeps && turn >= from && turn < to && bright.x < 0.0) deep = most;
		if (times > 1.0) a = 1.0 - pow(max(1.0 - a, vec4(0.0)), vec4(times));
		a *= vec4(lessThan(len + RIGHT * away.x + DOWN * away.y, back)) * left;
		red += a * mix(vec4(LINE_RIM_COLOUR.r), vec4(col.r), bright);
		green += a * mix(vec4(LINE_RIM_COLOUR.g), vec4(col.g), bright);
		blue += a * mix(vec4(LINE_RIM_COLOUR.b), vec4(col.b), bright);
		left -= a;
		// what a texel mostly shows says how far it is
		way = mix(way, vec4(len), vec4(lessThan(left, vec4(0.5))) * vec4(equal(way, back)));
	}
	line_store(id, vec3(red.x, green.x, blue.x), left.x, way.x, o.size);
#ifndef LINE_ALONE
	line_store(id + ivec3(1, 0, 0), vec3(red.y, green.y, blue.y), left.y, way.y, o.size);
	line_store(id + ivec3(0, 1, 0), vec3(red.z, green.z, blue.z), left.z, way.z, o.size);
	line_store(id + ivec3(1, 1, 0), vec3(red.w, green.w, blue.w), left.w, way.w, o.size);
#endif
}
#endif
