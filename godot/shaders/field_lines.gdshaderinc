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
// Then each frame. LINE_RAYS: where the rays through the corners of the tiles of 8 x 8 texels cross. By those LINE_TILES: which tiles may show a line, and at which half turns; and
// LINE_SQUARES: which of their squares of 2 x 2 texels. LINE_TEXELS: those squares, over what the texture shows and up to it. Where a square's middle ray crosses the corners round it
// say as exactly as is to be seen (LINE_FIT), but for some tiles, most by the rings of light round the throat: there each square has two rays of its own.
// (A ray costs the headset more than all the rest of a square, and most squares show no line.)
// A program longer than the headset's instruction cache takes it up to twice the time: 3968 dwords by tools/adreno_stats.sh fit, 4064 do not. LINE_SQUARES and LINE_OWN just fit: so what they do twice
// or more is a loop there, and [[dont_unroll]] keeps its compiler from writing it out

// What there is to look up. LINE_HUES colours of the lines by the pull (line_hue), as roots, 0 to 255: at the steepest, by 0.91 g, one goes 3400 of those a whole table, so half a place aside
// is 0.4 of one, and as much again is the rounding. And of each line but the axis's s + phi, s the way along it and phi the potential, at LINE_NODES places even in line_node
layout(set = 1, binding = 0, std430) buffer LineArcs {
	uint hues[LINE_HUES];
	float arcs[];
};
// The rays through the tiles' corners, LINE_TURNS places each, one a half turn: y and z, off the axis and over the throat's centre, and line_index (below 0 on one side of the axis), all
// over the light's way there, and how much the index changes a metre across the lines, half floats; then l over the way and 1 over the way. (Over the way they go evenly across the
// picture, like any place on a plane seen in perspective. In a lens it bends.) Those after more half turns (FieldLines.TURNS) are not drawn: the light has gone over 56 m round the throat to
// the next, and a pixel of the headset is as wide as a line there
layout(set = 1, binding = 1, std430) buffer LineRays {
	uvec4 corners[];
};
// Of each, half floats: n.yz at its first half turn, how much further than to there it turns before it is out of all lines' reach (line_far), and how many places it has and one more,
// with the sign of l where it ends
layout(set = 1, binding = 3, std430) buffer LineHeads {
	uvec2 heads[];
};
// The tiles that may show a line, for LINE_SQUARES, by how many half turns there are to look at; then the squares that may, for LINE_TEXELS: those with one half turn to show and those with
// more, and the same of those that need rays of their own. The headset takes 128 at once and each waits for the one with the most. How many there are in each list, and they
layout(set = 1, binding = 2, std430) buffer LineLists {
	uint count[LINE_LISTS];
	uint items[];
} ll;
// Their dispatches, of up to LIST_ROW groups of 64 a row, and how many groups that is: one for all the tiles' lists, in a buffer that LINE_TILES fills, and one for each of the squares', in one
// that LINE_SQUARES does. Two buffers, for the pass that such a one dispatches may not have it for its own (Foveation's _stage has a copy made instead, and that costs the headset 0.02 ms each).
// Each more dispatch costs it as much. So the tiles have one between them; the squares' passes are different programs, and sharing one is dearer
#ifdef LINE_RAYS
layout(set = 1, binding = 4, std430) buffer LineTileGroups { uint tile_groups[4]; };
layout(set = 1, binding = 5, std430) buffer LineSquareGroups { uint square_groups[4][4]; };
#elif defined(LINE_TILES) || defined(LINE_SQUARES)
layout(set = 1, binding = 4, std430) buffer LineGroups { uint groups[][4]; };
#elif defined(LINE_TEXELS) || defined(LINE_OWN)
// What is drawn over the texture takes the lines before it from here (behind.gdshaderinc): in the texture they are mixed with what is behind them. First the red, green and blue that they bring
// to a texel, a byte each, as a whole number: no bits of a float that may be none; and where the texture shows a body behind them (foveation.gdshaderinc's BODIES), one less than nought less that.
// Then the way to them, with how much of the texel they cover as its last byte. This is written only
// where the texture's own way is below nought and its last digit one: the rest is an older frame's
layout(set = 1, binding = 4, rg32f) uniform restrict writeonly image2DArray line_img;
#endif
#define LINE_TILE_LISTS uint(LINE_TURNS)
#define LINE_ONE_LIST LINE_TILE_LISTS
#define LINE_MORE_LIST (LINE_TILE_LISTS + 1u)
#define LINE_OWN_LISTS 2u        // so much after either of those
#define LINE_RING (1u << LINE_TURNS)        // of a tile's half turns, the bit after them: a ring of light goes through it
#define LINE_OFF 0.25            // how much of what the second differences at a tile's corners differ by its squares may be off by
#ifdef EYE_OF        // (ref/test_field_lines.py takes the rest of this without any eyes)
uvec2 line_tiles_n(uint v) { return (uvec2(EYE_OF(fovp.warp1, v).zw) + 7u) / 8u; }
// Where a list's items are: as many places as there are tiles for each of the tiles' lists, 16 times that, filled by the squares' first two lists from either end, and 32 times that for the others. A tile: TILE_AT's,
// TILE_EYE's, the half turns from the bit 21 on. A square: x | y << 12 | eye << 23 | the half turns << 24, enough for a texture of 8192 x 4096 texels; if it needs its own rays, after
// that at which of them
uint line_item(uint list, uint n) {
	uvec2 nt = line_tiles_n(0u);
	uint tiles = 2u * nt.x * nt.y;
	return list <= LINE_ONE_LIST ? list * tiles + n : list == LINE_MORE_LIST ? (LINE_TILE_LISTS + 16u) * tiles - 1u - n
			: list == LINE_ONE_LIST + LINE_OWN_LISTS ? (LINE_TILE_LISTS + 16u) * tiles + 2u * n : (LINE_TILE_LISTS + 48u) * tiles - 2u - 2u * n;
}
#endif
#if defined(LINE_TILES) || defined(LINE_SQUARES)
// What a group of 64 adds to each of the lists it may, and which of a list its first is: counted by themselves first, and then all at once. Each count that all groups share costs the headset a
// nanosecond or more, as much as the rest of a square
shared uint s_adds[LINE_TILE_LISTS], s_first[LINE_TILE_LISTS];
void line_adds_none() {
	if (gl_LocalInvocationIndex == 0u) for (uint k = 0u; k < LINE_TILE_LISTS; k++) s_adds[k] = 0u;
	barrier();
}
// (after all have added theirs to s_adds) to count lists from that one on. Each list has groups of 64 of its own in the dispatch over it: all in the first one, or the next one each
void line_add(uint list, uint count, bool one) {
	barrier();
	if (gl_LocalInvocationIndex == 0u) for (uint k = 0u; k < count; k++) if (s_adds[k] != 0u) {
		uint first = atomicAdd(ll.count[list + k], s_adds[k]), more = (first + s_adds[k] + 63u) / 64u - (first + 63u) / 64u, to = one ? 0u : k;
		s_first[k] = first;
		if (more != 0u) {
			uint now = atomicAdd(groups[to][3], more) + more;
			atomicMax(groups[to][0], min(now, LIST_ROW));
			atomicMax(groups[to][1], LIST_ROWS(now, 1u));
		}
	}
	barrier();
}
#endif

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
// No line is further from the throat's centre. Off the axis one is S / sqrt(f'), f' = 1 - 2 beta / r^3 outside: with beta above 0 it goes out on its way down, the furthest beside the
// throat, where r is that itself, r^2 = S^2 + 2 beta / r and r > S; with beta below 0 it is never further than S
float line_far() {
	float s = line_start(float(line_count()));
	return length(vec2(sqrt(s * s + 2.0 * max(g_beta, 0.0) / s), max(line_top(), g_lift))) + LINE_REACH;
}
// Where the potential phi = f cos a is among LINE_NODES, 0..1: all of it from the far floor up
float line_node(float phi) {
	float x = phi / 3.0;
	return 0.5 + 0.5 * x * inversesqrt(1.0 + x * x);
}

