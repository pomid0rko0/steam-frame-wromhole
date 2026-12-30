// The gravity view's field lines (docs/gravity.md, «Показ») over foveation's texture, for field_lines.gd: compute shaders' bodies, not a Godot
// shader's. It puts before it the header (the version and what pass it is: the names in capitals below) and the start of foveation.gdshaderinc,
// whose texture, eyes and warp these passes take.
//
// The lines lie on the surface n.x = 0. A ray keeps to its plane through the throat's centre, and that plane meets the surface along one direction
// +-n of the angular sphere. So the ray crosses the surface each half turn, at an angle known beforehand, and only how far along the throat it then is
// has to be found (line_cross). Every crossing is an image of the lines. No line is made of flat pieces: a lens bends those, and through the throat
// a straight edge 20 cm long may span half of the picture (issue #79).
// Nor is a line looked for there: along each of them S = r sqrt(f') sin a keeps its value, so how far a point is from the nearest one has a closed form
// (line_near). Only the way along a line, for its arrows, is an integral: LINE_ARCS works it out once for a shape and height of the throat.
//
// Then each frame. LINE_RAYS: the crossings of the rays through the corners of the tiles of 8 x 8 texels. LINE_TILES: which of the tiles may show a
// line, and at which half turns, by those. LINE_TEXELS: those tiles, two rays for each 2 x 2 texels, over what the texture shows and up to it.

// s + phi along each line but the axis's (line_way), at LINE_NODES places even in line_node. LINE_NODES: FieldLines.NODES
layout(set = 1, binding = 0, std430) buffer LineArcs {
	float arcs[];
};
// The rays through the tiles' corners, LINE_TURNS places each, one a half turn (LineCorner, packed). After more half turns (FieldLines.TURNS) a pixel is far wider
// than a line, and crossings are not drawn
layout(set = 1, binding = 1, std430) buffer LineRays {
	uvec4 corners[];
};
// The tiles that may show a line: LINE_TEXELS' dispatch of up to LIST_ROW groups a row, how many there are, then each: TILE_AT's, TILE_EYE's and from the bit
// LINE_TURN_BIT on the half turns at which it may
layout(set = 1, binding = 2, std430) buffer LineTiles {
	uint args[4];
	uint tiles[];
} lt;
#define LINE_TURN_BIT 21
#define LINE_GROUP 4u           // tiles a group of LINE_TEXELS takes: a wave of the headset holds as many texels

// Sizes in metres
const float LINE_TOP = 2.0;         // from the top of the curved zone to the lines' starts
const float LINE_BESIDE = 3.0;      // and past its radius to the furthest one's
const float LINE_WIDTH = 0.03;      // half a line's
const float LINE_RIM = 0.008;       // the dark outline's, so that a line shows on a floor of its colour
const float ARROW_GAP = 1.0;        // along a line between its arrows
const float ARROW_HALF = 0.12;      // half an arrow's length, and half its width
const float LINE_REACH = ARROW_HALF + 2.3 * LINE_RIM;      // nothing of a line is further off it
const vec3 LINE_RIM_COLOUR = vec3(0.02);
const float LINE_GLOW = 1.15;       // how much brighter than the floor at the same g
const vec2 LINE_THIN = vec2(0.2, 0.35);     // a texel as wide there: a line fades out, a third of one across and less

// How high over the throat's centre the lines start. They are for who stands on the floor as much as for the throat: as high over the one as over the other, whichever is
// higher. Measured from the centre alone, they would go under the floor with it
float line_top() { return g_prof2.x + LINE_TOP + max(-g_lift, 0.0); }
// How many there are on either side of the one on the axis, a metre apart at the start
int line_count() { return min(int(g_prof2.x + LINE_BESIDE), LINE_MOST); }
// S of the one that starts y metres off the axis: there the pull is 1 g and the dipole's share
float line_start(float y) {
	float top = line_top(), r2 = y * y + top * top;
	return y * sqrt(1.0 - 2.0 * g_beta * inversesqrt(r2) / r2);
}
// Where the potential phi = f cos a is among LINE_NODES, 0..1: all of it from the far floor up
float line_node(float phi) {
	float x = phi / 3.0;
	return 0.5 + 0.5 * x * inversesqrt(1.0 + x * x);
}

