// A cell of the picture of a body in the curved zone (zone_passes.gdshaderinc, ZONE_CELLS): its corners, and where the way of a pixel's ray enters the body.
// For zone_bodies.gdshaderinc; ref/test_bodies.py takes it too.

// Whether a body of that size is a cube. The balls' program and the cubes' (zone_bodies.gdshaderinc) each know it as they are compiled, the reference's does not
#ifndef ZONE_CUBE
#define ZONE_CUBE(size) (size < 0.0)
#endif
// Where in cells_img cell k of a list is: of the balls' 0, and of the cubes' 1, from the other end of the same half back; 2 and 3 the same of those that do not know which turn of the cylinder they show
ivec2 zone_cell_at(int k, int list) {
	int at = (list & 2) / 2 * (CELL_ROOM / 2) + ((list & 1) == 1 ? CELL_ROOM / 2 - 1 - k : k);
	return ivec2(at % CELL_ROW, at / CELL_ROW);
}

// The axes a body is worked out by: a cube's own. A ball has none, so the eye's direction, that to the body across it, the third and w: by these half the numbers of a ray's way next to it are
// nought, and the balls' program leaves them out (a ball before the eyes, all over the picture, took a sixth longer by others)
mat4 zone_axes(bool cube, mat4 own, vec3 en, vec3 t) {
	return cube ? own : mat4(vec4(en, 0.0), vec4(t, 0.0), vec4(cross(en, t), 0.0), vec4(0.0, 0.0, 0.0, 1.0));
}
// The space's normal at its point p from a body's centre (geo_sdf), by the body's axes: up is w's direction by them, and the centre is c off
// w's axis and high up it. (Apart: far along a narrow throat what is across is the last digits of the whole)
vec4 zone_normal(vec4 p, vec4 c, float high, vec4 up) {
	float on = dot(p, up), w = high + on;
	vec4 x = c + p - on * up;
	float rho = sqrt(max(dot(x, x), 1e-12));
	vec2 bend = max(vec2(g_prof2.x - rho, abs(w) - g_prof.z + g_prof.y * geo_sin(g_prof2.w)), vec2(0.0));
	bend *= inversesqrt(max(dot(bend, bend), GEO_TINY20));
	return bend.x / rho * x - (w < 0.0 ? -bend.y : bend.y) * up;
}

// l at the space's point w high (past the zone's edge, that)
float zone_l(float w) {
	float over = max(abs(w) - g_prof.z, 0.0) / g_prof.y;
	return (w < 0.0 ? -1.0 : 1.0) * (over > 0.0 ? g_prof.z + g_prof.y * (geo_asin(min(over + geo_sin(g_prof2.w), 1.0)) - g_prof2.w) : abs(w));
}

// Between the vertices and the pixels there is room for few numbers: two half floats a number, or two of -1..1 by 3e-5, which is finer from 0.06 on
uvec4 zone_pack(vec4 a, vec4 b) { return uvec4(packHalf2x16(a.xy), packHalf2x16(a.zw), packHalf2x16(b.xy), packHalf2x16(b.zw)); }
vec4 zone_first(uvec4 a) { return vec4(unpackHalf2x16(a.x), unpackHalf2x16(a.y)); }
vec4 zone_second(uvec4 a) { return vec4(unpackHalf2x16(a.z), unpackHalf2x16(a.w)); }
// (by hand: unpackSnorm2x16 is twice the instructions on the headset)
uint zone_unit(vec2 a) { uvec2 n = uvec2(32767.5 + 32767.0 * clamp(a, vec2(-1.0), vec2(1.0))); return n.x | n.y << 16u; }
vec2 zone_of_unit(uint a) { return vec2(float(a & 0xffffu), float(a >> 16u)) * (1.0 / 32767.0) - 1.0; }
uvec4 zone_pack_unit(vec4 a, vec4 b) { return uvec4(zone_unit(a.xy), zone_unit(a.zw), zone_unit(b.xy), zone_unit(b.zw)); }
vec4 zone_first_unit(uvec4 a) { return vec4(zone_of_unit(a.x), zone_of_unit(a.y)); }
vec4 zone_second_unit(uvec4 a) { return vec4(zone_of_unit(a.z), zone_of_unit(a.w)); }
// (how a way goes next to a body, in shares of the most of the four: that is a half float)
float zone_slope_most(vec4 a) { vec4 b = abs(a); return unpackHalf2x16(packHalf2x16(vec2(1.001 * max(max(b.x, b.y), max(b.z, b.w)), 0.0))).x; }
uvec4 zone_pack_slope(vec4 a, vec4 b) { return uvec4(zone_pack_unit(a / max(zone_slope_most(a), GEO_TINY20), b).xy, zone_pack(a, b).zw); }
vec4 zone_slope(uvec4 a, float most) { return most * zone_first_unit(a); }