// Which of hues is that of a pull so strong
int line_hue(float pull) { return int(pull / (1.0 + pull) * float(LINE_HUES - 1) + 0.5); }

#ifdef LINE_ARCS
// The colours, or a line (gl_WorkGroupID.x; the axis's own way is |l|). Down it ds = -dphi / g, so s + phi changes only where the field is not 1 g and has an end
// however far the floor is.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared float s_rate[LINE_NODES];
void main() {
	uint line = gl_WorkGroupID.x;
	if (int(line) > line_count()) return;
	if (line == 0u) {
		for (uint k = gl_LocalInvocationIndex; k < uint(LINE_HUES); k += 64u) {
			float share = float(k) / float(LINE_HUES - 1), pull = share / max(1.0 - share, 1e-6);
			hues[k] = packUnorm4x8(vec4(sqrt(min(LINE_GLOW * look_grav_colour(look_grav_level(pull)), vec3(1.0))), 0.0));
		}
		return;
	}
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
			// (where the field is too weak for a number the line is further off)
			if (r * r * F.x * (1.0 - c) * (1.0 + c) >= s * s) b = m;
			else a = m;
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
	q.z = zone_path(el, eye, lensed, ca, sa, b, gap, sigma);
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

// A straight way that starts at r = r0 in the direction dir (outward, across; unit), turned by turn: r there and the length to it; false if it never turns so far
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
// How many metres off the axis at the lines' start the one of this level would be: line_start the other way, by a guess y of it. Each such step leaves a sixth of the guess's error or less
float line_index_by(float level, float y) {
	float top = line_top(), r2 = y * y + top * top;
	return level * inversesqrt(max(1.0 - 2.0 * g_beta * inversesqrt(r2) / r2, 0.01));
}
// Near enough to tell which line is the nearest: up to a sixth of a line off in a wide throat
float line_index(float level) { return line_index_by(level, level); }
// And near enough to tell whether one is between two places: to a hundredth
float line_index_near(float level) { return line_index_by(level, line_index_by(level, line_index(level))); }
// Between what that is within LINE_REACH of a place (|l| = al, n.yz = n), below nought on the side of n.y < 0. It grows along |l| and to the sides: by what it does out along |l| and in, and to the
// side, all as far. (Not by how fast it grows at the place: by the throat's middle, l = 0, that has no end.) line_near has a place nearer to a line than it is by how the growth itself changes on
// the way there, which counts by a bend as narrow as an arrow: so as much further here
vec2 line_range(float al, float r, vec2 n) {
	vec2 F = look_field(al, r);
	float sina = abs(n.x), a = r * sqrt(max(F.x, 0.0)), level = a * sina, p = max(F.x / max(F.y, GEO_TINY20), 1e-6), pull = line_pull(F, n), up = F.x * n.y / pull;
	float more = 0.5 * LINE_REACH * (max(p * p - 1.0, 0.0) * pull * inversesqrt(max(F.x, GEO_TINY20)) / max(level, 1e-6) + up * up * (2.0 + p + p * p) / (r * p));
	float reach = LINE_REACH * (1.0 + min(more, 1.0)), in_ = max(al - reach, 0.0), out_ = al + reach, r_ = geo_r(in_), R = geo_r(out_);
	float less = r_ * sqrt(max(look_field(in_, r_).x, 0.0)), most = R * sqrt(max(look_field(out_, R).x, 0.0)), side = reach / r;
	// (what the sine of n's angle from the top changes by at the most)
	side *= abs(n.y) + 0.5 * side;
	vec2 at = vec2(level - length(vec2((a - less) * sina, a * side)), level + length(vec2((most - a) * (sina + side), a * side)));
	// (the axis's line is 0, and only it: a place by the throat's middle, where the index goes to nought, is not at it for that)
	at.x = sina < side ? max(at.x, most * (sina - side)) : max(at.x, 0.05);
	if (n.x < 0.0) at = -at.yx;
	// (and a last digit of a half float, which they are kept as)
	at += vec2(-1e-3, 1e-3) * abs(at);
	return vec2(line_index_near(at.x), line_index_near(at.y));
}

// The line nearest to a place (|l| = al, n.yz = n; r, dr / d|l| (rise) and the field F there), the axis's 0: how far off it that is, outward, and how far along it (m); which way the one and the
// other grow, along |l| and round the throat from the top (unit)
int line_near(float al, float r, float rise, vec2 n, vec2 F, out float off, out float way, out vec2 across, out vec2 along) {
	float sina = abs(n.x);
	if (n.y > 0.0 && r * sina <= 0.5) {
		// (round the throat and not across it: r a where it does not widen, r sin a in the plane. And along the axis, not out from the middle)
		off = r * sina * (1.0 + (1.0 - rise * rise) * sina * sina / 6.0);
		way = line_top() - g_prof2.x + g_prof.w - al + rise * r * sina * sina / (1.0 + n.y);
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
	off = d * sqrt(max(F.x, GEO_TINY20)) / pull;
	float more = 0.5 * ((p * p - 1.0) * a2.x * a2.x * d / max(p < 1.0 ? level : max(level, s), GEO_TINY20) + clamp(across.x * a2.y * (2.0 - rise * p - p * p) / (r * p) * off, -0.5, 0.5));
	// (far from a line that says nothing any more: 1 + more may be nought there, and the place would be on one. So below a half it goes on as evenly, but never to nought)
	off *= more > -0.5 ? 1.0 + more : -0.25 / more;
	float phi = r * F.y * n.y, at = line_node(phi) * float(LINE_NODES - 1);
	int k = clamp(int(at), 0, LINE_NODES - 2), row = LINE_NODES * (line - 1);
	way = mix(arcs[row + k], arcs[row + k + 1], at - float(k)) - phi;
	return line;
}

#if defined(LINE_RAYS) || defined(LINE_TILES) || defined(LINE_SQUARES) || defined(LINE_TEXELS) || defined(LINE_OWN)
uint line_corner(uvec2 at, uint v) {
	uvec2 n = line_tiles_n(v) + 1u;
	return n.x * (n.y * v + at.y) + at.x;
}
// Of a tile's corners, the left one and the right one, then those below; and of those left of the left ones and right of the right ones, and those over the upper ones and
// under the lower ones (at the texture's edge they are the same: inside is false)
uvec4 line_corners(uvec2 xy, uint v) {
	return uvec4(line_corner(xy, v), line_corner(xy + uvec2(1u, 0u), v), line_corner(xy + uvec2(0u, 1u), v), line_corner(xy + 1u, v));
}
bool line_corners_round(uvec2 xy, uint v, uvec4 at, out uvec4 beside, out uvec4 over) {
	uvec2 nt = line_tiles_n(v), lo = uvec2(greaterThan(xy, uvec2(0u))), hi = uvec2(lessThan(xy + 1u, nt));
	beside = at + uvec4(-lo.x, hi.x, -lo.x, hi.x);
	over = at + (nt.x + 1u) * uvec4(-lo.y, -lo.y, hi.y, hi.y);
	return lo.x + lo.y + hi.x + hi.y == 4u;
}
// The second differences at a tile's corners of what they hold (q), across and down: by what those round it do (b), and the tile's other corner
#define LINE_ACROSS(b, q) ((b) + (q).yxwz - 2.0 * (q))
#define LINE_DOWN(b, q) ((b) + (q).zwxy - 2.0 * (q))
#endif

#ifdef LINE_RAYS
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uvec2 at = gl_GlobalInvocationID.xy;
	uint v = gl_GlobalInvocationID.z;
	// the first pass empties the lists for the others: no items, no groups
	if (at.x + at.y + v == 0u) {
		for (int k = 0; k < LINE_LISTS; k++) ll.count[k] = 0u;
		tile_groups = square_groups[0] = square_groups[1] = square_groups[2] = square_groups[3] = uint[4](0u, 1u, 1u, 0u);
	}
	if (any(greaterThan(at, line_tiles_n(v)))) return;
	uint corner = line_corner(at, v), row = uint(LINE_TURNS) * corner;
	vec2 sc;
	ivec2 past;
	float ca, sa, b, gap, sigma, x = -1.0, l, len;
	vec3 t, d = fov_corner(vec2(8u * at), v, past), eye = EYE(4, v).xyz;
	vec4 e = EYE(0, v);
	geo_exit_ray(e.x, eye, e.yzw, d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v), ca, sa, t, b, gap, sigma);
	LineRay q = line_ray(e.x, eye, ca, sa);
	float psi = line_first(e.yzw, t, sc);
	vec2 n = normalize(sc.y * e.zw + sc.x * t.yz);
	// (past the zone the way is straight: with x more to turn it is b / sin x from the centre)
	uvec2 head = uvec2(packHalf2x16(n), packHalf2x16(vec2(clamp(q.last - geo_asin(min(q.z.g.b / line_far(), 1.0)) - psi, -30.0, 30.0), 0.0)));
	uint met = 0u;
	for (; met < uint(LINE_TURNS); met++, n = -n, psi += GEO_PI) {
		if (!line_cross(q, psi, line_piece(q, psi), x, l, len)) break;
		float r = geo_r(abs(l)), h = 1.0 / max(len, 1e-3);
		corners[row + met] = uvec4(packHalf2x16(r * h * n), packHalf2x16(line_range(abs(l), r, n) * h), floatBitsToUint(vec2(l * h, h)));
	}
	head.y |= packHalf2x16(vec2(0.0, q.z.away * (1.0 + float(met))));
	heads[corner] = head;
}
#endif

