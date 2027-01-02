// Not in the game: what a pixel's ray passes, for the check of the picture in flight (PixelWatch's JUDGE; ray_judge.gd fills Truth).
// It shares nothing with the shaders it judges, no function and no table: a mistake in one of those would be in both. So it is slow and plain.
// The way is followed from the eye to its end in pieces: out in a flat universe and on the throat's cylinder, unrolled, a straight
// line; on a fillet, steps of the geodesic's equations. In the plane of the ray and the throat's centre, which it never leaves
// (docs/geometry.md, «Луч и линза»).
//
// How far off a body is counted in radians at the eye, not in metres: by how far apart two rays are there that leave the eye a radian
// apart, in that plane (spread) and out of it. So a millimetre beside a hand is far off, and one after three turns round the throat is not.
//
// A part of a compute shader's source (PixelWatch): not a Godot shader's.
layout(set = 0, binding = 5, std430) restrict readonly buffer Truth {
	vec4 eye[2];            // l, n
	vec4 axes[6];           // the camera's right, up, back carried to each eye, (U_l, u)
	vec4 ray[6];            // columns: (clip.x, clip.y, 1) to a pixel's ray from it, in the camera's space
	vec4 fovea[2];          // the middle of its fovea (pixels), its radius, how fast the texels grow past it (Foveation.fovea)
	vec4 shape;             // rho0, the fillet's radius, the cylinder's half length, the fillet's angle where it starts
	vec4 count;             // bodies
	vec4 body[6 * BODY_SLOTS];  // its centre in R^4; a cube's four axes there, the space's normal last; (radius or half size, 1 a cube,
								// bits of the eyes it can't be hidden from, 1 if all of it is out of the curved zone)
} truth;

const float RJ_PI = 3.14159265358979;
const float RJ_STEP = 0.05;     // of the fillet's radius or the throat's
const int RJ_PIECES = 900;      // steps, at most
const int RJ_WORK = 16000;      // and so many questions at most of how far a place is off a body (rj_outside), nearly all of what a ray costs: with many more a pass of such rays could be taken for a hang (PixelWatch.CLOCKS)
const float RJ_SOUND = 1e12;    // no number of a ray that has still to be followed comes to that
const float RJ_NONE = 1e9;

// The ray's plane, and what is known of the bodies so far
vec3 rj_en, rj_t, rj_aside;
int rj_eye;
float rj_sin;                   // of its angle off the radial direction at the eye
float rj_far;                   // rad: a body farther off is of no interest
vec2 rj_off;                    // rad: how far off the nearest body is, nought through it: of those in the zone or reaching into it, of those out of it
vec2 rj_wide;                   // and what a radian at the eye is there, m
float rj_deep;                  // rad: how far within one that nothing can hide, at most
int rj_work, rj_pieces;         // what it has cost so far (ray_judge_test holds the most of it)

// The body asked about (rj_body): the radius or half the size, whether it is a cube, and a cube's axes in the plane's frame (toward the eye's side, across, w, out of the plane). Read once for all
// the questions about it: on the headset the reads are most of what one costs
vec2 rj_what;
mat4 rj_axes;
void rj_body(int i) {
	rj_what = truth.body[6 * i + 5].xy;
	if (rj_what.y < 0.5) return;
	for (int k = 0; k < 4; k++) {
		vec4 E = truth.body[6 * i + 1 + k];
		rj_axes[k] = vec4(dot(E.xyz, rj_en), dot(E.xyz, rj_t), E.w, dot(E.xyz, rj_aside));
	}
}

// The point v off its middle, in that frame: how far outside it, below nought inside; gap: the way from the nearest point of it
float rj_outside(vec4 v, out vec4 gap) {
	rj_work++;
	gap = vec4(0.0);
	if (rj_what.y < 0.5) {
		float d = length(v);
		if (d > rj_what.x) gap = v * (1.0 - rj_what.x / d);
		return d - rj_what.x;
	}
	vec4 b = v * rj_axes, over = b - clamp(b, -rj_what.x, rj_what.x);
	vec4 a = abs(b);
	if (over == vec4(0.0)) return max(max(a.x, a.y), max(a.z, a.w)) - rj_what.x;
	gap = rj_axes * over;
	return length(over);
}


// how far apart, out of the plane, two rays are at p whose planes are turned from each other about the eye's radial direction so that they leave it a radian apart
float rj_beside(vec3 p, float spread) { return max(rj_sin > 1e-4 ? abs(p.y) / rj_sin : spread, 1e-6); }