// A GPU rounds a corner to a 256th of a pixel, so between two spans a pixel in thousands was in neither. So a cell goes past its span by a hair more than that, past radians:
// pixel is how wide a pixel is. What is there shows what the span's last ray does (zone_pixel's most: how far that is in halves of the span)
float zone_past(float pixel) { return pixel * (1.5 / 256.0); }
#ifndef PER_WALL
// The walls' places round the eye's direction (zone_passes.gdshaderinc has them too)
#define PER_WALL (2.0 * GEO_PI / float(WALL_ROUND))
#define WALLS_FROM(en) normalize(cross(en, abs((en).z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)))
#endif
float zone_most(float past, float half_) { return 1.0 + (1.1 * past + 1e-7) / half_; }
// A cell's record (ZONE_CELLS): its stretch, and WAY_ROOM for each turn after the stretch's first and one more, if it is all of one turn (else for none a pixel has to find which); from where to where round the eye's direction it is, of 4096 steps from one end of how far round its body may be to the other, first + 4096 (last - 1); the
// frame's stamp; and between which of the span's rays, of 4095 steps, from + 4096 to. As shares of the two, -1..1: xy between which rays, zw from where to where round
int zone_cell_stretch(vec4 cell) { return int(cell.x) % WAY_ROOM; }
// The stretch's row 5 of ways_img for a pixel of that cell: with the turn, that it has to ask no more, in x, below nought (of: row 3, with the stretch's first turn)
vec4 zone_cell_spin(vec4 cell, vec4 of, vec4 spin) {
	int nth = int(cell.x) / WAY_ROOM;
	return nth > 0 ? vec4(-8192.0 - of.w - float(nth - 1), spin.yzw) : spin;
}
vec4 zone_cell_ends(vec4 cell) {
	float last = floor(cell.y / 4096.0), to = floor(cell.w / 4096.0);
	return vec4(vec2(cell.w - 4096.0 * to, to) * (2.0 / 4095.0), vec2(cell.y - 4096.0 * last, last + 1.0) * (2.0 / 4096.0)) - 1.0;
}
// The ray through corner j of a cell of the stretch with the rows of ways_img of, reach: along the eye's direction, to the body's side of it, and the third way,
// of any length. A cell is a piece of a ring, but its edges round are straight: so the outer one goes past the ring, and touches it half way. Two next to each other have no corner in common: each has
// its own rays of the span. So round too each goes a hair past its end, or a pixel on the line between them may be in neither
vec3 zone_corner(int j, vec4 cell, vec4 of, vec4 reach, float past) {
	bool upper = j > 1;
	vec4 at_ = zone_cell_ends(cell);
	float chi = of.x + of.y * (upper ? at_.y : at_.x), other = (int(of.z) & 32) != 0 ? -1.0 : 1.0;
	bool outer = upper == (geo_cos(chi) > 0.0);
	// (either edge, and not only the outer one: at right angles to the eye's direction float32 has it on this side or on that, and two spans that meet there had neither. An eye on a fillet has two that do)
	// (But not past the eye's direction itself, or the one straight back: its corners there would be on the other side of it)
	chi = upper ? min(chi + past, GEO_PI) : max(chi - past, 0.0);
	vec2 sc = geo_sincos(chi);
	// (straight back float32's pi has a sine a little under nought: all cells that meet there went past each other by that)
	sc.x = max(sc.x, 0.0);
	float side = min(past / max(sc.x, 1e-9), 0.1);
	vec2 at = geo_sincos(reach.z * ((j & 1) == 0 ? at_.z : at_.w) + ((j & 1) == 0 ? -side : side));
	if (outer) sc.x /= geo_cos(0.5 * reach.z * (at_.w - at_.z) + side);
	return vec3(sc.y, sc.x * vec2(other * at.y, at.x));
}