#if defined(LINE_TILES) || defined(LINE_SQUARES)
// Of a tile's four corners, the left one and the right one, then those below: the heads
struct LineTile {
	vec4 y, z, more, ends;
};
LineTile line_tile(uvec4 at) {
	uvec2 a = heads[at.x], b = heads[at.y], c = heads[at.z], d = heads[at.w];
	mat4x2 n = mat4x2(unpackHalf2x16(a.x), unpackHalf2x16(b.x), unpackHalf2x16(c.x), unpackHalf2x16(d.x)), m = mat4x2(unpackHalf2x16(a.y), unpackHalf2x16(b.y), unpackHalf2x16(c.y), unpackHalf2x16(d.y));
	#define LINE_FOUR(m, i) vec4(m[0][i], m[1][i], m[2][i], m[3][i])
	return LineTile(LINE_FOUR(n, 0), LINE_FOUR(n, 1), LINE_FOUR(m, 0), LINE_FOUR(m, 1));
}
// What the four hold at a half turn, if all do (line_met)
// What something is in a tile, by its corners' least and most: they differ by that, and most of it more for how the picture bends between them
const float BENT = 0.75;
struct LineTurn {
	vec4 y, z, from, to, g, h;
};
float line_met_by(uvec4 at) {
	vec4 e = abs(vec4(unpackHalf2x16(heads[at.x].y).y, unpackHalf2x16(heads[at.y].y).y, unpackHalf2x16(heads[at.z].y).y, unpackHalf2x16(heads[at.w].y).y));
	return min(min(e.x, e.y), min(e.z, e.w));
}
bool line_met(LineTile c, uint turn) { return all(greaterThan(abs(c.ends), vec4(float(turn) + 1.5))); }
LineTurn line_turn(uvec4 at, uint turn) {
	at = uint(LINE_TURNS) * at + turn;
	uvec4 a = corners[at.x], b = corners[at.y], e = corners[at.z], d = corners[at.w];
	mat4x2 yz = mat4x2(unpackHalf2x16(a.x), unpackHalf2x16(b.x), unpackHalf2x16(e.x), unpackHalf2x16(d.x)), ft = mat4x2(unpackHalf2x16(a.y), unpackHalf2x16(b.y), unpackHalf2x16(e.y), unpackHalf2x16(d.y));
	return LineTurn(LINE_FOUR(yz, 0), LINE_FOUR(yz, 1), LINE_FOUR(ft, 0), LINE_FOUR(ft, 1), uintBitsToFloat(uvec4(a.z, b.z, e.z, d.z)), uintBitsToFloat(uvec4(a.w, b.w, e.w, d.w)));
}
vec2 tile_ends(vec4 a) {
	return vec2(min(min(a.x, a.y), min(a.z, a.w)), max(max(a.x, a.y), max(a.z, a.w)));
}
// How much further than evenly from one corner's to another's a ray between them may turn past a crossing (LineTile's more, of the corners from more.x to more.y). Towards the photon
// sphere's rays, which never end their turn, it grows the faster the nearer they are, and that makes it less. The turn to the first crossing may go either way, but by pi at the most
float line_bow(vec2 more) { return 0.25 * min(more.y - more.x, GEO_PI); }
// Between corners whose rays end on either side of the throat is one that never ends its turn: it, and those next to it, cross at every half turn
bool line_ring(vec4 ends) { return any(lessThan(ends, vec4(0.0))) && any(greaterThan(ends, vec4(0.0))); }
// How far n.yz turns in the tile, 1 less the cosine. To an eye all but in the lines' surface the first crossing is next to it for the rays on one side and half a turn on for the others, and
// between them the direction goes over all at once, not evenly: so where it turns by more than a right angle (over 1) the corners do not even tell which crossing is which. And the turn to the
// first crossing changes by no more than it does
float line_turned(LineTile c) {
	vec4 a = c.y.xxww * c.y.yzyz + c.z.xxww * c.z.yzyz;
	vec2 b = c.y.xy * c.y.wz + c.z.xy * c.z.wz;
	return max(1.0 - min(tile_ends(a).x, min(b.x, b.y)), 0.0);
}
// How high over the floor a place in a direction may be at the most whose z is up, at the distances from the centre that lines are at
vec4 line_over_floor(vec4 up) { return g_lift + up * mix(vec4(g_prof.x), vec4(line_far()), greaterThan(up, vec4(0.0))); }
// Whether one of the lines is between the indices i, or the axis's between y off it, over the centre by z at the most: each with what it reaches
bool line_between(vec2 i, vec2 y, float z) {
	float from = ceil(i.x), to = floor(i.y), most = float(line_count());
	if (from == 0.0) from = 1.0;
	if (to == 0.0) to = -1.0;
	return max(from, -most) <= min(to, most) || y.x <= 0.0 && y.y >= 0.0 && z > 0.0;
}
#endif