void rj_found(int i, float off, float wide) {
	if (truth.body[6 * i + 5].w > 0.5) {
		if (off < rj_off.y) rj_wide.y = wide;
		rj_off.y = min(rj_off.y, off);
	} else {
		if (off < rj_off.x) rj_wide.x = wide;
		rj_off.x = min(rj_off.x, off);
	}
}

// A place on the way, as near body i (rj_body's) as it comes there: p, v off the body's middle, both in the frame of rj_outside, T the way's direction, side_ the one across it in
// the plane. How far the ray has to be turned at the eye to meet the body: not the way to its nearest point, for a radian may be metres in the plane
// and nothing out of it, as after a whole turn round the throat, where all planes meet again. So to the plane that touches the body at its nearest
// point, as the two turns together get there the soonest, and from there again. Along its way the ray may meet it anywhere
void rj_pass(int i, vec4 v, vec3 p, vec3 T, vec3 side_, float spread) {
	vec4 gap;
	float g = rj_outside(v, gap), in_ = max(spread, 1e-6), out_ = rj_beside(p, spread);
	if (g <= 0.0) {
		rj_found(i, 0.0, max(in_, out_));
		if ((int(truth.body[6 * i + 5].z + 0.5) >> rj_eye & 1) != 0) rj_deep = max(rj_deep, -g / max(in_, out_));
		return;
	}
	vec2 turned = vec2(0.0);
	float left = 0.0;
	for (int k = 0; k < 12; k++) {
		vec3 by = vec3(dot(gap.xyz, side_) * in_, gap.w * out_, dot(gap.xyz, T) * in_) / g;
		left = g / max(length(by), 1e-9);
		if (left < 0.02 * rj_far) break;
		by *= g / max(dot(by, by), 1e-12);
		turned -= by.xy;
		if (length(turned) > 3.0 * rj_far) return;
		v -= vec4(by.x * in_ * side_ + by.z * in_ * T, by.y * out_);
		g = rj_outside(v, gap);
		if (g <= 0.0) {
			left = 0.0;
			break;
		}
	}
	// (over a cube's edge it goes from side to side, and the last of it takes long)
	rj_found(i, length(turned) + left, max(in_, out_));
}

// (a cube is a box of R^4)
float rj_reach(int i) { return (truth.body[6 * i + 5].y > 0.5 ? 2.0 : 1.0) * truth.body[6 * i + 5].x; }
vec4 rj_centre(int i) {
	vec4 C = truth.body[6 * i];
	return vec4(dot(C.xyz, rj_en), dot(C.xyz, rj_t), C.w, dot(C.xyz, rj_aside));
}
// whether a body so far off, spread there, may be of interest
bool rj_near(int i, vec4 v, vec3 p, float spread) {
	return length(v) - rj_reach(i) < 2.0 * rj_far * max(spread, rj_beside(p, spread));
}

// the least of rj_outside along the piece the macro PLACE gives, from s0 to s1: a convex function or all but one. By the golden section: each round asks at one place more, the other it has
#define RJ_AT(PLACE, c, s) rj_outside(vec4(PLACE(s), 0.0) - c, none)
#define RJ_LEAST(PLACE, c, s0, s1, best) { \
	vec4 none; \
	float lo = s0, hi = s1, a_ = mix(lo, hi, 0.381966), b_ = mix(lo, hi, 0.618034), fa_ = RJ_AT(PLACE, c, a_), fb_ = RJ_AT(PLACE, c, b_); \
	for (int m_ = 0; m_ < 20; m_++) { \
		if (fa_ < fb_) { hi = b_; b_ = a_; fb_ = fa_; a_ = mix(lo, hi, 0.381966); fa_ = RJ_AT(PLACE, c, a_); } \
		else { lo = a_; a_ = b_; fa_ = fb_; b_ = mix(lo, hi, 0.618034); fb_ = RJ_AT(PLACE, c, b_); } \
	} \
	best = 0.5 * (lo + hi); }