#ifdef LINE_ARCS
// A line (gl_WorkGroupID.x + 1; the axis's own way is |l|). Down it ds = -dphi / g, so s + phi changes only where the field is not 1 g and has an end
// however far the floor is.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared float s_rate[LINE_NODES];
void main() {
	uint line = gl_WorkGroupID.x + 1u;
	if (int(line) > line_count()) return;
	float s = line_start(float(line));
	for (uint k = gl_LocalInvocationIndex; k < uint(LINE_NODES); k += 64u) {
		float t = 2.0 * float(k) / float(LINE_NODES - 1) - 1.0, x = t / sqrt(max(1.0 - t * t, 1e-12));
		if (abs(x) > 6.0) {
			// far up and down, by the dipole's share of the pull: the difference below has no digits there
			s_rate[k] = -2.0 * g_beta / 9.0;
			continue;
		}
		// |l| where the line is at that potential: r^2 f' (1 - (phi / f)^2) grows with it
		float phi = 3.0 * x, a = 0.0, b = g_prof.w + abs(phi) + 2.0 * s + g_prof2.x;
		vec2 F;
		float r;
		for (int it = 0; it < 32; it++) {
			float m = 0.5 * (a + b);
			r = geo_r(m);
			F = look_field(m, r);
			float c = phi / (r * F.y);
			if (r * r * F.x * (1.0 - c) * (1.0 + c) < s * s) a = m;
			else b = m;
		}
		float c = clamp(phi / (r * F.y), -1.0, 1.0), pull = length(vec2(F.x * c, F.y * sqrt((1.0 - c) * (1.0 + c))));
		s_rate[k] = 3.0 * (1.0 + x * x) * sqrt(1.0 + x * x) * (1.0 - 1.0 / pull);
	}
	barrier();
	if (gl_LocalInvocationIndex != 0u) return;
	uint row = uint(LINE_NODES) * (line - 1u);
	float sum = 0.0, top = line_top(), y = float(line), r2 = y * y + top * top;
	arcs[row] = 0.0;
	for (uint k = 1u; k < uint(LINE_NODES); k++) {
		sum += (s_rate[k - 1u] + s_rate[k]) / float(LINE_NODES - 1);
		arcs[row + k] = sum;
	}
	// s = 0 at its start
	float phi = top * (1.0 + g_beta / (r2 * sqrt(r2))), at = line_node(phi) * float(LINE_NODES - 1);
	uint k0 = min(uint(at), uint(LINE_NODES) - 2u);
	float less = mix(arcs[row + k0], arcs[row + k0 + 1u], at - float(k0)) - phi;
	for (uint k = 0u; k < uint(LINE_NODES); k++) arcs[row + k] -= less;
}
#else

// ---------------------------------------------------------------- a ray and the surface
struct LineRay {
	ZonePath z;
	float last;         // how far it turns on all its way: at infinity
};

// The way of a ray that leaves the eye at l = el, eye = (r, the root of u, r - rho0) there (geo_exit_ray), at the angle of cosine ca and sine sa off
// the outward radial
LineRay line_ray(float el, vec3 eye, float ca, float sa) {
	LineRay q;
	float b, gap, sigma;
	geo_impact(eye, ca, sa, b, gap, sigma);
	bool lensed = abs(el) < g_prof.w || (ca < 0.0 && b < g_prof2.x);
	q.z = zone_path(el, eye, lensed, ca, sa, b, gap, sigma, 31u);
	q.last = q.z.first == 4 ? geo_atan2(sa, ca) : q.z.at4.x + geo_asin(min(b / g_prof2.x, 1.0));
	return q;
}
// How far a ray of the eye at en turns to its first crossing, that turn's sine and cosine in sc; t: across the eye's radial, unit
float line_first(vec3 en, vec3 t, out vec2 sc) {
	float first = geo_atan2(-en.x, t.x);
	sc = vec2(-en.x, t.x) / max(length(vec2(en.x, t.x)), 1e-9);
	if (first > 0.0) return first;
	sc = -sc;
	return first + GEO_PI;
}