#ifdef LINE_TILES
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// Or all four rays pass the throat by, and between them some come nearer to its ring: a far throat is smaller than a tile, and a near one's ring comes in over an edge. Light that would pass the
// centre by b turns by sqrt(fillet / narrowest) log(1 / (b - narrowest)) and something even, without end at the ring. So whether at the place in the tile nearest to the ring it turns by more than the
// nearest corner's and line_bow tell
bool line_ring_in(LineTile f, uvec2 xy, uint v) {
	float l = EYE(0, v).x, away = l < 0.0 ? -1.0 : 1.0, r = geo_r(abs(l));
	vec3 to = -away * vec3(EYE(1, v).x, EYE(2, v).x, EYE(3, v).x);
	if (to.z >= 0.0 || any(lessThan(f.ends * away, vec4(0.0)))) return false;
	// where its corners are a metre ahead (its far side is the wider, so all four), and what is nearest to the throat's middle
	vec2 c = to.xy / -to.z, least = vec2(1e9), most = vec2(-1e9), q = vec2(1e9);
	[[dont_unroll]] for (uint k = 0u; k < 4u; k++) {
		ivec2 past;
		vec3 d = fov_corner(vec2(8u * (xy + uvec2(k & 1u, k >> 1))), v, past);
		d.xy /= -d.z;
		least = min(least, d.xy);
		most = max(most, d.xy);
		if (distance(d.xy, c) < distance(q, c)) q = d.xy;
	}
	vec3 in_ = vec3(clamp(c, least, most), -1.0), at = vec3(q, -1.0);
	#define LINE_PAST(d) (r * length(cross(d, to)) / length(d) - g_prof2.z)
	return dot(in_, to) > 0.0 && LINE_PAST(in_) < LINE_PAST(at) * exp(-line_bow(tile_ends(f.more)) * sqrt(g_prof2.z / g_prof.y));
}
// At which half turns a tile may show a line, a bit each; and LINE_RING
uint line_turns(uvec2 xy, uint v) {
	uvec4 at = line_corners(xy, v);
	LineTile f = line_tile(at);
	bool ring = line_ring(f.ends) || line_ring_in(f, xy, v);
	float turned = line_turned(f);
	uint turns = 0u;
	for (uint turn = 0u; turn < uint(LINE_TURNS); turn++) {
		// (each half turn later all of these are pi less)
		vec2 more = tile_ends(f.more) - GEO_PI * float(turn);
		if (!ring && more.y + line_bow(more) < 0.0) break;
		// (under the floor there: that is where the ray ends. On its way from one corner's direction to another's z may be more than both by 1 - cos of half that turn)
		vec2 up = tile_ends((turn & 1u) == 0u ? f.z : -f.z);
		if (turned <= 1.0 && line_over_floor(vec4(up.y + BENT * (up.y - up.x) + 0.3 * turned)).x < 0.0) break;
		// (if one never gets there the squares tell more)
		bool may = true;
		if (!ring && turned <= 1.0 && line_met(f, turn)) {
			LineTurn c = line_turn(at, turn);
			vec4 way = 1.0 / c.h;
			vec2 y = tile_ends(c.y * way), z = tile_ends(c.z * way), from = tile_ends(c.from * way), to = tile_ends(c.to * way), l = tile_ends(c.g * way);
			float dy = BENT * (y.y - y.x) + LINE_REACH, dz = BENT * (z.y - z.x) + 0.02;
			vec2 i = vec2(from.x - BENT * (from.y - from.x), to.y + BENT * (to.y - to.x)) + vec2(-0.02, 0.02);
			// at the throat's middle the index is nought
			if (min(abs(l.x), abs(l.y)) < l.y - l.x) i = vec2(min(i.x, 0.0), max(i.y, 0.0));
			may = z.y + dz >= -g_lift && z.x - dz <= line_top() && line_between(i, y + vec2(-dy, dy), z.y + dz);
		}
		if (may) turns |= 1u << turn;
	}
	// (the tests' picture: every tile)
	if (fovp.pic.w >= ALONE) turns = (1u << LINE_TURNS) - 1u;
	vec3 mid, d1, d2, d3, d4;
	if (turns != 0u && tile_unseen(vec2(8u * xy), v, mid, d1, d2, d3, d4)) turns = 0u;
	return ring && turns != 0u ? turns | LINE_RING : turns;
}
void main() {
	line_adds_none();
	uint v = gl_GlobalInvocationID.z, t = gl_GlobalInvocationID.x, turns = 0u, list = 0u, at = 0u;
	uvec2 nt = line_tiles_n(v), xy = uvec2(t % nt.x, t / nt.x);
	if (t < nt.x * nt.y) turns = line_turns(xy, v);
	if (turns != 0u) {
		list = uint(bitCount(turns & (LINE_RING - 1u))) - 1u;
		at = atomicAdd(s_adds[list], 1u);
	}
	line_add(0u, LINE_TILE_LISTS, true);
	if (turns != 0u) ll.items[line_item(list, s_first[list] + at)] = xy.x | (xy.y << 10) | (v << 20) | (turns << 21);
}
#endif