// Straight from p along T, for s metres
#define RJ_STRAIGHT(s) (p + (s) * T)
void rj_straight(uint mask, vec3 p, vec3 T, float s, float spread, float rate) {
	vec3 side_ = vec3(-T.y, T.x, 0.0);
	for (; mask != 0u; mask &= mask - 1u) {
		int i = findLSB(mask);
		vec4 c = rj_centre(i);
		float at = clamp(dot(c.xyz - p, T), 0.0, s), reach = rj_reach(i);
		vec3 q = p + at * T;
		if (!rj_near(i, vec4(q, 0.0) - c, q, spread + at * rate)) continue;
		rj_body(i);
		if (truth.body[6 * i + 5].y > 0.5) {
			float from = max(at - reach, 0.0), to = min(at + reach, s);
			RJ_LEAST(RJ_STRAIGHT, c, from, to, at)
			q = p + at * T;
		}
		rj_pass(i, vec4(q, 0.0) - c, q, T, side_, spread + at * rate);
	}
}

// On the cylinder from l and the direction h, u along l and q round it, for s metres
vec2 rj_turned(vec2 h, float a) {
	vec2 sc = vec2(sin(a), cos(a));
	return vec2(h.x * sc.y - h.y * sc.x, h.x * sc.x + h.y * sc.y);
}
#define RJ_ROUND(s) vec3(truth.shape.x * rj_turned(h, q * (s) / truth.shape.x), l + u * (s))
void rj_round(uint mask, vec2 h, float l, float u, float q, float s, float spread, float rate) {
	float rho = truth.shape.x;
	for (; mask != 0u; mask &= mask - 1u) {
		int i = findLSB(mask);
		vec4 c = rj_centre(i);
		float reach = rj_reach(i);
		// where the way is as far along as the body, and by how much it has turned past it, or not yet, there: it may pass it a turn sooner or later nearer
		float at = abs(u) > 1e-7 ? clamp((c.z - l) / u, 0.0, s) : 0.0, a = q * at / rho;
		float turn = atan(h.x * c.y - h.y * c.x, dot(h, c.xy)) - a;
		turn -= 2.0 * RJ_PI * round(turn / (2.0 * RJ_PI));
		for (int k = 0; k < 3; k++) {
			float to = turn + (k == 0 ? 0.0 : (k == 1 ? 2.0 : -2.0) * RJ_PI);
			float near_ = clamp(at + rho * to * q + (c.z - (l + u * at)) * u, 0.0, s);
			vec3 p = RJ_ROUND(near_);
			if (!rj_near(i, vec4(p, 0.0) - c, p, spread + near_ * rate)) continue;
			rj_body(i);
			float from = max(near_ - 1.5 * reach, 0.0), till = min(near_ + 1.5 * reach, s);
			RJ_LEAST(RJ_ROUND, c, from, till, near_)
			p = RJ_ROUND(near_);
			vec2 on = normalize(p.xy), over = vec2(-on.y, on.x);
			rj_pass(i, vec4(p, 0.0) - c, p, vec3(q * over, u), vec3(u * over, -q), spread + near_ * rate);
		}
	}
}

// On a fillet: the state's rates. x: |l| from the cylinder's end, its rate, the turn, the spread; b the way's impact
struct RjState { float a, u, turn, spread, rate; };
RjState rj_rates(RjState x, float b) {
	float th = truth.shape.w + x.a / truth.shape.y, half_ = sin(0.5 * th);
	float r = truth.shape.x + 2.0 * truth.shape.y * half_ * half_, q = b / r;
	return RjState(x.u, sin(th) * q * q / r, q / r, x.rate, cos(th) / (truth.shape.y * r) * x.spread);
}
RjState rj_on(RjState x, RjState k, float s) {
	return RjState(x.a + s * k.a, x.u + s * k.u, x.turn + s * k.turn, x.spread + s * k.spread, x.rate + s * k.rate);
}
RjState rj_step(RjState x, float b, float s) {
	RjState k1 = rj_rates(x, b), k2 = rj_rates(rj_on(x, k1, 0.5 * s), b), k3 = rj_rates(rj_on(x, k2, 0.5 * s), b), k4 = rj_rates(rj_on(x, k3, s), b);
	return rj_on(rj_on(rj_on(rj_on(x, k1, s / 6.0), k2, s / 3.0), k3, s / 3.0), k4, s / 6.0);
}
// its place and its direction in the plane
void rj_place(RjState x, vec2 h, float side, float b, out vec3 p, out vec3 T, out vec3 across) {
	float th = truth.shape.w + x.a / truth.shape.y, half_ = sin(0.5 * th), sn = sin(th), cs = cos(th);
	float r = truth.shape.x + 2.0 * truth.shape.y * half_ * half_;
	vec2 on = rj_turned(h, x.turn);
	vec3 el = vec3(sn * on, side * cs), ep = vec3(-on.y, on.x, 0.0);
	p = vec3(r * on, side * (truth.shape.z + truth.shape.y * (sn - sin(truth.shape.w))));
	T = x.u * el + b / r * ep;
	across = x.u * ep - b / r * el;
}
// between two of a step's ends, by the cubic through both and along the way at both
#define RJ_BENT(s) mix(mix(mix(p0, p0 + d0, s), mix(p0 + d0, p1 - d1, s), s), mix(mix(p0 + d0, p1 - d1, s), mix(p1 - d1, p1, s), s), s)
void rj_bent(uint mask, vec3 p0, vec3 T0, vec3 p1, vec3 T1, vec3 across, float s, float spread) {
	vec3 d0 = s / 3.0 * T0, d1 = s / 3.0 * T1;
	for (; mask != 0u; mask &= mask - 1u) {
		int i = findLSB(mask);
		vec4 c = rj_centre(i);
		if (length(vec4(p0, 0.0) - c) - rj_reach(i) > s + 2.0 * rj_far * max(spread, rj_beside(p0, spread))) continue;
		rj_body(i);
		float at;
		RJ_LEAST(RJ_BENT, c, 0.0, 1.0, at)
		vec3 p = RJ_BENT(at);
		rj_pass(i, vec4(p, 0.0) - c, p, normalize(mix(T0, T1, at)), across, spread);
	}
}