// The way next to the body goes from its centre, by its own axes, through a0 + t (a1 + t a2), and is then m.x + t m.w metres on; its
// piece of the way starts about m.y metres on (piece: zone_here's, with c, w and m.z, how high up w the centre is). size: a ball's radius, a cube's half side below nought; within: the eye is in it. True if the ray meets
// the body there, on that piece: at p, going along d, way metres on; or if it is in the body from the eye on, and still where the piece starts, where it leaves it.
// The way bends little over a body. So where it enters a ball is found from t0, about where it should, by how it goes and bends there: that leaves out only the third power of
// how far on it is, and all but always the point there is on the body, as near as a pixel shows; else once more from there. t1: from here once more if the way from t0
// goes by a ball, but not by more than is unknown there of how it bends, or past the end of what is known of it. wide_: how far apart two pixels' rays are next to the body. (No less than a
// pixel is wide so many metres on: nowhere in the throat do ways that part come nearer to each other again)
const float ZONE_ON = 1e-4;     // m
const float ZONE_SOUND = 1e9;       // no number of a stretch comes to that (zone_bodies.gdshaderinc): the largest, metres on, goes as the cylinder's length, and next to the ray that winds for ever is 1.4e5 of it. So a cylinder of some kilometres would come to it
const float ZONE_BEHIND = 1.2e-5;   // a metre: two steps of a depth of 24 bits with Main.NEAR
// The point is on the body to that, and next to the eye or in a narrow throat to a tenth of a pixel (pixel: how wide one is, radians; however far round, two rays go
// no more than the throat's radius apart for each radian between them)
float zone_near(float way, float pixel) { return clamp(0.1 * pixel * min(way, g_prof.x), 2e-6, ZONE_ON); }
// Whether a point on the way next to a body is on this piece: 0; or how much farther on, by d's measure, the piece begins; or below 0. p from the body's centre, that c off w's axis (w by the
// body's axes) and up along it. piece: the side of w a fillet or a flat universe is on, 0 of the cylinder; 1 in the zone's outer circle, -1 out of it, 0 of the cylinder; and in a flat
// universe -1 for what goes there, 1 for what comes from there, 0 past the zone. So of a fillet whose rays go over a crease: what is known of their way goes on past that as the throat bends on this side of it, and that is back: some way on it was on the piece again,
// by place, and a ball was shown there, a centimetre off its ray
// By the point itself: how far on the way each piece ends goes as no parabola of the rays does. Two pieces have that point by two sets of numbers, a little apart. So past where they meet each is asked for
// some more, and a ray that goes into the body deeper than the two are apart is on the one or on the other as long as that is no more than what they are asked for (docs/geometry.md, «Стыки участков»;
// ref/test_bodies.py measures it). It goes as how far apart two pixels' rays are there, wide, and not as how far on the way they are
float zone_here(vec4 p, vec4 d, vec4 c, float up, vec4 w, vec3 piece, float wide) {
	vec4 at = p + c;
	float along = dot(p, w), on = dot(d, w), high = up + along, out_ = dot(at, at) - along * along, goes_out = dot(at, d) - along * on;
	// how far past the cylinder's end it is, and past the zone's outer circle, and how fast it comes nearer to them
	float past = piece.x == 0.0 ? abs(high) - g_prof.z : g_prof.z - piece.x * high, past_out = 0.5 * piece.y * (out_ / g_prof2.x - g_prof2.x);
	if (piece.z * goes_out < 0.0) return -1.0;
	// (but a way that goes along the throat by no more than on a metre is long in coming that far past the cylinder's end, and round the fillet it goes off along it by past^3 / 6 R rho0 on^2)
	float over = 0.3 * wide + 1e-4, hair = past - 1e-4;
	// (past the zone's edge a straight way and one round the fillet are only y^2 / 2R apart: so far that it is a tenth of a pixel. A ray that but touches the zone goes along its edge, and where it comes in goes from ray to ray as a root: a piece began
	// centimetres too far on)
	if (past < over && past_out < max(over, sqrt(0.2 * g_prof.y * wide)) && hair * hair * hair * dot(d, d) <= 0.6 * g_prof.y * g_prof.x * on * on * wide) return 0.0;
	return past > past_out ? past / (piece.x == 0.0 ? -sign(high) * on : piece.x * on) : -past_out * g_prof2.x / (piece.y * goes_out);
}
// When off + t (goes + t turns) is nought, sooner than which it is not: off has the sign goes goes against, or the way is not to there, 9. (Of nears, by zone_meets, below nought: it comes nearer)
vec4 zone_until(vec4 off, vec4 goes, vec4 turns) {
	vec4 q = goes * goes - 4.0 * off * turns, r = sqrt(max(q, 0.0)) - goes;
	return mix(2.0 * abs(off) / max(r, vec4(1e-9)), vec4(9.0), lessThan(min(q, r), vec4(0.0)));
}
bool zone_meets(float size, bool within, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, float t0, float t1, float pixel, float wide_, vec4 c, vec4 w, vec3 piece, out vec4 p, out vec4 d, out float t, out bool began) {
	float half_ = abs(size), in_, out_, by = 0.0;
	bool leaves = false, again = true, begins = false, last = false;
	began = false;
	// (a cube is looked for from the start of what is known of the way, but no sooner than from the eye: on back from there the way bends into a face that the eye is a hair over, and so the cube was taken for one that it had gone
	// through behind it. If the eye is in it, from where the piece begins)
	t = !ZONE_CUBE(size) ? t0 : clamp((max(within ? m.y : 0.0, 0.0) - m.x) / m.w, -1.2, 1.2);
	// (a cube takes two or three rounds, and a way along a side of it up to some ten)
	for (int i = 0; i < 36; i++) {
		// (and how it bends there)
		vec4 bends = a2 + 3.0 * t * a3;
		p = a0 + t * (a1 + t * (a2 + t * a3));
		d = a1 + t * (a2 + bends);
		vec4 off = abs(p) - half_;
		float r2 = dot(p, p), goes = dot(p, d), way = m.x + t * m.w, near = zone_near(way, pixel), past = ZONE_CUBE(size) ? max(max(off.x, off.y), max(off.z, off.w)) : 0.5 * (r2 - half_ * half_) / half_;
		if (ZONE_CUBE(size)) {
			// (it comes up to a side from out of the cube and not over it: the nearer it has to come the less a cube is wider than it is. But no nearer than float32 has digits)
			near = max(0.2 * near, min(near, 6e-6));
			if (i == 0) {
				leaves = within && past < 0.0;
				began = within && !leaves;
			}
		}
		// (a ball: from far off it may have come to where the way leaves the body: then back from there to where it enters)
		if (begins || last || within && began || i > (ZONE_CUBE(size) ? 30 : 6) || (ZONE_CUBE(size) ? (leaves ? past > -near : past < near) : i > 0 && abs(past) < near && (leaves ? goes > 0.0 : goes < 0.0))) {
			// (From within, and out of it by now: it is as if it came out right as this piece or part begins. The one before shows where, and that is nearer: so none is lost between two that each have it a hair on the other's side: zone_face_here)
			bool on = (begins || ZONE_CUBE(size) && !leaves ? past : abs(past)) < near || within && began;
			float later = way >= 0.0 ? zone_here(p, d, c, m.z, w, piece, max(wide_, pixel * way)) : -1.0;
			// (a number a GPU got wrong on the way here shows no colour that is none: it is in p too, and so that is not on the body)
			if (later == 0.0 && (begins || t > -1.1)) return on && abs(t) < 1.1;
			// (an eye in the body is in it as a piece begins, too, and sees where it goes out)
			// (but for one that it came out of before t = -1: that it is out by there)
			if (later < 0.0 || within && !on && (ZONE_CUBE(size) || t > -1.1)) return false;
			// It comes into the body before this piece begins, and is still in it there. The piece before shows that, and nearer; but each of the two has the way to a part of a pixel, and by the one
			// before it may come in only on this. So this one shows it from there, or the pixel had neither: a slit where the pieces meet. (There by its line, and as the way bends again from there.)
			// So it is with two parts of a piece, where what is known of the one's way begins, t = -1
			t = later > 0.0 ? t + later : -1.0;
			// (a cube is looked for on from there: along a side the way may be in it by a hair before, and deeper after)
			begins = !ZONE_CUBE(size);
			began = true;
			continue;
		}
		if (ZONE_CUBE(size)) {
			// (what is found from here on is where it comes in)
			began = false;
			// A cube is between two planes across each of its axes, and so along the normal of the space. It cannot be in all four sooner than it is in the last of those it is out of now; there the same
			// is asked again. How far that is goes by its line and its bend there; and once more with the third power, less than so far on by as much as it is there, taken for coming nearer. That goes as the cube of
			// how far on. So a way that is not there after three rounds is asked for no more than half of its stretch at a time, and from there on again: by what it is as far as anything is known of the way, one
			// that goes a fiftieth of a millimetre off a side took steps of a hundredth, and some were never done: a slit in the side, finer than a pixel. So it is
			// never too far, and what is in the cube for a millimetre along a side is not gone by. (By where each side's line comes in and goes out, and how much that may be off, such were lost.)
			// If it is in the cube from the start on, the same way: it does not go out sooner than if it went for the nearer one of two sides as fast as it goes, and bent to it
			vec4 up_ = mix(vec4(1.0), vec4(-1.0), lessThan(p, vec4(0.0))), nears = leaves ? -abs(d) : up_ * d, turns = leaves ? abs(bends) : up_ * bends;
			vec4 far_ = vec4(i > 2 ? 0.5 : 3.0), to4 = min(min(zone_until(off, nears, turns), vec4(1.2 - t)), far_);
			to4 = min(zone_until(off, nears - abs(a3) * to4 * to4, turns), far_);
			if (leaves) t += min(min(to4.x, to4.y), min(to4.z, to4.w));
			else {
				to4 *= step(vec4(near), off);
				t += max(max(to4.x, to4.y), max(to4.z, to4.w));
			}
			if (t > 1.2) return false;
			continue;
		} else {
			// (each root by the one of its two forms that takes no two like numbers from each other. Where the way bends as much as the ball is round, turns is nought, and both roots were the difference of two endless ones there: a slit a hundredth of a
			// pixel wide right across a ball in a throat narrower than itself)
			float off2 = r2 - half_ * half_, turns = dot(d, d) + 2.0 * dot(p, bends), g = 1.0 / turns, b = -goes * g, q = (goes * goes - off2 * turns) * g * g, root = sqrt(max(goes * goes - off2 * turns, 0.0));
			float one = goes < 0.0 ? off2 / (root - goes) : (-goes - root) * g, two = goes < 0.0 ? (root - goes) * g : -off2 / max(goes + root, GEO_TINY20);
			in_ = q < 0.0 ? b : one;
			out_ = q < 0.0 ? b + 5.0 * q : two;
			// (what the third and the fourth power of the way add to how far it is from the centre there. And those of how the way itself goes are not known past the third: they go as
			// the cube of the body's size to that of the bend)
			float wide = half_ / min(g_prof.x, g_prof.y);
			if (q < 0.0) by = -q - 10.0 * wide * wide * wide - 2.0 * abs(g) * b * b * (2.0 * abs(b) * (abs(dot(d, bends)) + abs(dot(p, a3))) + b * b * dot(bends, bends));
			if (g < 0.0) {
				// round a throat narrower than the ball the way bends more than that: it is out of the ball between the two
				bool first = within && t + two > -1.0 && m.x + (t + two) * m.w > max(m.y, 0.0);
				out_ = first ? two : 1e9;
				in_ = first ? -1e9 : one;
				by = -1.0;
			}
		}
		// (far from there it may be a little off, and so what it goes by at a hair's breadth is asked once more from there)
		if (in_ > out_ + (abs(in_) < 0.1 ? 0.0 : 0.1)) {
			if (!again || by > 0.0) return false;
			again = false;
			t = t1;
			continue;
		}
		if (i == 0) leaves = within && t + in_ < 1.0 && (m.x + (t + in_) * m.w < max(m.y, 0.0) || t + in_ < -1.0);
		// (past the end of what is known of the way twice: it goes to the body from there on, or came from it)
		float to = t + (leaves ? out_ : in_);
		if (abs(to) > 1.2 && t * to > 1.44 - 1e-3) {
			last = !again;
			again = false;
			if (!last) t = t1;
			continue;
		}
		t = clamp(to, -1.2, 1.2);
	}
	return false;
}