#ifdef LINE_SQUARES
// An invocation a tile that LINE_TILES listed. What the corners say of its squares is worked out as a cubic has it that goes through the corners' numbers with the second differences they
// have there, by those of the tiles round it. So is the crossing itself, for LINE_TEXELS, if the second differences change from one corner to the next by no more than LINE_FIT of a
// texel: then it is off by a seventh of one at the most (tried on the rays of 45000 tiles), and most by a fiftieth
const float LINE_FIT = 1.0;
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
const vec4 LINE_U = vec4(0.125, 0.375, 0.625, 0.875);
// A number at the middles of a row of four squares, v down the tile; how much it is more at the right edges, and at the lower ones; how far off that may be
struct LineRow { vec4 at, to_x, to_y; float off; };
struct LineNumber { vec4 q, dx, dy; float off; };       // it at the tile's corners, its second differences there across and down, and so how far off it may be between
LineNumber line_number(vec4 q, vec4 dx, vec4 dy) {
	vec2 a = tile_ends(dx), b = tile_ends(dy);
	return LineNumber(q, dx, dy, LINE_OFF * (a.y - a.x + b.y - b.x));
}
vec4 line_mix(vec4 q, float v) {
	vec2 s = mix(q.xy, q.zw, v);
	return mix(vec4(s.x), vec4(s.y), LINE_U);
}
uint line_bits(bvec4 b) { return uint(b.x) | (uint(b.y) << 8) | (uint(b.z) << 16) | (uint(b.w) << 24); }
LineRow line_row(LineNumber n, float v) {
	vec4 dx = line_mix(n.dx, v), dy = line_mix(n.dy, v);
	return LineRow(line_mix(n.q, v) - 0.5 * (LINE_U * (1.0 - LINE_U) * dx + v * (1.0 - v) * dy),
			0.125 * (mix(n.q.y - n.q.x, n.q.w - n.q.z, v) - (0.5 - LINE_U) * dx), 0.125 * (mix(vec4(n.q.z - n.q.x), vec4(n.q.w - n.q.y), LINE_U) - (0.5 - v) * dy), n.off);
}
// Of a number that is over the way, h, what it is not over it any more, at the squares' middles; and how much more or less it may be in them
vec4 line_over(LineRow n, LineRow h, vec4 least, out vec4 off) {
	vec4 m = n.at / h.at;
	off = (abs(n.to_x - m * h.to_x) + abs(n.to_y - m * h.to_y) + n.off + abs(m) * h.off) / least;
	return m;
}
// Which squares of a row, v down the tile, may show a line, a byte each. Here all corners' rays cross. none: the line that is none, for a tile all under the centre the axis's. vale: for a
// tile with the throat's middle in it all its corners' and nought, where the index goes and back: evenly between them it does not
uint line_long(LineNumber nf, LineNumber nt, LineNumber nh, vec4 none, vec2 vale, float v) {
	LineRow h = line_row(nh, v);
	vec4 least = h.at - abs(h.to_x) - abs(h.to_y) - h.off, df, dt, from = line_over(line_row(nf, v), h, least, df), to = line_over(line_row(nt, v), h, least, dt), most = vec4(line_count());
	// one of the lines between
	from = max(ceil(min(from - df, vec4(vale.x))), -most);
	to = min(floor(max(to + dt, vec4(vale.y))), most);
	from += vec4(equal(from, none));
	to -= vec4(equal(to, none));
	// (or the way there may be any, for all that the corners say)
	return line_bits(lessThanEqual(least, vec4(0.0))) | line_bits(lessThanEqual(from, to));
}
// Which squares of a tile may show a line, at its half turns may: a row each, a byte a square, a bit a half turn. And at which of those they need rays of their own
uvec4 line_kept(uvec2 xy, uint v, uint may, out uint own) {
	// A row each, a byte a square: at which half turns it may show a line. (Always its first is taken, and put last: Godot reads no shader that takes a vector's part by a number
	// not known beforehand)
	uvec4 kept = uvec4(0u);
	uvec4 at = line_corners(xy, v), beside, over;
	bool inside = line_corners_round(xy, v, at, beside, over);
	LineTile f = line_tile(at);
	// at how many half turns all of them cross
	float met = min(tile_ends(abs(f.ends)).x, min(line_met_by(beside), line_met_by(over))) - 1.0;
	float turned = line_turned(f);
	bool unknown = (may & LINE_RING) != 0u || turned > 1.0;
	may &= LINE_RING - 1u;
	own = 0u;
	for (uint turns = may; turns != 0u; turns &= turns - 1u) {
		uint turn = uint(findLSB(turns));
		if (unknown || float(turn) + 0.5 > met) {
			// Some ray through a corner of it, or of one next to it, ends its turn before: how the numbers go on towards that nothing tells. But the turn itself does (more). The corners round the
			// tile tell more of it than its own do, but nothing when the ring is between; those alone, that it is at most (line_bow) as much further by the photon sphere, where it grows
			// without end: so whichever says less, each with all it may be off by, and with the turn to the first crossing (line_turned: 1.6 of its root is the angle or more)
			LineTile fx = line_tile(beside), fy = line_tile(over);
			vec4 more = f.more - GEO_PI * float(turn);
			LineNumber nm = line_number(more, LINE_ACROSS(fx.more, f.more), LINE_DOWN(fy.more, f.more));
			float bow = line_bow(tile_ends(more));
			[[dont_unroll]] for (float v = 0.125; v < 1.0; v += 0.25) {
				LineRow m = line_row(nm, v);
				uint bits = unknown ? 0x01010101u : line_bits(greaterThanEqual(min(m.at + m.off, line_mix(more, v) + bow) + abs(m.to_x) + abs(m.to_y) + 1.6 * sqrt(turned), vec4(0.0)));
				kept = uvec4(kept.yzw, kept.x | (bits << turn));
			}
			own |= 1u << turn;
			continue;
		}
		LineTurn c = line_turn(at, turn), x = line_turn(beside, turn), y = line_turn(over, turn);
		#define LINE_NUMBER(q) line_number(c.q, LINE_ACROSS(x.q, c.q), LINE_DOWN(y.q, c.q))
		LineNumber nh = LINE_NUMBER(h), ng = LINE_NUMBER(g);
		// how much the second differences of l change, metres, and how much l does by a texel
		vec4 way = 1.0 / c.h, l = c.g * way;
		vec2 ends = tile_ends(l);
		vec4 off = abs(vec4(ng.dx.yw - ng.dx.xz, ng.dy.zw - ng.dy.xy) - 0.5 * (ends.x + ends.y) * vec4(nh.dx.yw - nh.dx.xz, nh.dy.zw - nh.dy.xy)), by = abs(vec4(l.yw - l.xz, l.zw - l.xy));
		if (!inside || !(max(off.x, off.y) + max(off.z, off.w) <= LINE_FIT * 0.125 * (max(by.x, by.y) + max(by.z, by.w)) * tile_ends(c.h).x)) own |= 1u << turn;
		LineNumber nf = LINE_NUMBER(from), nt = LINE_NUMBER(to);
		vec2 z = tile_ends(c.z * way);
		vec4 none = vec4(z.y + BENT * (z.y - z.x) + 0.02 > 0.0 ? 1e3 : 0.0);
		vec2 vale = min(abs(ends.x), abs(ends.y)) < ends.y - ends.x ? vec2(min(tile_ends(c.from * way).x, 0.0), max(tile_ends(c.to * way).y, 0.0)) : vec2(1e3, -1e3);
		[[dont_unroll]] for (float v = 0.125; v < 1.0; v += 0.25) kept = uvec4(kept.yzw, kept.x | (line_long(nf, nt, nh, none, vale, v) << turn));
	}
	if (fovp.pic.w >= ALONE) kept = uvec4(0x01010101u * may);
	return kept;
}
void main() {
	line_adds_none();
	// which of the lists this group is of. (The dispatch has groups past the last one's, that only fill its last row)
	uint list = 0u, group = LIST_GROUP, count = ll.count[0];
	[[dont_unroll]] while (group >= (count + 63u) / 64u && list < LINE_TILE_LISTS - 1u) {
		group -= (count + 63u) / 64u;
		count = ll.count[++list];
	}
	uint listed = 64u * group + gl_LocalInvocationIndex;
	uint tile = listed < count ? ll.items[line_item(list, listed)] : 0u, v = TILE_EYE(tile), own = 0u;
	uvec2 xy = TILE_AT(tile);
	uvec4 kept = uvec4(0u), n = uvec4(0u);
	if (listed < count) kept = line_kept(xy, v, tile >> 21, own);
	// each list's, from LINE_ONE_LIST on: which squares of a row have any half turn, which more than one, and which need a ray, a byte each
	#define LINE_ANY(q) (((((q) & 0x7f7f7f7fu) + 0x7f7f7f7fu | (q)) >> 7) & 0x01010101u)
	uvec4 any_ = LINE_ANY(kept), more_ = LINE_ANY(kept & (kept - any_)), own_ = LINE_ANY(kept & own * 0x01010101u);
	#define LINE_COUNT(q) uint(dot(vec4(bitCount(q)), vec4(1.0)))
	n = uvec4(LINE_COUNT(any_ & ~more_ & ~own_), LINE_COUNT(more_ & ~own_), LINE_COUNT(own_ & ~more_), LINE_COUNT(more_ & own_));
	#define LINE_ADD(k, i) if (n[i] != 0u) n[i] = atomicAdd(s_adds[k], n[i]);
	LINE_ADD(0u, 0)
	LINE_ADD(1u, 1)
	LINE_ADD(2u, 2)
	LINE_ADD(3u, 3)
	line_add(LINE_ONE_LIST, 4u, false);
	n += uvec4(s_first[0], s_first[1], s_first[2], s_first[3]);
	// where each's next item is, and the one after that
	uvec4 to = uvec4(line_item(LINE_ONE_LIST, n.x), line_item(LINE_MORE_LIST, n.y), line_item(LINE_ONE_LIST + LINE_OWN_LISTS, n.z), line_item(LINE_MORE_LIST + LINE_OWN_LISTS, n.w));
	const ivec4 STEP = ivec4(1, -1, 2, -2);
	uint first = (4u * xy.x) | (xy.y << 14) | (v << 23);
	[[dont_unroll]] for (uint j = 0u; j < 16u; j++) {
		uint turns = kept.x & 0xffu, mine = turns & own;
		bool more = (more_.x & 1u) != 0u;
		if (turns != 0u) {
			uint at = mine != 0u ? (more ? to.w : to.z) : (more ? to.y : to.x);
			ll.items[at] = first + ((j & 3u) | ((j >> 2) << 12) | (turns << 24));
			if (mine != 0u) ll.items[at + 1u] = mine;
			to += uvec4(mix(ivec4(0), STEP, equal(ivec4((mine != 0u ? 2 : 0) + int(more)), ivec4(0, 1, 2, 3))));
		}
		kept.x >>= 8;
		more_.x >>= 8;
		if ((j & 3u) == 3u) {
			kept = kept.yzwx;
			more_ = more_.yzwx;
		}
	}
}
#endif

