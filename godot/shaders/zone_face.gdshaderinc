// The places of the picture of a body in the curved zone that ZONE_WALLS (zone_passes.gdshaderinc) sees to without cells: the middles of its faces, and a near cube's edges. What their vertices and their pixels are worked out by
// (zone_middles.gdshaderinc). Apart from Godot's own names, so that ref/test_bodies.py asks the very same of the rays. Behind zone_cell.gdshaderinc. docs/geometry.md, «Середины»
// A record: the stretch and its turn as a cell has them (zone_cell_stretch); where round the eye's direction it begins, in places from WALLS_FROM on; the axis across its face, 4 more if that is on the axis' upper side, and 8
// times the parts that a place is drawn in; and the frame's stamp

// A corner's ray: how far off the eye's direction, chi, the sine and cosine of that and of how far round. A place's edges round are straight, so the outer one goes past its ring (zone_corner); and each a hair past its end, as the
// cells next to it do. of: the stretch's row 3
float zone_face_corner(int j, vec4 record, vec4 of, float past, out vec2 sc, out vec2 at) {
	float per_part = PER_WALL / floor(record.z / 8.0), chi = of.x + (j > 1 ? of.y : -of.y);
	sc = geo_sincos(chi);
	float outer = 0.125 * per_part * per_part * sc.x * sc.y;
	chi = clamp(chi + (j > 1 ? max(outer, 0.0) + past : min(outer, 0.0) - past), 0.0, GEO_PI);
	sc = geo_sincos(chi);
	// (straight back float32's pi has a sine a little under nought: all places that meet there went past each other by that)
	sc.x = max(sc.x, 0.0);
	float beside = min(past / max(sc.x, 1e-9), 0.1);
	at = geo_sincos(PER_WALL * record.y + per_part * float(j & 1) + ((j & 1) == 0 ? -beside : beside));
	return chi;
}
// The corner's way next to the body, as zone_pixel has a pixel's: by the powers of t from the body's centre, by its axes; and how many metres on it is, and that by t
struct ZoneFaceWay { vec4 a0, a1, a2, a3; vec2 metres; };
// The stretch's rows of ways_img and halves_img: between so many vertices none is told twice
struct ZoneFaceRows { vec4 w0, w1, w2, w3, w5, w6, h0, h1, h2, h3, h4, h5; };
ZoneFaceWay zone_face_way(vec4 record, ZoneFaceRows r, float chi, vec3 round_, mat4 axes, vec3 en, vec3 t, float side) {
	float other = (int(r.w3.z) & 32) != 0 ? -1.0 : 1.0, x = (chi - r.w3.x) / r.w3.y;
	vec4 w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w), en4 = vec4(en, 0.0) * axes, t4 = vec4(other * round_, 0.0) * axes, spin = zone_cell_spin(record, r.w3, r.w5);
	vec4 q = r.w0 + x * (r.w1 + x * r.w2), b1 = r.w6 + x * (r.h0 + x * r.h1), b2 = r.h2 + x * r.h3;
	float turn = spin.x < -1.0 ? -8192.0 - spin.x : 0.0, winds = spin.y + x * (spin.z + x * spin.w);
	return ZoneFaceWay((q.x * en4 + q.y * t4) + (side * t4 - vec4(side * t, 0.0) * axes) + (q.z + turn * winds) * w, b1.x * en4 + b1.y * t4 + b1.z * w, b2.x * en4 + b2.y * t4 + b2.z * w, r.h4.w * en4 + r.h5.w * t4 + r.h2.w * w,
			vec2(q.w + turn * sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds), b1.w));
}
// Whether the eye is in the body. eye: from its centre by its axes
bool zone_face_inside(vec4 eye, float size, bool cube) { return cube ? all(lessThan(abs(eye), vec4(size))) : dot(eye, eye) < size * size; }
// Where the corner of a middle comes in: through the face that it is known by, or into the ball (inside: where it comes out)
float zone_face_through(vec4 record, ZoneFaceWay a, float size, bool cube, bool inside) {
	float s;
	if (cube) {
		int axis = int(record.z) & 3;
		vec4 c = ((int(record.z) & 4) != 0 ? 1.0 : -1.0) * vec4(a.a0[axis], a.a1[axis], a.a2[axis], a.a3[axis]);
		c.x -= size;
		s = -2.0 * c.x / (c.y + (c.y < 0.0 ? -1.0 : 1.0) * sqrt(max(c.y * c.y - 4.0 * c.x * c.z, 0.0)));
		for (int m = 0; m < 2; m++) s -= (c.x + s * (c.y + s * (c.z + s * c.w))) / (c.y + s * (2.0 * c.z + 3.0 * s * c.w));
		return s;
	}
	s = clamp(-dot(a.a0, a.a1) / dot(a.a1, a.a1), -1.5, 1.5);
	vec4 P = a.a0 + s * (a.a1 + s * a.a2), D = a.a1 + 2.0 * s * a.a2;
	float per = 1.0 / dot(D, D), B = dot(P, D) * per;
	s += -B + (inside ? 1.0 : -1.0) * sqrt(max(B * B - (dot(P, P) - size * size) * per, 0.0));
	for (int m = 0; m < 2; m++) {
		P = a.a0 + s * (a.a1 + s * (a.a2 + s * a.a3));
		s -= 0.5 * (dot(P, P) - size * size) / dot(P, a.a1 + s * (2.0 * a.a2 + 3.0 * s * a.a3));
	}
	return s;
}
// A pixel of a place with an edge of a near cube: where its ray comes in, by t, and through the face across which axis; false: it goes by. a: of the ray, by the powers of t. (The third is next to a straight line, and is left to
// one step from there.) eye: where that is, from the cube's centre by its axes;
// in the cube it is where the ray comes out
bool zone_face_meets(vec3 a0, vec3 a1, vec3 a2, vec3 a3, vec2 metres, vec4 eye, float size, out float s, out int axis) {
	float from = max(-1.1, -metres.x / metres.y);
	bool first = from > -1.1;
	#define AT(s) (a0 + (s) * (a1 + (s) * (a2 + (s) * a3)))
	#define GOES(s) (a1 + (s) * (2.0 * a2 + (s) * 3.0 * a3))
	// (from the beginning on, by less than the third power. But where it is there by all of that: it is some hundredths of a millimetre, and a ray that is so much over a side's plane was taken for one that had come under it before)
	// The third power is as a line can be it all along the part. But on a part that is told from the eye on, from = 0, an eye a hair under a side has to have how its ray goes there, or one that came out for a hand's breadth and a tenth of a
	// millimetre had not: there it is a share of the second's, right where it begins and where that share is: half way on, and then asked once more, where by that the ray came. (By half way on alone a face seen from a millimetre over its plane had no
	// such place at all past there: a hole some pixels wide)
	bool at_eye = from == 0.0;
	vec3 b0 = AT(from), b1 = a1 + (at_eye ? 0.0 : 0.75) * a3 + 2.0 * from * a2, b2 = a2 + (at_eye ? 0.5 : 0.0) * a3;
	if (zone_face_inside(eye, size, true)) {
		// From an eye in the cube that is the first plane its ray comes through. (It may be out of it before this part of the way begins, and goes out there: then it does so right as that begins. The part before
		// shows where it is, and that is nearer. So no ray is lost between two parts that each have it a hair on the other's side, whatever that hair is: zone_face_here. But if it goes in there, it is how a piece goes back from where it begins, past the
		// eye half a millimetre out of the cube that the eye is in, and the way was on another)
		// (in it, by however little: from over a plane one that goes in would be taken for one that comes out)
		vec3 to3 = min(geo_leaves(min(b0 - size, -1e-6 * size), b1, b2), geo_leaves(min(-b0 - size, -1e-6 * size), -b1, -b2));
		if (at_eye) {
			b2 = a2 + clamp(to3, 0.0, 1.1) * a3;
			vec3 again = min(geo_leaves(min(b0 - size, -1e-6 * size), b1, b2), geo_leaves(min(-b0 - size, -1e-6 * size), -b1, -b2));
			to3 = mix(again, to3, greaterThan(again, vec3(2.2)));
		}
		// (each by all of its powers before the first of them is taken: a ray that goes along one side and out by the next next to their edge comes to both at once, and by the third power alone the one is centimetres sooner)
		vec3 s3 = from + to3;
		for (int m = 0; m < 3; m++) {
			vec3 at = AT(s3);
			s3 = mix(s3, max(s3 - (at - mix(vec3(size), vec3(-size), lessThan(at, vec3(0.0)))) / GOES(s3), vec3(from)), lessThan(s3, vec3(2.2)));
		}
		// (and where it goes into the cube, or is a hundredth of a millimetre under the side yet, it does not leave it: a hair under a side and along it the second power had it come out far on, with the third it never does, and the steps went back
		// to the eye or to where it comes nearest)
		vec3 there = AT(s3);
		s3 = mix(s3, vec3(GEO_NEVER), lessThan(min(there * GOES(s3), abs(there) - size + 1e-5), vec3(0.0)));
		axis = s3.x <= min(s3.y, s3.z) ? 0 : (s3.y <= s3.z ? 1 : 2);
		s = s3[axis];
		// (past what is known of the way by as much again it is a later part's, and what these numbers go to there is no place)
		return s <= 1.1;
	}
	// Else the last of the near faces' planes, if it is within the cube there
	vec3 near = mix(vec3(1.0), vec3(-1.0), lessThan(eye.xyz, vec3(0.0))), to3 = geo_comes(near * b0 - size, near * b1, near * b2);
	if (at_eye) {
		vec3 again = geo_comes(near * b0 - size, near * b1, near * (a2 + clamp(to3, 0.0, 1.1) * a3));
		to3 = mix(again, to3, greaterThan(again, vec3(2.2)));
	}
	// (each by all of its powers once. But not where it is under a plane to begin with: that -1 is no place on the way, and off one it was a plane that it came to later than to the last)
	// Under all of them, and not out by the far sides, it is in the cube as this part of the way begins: then as if it came in right there, by the plane that it is the least under. The part before shows where it did, and that is nearer. So neither is a ray lost that comes in where two
	// parts meet, by each of them a hair on the other's side: one along a face a twentieth of a millimetre over it was
	if (max(to3.x, max(to3.y, to3.z)) < -0.5) {
		vec3 under = near * b0;
		axis = under.x >= max(under.y, under.z) ? 0 : (under.y >= under.z ? 1 : 2);
		s = from;
		return max(abs(b0.x), max(abs(b0.y), abs(b0.z))) <= size;
	}
	for (int m = 0; m < (at_eye ? 3 : 1); m++) {
		vec3 then = clamp(from + to3, -1.1, 1.1);
		to3 = mix(to3, max(then - from - (near * AT(then) - size) / min(near * GOES(then), vec3(-1e-9)), first ? vec3(0.0) : vec3(-GEO_NEVER)), bvec3(vec3(equal(then, from + to3)) * vec3(greaterThan(to3, vec3(-0.5)))));
	}
	// (and one that is over its plane there still does not come to it: zone_face_meets' way out has the same)
	if (at_eye) to3 = mix(to3, vec3(GEO_NEVER), bvec3(vec3(greaterThan(near * AT(from + to3), vec3(size + 1e-5))) * vec3(greaterThan(to3, vec3(-0.5)))));
	axis = to3.x >= max(to3.y, to3.z) ? 0 : (to3.y >= to3.z ? 1 : 2);
	s = from + to3[axis];
	for (int i = 0; i < 2; i++) {
		vec3 on = AT(s);
		on[axis] = 0.0;
		if (max(abs(on.x), max(abs(on.y), abs(on.z))) <= size) break;
		// (From a little under a plane it may have gone out through that before, and comes back to it, as it bends: the eye sees that face too. From here on: by what it was where it began, one that is over the plane by a thousandth of a
		// millimetre here had never gone out, for less than what the third power adds, and it was none of the cube's)
		to3 = mix(vec3(-1.0), geo_comes(near * on - size, near * GOES(s), near * (a2 + 3.0 * s * a3)), lessThan(vec3(size), near * on));
		axis = to3.x >= max(to3.y, to3.z) ? 0 : (to3.y >= to3.z ? 1 : 2);
		if (i > 0 || to3[axis] < 0.0) return false;
		s += to3[axis];
		// (and there by the third power too: without it that was centimetres farther on, on the next part of the way, for which the ray had come before it began)
		for (int m = 0; m < 2; m++) s -= (near[axis] * AT(s)[axis] - size) / min(near[axis] * GOES(s)[axis], -1e-9);
	}
	return s >= from && s <= 1.1;
}
// The same of a near ball's: where its ray comes into it, or out of it from within. a: all four numbers of each
bool zone_face_meets_ball(vec4 a0, vec4 a1, vec4 a2, vec4 a3, vec2 metres, vec4 eye, float size, out float s) {
	bool inside = zone_face_inside(eye, size, false);
	float from = max(-1.1, -metres.x / metres.y);
	bool first = from > -1.1;
	// (from within it may be out of it before this part of the way begins: the part before shows that)
	vec4 P = a0 + from * (a1 + from * (a2 + from * a3)), D;
	if (inside && from != 0.0 && dot(P, P) > size * size && dot(P, a1 + 2.0 * from * a2) > 0.0) {
		s = from;
		return true;
	}
	// (next to the centre: there it is seen whether it comes in at all)
	s = clamp(-dot(a0, a1) / dot(a1, a1), from, 1.1);
	for (int m = 0; m < 2; m++) {
		P = a0 + s * (a1 + s * (a2 + s * a3));
		D = a1 + s * (2.0 * a2 + 3.0 * s * a3);
		s = clamp(s - dot(P, D) / max(dot(D, D) + 2.0 * dot(P, a2 + 3.0 * s * a3), 1e-9), from, 1.1);
	}
	P = a0 + s * (a1 + s * (a2 + s * a3));
	D = a1 + s * (2.0 * a2 + 3.0 * s * a3);
	if (first && s == from) P = eye;
	float deep = (size - length(P)) * (size + length(P));
	if (deep < 0.0) return false;
	// (by its line there: that place may be on another part of the way, and this one's end the nearest of it)
	float per = 1.0 / dot(D, D), on = dot(P, D) * per;
	s += (inside ? 1.0 : -1.0) * sqrt(on * on + deep * per) - on;
	// (zone_face_meets')
	if (abs(s) > 2.2) return false;
	for (int m = 0; m < 3; m++) {
		P = a0 + s * (a1 + s * (a2 + s * a3));
		D = a1 + s * (2.0 * a2 + 3.0 * s * a3);
		float goes = 2.0 * dot(P, D);
		s -= (dot(P, P) - size * size) / ((goes < 0.0 ? -1.0 : 1.0) * max(abs(goes), 0.05 * size * length(D)));
	}
	if (first) s = max(s, from);
	return s >= from && s <= 1.1;
}
// Where the way has more than one piece that is for the one that the place is on, by the rule of the cells (zone_here): a piece shows a place up to a hair past its end, and a body that the ray has come into before it
// begins from there on. s: where the ray comes in, by t, and then where it is shown; false: this piece does not. C: the body's centre, piece: zone_here's, wide: how far apart two pixels' rays are there
bool zone_face_here(inout float s, vec4 a0, vec4 a1, vec4 a2, vec4 a3, mat4 axes, vec4 C, vec3 piece, float wide, float size, bool cube, bool inside) {
	vec4 p = a0 + s * (a1 + s * (a2 + s * a3)), w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w);
	float later = zone_here(p, a1 + s * (2.0 * a2 + 3.0 * s * a3), vec4(C.xyz, 0.0) * axes, C.w, w, piece, wide);
	if (later == 0.0) return true;
	if (later < 0.0) return false;
	s += later;
	p = a0 + s * (a1 + s * (a2 + s * a3));
	return s <= 1.1 && (inside || (cube ? all(lessThanEqual(abs(p), vec4(size))) : dot(p, p) <= size * size));
}
// The light where a ray going along d enters it at p, n out of its face there: n . sun, n . up and n . toward the eye, by what of each is along the space (zone_colour). All by its axes, C its centre. l: for the light there is
vec3 zone_face_lit(vec4 n, vec4 p, vec4 d, mat4 axes, vec4 C, out float l) {
	vec4 w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w), up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z), N = zone_normal(p, vec4(C.xyz, 0.0) * axes, C.w, w);
	l = zone_l(C.w + dot(p, w));
	vec4 sun = look_sun4(l) * axes;
	sun *= inversesqrt(max(dot(sun, sun), 1e-6));
	float n_off = dot(n, N), sun_off = dot(sun, N), up_off = dot(up, N);
	// (cosines, all three: of a number that a GPU got wrong they were past one, and the colour below nought, black: godot/tests/zone_black_test.gd)
	return clamp(inversesqrt(max(1.0 - n_off * n_off, 1e-6)) * vec3(inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n, sun) - n_off * sun_off), inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n, up) - n_off * up_off),
			-inversesqrt(dot(d, d)) * dot(n, d)), -1.0, 1.0);
}
// How much of its light a cube's dark edges leave at a place of a face, on, by the half cube; dx, dy: how that goes from pixel to pixel. Mixed over a pixel, as wide across either pair of edges as it is on the face. (1.27: a
// square's width, the mean of all ways across it, to the circle's)
float zone_face_dark(vec2 on, vec2 dx, vec2 dy) {
	vec2 edge = clamp((0.96 - abs(on)) / max(1.27 * sqrt(dx * dx + dy * dy), vec2(1e-5)) + 0.5, 0.0, 1.0);
	return mix(0.45, 1.0, min(edge.x, edge.y));
}
// The two of three numbers that are along the face across that axis
vec2 zone_face_along(vec3 p, int axis) { return axis == 0 ? p.yz : (axis == 1 ? p.xz : p.xy); }
// and how the place goes on it if the way goes by g there, and the ray along d
vec2 zone_face_goes(vec3 g, vec3 d, int axis) { return zone_face_along(g - g[axis] / d[axis] * d, axis); }