// Whether a ray comes under the floor before a point it shows: 0 it does not, 1 it may, 2 it surely does. From the eye, its direction's z up, across that to where it turns, its z across, both unit
// vectors; at: where the point is off the centre, along the one and the other; round_: zone_round. So far round it is lift + r (up cos psi + across sin psi) high on its way there. No r on a way is more
// than at one of its ends, nor less than the throat's: so if it has gone by the lowest of that round it, it is surely under the floor if it is so by the least r, and may be if it is by the most.
// Turned less than once it is at the point's own angle, and has not gone by the lowest if it still falls there
int zone_floor(float lift, float up, float across, vec2 at, uint round_, float turn) {
	float past = turn - float(int(round_ >> 21u) - WHOLE_MOST), more = float(round_ >> 19u & 3u);
	// (before the turn that bit 18 tells of it has turned by less than half: so the point is on that side, whatever the last digits of its own angle say. By them alone a body next to the eye's direction, seen along the
	// throat, had gone almost all the way round, and was under the floor: half a disc of it was lost)
	if ((round_ >> 18u & 1u) != 0u && past < -0.5) at.y = max(at.y, 0.0);
	float low = length(vec2(up, across)), goes = across * at.x - up * at.y;
	bool falls = at.y >= 0.0 ? across >= 0.0 || goes <= 0.0 : across > 0.0 && goes < 0.0, told = (round_ >> 18u & 1u) != 0u && abs(past) < 0.5;
	// (has it gone all the way round?)
	bool surely = told ? at.y >= 0.0 : more < 2.5 && past > more - 0.5, maybe = told ? surely : past > -0.5;
	if ((round_ >> 16u & 1u) != 0u && lift < g_prof2.z * low && (surely || !falls)) return 2;
	if ((round_ >> 17u & 1u) != 0u) return 0;
	float far = length(at);
	low = falls && !maybe ? min(up, dot(at, vec2(up, across)) / max(far, 1e-6)) : -low;
	// (the last digits of up and across are a tenth of a millimetre here. A pixel round the throat is two)
	return lift + (low < 0.0 ? max(abs(unpackHalf2x16(round_).x), far) : g_prof2.z) * low < 2e-4 ? 1 : 0;
}
// What it has to know: of the stretch (row 3 of ways_img: ZONE_CELLS' round_bits), whether the eye is over the floor, up its direction's z, and how far that is off the centre, r
uint zone_round(float lift, float r, float up, vec4 of) {
	return uint(int(of.z) >> 6) << 17u | (lift + r * up > 0.0 ? 65536u : 0u) | packHalf2x16(vec2(min(r, g_prof2.x), 0.0));
}