#if defined(LINE_TEXELS) || defined(LINE_OWN)
layout(constant_id = 0) const bool MORE = true;         // the lists of several half turns
// (LINE_OWN: those of squares with rays of their own. A constant like that one would leave the compiler of the headset a block more, and the pass 48 registers for 32)
#ifdef LINE_OWN
const uint LINE_LISTS_FROM = LINE_ONE_LIST + LINE_OWN_LISTS;
#else
const uint LINE_LISTS_FROM = LINE_ONE_LIST;
#endif
// How much of a texel 1 / one across a stripe of half width h covers, x off its middle. (Shares are good in half precision, which costs the headset half; places are not: at an eye a texel is
// a hundredth of a millimetre)
mediump vec4 line_stripe(vec4 x, float one, vec4 h) {
	mediump vec4 to_edge = clamp((h - abs(x)) * one + 0.5, 0.0, 1.0), all_ = min(2.0 * h * one, 1.0);
	return min(to_edge, all_);
}
// Of a texel w.x across and w.y along, x across and y along from an arrow's middle, how much its triangle grown by rim covers
mediump vec4 line_arrow(vec4 x, vec4 y, vec2 w, float rim) {
	float tip = ARROW_HALF + 2.236068 * rim;
	vec4 lo = max(y - 0.5 * w.y, vec4(-ARROW_HALF - rim)), hi = min(y + 0.5 * w.y, vec4(tip));
	mediump vec4 along = max(hi - lo, vec4(0.0)) / w.y;
	return along * line_stripe(x, 1.0 / (w.x + 0.5 * min(w.y, 2.0 * ARROW_HALF)), max(0.5 * tip - 0.25 * (lo + hi), 0.0));
}