// A straight way that starts at r = r0 in the direction dir (outward, across; unit), turned by turn: r there and the length to it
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
	if (z.first == 4 || psi >= z.at4.x) return 4;
	if (z.first == 0 && psi < z.at2.x - z.whole.x) return 0;
	return psi < z.at2.x ? 1 : (psi < z.at2.x + z.m2 * z.cyl.x ? 2 : 3);
}

// Where a ray that turned by turn since its turning point or the cylinder's end is on a fillet: |l| and the way since. By Newton's steps on the turn as
// geo_leg_at has it, which says where the eye is too: so next to the eye the place is as exact as the turn from there, where any table's own error,
// a quarter of a millimetre, would be a degree. x: where they start, below 0 for the parabola through both ends of the leg, and where they come to
vec2 line_leg(LineRay q, float turn, inout float x) {
	GeoLeg g = q.z.g;
	if (x < 0.0) {
		float a = 2.0 * g.f0.x, b = (q.z.whole.x - a * g.xL) / max(g.xL * g.xL, GEO_TINY20);
		x = 2.0 * turn / max(a + sqrt(max(a * a + 4.0 * b * turn, 0.0)), GEO_TINY20);
	}
	x = clamp(x, 0.0, g.xL);
	float dx = 0.0, u = 0.0;
	vec2 pl, se, F;
	for (int it = 0; it < 24; it++) {
		geo_leg_at(g, x, pl, se);
		u = min(se.x * se.x, 0.5);
		F = 2.0 * geo_F(g.b, u);
		dx = clamp((turn - pl.x) / max(F.x, GEO_TINY20), -x, g.xL - x);
		if (abs(dx) < 3e-4) break;
		x += dx;
	}
	// the last step along the slopes: x is that near
	return vec2(g_prof.z + g_prof.y * (2.0 * geo_asin(se.x) - g_prof2.w + dx * 2.0 * se.y * inversesqrt(1.0 - u)), pl.y + F.y * dx);
}

// The ray turned by psi, on piece on of its way: l there and the way there; false if it never turns so far. x: line_leg's
bool line_cross(LineRay q, float psi, int on, inout float x, out float l, out float len) {
	ZonePath z = q.z;
	l = 0.0;
	len = 0.0;
	if (psi >= q.last) return false;
	if (on == 0 || on == 4) {
		// straight, from the eye or from where it leaves the zone
		bool eye = on == 0 || z.first == 4;
		float Rout = g_prof2.x, b = z.g.b, r;
		if (!line_straight(eye ? z.eye.x : Rout, eye ? z.dir : vec2(sqrt(max((Rout - b) * (Rout + b), 0.0)), b) / Rout, eye ? psi : psi - z.at4.x, r, len)) return false;
		if (!eye) len += z.at4.y;
		l = (on == 0 ? z.side : z.away) * (r - Rout + g_prof.w);
		return true;
	}
	if (on == 2) {
		float m = (psi - z.at2.x) / z.cyl.x;
		l = z.l2 + z.dl2 * m;
		len = z.at2.y + z.cyl.y * m;
		return true;
	}
	// (a ray that grazes the zone: its fillet has no length)
	bool inward = on == 1;
	vec2 at3 = zone_at3(z), at = z.g.span <= 0.0 ? vec2(g_prof.w, 0.0) : line_leg(q, max(inward ? z.at2.x - psi : psi - at3.x, 0.0), x);
	l = (inward ? z.side : z.away) * at.x;
	len = inward ? z.at2.y - at.y : at3.y + at.y;
	return true;
}