// The turns that a way as zone_cell has it may be in the body on: from n to last (each from what it is on; false: on none); t: where about it is on the first. A turn on it is by winds along w. So by the place t
// next to the body and the turn, both any numbers, what is in a cube is between two lines for each of its four axes, and in a ball between two bows: a shape without hollows, but for what the way bends. The
// metres from where the piece starts and the cylinder's other end bound it too. Its lowest point is next to the lowest of some places, or if none is in it, to where its two sides are the nearest. From there on
// it is between two places, a and b, by which way the lower side falls, or if there is nothing between the two sides there, by which way they come together; and next is asked where the lines along it at a and
// at b meet. A side without hollows is over both, and one of a way that bends below them by no more than its bend makes of how far a and b are apart. So before that no turn is in it, and if the two sides do not
// meet by there none is. That goes on until the lowest found and that name one turn: a way may be in a cube's corner for a thousandth of what is asked for here, and that is found too.
// (By how steep the side was at the last place alone n was up to hundreds of turns too early. Few pixels were, but the headset shades them by the hundred, and all wait for the one that asks the most.)
// Mostly n is the turn, or there is none. But the shape may be thinner than a turn, and as the way bends there may be nothing between its two sides in the middle: then it is in the body on a later one. So last is
// the first that some place asked is within the body on, or if none is on a whole turn the one after the highest. Past that nothing is to be seen: if it does not come into the body on that turn here, it has before, on
// another part of the way, and what comes after is behind that. (Where the throat is narrow a way may be in it for tens of thousands of turns)
const int ZONE_PLACES = 6, ZONE_CLOSER = 34;
bool zone_first(float size, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, float winds, vec4 w, float len, float room, inout float n, inout float last, out float t) {
	const float each = 2.2 / float(ZONE_PLACES - 1);
	float s = abs(size), start = (max(m.y, 0.0) - m.x) / len, end = room / abs(winds), on = -m.w / len, best = 1e20, least = 1e20, lowest = -1e20, highest = -1e20, sure = 1e20, a = 0.0, b = 0.0, next = 0.0;
	// (surely within the body on a turn is by a micron, or some turns)
	float hair = clamp(1e-6 / abs(winds), 0.02, 4.0);
	vec4 per = winds * w, bend = abs(a2) + 3.3 * abs(a3);
	per = 1.0 / (per + mix(vec4(-1e-9), vec4(1e-9), greaterThanEqual(per, vec4(0.0))));
	// of a place: how low its lower side is, or if it is not in the body there, how far over the upper one; how fast that goes; which of the two it is, 1 or -1; and how far below that line
	// it may be for the way's bend, by t^2 from there. At a, at b, at the lowest place and at the one before
	vec4 from = vec4(0.0), to = vec4(0.0), at = vec4(0.0), before = vec4(0.0);
	bool was = false;
	for (int i = 0; i < ZONE_PLACES + ZONE_CLOSER; i++) {
		float x = i < ZONE_PLACES ? -1.1 + each * float(i) : next, low = start + x * on, up = end + x * on, dlow = on, dup = on, bow_low = 0.0, bow_up = 0.0;
		vec4 q = a0 + x * (a1 + x * (a2 + x * a3)), dq = a1 + x * (2.0 * a2 + 3.0 * x * a3);
		if (ZONE_CUBE(size)) {
			vec4 c = -q * per, h4 = s * abs(per), lows = c - h4, ups = c + h4, dc = -dq * per, bows = bend * abs(per);
			for (int k = 0; k < 4; k++) {
				if (lows[k] > low) { low = lows[k]; dlow = dc[k]; bow_low = bows[k]; }
				if (ups[k] < up) { up = ups[k]; dup = dc[k]; bow_up = bows[k]; }
			}
		} else {
			vec4 o = q - dot(q, w) * w;
			float room = s * s - dot(o, o), goes = -dot(o, dq), h = sqrt(max(room, 1e-10)), c = -dot(q, w) / winds, dc = -dot(dq, w) / winds, dh = goes / (h * abs(winds));
			h /= abs(winds);
			if (room < 0.0) { low = -1e6 * room; dlow = -2e6 * goes; up = dup = 0.0; bow_low = 2e6 * length(bend) * length(o); }
			else {
				if (c - h > low) { low = c - h; dlow = dc - dh; bow_low = length(bend) / abs(winds); }
				if (c + h < up) { up = c + h; dup = dc + dh; }
			}
		}
		float apart = low - up;
		// (At the first places it is as good as in it if its bend may bring it in on the way to the next: along an edge a ray was in a cube on a dozen turns, and, for three hundredths of a millimetre of bend not on the next ones, on some after them
		// again, and only those were found. A cube's alone: of a ball that the way goes by there, apart is how far off it is, and no number of turns)
		bool in_ = apart <= (ZONE_CUBE(size) && i < ZONE_PLACES ? 0.25 * each * each * (bow_low + bow_up) : 0.0);
		vec4 line = in_ ? vec4(low, dlow, 1.0, bow_low) : vec4(apart, dlow - dup, -1.0, bow_low + bow_up);
		if (i < ZONE_PLACES) {
			if (was) { to = line; b = x; }
			was = in_ ? low < best : best > 1e19 && apart < least;
			if (was) {
				from = i > 0 ? before : line;
				a = i > 0 ? x - each : x;
				at = to = line;
				b = next = x;
			}
			if (!in_) least = min(least, apart);
			before = line;
		} else at = line;
		if (in_) {
			best = min(best, low);
			highest = max(highest, up);
			if (ceil(low + hair) + hair <= up) sure = min(sure, ceil(low + hair));
		}
		if (i < ZONE_PLACES - 1) continue;
		if (at.y > 0.0) { b = next; to = at; }
		else { a = next; from = at; }
		float wide = b - a, meet = 0.5 * wide, by = wide * wide * max(from.w, to.w);
		next = meet;
		if (from.z * to.z > 0.0) {
			meet = clamp((to.x - from.x - to.y * wide) / min(from.y - to.y, -GEO_TINY20), 0.0, wide);
			if (from.z < 0.0 && (from.x + from.y * meet - by) * abs(winds) > 1e-6) return false;
			// (a cube's sides are all but straight, and the lowest is where the two meet; a ball's are bows, and it is where their slope comes to nought)
			next = ZONE_CUBE(size) ? meet : -from.y * wide / max(to.y - from.y, GEO_TINY20);
		}
		if (from.z + to.z > -1.0) lowest = max(lowest, from.z > 0.0 ? (to.z > 0.0 ? from.x + from.y * meet - by : from.x + from.y * wide - from.w * wide * wide) : to.x - to.y * wide - to.w * wide * wide);
		if (best - lowest < 0.01 || ceil(best) <= max(ceil(lowest - 0.02), n)) break;
		// (not so near one of the two that the other stays where it is)
		next = a + clamp(next, 0.05 * wide, 0.95 * wide);
	}
	if (best > 1e19) return false;
	t = 0.5 * (a + b);
	n = max(n, ceil(min(best, lowest) - 0.02));
	last = min(last, max(min(sure, floor(highest) + 1.0), n));
	return n <= last;
}