// r - rho0 at |l| = al, and dr / d|l| there
vec2 line_rise(float al) {
	if (al >= g_prof.w) return vec2(geo_dr(al), 1.0);
	vec2 sc = geo_sincos(0.5 * (g_prof2.w + (max(al, g_prof.z) - g_prof.z) / g_prof.y));
	return vec2(2.0 * g_prof.y * sc.x * sc.x, al > g_prof.z ? 2.0 * sc.x * sc.y : 0.0);
}
// What the lines at (|l|, n.yz) cover of four texels, right and down of there by so many of dx and dy, a texel's sides: along |l|, and across round
// the throat from the top (metres): false for nothing. Their colour, and the share of it in what is covered: the rest is the rim's
bool line_at(float al, float r, float rise, vec2 n, vec2 dx, vec2 dy, vec4 right, vec4 down, out mediump vec4 covered, out mediump vec3 col, out mediump vec4 bright) {
	float sina = abs(n.x);
	vec2 F = look_field(al, r);
	vec2 across, along;
	float off, way;
	line_near(al, r, rise, n, F, off, way, across, along);
	vec2 gx = vec2(dot(dx, across), dot(dx, along)), gy = vec2(dot(dy, across), dot(dy, along));
	vec2 w = max(abs(gx) + abs(gy), vec2(1e-7));
	float thin = 1.0 - smoothstep(LINE_THIN.x, LINE_THIN.y, w.x);
	if (thin <= 0.0 || !(abs(off) <= LINE_REACH + w.x)) return false;
	vec4 x = off + right * gx.x + down * gy.x;
	// a texel as long as from an arrow to the next has the share of one that all of them have
	w.y = min(w.y, ARROW_GAP);
	vec4 y = (fract((way + right * gx.y + down * gy.y) / ARROW_GAP) - 0.5) * min(2.0 * (ARROW_GAP - w.y), ARROW_GAP);
	float one = 1.0 / w.x;
	mediump vec4 all_ = vec4(0.0);
	[[dont_unroll]] for (int k = 0; k < 2; k++) {
		// (without the rim, then with it)
		float rim = float(k) * LINE_RIM;
		bright = all_;
		all_ = max(line_stripe(x, one, vec4(LINE_WIDTH + rim)), line_arrow(x, y, w, rim));
	}
	bright = min(bright / max(all_, vec4(1e-3)), vec4(1.0));
	col = unpackUnorm4x8(hues[line_hue(line_pull(F, n))]).rgb;
	col *= col;
	// from the lines' start down to the floor: how high the texels are and how tall
	vec2 up = vec2(n.y * rise, -sina);
	float ux = dot(dx, up), uy = dot(dy, up), tall = max(abs(ux) + abs(uy), 1e-7);
	vec4 high = r * n.y + right * ux + down * uy;
	covered = thin * all_ * clamp((high + g_lift) / tall + 0.5, 0.0, 1.0) * clamp((line_top() - high) / tall + 0.5, 0.0, 1.0);
	return true;
}

// Where the ray through a place in a tile crosses at a half turn, by the cubic through what the corners round it hold (LINE_SQUARES; not at the texture's edge): l and the way to it, and how
// much more |l| (along) and that (away) are a texel right and a texel down
void line_fitted(uvec2 tile, uint v, uint turn, vec2 at, out float l, out float len, out vec2 along, out vec2 away) {
	uint row = line_tiles_n(v).x + 1u;
	vec3 g = vec3(0.0), h = vec3(0.0);
	vec2 bend = 0.5 * at * (1.0 - at), lean = 0.125 * (0.5 - at);
	[[dont_unroll]] for (uint k = 0u; k < 4u; k++) {
		// what a corner's own number counts for in the place's, and in how much more that is a texel right and a texel down; and the numbers of the ones past it, across and down: they are in the
		// second differences only
		uvec2 side = uvec2(k & 1u, k >> 1);
		vec2 way = 2.0 * vec2(side) - 1.0, a = 0.5 + way * (at - 0.5);
		float one = a.x * a.y;
		vec2 twice = a.yx - 3.0 * one;
		vec3 own = vec3(one - dot(bend, twice), 0.125 * way * a.yx - lean * twice), across = -one * vec3(bend.x, lean.x, 0.0), down = -one * vec3(bend.y, 0.0, lean.y);
		uint corner = line_corner(tile + side, v);
		vec2 q = uintBitsToFloat(corners[uint(LINE_TURNS) * corner + turn].zw), x = uintBitsToFloat(corners[uint(LINE_TURNS) * (corner + 2u * side.x - 1u) + turn].zw),
				y = uintBitsToFloat(corners[uint(LINE_TURNS) * (corner + (2u * side.y - 1u) * row) + turn].zw);
		g += own * q.x + across * x.x + down * y.x;
		h += own * q.y + across * x.y + down * y.y;
	}
	len = 1.0 / h.x;
	l = g.x * len;
	along = (l < 0.0 ? -len : len) * (g.yz - l * h.yz);
	away = -len * len * h.yz;
}

