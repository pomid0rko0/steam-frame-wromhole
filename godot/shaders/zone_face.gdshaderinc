// The places of the picture of a body in the curved zone that ZONE_WALLS (zone_passes.gdshaderinc) sees to without cells: the middles of its faces, and a near cube's edges. What their vertices and their pixels are worked out by
// (zone_middles.gdshaderinc). Apart from Godot's own names, so that ref/test_bodies.py asks the very same of the rays. Behind zone_cell.gdshaderinc. docs/geometry.md, «Середины»
// A record: the stretch and its turn as a cell has them (zone_cell_stretch); where round the eye's direction it begins, in places from WALLS_FROM on; the axis across its face, 4 more if that is on the axis' upper side, and 8
// times the parts that a place is drawn in; and the frame's stamp

// A corner's ray: how far off the eye's direction, chi, and the sine and cosine of how far round. A place's edges round are straight, so the outer one goes past its ring (zone_corner); and each a hair past its end, as the
// cells next to it do. of: the stretch's row 3
float zone_face_corner(int j, vec4 record, vec4 of, float past, out vec2 at) {
	float per_part = PER_WALL / floor(record.z / 8.0), chi = of.x + (j > 1 ? of.y : -of.y);
	vec2 sc = geo_sincos(chi);
	float outer = 0.125 * per_part * per_part * sc.x * sc.y;
	chi = clamp(chi + (j > 1 ? max(outer, 0.0) + past : min(outer, 0.0) - past), 0.0, GEO_PI);
	float beside = min(past / max(abs(geo_sincos(chi).x), 1e-9), 0.1);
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
// A pixel of a near cube's edges: where its ray comes in, by t, and through the face across which axis; false: it goes by. a: of the ray, the third power taken with the first (ZONE_WAYS). near: on which side of the cube the eye is, by
// its axes; nought: in it, and then it is where the ray comes out
bool zone_face_meets(vec3 a0, vec3 a1, vec3 a2, vec2 metres, vec3 near, float size, out float s, out int axis) {
	bool inside = near.x == 0.0;
	float from = max(-1.1, -metres.x / metres.y);
	a0 += from * (a1 + from * a2);
	a1 += 2.0 * from * a2;
	if (inside) {
		// From an eye in the cube that is the first plane its ray comes through
		vec3 to3 = min(geo_leaves(a0 - size, a1, a2), geo_leaves(-a0 - size, -a1, -a2));
		axis = to3.x <= min(to3.y, to3.z) ? 0 : (to3.y <= to3.z ? 1 : 2);
		s = min(to3.x, min(to3.y, to3.z));
	} else {
		// Else the last of the near faces' planes, if it is within the cube there
		vec3 again, to3 = geo_comes(near * a0 - size, near * a1, near * a2, again);
		axis = to3.x >= max(to3.y, to3.z) ? 0 : (to3.y >= to3.z ? 1 : 2);
		s = max(to3.x, max(to3.y, to3.z));
		for (int i = 0; i < 2; i++) {
			vec3 on = a0 + s * (a1 + s * a2), past = mix(abs(on), vec3(0.0), equal(ivec3(0, 1, 2), ivec3(axis)));
			if (max(past.x, max(past.y, past.z)) <= size) break;
			// (From a little under a plane it may have gone out through that before, and comes back to it, as it bends: the eye sees that face too)
			to3 = mix(vec3(-1.0), again, lessThan(vec3(size), near * mix(on, vec3(0.0), equal(ivec3(0, 1, 2), ivec3(axis)))));
			if (i > 0 || max(to3.x, max(to3.y, to3.z)) < s) return false;
			axis = to3.x >= max(to3.y, to3.z) ? 0 : (to3.y >= to3.z ? 1 : 2);
			s = to3[axis];
		}
	}
	bool there = s >= 0.0 && from + s <= 1.1;
	s += from;
	return there;
}
// The light where a ray going along d enters it at p, n out of its face there: n . sun, n . up and n . toward the eye, by what of each is along the space (zone_colour). All by its axes, C its centre. l: for the light there is
vec3 zone_face_lit(vec4 n, vec4 p, vec4 d, mat4 axes, vec4 C, out float l) {
	vec4 w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w), up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z), N = zone_normal(p, vec4(C.xyz, 0.0) * axes, C.w, w);
	l = zone_l(C.w + dot(p, w));
	vec4 sun = look_sun4(l) * axes;
	sun *= inversesqrt(max(dot(sun, sun), 1e-6));
	float n_off = dot(n, N), sun_off = dot(sun, N), up_off = dot(up, N);
	return inversesqrt(max(1.0 - n_off * n_off, 1e-6)) * vec3(inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n, sun) - n_off * sun_off), inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n, up) - n_off * up_off),
			-inversesqrt(dot(d, d)) * dot(n, d));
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