// So many turns a pixel tries at the most. It is only for numbers that a GPU got wrong, or the headset would be at one of them for ever: no picture is to hang on it, as what comes to it shows nothing of the body, as
// if it went by. And no right one comes near. From out of the body it is from zone_first's n to its last, mostly one or two. More are only where the shape is thinner than a turn and, as the way bends, has nothing in the
// middle: those in the gap are tried one by one, and only a way that grazes the body by less than a turn moves along has such. From within it some steps, each a fifth of its size, up to where the way is the nearest
// to its centre, and the halves of the last. ref/test_bodies.py counts them, and fails far from here (MOST_TRIES)
const int ZONE_TRIES = 160;
// The same of a way that comes by again every turn round the cylinder, by winds metres along it (w: that direction by the body's axes): the first turn that
// meets the body, and that turn. 0: it does not wind. known: the one turn on which it may, if the cell is of that (else 1e9). goes: zone_meets' wide_,
// and by how much it grows each turn; two half floats, for with two numbers more all through the loops the cube's program had a third more registers, and there were four waves at once and not six
bool zone_cell(float size, bool within, vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec4 m, float t0, float winds, float known, vec4 c, vec4 w, vec3 piece, float pixel, uint goes, out vec4 p, out vec4 d, out float way, out float turn, out float place) {
	// (a way that bends may come to a body though its line from there does not, and next to a body's outline a hair of a bend is as much: so then once more from the
	// other half of it)
	float t1 = t0 < 0.2 ? 0.6 : -0.6;
	bool began = false;
	float each = abs(winds), len = sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds);
	// (Two programs: most cells know their turn, and with the search in it, though it did not search, theirs took a twentieth longer on the headset)
#ifndef ZONE_SEARCH
	if (known < 1e6) {
		turn = known;
		if (!zone_meets(size, within, a0 + turn * winds * w, a1, a2, a3, m + vec4(turn * len, 0.0, 0.0, 0.0), t0, t1, pixel, dot(unpackHalf2x16(goes), vec2(1.0, turn)), c, w, piece, p, d, place, began)) return false;
		way = m.x + turn * len + place * m.w;
		if (began) way += ZONE_BEHIND * way * way;
		return true;
	}
#endif
#ifndef ZONE_KNOWN
	float n = 0.0, apart = 1.0, sure = 0.0, last = 0.0, room = 0.0;
	if (each > 0.0) {
		// (how far along the cylinder from its centre the body reaches, and the way next to it goes: mostly but one turn comes that near, and then it need not be searched for)
		float at = dot(a0, w) * sign(winds), on = abs(dot(a1, w)), reach = 1.001 * abs(size) * (ZONE_CUBE(size) ? dot(abs(w), vec4(1.0)) : 1.0) + 1.1 * on + 1.21 * abs(dot(a2, w)) + 1.331 * abs(dot(a3, w)) + 1e-4;
		room = g_prof.z - m.z * sign(winds) - at;
		n = max(ceil((-reach - at) / each), ceil((max(m.y, 0.0) - m.x - m.w) / len));
		last = min(floor((reach - at) / each), floor((room + on) / each));
		if (within) {
			// Next to the ray that winds for ever it hardly moves along: it is in the body for many turns. So first some a fifth of its size apart are asked, and then between the one
			// that leaves it and the one before it. Surely asked are the one that comes the nearest to its centre, or if the cylinder ends before that, the last that is on it with all
			// it has next to the body and the one after
			apart = max(floor(0.18 * abs(size) / each), 1.0);
			sure = max(min(floor(-at / each + 0.5), floor((room - on) / each)), n);
		} else if (last - n > 2.0) {
			if (!zone_first(size, a0, a1, a2, a3, m, winds, w, len, room, n, last, t1)) return false;
		}
	}
	if (n > last) return false;
	float before = n - 1.0, met = 1e9;
	for (int i = 0; i < ZONE_TRIES; i++) {
		if (zone_meets(size, within, a0 + n * winds * w, a1, a2, a3, m + vec4(n * len, 0.0, 0.0, 0.0), t0, t1, pixel, dot(unpackHalf2x16(goes), vec2(1.0, n)), c, w, piece, p, d, place, began)) {
			turn = n;
			way = m.x + n * len + place * m.w;
			// (What a piece or a part shows from its beginning, in the body, is behind where the way comes in, if the one before shows that. So it is farther by what the depth buffer tells apart:
			// some hundred metres on that is as much as the body is deep, and either of the two had the pixel by turns)
			if (began) way += ZONE_BEHIND * way * way;
			if (n - before < 1.5) return true;
			met = n;
		} else before = n;
		if (met < 1e8) n = floor(0.5 * (before + met) + 0.5);
		else {
			// (from within it on by so many, and not past the one that is surely asked)
			float on = sure - n;
			// (And from out of it, next to the ray that winds for ever in a throat that is narrow for the body, a hundred turns may go by it between where its line first comes there and where its bent way does: so after some each step is
			// twice the last, and from the first that meets it back to between that and the last that did not. All the turns that meet a body without hollows are one after another)
			if (!within && i > 7) apart *= 2.0;
			n += within && on > 0.0 ? on - apart * floor((on - 1.0) / apart) : apart;
			if (n > last) return false;
		}
	}