// An invocation a square of 2 x 2 texels, the four at RIGHT and DOWN of its middle, a texel's sides. Rays of its own are two that differ by a texel in their angle off the eye's radial
// direction, either side of the middle: how the place where they cross the surface changes with that angle there is no form for. How it changes round that direction is known
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
const vec4 RIGHT = vec4(-0.5, 0.5, -0.5, 0.5), DOWN = vec4(-0.5, -0.5, 0.5, 0.5);
void main() {
	uint list = LINE_LISTS_FROM + uint(MORE), listed = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (listed >= ll.count[list]) return;
	uint at = line_item(list, listed), item = ll.items[at], turns = item >> 24, v = (item >> 23) & 1u;
	uvec2 square = uvec2(item & 4095u, (item >> 12) & 2047u);
	ivec3 id = ivec3(2u * square, v);
	// the middle's ray D, and how it changes from a texel to the next, across and down
	vec2 id2 = vec2(id.xy) + 0.5, p;
	float rho, size, k;
	if (!fov_texel(id2, v, p, rho, size, k)) return;
	vec2 q = (id2 + 0.5 - EYE_OF(fovp.warp0, v).zw) / max(rho, 1e-6), px = 2.0 / fovp.pic.xy;
	vec2 to_x = (vec2(k, 0.0) + (size - k) * q.x * q) * px, to_y = (vec2(0.0, k) + (size - k) * q.y * q) * px;
	mat3x4 rays = mat3x4(EYE(1, v), EYE(2, v), EYE(3, v)) * mat3(EYE_OF(fovp.ray, v));
	vec4 e = EYE(0, v), D = rays * vec3(p * px - 1.0, 1.0), D_x = rays * vec3(to_x, 0.0), D_y = rays * vec3(to_y, 0.0);
	// n.yz at its first crossing: where the plane through e and the ray's direction round the throat has n.x = 0. By what angle round the throat that turns by the texel, its size where
	// n.y > 0
	vec2 n = D.y * e.zw - e.y * D.zw;
	float one = (e.y < 0.0 ? 1.0 : -1.0) / max(length(n), 1e-12);
	n *= one;
	vec2 sweep = one * (n.y * vec2(D_x.y * e.z - e.y * D_x.z, D_y.y * e.z - e.y * D_y.z) - n.x * vec2(D_x.y * e.w - e.y * D_x.w, D_y.y * e.w - e.y * D_y.w));
#ifdef LINE_OWN
	vec2 sc;
	vec3 t, eye = EYE(4, v).xyz;
	float ca, sa, b, gap, sigma;
	one = inversesqrt(dot(D, D));
	geo_exit_ray(e.x, eye, e.yzw, D, ca, sa, t, b, gap, sigma);
	vec3 aside = cross(e.yzw, t);
	// how much its angle off the radial changes, and its angle round that; the most of the first within a texel
	vec2 lean = (ca * vec2(dot(t, D_x.yzw), dot(t, D_y.yzw)) - sa * (e.x < 0.0 ? -1.0 : 1.0) * vec2(D_x.x, D_y.x)) * one;
	vec2 spin = vec2(dot(aside, D_x.yzw), dot(aside, D_y.yzw)) * one / max(sa, 1e-6);
	float wide = max(min(abs(lean.x) + abs(lean.y), sa), 2e-5);
	// after what turn that crossing is, and how that changes
	float first = line_first(e.yzw, t, sc), over = sc.y * t.x - sc.x * e.y;
	vec2 first_ = -sc.x * aside.x / (abs(over) < 1e-6 ? 1e-6 : over) * spin;
	// where the two cross at each half turn the corners do not say: l and the way there of the one, then of the other; the way below nought where l goes down as the ray turns.
	uint own = MORE ? ll.items[at + 1u] : turns;
	// (All of a ray's turns before the next ray: a ray costs as much as three of its crossings)
	vec4 held[LINE_TURNS];
	float b_ = 0.0, sigma_ = 0.0;
	[[dont_unroll]] for (int k = 0; k < 2; k++) {
		float lean_ = (0.5 - float(k)) * wide;
		LineRay q = line_ray(e.x, eye, ca + lean_ * sa, sa - lean_ * ca);
		b_ += 0.5 * q.z.g.b;
		sigma_ += q.z.g.sigma;
		for (uint rest = own; rest != 0u; rest &= rest - 1u) {
			int turn = findLSB(rest);
			float psi = first + GEO_PI * float(turn), x = -1.0, l, len;
			int on = line_piece(q, psi);
			if (!line_cross(q, psi, on, x, l, len)) {
				// nor does it get to those after
				own &= ~rest;
				turns &= ~rest;
				break;
			}
			// (which way l goes as it turns. A ray that starts on its last piece, in towards the throat, comes no nearer once at right angles to where it does)
			float out_ = on < 2 ? -q.z.side : on == 2 ? q.z.dl2 : q.z.first == 4 && q.z.dir.x * sc.y + q.z.dir.y * sc.x < 0.0 ? -q.z.side : q.z.away;
			held[MORE ? turn : 0] = vec4(held[MORE ? turn : 0].zw, l, out_ * max(len, 1e-9));
			if (!MORE) break;
		}
	}
	b_ = max(b_, 1e-9);
#endif
	// The four texels': how far what they show is, what of them is uncovered, how far the lines over them are, and the red, green and blue of those
	vec4 back = abs(vec4(imageLoad(out_img, id).a, imageLoad(out_img, id + ivec3(1, 0, 0)).a, imageLoad(out_img, id + ivec3(0, 1, 0)).a, imageLoad(out_img, id + ivec3(1, 1, 0)).a));
	vec4 way = back;
	mediump vec4 left = vec4(1.0), red = vec4(0.0), green = vec4(0.0), blue = vec4(0.0);
	float far = max(max(back.x, back.y), max(back.z, back.w));
	// the nearest crossings first
	while (turns != 0u) {
		int turn = findLSB(turns);
		turns &= turns - 1u;
		// where it crosses, how far off, and how much more |l| and that are a texel right and a texel down
		float l = 0.0, len = 0.0;
		vec2 along, away;
#ifdef LINE_OWN
		bool mine = !MORE || (own >> uint(turn) & 1u) != 0u;
		vec4 two = vec4(0.0);
		if (mine) {
			two = held[MORE ? turn : 0];
			l = 0.5 * (two.x + two.z);
			len = 0.5 * (abs(two.y) + abs(two.w));
		} else line_fitted(square / 4u, v, uint(turn), 0.25 * vec2(square & 3u) + 0.125, l, len, along, away);
#else
		line_fitted(square / 4u, v, uint(turn), 0.25 * vec2(square & 3u) + 0.125, l, len, along, away);
#endif
		if (len > far) break;
		float al = abs(l);
		vec2 rise = line_rise(al);
		float r = g_prof.x + rise.x;
#ifdef LINE_OWN
		if (mine) {
			// (how l and the way grow as the ray turns, and by the texel)
			float rate = sign(two.w) * r * sqrt(max(rise.x - g_prof.y * sigma_, 0.0) * (r + b_)) / b_;
			along = (l < 0.0 ? -1.0 : 1.0) * (rate * first_ + (two.z - two.x) / wide * lean);
			away = r * r / b_ * first_ + (abs(two.w) - abs(two.y)) / wide * lean;
		}
#endif
		vec2 m = (turn & 1) == 0 ? n : -n, round_ = sweep * (m.x < 0.0 ? -r : r);
		mediump vec3 col;
		mediump vec4 bright, a;
		if (!line_at(al, r, rise.y, m, vec2(along.x, round_.x), vec2(along.y, round_.y), RIGHT, DOWN, a, col, bright)) continue;
		a *= vec4(lessThan(len + RIGHT * away.x + DOWN * away.y, back)) * left;
		// (as if all of it were the rim: the rest is added below)
		bright *= a;
		col -= LINE_RIM_COLOUR;
		red += col.r * bright;
		green += col.g * bright;
		blue += col.b * bright;
		// (of several in a texel the way to the one that covers more than all nearer ones)
		way = mix(way, vec4(len), greaterThan(a, 1.0 - left));
		left -= a;
		if (!MORE || all(lessThan(left, vec4(1.0 / 256.0)))) break;
	}
	// (each loaded again: kept all the while they are more than the headset's registers)
	[[dont_unroll]] for (int j = 0; j < 4; j++) {
		ivec3 to = id + ivec3(j & 1, j >> 1, 0);
		if (left.x < 1.0) {
			vec4 was = imageLoad(out_img, to), line = vec4(red.x, green.x, blue.x, 1.0 - left.x);
			line.rgb += LINE_RIM_COLOUR * line.a;
			imageStore(out_img, to, vec4(line.rgb + left.x * was.rgb, -unpackHalf2x16(packHalf2x16(vec2(abs(was.a), 0.0)) | 1u).x));
			line = floor(255.0 * line + 0.5);
			float what = line.r + 256.0 * line.g + 65536.0 * line.b;
			imageStore(line_img, to, vec4(was.a < 0.0 ? -1.0 - what : what, uintBitsToFloat(floatBitsToUint(way.x) & ~255u | uint(line.a)), 0.0, 0.0));
		}
		left = left.yzwx;
		red = red.yzwx;
		green = green.yzwx;
		blue = blue.yzwx;
		way = way.yzwx;
	}
}
#endif
#endif