// ---------------------------------------------------------------- the lines on the surface
// S = r sqrt(f') sin a, and how strong the pull is, at |l| where the field is F (look_field), n.yz = n
float line_level(float r, vec2 F, vec2 n) { return r * sqrt(F.x) * abs(n.x); }
float line_pull(vec2 F, vec2 n) { return max(length(vec2(F.x * n.y, F.y * n.x)), GEO_TINY20); }
// How many metres off the axis at the lines' start the one of this level would be
float line_index(float level) {
	float top = line_top(), r2 = level * level + top * top;
	return level * inversesqrt(max(1.0 - 2.0 * g_beta * inversesqrt(r2) / r2, 0.01));
}

// The line nearest to a place (|l| = al, n.yz = n; r, dr / d|l| (rise) and the field F there), the axis's 0: how far off it that is, outward, and how far along it (m); which way the one and the
// other grow, along |l| and round the throat from the top (unit)
int line_near(float al, float r, float rise, vec2 n, vec2 F, out float off, out float way, out vec2 across, out vec2 along) {
	float sina = abs(n.x);
	if (n.y > 0.0 && r * sina <= 0.5) {
		off = r * sina;
		way = line_top() - g_prof2.x + g_prof.w - al;
		across = normalize(vec2(rise * sina, n.y));
		along = vec2(-across.y, across.x);
		return 0;
	}
	float pull = line_pull(F, n), level = line_level(r, F, n);
	int line = clamp(int(line_index(level) + 0.5), 1, line_count());
	across = vec2(F.y * sina, F.x * n.y) / pull;
	along = vec2(-across.y, across.x);
	// What S is off the line's over how it grows there, and half of how that changes on the way (docs/gravity.md, «Показ»). By the throat's middle (p < 1) S goes as the root
	// of |l|, and to nought before |l| does, so there its share is taken by S here
	float s = line_start(float(line)), d = level - s, p = F.x / F.y;
	vec2 a2 = across * across;
	off = d * sqrt(F.x) / pull;
	off *= 1.0 + 0.5 * ((p * p - 1.0) * a2.x * a2.x * d / max(p < 1.0 ? level : max(level, s), GEO_TINY20) + clamp(across.x * a2.y * (2.0 - rise * p - p * p) / (r * p) * off, -0.5, 0.5));
	float phi = r * F.y * n.y, at = line_node(phi) * float(LINE_NODES - 1);
	int k = clamp(int(at), 0, LINE_NODES - 2), row = LINE_NODES * (line - 1);
	way = mix(arcs[row + k], arcs[row + k + 1], at - float(k)) - phi;
	return line;
}

#if defined(LINE_RAYS) || defined(LINE_TILES)
struct LineCorner {
	float y, z;         // where the crossing is, off the axis and over the throat's centre (m)
	float index, rate;  // line_index there, below 0 on one side of the axis, and how much it changes a metre across the lines
	float l, way;       // way below 0: the ray never turns so far
};
uint corner_row(uvec2 at, uint v) {
	uvec2 n = (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u + 1u;
	return uint(LINE_TURNS) * (n.x * (n.y * v + at.y) + at.x);
}
#endif

#ifdef LINE_RAYS
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uvec2 at = gl_GlobalInvocationID.xy;
	uint v = gl_GlobalInvocationID.z;
	if (any(greaterThan(at, (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u))) return;
	uint row = corner_row(at, v);
	vec2 p, sc;
	float rho, sz, k, ca, sa, b, gap, sigma;
	vec3 t;
	fov_texel(vec2(8u * at) - 0.5, v, p, rho, sz, k);
	vec3 d = fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v), eye = EYE(4, v).xyz;
	vec4 e = EYE(0, v);
	geo_exit_ray(e.x, eye, e.yzw, d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v), ca, sa, t, b, gap, sigma);
	LineRay q = line_ray(e.x, eye, ca, sa);
	float first = line_first(e.yzw, t, sc);
	vec2 n = normalize(sc.y * e.zw + sc.x * t.yz);
	for (int turn = 0; turn < LINE_TURNS; turn++, n = -n) {
		float psi = first + GEO_PI * float(turn), l, len, x = -1.0;
		LineCorner c = LineCorner(0.0, 0.0, 0.0, 0.0, 0.0, -1.0);
		if (line_cross(q, psi, line_piece(q, psi), x, l, len)) {
			float r = geo_r(abs(l)), index;
			vec2 F = look_field(abs(l), r);
			index = min(line_index(line_level(r, F, n)), 1e4);
			c = LineCorner(r * n.x, r * n.y, n.x < 0.0 ? -index : index, line_pull(F, n) * inversesqrt(max(F.x, GEO_TINY20)), l, len);
		}
		corners[row + uint(turn)] = uvec4(floatBitsToUint(vec2(c.y, c.z)), packHalf2x16(vec2(c.index, min(c.rate, 1e4))), packHalf2x16(clamp(vec2(c.l, c.way), -6e4, 6e4)));
	}
}
#endif