#endif
	return false;
}

// The same for a pixel's ray. t: its direction off the eye's, by the body's axes, and along: along that (in all of any length). span: the cosine and the sine of the
// span's middle, one over half its width, and how far the body's centre is off the eye's direction. The stretch's records (zone_passes.gdshaderinc) q0, q1, q2 and in half
// floats h0 to h6, and spin. The body: size, by its axes the eye's direction en, the centre's part off that, side, and w
bool zone_pixel(vec4 t, float along, vec4 span, float most, vec4 spin, vec4 q0, vec4 q1, vec4 q2, vec4 h0, vec4 h1, vec4 h2, vec4 h3, vec4 h4, vec4 h5, vec4 h6,
		float size, bool within, vec4 en, vec4 side, vec4 c, float up, vec4 w, float pixel, out vec4 p, out vec4 d, out float way, out float turn, out float place, out vec4 spread, out vec3 goes) {
	float off2 = dot(t, t), off = sqrt(off2), sn = (off * span.x - along * span.y) * inversesqrt(off2 + along * along), x = sn * (1.0 + 0.166666667 * sn * sn) * span.z;
	if (abs(x) > most) return false;
	x = clamp(x, -1.0, 1.0);
	float longer = 0.0;
	// zone_goes': how much farther along the cylinder a turn takes it by x, how x goes by a radian, how far off the eye's direction it is, and that by place
	spread = vec4(0.0, span.z, 0.0, 0.0);
	if (spin.x > 0.0) {
		// how far its ray has turned past the stretch's part of the turn, less whole turns; and the way is of the span's middle ray: what it turned less than this one
		// was round where the throat is narrowest
		float all_ = 1.0 / (spin.x + x * (spin.y + x * spin.z)), turned = all_ - spin.w;
		longer = g_prof2.z * (all_ - 1.0 / spin.x);
		spread.y *= -all_ * all_ * (spin.y + 2.0 * x * spin.z) * h3.w;
		x = (turned - 6.28318530717959 * floor(turned / 6.28318530717959 + 0.5)) * h3.w;
		if (abs(x) > 1.0) return false;
	}
	t *= 1.0 / max(off, GEO_TINY20);
	vec4 at = q0 + x * (q1 + x * q2) + vec4(0.0, 0.0, 0.0, longer), b1 = h0 + x * (h1 + x * h2), b2 = h3 + x * h4;
	float from = at.w + h5.x + x * (h5.y + x * h5.z);
	vec4 a0 = at.x * en + at.y * t + (span.w * t - side) + at.z * w;
	// (a radian of the picture round it is more of a turn the nearer to it the ray is)
	spread = vec4(spin.x > 0.0 ? 0.0 : spin.z + 2.0 * x * spin.w, spread.y, vec2(span.w + at.y, b1.y) * sqrt(1.0 + along * along / max(off2, GEO_TINY20)));
	vec3 b3 = spin.x > 0.0 ? vec3(0.0) : vec3(h5.w, h6.w, h3.w);
	// (its length, and that of a turn more by how it is along the throat)
	goes = q1.xyz + 2.0 * x * q2.xyz;
	float far = max(length(goes), 1e-6);
	return zone_cell(size, within, a0, b1.x * en + b1.y * t + b1.z * w, b2.x * en + b2.y * t + b2.z * w, b3.x * en + b3.y * t + b3.z * w, vec4(at.w, from, up, b1.w), h4.w, spin.x > 0.0 ? 0.0 : spin.y + x * (spin.z + x * spin.w), spin.x < 0.0 ? -8192.0 - spin.x : 1e9, c, w, h6.xyz, pixel, packHalf2x16(pixel * abs(spread.y) * vec2(far, goes.z * spread.x / far)), p, d, way, turn, place);
}
// How the point at place on the way next to a body goes with the ray: xyz along en, t and w (zone_pixel's) a radian off the eye's direction, and w a radian of the picture round that. at, by: the first three
// for each unit of zone_pixel's x, there and on by place (zone_spread). spread: zone_pixel's
vec4 zone_goes(vec3 at, vec3 by, float place, float turn, vec4 spread) {
	return vec4(spread.y * (at + place * by + vec3(0.0, 0.0, turn * spread.x)), spread.z + place * spread.w);
}
// zone_goes' by, of the middle one of the rays of a stretch that come by the body: over those it changes by little. (at, which zone_pixel has of its own ray, may by a quarter, next to the axis: with that of the middle one too a cube's dark edge was that much
// narrower. Of one that spins that is nought: x goes through its part of the turn many times)
vec3 zone_spread(vec4 reach, vec4 spin, vec4 h1, vec4 h2) { return (h1 + (spin.x > 0.0 ? 0.0 : reach.x + reach.y) * h2).xyz; }
// The colour of a body, own, size as zone_meets has it, where a ray going along d enters it at p from its centre, c off w's axis and high up it. up, w and the suns of universe A
// and of B (zone_pack_unit) by its axes, en and t the ray's (zone_pixel); goes: how that point goes with it a radian (zone_spread), pixel: how wide one is there, radians
vec3 zone_colour(vec3 own, float size, vec4 p, vec4 d, vec4 c, float high, vec4 up, vec4 w, uvec4 suns, vec4 en, vec4 t, vec4 goes, float pixel) {
	float dark = 1.0;
	vec4 n = p / size;
	if (ZONE_CUBE(size)) {
		// A cube's dark edges (body.gdshaderinc): each of the face's two pairs mixed over a pixel, as wide across them as the pixel is on the face. That is an ellipse there: by how the point goes on the face,
		// along d back to it, as the ray turns off the eye's direction, and round that. The way it goes by that is the third to en, t and w, so of any two of its four numbers the
		// product is what the other three's lack of that of two axes. (1.27: a square's width, the mean of all ways across it, to the circle's)
		vec3 a = abs(p.xyz), to = vec3(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0, p.z < 0.0 ? -1.0 : 1.0);
		n = vec4(a.x >= a.y && a.x >= a.z ? vec3(to.x, 0.0, 0.0) : (a.y >= a.z ? vec3(0.0, to.y, 0.0) : vec3(0.0, 0.0, to.z)), 0.0);
		vec3 in_ = 0.96 + a / size + abs(n.xyz);
		float per = 1.27 * pixel / -size, slant = dot(d.xyz, n.xyz);
		// (most of a face is farther from its edges than a pixel can be wide there, by the longest the point can go)
		if (min(min(in_.x, in_.y), in_.z) * abs(slant) < 0.5 * per * (abs(goes.x) + abs(goes.y) + abs(goes.z) + abs(goes.w)) * (abs(slant) + sqrt(dot(d, d)))) {
			vec3 off = goes.x * en.xyz + goes.y * t.xyz + goes.z * w.xyz, on = vec3(dot(en, n), dot(t, n), dot(w, n)), back = d.xyz / (slant + 1e-9);
			off -= dot(off, n.xyz) * back;
			vec3 round_ = 1.0 - en.xyz * en.xyz - t.xyz * t.xyz - w.xyz * w.xyz + back * (2.0 * (en.xyz * on.x + t.xyz * on.y + w.xyz * on.z) + back * (1.0 - dot(on, on)));
			vec3 edge = clamp(in_ / max(per * sqrt(max(off * off + goes.w * goes.w * round_, 0.0)), vec3(1e-5)) + 0.5 + abs(n.xyz), 0.0, 1.0);
			dark = mix(0.45, 1.0, min(min(edge.x, edge.y), edge.z));
		}
	}
	// Lit in the space, as at that place in the throat: within LOOK_BOTH of its middle all changes from one universe's to the other's, and past that it is one's alone, most bodies'.
	// By what of its normal, of the sun's direction and of up is along that, off its own normal N, each a unit vector
	vec4 N = zone_normal(p, c, high, w), sun;
	vec3 horizon, zenith;
	float on_w = high + dot(p, w);
	if (abs(on_w) >= LOOK_BOTH) {      // (l is no less than how far up w)
		uvec2 own_sun = on_w > 0.0 ? suns.xy : suns.zw;
		sun = vec4(zone_of_unit(own_sun.x), zone_of_unit(own_sun.y));
		horizon = on_w > 0.0 ? 0.45 * LOOK_HORIZON_A : 0.45 * LOOK_HORIZON_B;
		zenith = on_w > 0.0 ? 0.45 * LOOK_ZENITH_A : 0.45 * LOOK_ZENITH_B;
	} else {
		float l = zone_l(on_w);
		sun = mix(zone_second_unit(suns), zone_first_unit(suns), look_side(l));
		sun *= inversesqrt(max(dot(sun, sun), 1e-6));
		look_ambient(l, horizon, zenith);
	}
	// (How a way goes is along the space but for what its powers are off. Many turns round a throat narrower than the ball that is a twentieth, and by as much of n off it a ball's rim was seven of 255 darker. A cube is flat, and its rim as wide as a face)
	float n_off = dot(n, N), sun_off = dot(sun, N), up_off = dot(up, N), per = inversesqrt(max(1.0 - n_off * n_off, 1e-6)), d_off = ZONE_CUBE(size) ? 0.0 : n_off * dot(d, N);
	return dark * look_lit(own * horizon, own * zenith, own, per * inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n, sun) - n_off * sun_off),
			per * inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n, up) - n_off * up_off), -per * inversesqrt(dot(d, d)) * (dot(n, d) - d_off));
}
uniform float view_far = 4000.0;   // m, Main.FAR
// Multiply (clip.x, clip.y, 1) by this matrix for the ray from the eye in camera space.
// It points to where P gives w = 1. Only P's rows x, y and w matter, whatever the depth row.
mat3 view_rays(mat4 P) {
	return inverse(mat3(P[0].xyw, P[1].xyw, P[2].xyw));
}
// A body stands at the distance travelled by the light. Beyond half the
// far plane continue in inverse distance to keep even long paths ordered.
float view_depth(mat4 P, vec3 eye_offset, vec3 d, float way) {
	float lc = min(way, 0.5 * view_far);
	vec4 c = P * vec4(eye_offset + lc * d, 1.0);
	return c.z / c.w * (lc / max(way, 1e-6));
}