// Whether these are numbers a ray can have. By its bits: no comparison with what is no number ever ends a search, and a compiler may turn one round
bool rj_sound(float a) { return (floatBitsToUint(a) & 0x7fffffffu) < floatBitsToUint(RJ_SOUND); }

// The ray of eye z along d (the camera's space, a unit vector): rj_off and rj_deep. far: how far off a body still matters, rad. least: how deep in one it has to go for that to matter, rad: with
// far nought nothing else is asked, and where the ways next to each other have parted so far that no body is so deep the ray is done with. False if it was not
// followed to its end: it winds round the throat so long that a hair's breadth at the eye is all the way round there, and it may pass anything; or what it goes by is no number, or it costs
// more than any ray does. (So a spoiled one is over at once. Each step compared with what is no number, and that is never past the end: every pixel then went all
// RJ_PIECES steps and asked at each for every body, and a driver may take a pass of that for a hang)
bool rj_follow(int z, vec3 d, float far, float least) {
	vec4 e = z == 0 ? truth.eye[0] : truth.eye[1];
	vec4 D = z == 0 ? d.x * truth.axes[0] + d.y * truth.axes[1] + d.z * truth.axes[2] : d.x * truth.axes[3] + d.y * truth.axes[4] + d.z * truth.axes[5];
	float rho = truth.shape.x, bend = truth.shape.y, start = truth.shape.z, th0 = truth.shape.w;
	float rim = rho + bend, edge = start + bend * (0.5 * RJ_PI - th0), flat_ = start + bend * (1.0 - sin(th0));
	float side = e.x < 0.0 ? -1.0 : 1.0, al = abs(e.x), q = length(D.yzw), u = side * D.x;
	rj_eye = z;
	rj_en = e.yzw;
	rj_t = q > 1e-6 ? D.yzw / q : normalize(cross(rj_en, abs(rj_en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	rj_aside = cross(rj_en, rj_t);
	rj_sin = max(q, 1e-6);
	rj_far = far;
	rj_off = vec2(RJ_NONE);
	rj_wide = vec2(0.0);
	rj_deep = 0.0;
	rj_work = rj_pieces = 0;
	vec4 all_ = abs(e) + abs(D) + abs(truth.shape);
	if (!rj_sound(all_.x + all_.y + all_.z + all_.w)) return false;
	float n = sqrt(u * u + q * q);
	u /= n;
	q /= n;
	// the bodies this plane passes, or one turned by far
	uint mask = 0u;
	float largest = 0.0;
	for (int i = 0; i < min(int(truth.count.x + 0.5), BODY_SLOTS); i++) {
		vec4 c = rj_centre(i);
		if (!rj_sound(truth.body[6 * i + 5].x)) continue;
		largest = max(largest, min(truth.body[6 * i + 5].x, rim));
		float round_ = length(c.yw);
		if (abs(c.w) < rj_reach(i) + 2.0 * far * round_ / rj_sin) mask |= 1u << uint(i);
	}
	if (mask == 0u) return true;
	float hs = sin(0.5 * (th0 + (clamp(al, start, edge) - start) / bend));
	float r = al > edge ? al - edge + rim : rho + 2.0 * bend * hs * hs, b = r * q, spread = 0.0, rate = 1.0;
	float step_ = RJ_STEP * min(rho, bend);
	int where = al > edge ? 2 : (al >= start && (al > start || u > 0.0) ? 1 : 0);
	RjState x = RjState(al - start, u, 0.0, spread, rate);
	vec2 h = vec2(1.0, 0.0);
	float l = e.x;
	vec3 p0, T0, across0;
	if (where == 1) rj_place(x, h, side, b, p0, T0, across0);
	for (int piece = 0; piece < RJ_PIECES; piece++) {
		rj_pieces = piece;
		if (!rj_sound(abs(x.a) + abs(x.u) + abs(x.turn) + abs(spread) + abs(rate) + abs(r) + abs(b) + abs(u) + abs(l) + abs(h.x) + abs(h.y)) || rj_work > RJ_WORK) return false;
		if (far <= 0.0 && least * spread > largest) return false;
		if (where == 2) {
			// out in a flat universe
			bool in_ = u < 0.0 && b < rim;
			float s = in_ ? -r * u - sqrt((rim - b) * (rim + b)) : 1e5;
			vec2 at = r * h, T = u * h + b / r * vec2(-h.y, h.x);
			rj_straight(mask, vec3(at, side * flat_), vec3(T, 0.0), s, spread, rate);
			if (!in_) return true;
			h = normalize(at + s * T);
			spread += s * rate;
			u = -sqrt((rim - b) * (rim + b)) / rim;
			x = RjState(edge - start, u, 0.0, spread, rate);
			where = 1;
			rj_place(x, h, side, b, p0, T0, across0);
		} else if (where == 0) {
			// (a pixel there is more than half the way round)
			float ul = side * u, s = (sign(ul) * start - l) / ul, qr = b / rho;
			if (abs(ul) < 1e-6 || far * (spread + s * rate) > RJ_PI * rho) {
				rj_round(mask, h, l, ul, qr, min(s, RJ_PI * rho / (far * max(rate, 1e-3))), spread, rate);
				return false;
			}
			rj_round(mask, h, l, ul, qr, s, spread, rate);
			h = rj_turned(h, qr * s / rho);
			spread += s * rate;
			side = sign(ul);
			u = abs(ul);
			x = RjState(0.0, u, 0.0, spread, rate);
			where = 1;
			rj_place(x, h, side, b, p0, T0, across0);
		} else {
			RjState y = rj_step(x, b, step_);
			float s = step_;
			bool out_ = y.a > edge - start, in_ = y.a < 0.0;
			if (out_ || in_) {
				float to = out_ ? edge - start : 0.0;
				for (int k = 0; k < 8 && abs(y.a - to) > 3e-7; k++) {
					s = clamp(s + (to - y.a) / (abs(y.u) > 1e-6 ? y.u : (out_ ? 1e-6 : -1e-6)), 0.0, step_);
					y = rj_step(x, b, s);
				}
			}
			vec3 p1, T1, across1;
			rj_place(y, h, side, b, p1, T1, across1);
			rj_bent(mask, p0, T0, p1, T1, across0, s, 0.5 * (x.spread + y.spread));
			x = y;
			p0 = p1;
			T0 = T1;
			across0 = across1;
			spread = x.spread;
			rate = x.rate;
			if (far * spread > RJ_PI * rho) return false;
			if (out_) {
				h = rj_turned(h, x.turn);
				r = rim;
				u = max(x.u, 0.0);      // (not by b: a ray that just touches the edge has nothing left of it there)
				where = 2;
			} else if (in_) {
				h = rj_turned(h, x.turn);
				if (start > 0.0) {
					u = min(x.u, 0.0);
					l = side * start;
					where = 0;
				} else {
					// over the throat's middle to the other fillet, over its crease if it has one
					u = -x.u;
					side = -side;
					rate += spread * 2.0 * sin(th0) / ((rho + 2.0 * bend * sin(0.5 * th0) * sin(0.5 * th0)) * max(abs(u), 1e-4));
					x = RjState(0.0, u, 0.0, spread, rate);
					rj_place(x, h, side, b, p0, T0, across0);
				}
			}
		}
	}
	return false;
}