#ifdef LINE_TILES
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
vec2 tile_ends(vec4 a) {
	return vec2(min(min(a.x, a.y), min(a.z, a.w)), max(max(a.x, a.y), max(a.z, a.w)));
}
// Whether a line may show in a tile at a crossing of its corners' rays (each number of LineCorner of the left and the right one, then of those below)
bool tile_near(vec4 y4, vec4 z4, vec4 i4, vec4 rate4, vec4 l4, vec4 way) {
	// what the corners differ by, and half of that more for how the picture bends between them
	const float BENT = 0.5;
	vec2 y = tile_ends(y4), z = tile_ends(z4), i = tile_ends(i4), l = tile_ends(l4), w = tile_ends(way);
	float rate = tile_ends(rate4).y, dy = BENT * (y.y - y.x) + LINE_REACH, dz = BENT * (z.y - z.x) + 0.02;
	bool high = z.y + dz >= -g_lift && z.x - dz <= line_top();       // over the floor, and not over the lines' start
	// texels so wide that the lines fade out (line_at), by far: some are narrower than the corners say. But by the axis and the throat's middle, where the index goes to nought and back
	bool one_side = l.x * l.y > 0.0;
	vec4 step_ = abs(vec4(i4.y - i4.x, i4.w - i4.z, i4.z - i4.x, i4.w - i4.y)) / 8.0;
	bool faint = one_side && i.x * i.y > 0.0 && min(step_.x, step_.y) + min(step_.z, step_.w) > 6.0 * LINE_THIN.y * rate;
	if (!one_side) i = vec2(min(i.x, 0.0), max(i.y, 0.0));
	bool axis = y.x - dy <= 0.0 && y.y + dy >= 0.0 && z.y + dz > 0.0;
	// the lines whose numbers are between the corners' indices
	float di = BENT * (i.y - i.x) + 0.02 + LINE_REACH * rate, from = ceil(i.x - di), to = floor(i.y + di);
	if (from == 0.0) from = 1.0;
	if (to == 0.0) to = -1.0;
	bool lines_ = max(from, -float(line_count())) <= min(to, float(line_count()));
	// (w below 0: at one of the corners the crossing is past infinity)
	return w.y >= 0.0 && (w.x < 0.0 || high && !faint && (axis || lines_));
}
void main() {
	uint v = gl_GlobalInvocationID.z, t = gl_GlobalInvocationID.x;
	uvec2 nt = (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u;
	if (t >= nt.x * nt.y) return;
	uvec2 xy = uvec2(t % nt.x, t / nt.x);
	vec3 mid, d1, d2, d3, d4;
	if (tile_unseen(vec2(8u * xy), v, mid, d1, d2, d3, d4)) return;
	uvec4 rows = uvec4(corner_row(xy, v), corner_row(xy + uvec2(1u, 0u), v), corner_row(xy + uvec2(0u, 1u), v), corner_row(xy + 1u, v));
	uint turns = 0u;
	for (uint turn = 0u; turn < uint(LINE_TURNS); turn++) {
		uvec4 a = corners[rows.x + turn], b = corners[rows.y + turn], c = corners[rows.z + turn], d = corners[rows.w + turn];
		vec2 ia = unpackHalf2x16(a.z), ib = unpackHalf2x16(b.z), ic = unpackHalf2x16(c.z), id = unpackHalf2x16(d.z);
		vec2 la = unpackHalf2x16(a.w), lb = unpackHalf2x16(b.w), lc = unpackHalf2x16(c.w), ld = unpackHalf2x16(d.w);
		if (tile_near(uintBitsToFloat(uvec4(a.x, b.x, c.x, d.x)), uintBitsToFloat(uvec4(a.y, b.y, c.y, d.y)), vec4(ia.x, ib.x, ic.x, id.x),
				vec4(ia.y, ib.y, ic.y, id.y), vec4(la.x, lb.x, lc.x, ld.x), vec4(la.y, lb.y, lc.y, ld.y))) turns |= 1u << turn;
	}
	// (the tests' picture: every tile)
	if (fovp.pic.w >= ALONE) turns = (1u << LINE_TURNS) - 1u;
	if (turns == 0u) return;
	uint n = atomicAdd(lt.args[3], 1u);
	lt.tiles[n] = xy.x | (xy.y << 10) | (v << 20) | (turns << LINE_TURN_BIT);
	atomicMax(lt.args[0], min(n / LINE_GROUP + 1u, LIST_ROW));
	atomicMax(lt.args[1], LIST_ROWS(n + 1u, LINE_GROUP));
}
#endif

#ifdef LINE_TEXELS
// How much of [x - w/2, x + w/2] is within [a, b], and its middle there
vec4 line_share(vec4 x, float w, float a, float b, out vec4 mid) {
	vec4 lo = max(x - 0.5 * w, vec4(a)), hi = min(x + 0.5 * w, vec4(b));
	mid = clamp(0.5 * (lo + hi), vec4(a), vec4(b));
	return max(hi - lo, vec4(0.0)) / w;
}
// How much of a texel w across a stripe of half width h covers, x off its middle
vec4 line_stripe(vec4 x, float w, vec4 h) {
	return max(min(x + 0.5 * w, h) - max(x - 0.5 * w, -h), vec4(0.0)) / w;
}
// Of a texel w.x across and w.y along, x across and y along from an arrow's middle, how much its triangle grown by rim covers
vec4 line_arrow(vec4 x, vec4 y, vec2 w, float rim) {
	vec4 mid;
	float tip = ARROW_HALF + 2.236068 * rim;
	vec4 along = line_share(y, w.y, -ARROW_HALF - rim, tip, mid);
	return along * line_stripe(x, w.x + 0.5 * min(w.y, 2.0 * ARROW_HALF), 0.5 * (tip - mid));
}

// What the lines at (|l|, n.yz) cover of four texels, right and down of there by so many of dx and dy, a texel's sides: along |l|, and across round
// the throat from the top (metres). Their colour, and the share of it in what is covered: the rest is the rim's
mediump vec4 line_at(float al, vec2 n, vec2 dx, vec2 dy, vec4 right, vec4 down, out mediump vec3 col, out mediump vec4 bright) {
	float r = geo_r(al), sina = abs(n.x), rise = geo_drdw(al).x;
	vec2 F = look_field(al, r);
	col = vec3(0.0);
	bright = vec4(0.0);
	vec2 across, along;
	float off, way;
	line_near(al, r, rise, n, F, off, way, across, along);
	vec2 gx = vec2(dot(dx, across), dot(dx, along)), gy = vec2(dot(dy, across), dot(dy, along));
	vec2 w = max(abs(gx) + abs(gy), vec2(1e-7));
	float thin = 1.0 - smoothstep(LINE_THIN.x, LINE_THIN.y, w.x);
	if (thin <= 0.0 || !(abs(off) <= LINE_REACH + w.x)) return vec4(0.0);
	vec4 x = off + right * gx.x + down * gy.x, y = way + right * gx.y + down * gy.y;
	// a texel as long as from an arrow to the next has the share of one that all of them have
	w.y = min(w.y, ARROW_GAP);
	y = (fract(y / ARROW_GAP) - 0.5) * min(2.0 * (ARROW_GAP - w.y), ARROW_GAP);
	vec4 all_ = max(line_stripe(x, w.x, vec4(LINE_WIDTH + LINE_RIM)), line_arrow(x, y, w, LINE_RIM));
	bright = min(max(line_stripe(x, w.x, vec4(LINE_WIDTH)), line_arrow(x, y, w, 0.0)) / max(all_, vec4(1e-6)), vec4(1.0));
	col = min(LINE_GLOW * look_grav_colour(look_grav_level(line_pull(F, n))), vec3(1.0));
	// from the lines' start down to the floor: how high the texels are and how tall
	vec2 up = vec2(n.y * rise, -sina);
	float ux = dot(dx, up), uy = dot(dy, up), tall = max(abs(ux) + abs(uy), 1e-7);
	vec4 high = r * n.y + right * ux + down * uy;
	return thin * all_ * clamp((high + g_lift) / tall + 0.5, 0.0, 1.0) * clamp((line_top() - high) / tall + 0.5, 0.0, 1.0);
}

// An invocation a square of 2 x 2 texels, the four at RIGHT and DOWN of its middle, a texel's sides. Its rays are two that differ by a texel in their angle off the eye's radial direction, either side of the
// middle: how the place where they cross the surface changes with that angle there is no form for. How it changes round that direction is known
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
const vec4 RIGHT = vec4(-0.5, 0.5, -0.5, 0.5), DOWN = vec4(-0.5, -0.5, 0.5, 0.5);
void main() {
	uint listed = LINE_GROUP * LIST_GROUP + gl_LocalInvocationIndex / 16u, i = gl_LocalInvocationIndex % 16u;
	if (listed >= lt.args[3]) return;
	uint tile = lt.tiles[listed], turns = tile >> LINE_TURN_BIT, v = TILE_EYE(tile);
	ivec3 id = ivec3(8u * TILE_AT(tile) + 2u * uvec2(i & 3u, i >> 2), v);
	// the middle's ray D, and how it changes from a texel to the next, across and down
	vec2 id2 = vec2(id.xy) + 0.5, p, sc;
	float rho, size, k, ca, sa, b, gap, sigma;
	fov_texel(id2, v, p, rho, size, k);
	vec2 q = (id2 + 0.5 - EYE_OF(fovp.warp0, v).zw) / max(rho, 1e-6), px = 2.0 / fovp.pic.xy;
	vec2 to_x = (vec2(k, 0.0) + (size - k) * q.x * q) * px, to_y = (vec2(0.0, k) + (size - k) * q.y * q) * px;
	mat3x4 rays = mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat3(EYE_OF(fovp.ray, v));
	vec4 e = EYE(0, v), D = rays * vec3(p * px - 1.0, 1.0), D_x = rays * vec3(to_x, 0.0), D_y = rays * vec3(to_y, 0.0);
	vec3 t, eye = EYE(4, v).xyz;
	float one = inversesqrt(dot(D, D));
	geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, t, b, gap, sigma);
	vec3 aside = cross(e.yzw, t);
	// how much its angle off the radial changes, and its angle round that; the most of the first within a texel
	vec2 lean = (ca * vec2(dot(t, D_x.yzw), dot(t, D_y.yzw)) - sa * (e.x < 0.0 ? -1.0 : 1.0) * vec2(D_x.x, D_y.x)) * one;
	vec2 spin = vec2(dot(aside, D_x.yzw), dot(aside, D_y.yzw)) * one / max(sa, 1e-6);
	float wide = max(min(abs(lean.x) + abs(lean.y), sa), 2e-5);
	// its first crossing: after what turn, how that changes, n.yz there and by what angle round the throat that turns, its size where n.y > 0
	float first = line_first(e.yzw, t, sc), over = sc.y * t.x - sc.x * e.y;
	vec2 first_ = -sc.x * aside.x / (abs(over) < 1e-6 ? 1e-6 : over) * spin;
	vec2 n = normalize(sc.y * e.zw + sc.x * t.yz), on_ = sc.y * t.yz - sc.x * e.zw;
	vec2 n_x = on_ * first_.x + sc.x * aside.yz * spin.x, n_y = on_ * first_.y + sc.x * aside.yz * spin.y;
	vec2 sweep = n.y * vec2(n_x.x, n_y.x) - n.x * vec2(n_x.y, n_y.y);
	LineRay q1 = line_ray(e.x, eye, ca + 0.5 * wide * sa, sa - 0.5 * wide * ca), q2 = line_ray(e.x, eye, ca - 0.5 * wide * sa, sa + 0.5 * wide * ca);
	// The four texels': how far what they show is, what of them is uncovered, how far the lines over them are, and the red, green and blue of those
	vec4 back = abs(vec4(imageLoad(out_img, id).a, imageLoad(out_img, id + ivec3(1, 0, 0)).a, imageLoad(out_img, id + ivec3(0, 1, 0)).a, imageLoad(out_img, id + ivec3(1, 1, 0)).a));
	vec4 way = back;
	mediump vec4 left = vec4(1.0), red = vec4(0.0), green = vec4(0.0), blue = vec4(0.0);
	float far = max(max(back.x, back.y), max(back.z, back.w));
	// the nearest crossings first
	while (turns != 0u) {
		int turn = findLSB(turns);
		turns &= turns - 1u;
		float psi = first + GEO_PI * float(turn), x = -1.0, l1, l2, len1, len2;
		int on = line_piece(q1, psi);
		if (!line_cross(q1, psi, on, x, l1, len1) || !line_cross(q2, psi, line_piece(q2, psi), x, l2, len2)) continue;
		float l = 0.5 * (l1 + l2), len = 0.5 * (len1 + len2), al = abs(l), dr = geo_dr(al), r = g_prof.x + dr;
		if (len > far) break;
		// how l and the way grow as the ray turns, and by the texel
		float out_ = on < 2 ? -q1.z.side : on == 2 ? q1.z.dl2 : q1.z.first == 4 && q1.z.dir.x * geo_cos(psi) + q1.z.dir.y * geo_sin(psi) < 0.0 ? -q1.z.side : q1.z.away;
		float b_ = max(0.5 * (q1.z.g.b + q2.z.g.b), 1e-9), rate = out_ * r * sqrt(max(dr - g_prof.y * (q1.z.g.sigma + q2.z.g.sigma), 0.0) * (r + b_)) / b_;
		vec2 m = (turn & 1) == 0 ? n : -n, along = (l < 0.0 ? -1.0 : 1.0) * (rate * first_ + (l2 - l1) / wide * lean);
		vec2 away = r * r / b_ * first_ + (len2 - len1) / wide * lean, round_ = sweep * (m.x < 0.0 ? -r : r);
		mediump vec3 col;
		mediump vec4 bright, a = line_at(al, m, vec2(along.x, round_.x), vec2(along.y, round_.y), RIGHT, DOWN, col, bright);
		a *= vec4(lessThan(len + RIGHT * away.x + DOWN * away.y, back)) * left;
		red += a * mix(vec4(LINE_RIM_COLOUR.r), vec4(col.r), bright);
		green += a * mix(vec4(LINE_RIM_COLOUR.g), vec4(col.g), bright);
		blue += a * mix(vec4(LINE_RIM_COLOUR.b), vec4(col.b), bright);
		left -= a;
		// what a texel mostly shows says how far it is, below nought: something in front of the floor and the sky (behind.gdshaderinc)
		way = mix(way, vec4(-len), vec4(lessThan(left, vec4(0.5))) * vec4(equal(way, back)));
		if (all(lessThan(left, vec4(1.0 / 256.0)))) break;
	}
	for (int j = 0; j < 4; j++) if (left[j] < 1.0) {
		ivec3 at = id + ivec3(j & 1, j >> 1, 0);
		vec3 sum = vec3(red[j], green[j], blue[j]);
		imageStore(out_img, at, fov_pixel(fov_tinted(sum / (1.0 - left[j]), size) * (1.0 - left[j]) + left[j] * imageLoad(out_img, at).rgb, way[j]));
	}
}
#endif
#endif
