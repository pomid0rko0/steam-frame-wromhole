// The middles of the bodies in the curved zone: places of the picture every ray of which comes into a body by one face, far from its edges, over the floor and before all else (ZONE_WALLS, zone_passes.gdshaderinc).
// There only the light and the depth go from pixel to pixel, and little: so the four corners' rays are worked out, each where it enters, by one equation as its face is known, and the pixels are between them as a mesh's are.
// All the rest of a body, its edges and outline, each pixel looks for itself (zone_bodies.gdshaderinc). docs/geometry.md, «Середины»
#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#include "res://shaders/zone_cell.gdshaderinc"
uniform sampler2D zone_middles : filter_nearest, repeat_disable;
uniform sampler2D zone_ways : filter_nearest, repeat_disable;
uniform sampler2D zone_halves : filter_nearest, repeat_disable;
#ifdef LINES
#define BEHIND_BY_ITSELF
#include "res://shaders/behind.gdshaderinc"
#ifndef ZONE_CUBE_EDGES
varying float v_way;
#endif
#else
uniform sampler2D fov_warp : filter_nearest, repeat_disable;
#endif
uniform vec4 zone_body[ZONE_BODY * BODY_SLOTS];
#ifdef ZONE_CUBE_EDGES
// The place's rays next to the cube, by its axes and the powers of t, as the corners' are (zone_passes.gdshaderinc's Edge); and the metres on
varying vec4 v_a0;
varying vec4 v_a1;
varying vec4 v_a2;
varying vec2 v_metres;
varying flat vec3 v_near;   // on which side of it the eye is; nought if it is in it
varying flat int v_row;     // whose row in zone_body, and how many pieces of the way on (zone_bodies.gdshaderinc)
varying flat float v_piece;
#elif defined(ZONE_CUBE_MIDDLES)
varying vec3 v_lit;         // look_lit's n . sun, n . up, n . toward the eye
varying vec3 v_low;         // and the sky's light on it from below and from above
varying vec3 v_high;
varying flat vec3 v_own;
varying vec2 v_on;          // where on the face, -1..1 of half the cube
#else
varying vec4 v_p;
varying vec4 v_d;
varying flat vec4 v_own;    // and its radius
varying flat vec4 v_c;      // the centre, and how high up w it is
varying flat float v_w;
#endif

void vertex() {
	int k = int(VERTEX.y + 0.5) + ZONE_QUADS * INSTANCE_ID, v = int(VIEW_INDEX), j = int(VERTEX.x + 0.5);
#ifdef ZONE_CUBE_EDGES
	const int first = 2 * MIDDLE_ROOM / CELL_ROW;
#elif defined(ZONE_CUBE_MIDDLES)
	const int first = MIDDLE_ROOM / CELL_ROW;
#else
	const int first = 0;
#endif
	vec4 middle = texelFetch(zone_middles, ivec2(k % CELL_ROW, k / CELL_ROW + first), 0);
	int n = zone_cell_stretch(middle);
	ivec2 row = ivec2(ZONE_WAY * (n % ZONE_ROW), n / ZONE_ROW), half_row = ivec2(ZONE_WAY_HALF * (n % ZONE_ROW), n / ZONE_ROW);
	POSITION = vec4(2.0, 2.0, 0.0, 1.0);
	if (middle.w == texelFetch(fov_warp, ivec2(2, v), 0).z) {
		vec4 of = texelFetch(zone_ways, row + ivec2(3, 0), 0);
		int which = int(of.z);
		if ((which >> 4 & 1) == v) {
			int i = ZONE_BODY * (which & 15);
			float el;
			vec3 en;
			vec4 ex, ey, ez;
			geo_eye(v, el, en, ex, ey, ez);
			vec4 C = zone_body[i];
			vec3 off = C.xyz - dot(C.xyz, en) * en;
			float side = length(off);
			vec3 t = side > 1e-6 ? off / side : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
			// the corner's ray: a place's edges round are straight, so the outer one goes past its ring (zone_corner); and each a hair past its end, as the cells next to it do
			float past = zone_past(2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x)), chi = of.x + (j > 1 ? of.y : -of.y);
			vec2 sc = geo_sincos(chi);
			float parts = floor(middle.z / 8.0), per_part = PER_WALL / parts, outer = 0.125 * per_part * per_part * sc.x * sc.y;
			chi = clamp(chi + (j > 1 ? max(outer, 0.0) + past : min(outer, 0.0) - past), 0.0, GEO_PI);
			sc = geo_sincos(chi);
			float beside = min(past / max(abs(sc.x), 1e-9), 0.1);
			vec2 at = geo_sincos(PER_WALL * middle.y + per_part * float(j & 1) + ((j & 1) == 0 ? -beside : beside));
			vec3 f1 = WALLS_FROM(en), round_ = at.y * f1 + at.x * cross(en, f1);
			vec4 to = vec4((el < 0.0 ? -1.0 : 1.0) * sc.y, sc.x * round_);
			// its way next to the body, as zone_pixel has it
			float size = abs(zone_body[i + 1].x), other = (which & 32) != 0 ? -1.0 : 1.0, x = (chi - of.x) / of.y;
#ifdef ZONE_CUBE_MIDDLES
			mat4 axes = mat4(zone_body[i + 2], zone_body[i + 3], zone_body[i + 4], zone_body[i + 5]);
#else
			mat4 axes = mat4(1.0);
#endif
			vec4 w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w), en4 = vec4(en, 0.0) * axes, t4 = vec4(other * round_, 0.0) * axes, spin = zone_cell_spin(middle, of, texelFetch(zone_ways, row + ivec2(5, 0), 0));
			vec4 q = texelFetch(zone_ways, row, 0) + x * (texelFetch(zone_ways, row + ivec2(1, 0), 0) + x * texelFetch(zone_ways, row + ivec2(2, 0), 0));
			vec4 b1 = texelFetch(zone_ways, row + ivec2(6, 0), 0) + x * (texelFetch(zone_halves, half_row, 0) + x * texelFetch(zone_halves, half_row + ivec2(1, 0), 0)), h4 = texelFetch(zone_halves, half_row + ivec2(3, 0), 0);
			vec4 h3 = texelFetch(zone_halves, half_row + ivec2(2, 0), 0), b2 = h3 + x * h4, h5 = texelFetch(zone_halves, half_row + ivec2(4, 0), 0), h6 = texelFetch(zone_halves, half_row + ivec2(5, 0), 0);
			float turn = spin.x < -1.0 ? -8192.0 - spin.x : 0.0, winds = spin.y + x * (spin.z + x * spin.w);
			vec4 a0 = (q.x * en4 + q.y * t4) + (side * t4 - vec4(side * t, 0.0) * axes) + (q.z + turn * winds) * w, a1 = b1.x * en4 + b1.y * t4 + b1.z * w, a2 = b2.x * en4 + b2.y * t4 + b2.z * w, a3 = h5.w * en4 + h6.w * t4 + h3.w * w;
#ifdef ZONE_CUBE_EDGES
			// (the third power next to a straight line of its own: zone_meets)
			v_a0 = a0;
			v_a1 = a1 + 0.75 * a3;
			v_a2 = a2;
			v_metres = vec2(q.w + turn * sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds), b1.w);
			vec4 eye = (vec4(geo_eye_r(v).x * en, geo_eye_w(el, geo_eye_r(v).y)) - C) * axes;
			v_near = all(lessThan(abs(eye), vec4(1.001 * size))) ? vec3(0.0) : mix(vec3(1.0), vec3(-1.0), lessThan(eye.xyz, vec3(0.0)));
			v_row = i;
			v_piece = texelFetch(zone_ways, row + ivec2(4, 0), 0).w;
			POSITION = PROJECTION_MATRIX * vec4(length(eye) * vec3(dot(to, ex), dot(to, ey), dot(to, ez)) + EYE_OFFSET, 1.0);
			POSITION.z = min(POSITION.z, POSITION.w);
#else
			// where it comes through the face
			float s;
#ifdef ZONE_CUBE_MIDDLES
			int axis = int(middle.z) & 3;
			float up_ = (int(middle.z) & 4) != 0 ? 1.0 : -1.0;
			vec4 c = up_ * vec4(a0[axis], a1[axis], a2[axis], a3[axis]);
			c.x -= size;
			s = -2.0 * c.x / (c.y + (c.y < 0.0 ? -1.0 : 1.0) * sqrt(max(c.y * c.y - 4.0 * c.x * c.z, 0.0)));
			for (int m = 0; m < 2; m++) s -= (c.x + s * (c.y + s * (c.z + s * c.w))) / (c.y + s * (2.0 * c.z + 3.0 * s * c.w));
#else
			s = clamp(-dot(a0, a1) / dot(a1, a1), -1.5, 1.5);
			{
				vec4 P = a0 + s * (a1 + s * a2), D = a1 + 2.0 * s * a2;
				float per = 1.0 / dot(D, D), B = dot(P, D) * per;
				vec4 eye = vec4(geo_eye_r(v).x * en, geo_eye_w(el, geo_eye_r(v).y)) - C;
				s += -B + (dot(eye, eye) < size * size ? 1.0 : -1.0) * sqrt(max(B * B - (dot(P, P) - size * size) * per, 0.0));
			}
			for (int m = 0; m < 2; m++) {
				vec4 P = a0 + s * (a1 + s * (a2 + s * a3));
				s -= 0.5 * (dot(P, P) - size * size) / dot(P, a1 + s * (2.0 * a2 + 3.0 * s * a3));
			}
#endif
			vec4 p = a0 + s * (a1 + s * (a2 + s * a3)), d = a1 + s * (2.0 * a2 + 3.0 * s * a3);
			float way = q.w + turn * sqrt(39.4784176 * g_prof.x * g_prof.x + winds * winds) + s * b1.w;
#ifdef LINES
			v_way = way;
#endif
			POSITION = PROJECTION_MATRIX * vec4(way * vec3(dot(to, ex), dot(to, ey), dot(to, ez)) + EYE_OFFSET, 1.0);
			// (by the pieces of the way, as the cells; and nothing of the camera's near plane, as they have it: zone_bodies.gdshaderinc)
			POSITION.z = min(POSITION.z, POSITION.w) - POSITION.w * texelFetch(zone_ways, row + ivec2(4, 0), 0).w * (1.5 / 16777216.0);
#ifdef ZONE_CUBE_MIDDLES
			vec4 n4 = vec4(0.0), N = zone_normal(p, vec4(C.xyz, 0.0) * axes, C.w, w), up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z);
			n4[axis] = up_;
			float l = zone_l(C.w + dot(p, w)), n_off = dot(n4, N), per_ = inversesqrt(max(1.0 - n_off * n_off, 1e-6));
			vec4 sun = look_sun4(l) * axes;
			sun *= inversesqrt(max(dot(sun, sun), 1e-6));
			float sun_off = dot(sun, N), up_off = dot(up, N);
			v_lit = per_ * vec3(inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n4, sun) - n_off * sun_off), inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n4, up) - n_off * up_off), -inversesqrt(dot(d, d)) * dot(n4, d));
			v_own = zone_body[i + 1].yzw;
			v_on = (axis == 0 ? p.yz : axis == 1 ? p.xz : p.xy) / size;
			vec3 low, high;
			look_ambient(l, low, high);
			v_low = low * zone_body[i + 1].yzw;
			v_high = high * zone_body[i + 1].yzw;
#else
			v_p = p;
			v_d = d;
			v_own = vec4(zone_body[i + 1].yzw, size);
			v_c = vec4(C.xyz, 0.0);
			v_w = C.w;
#endif
#endif
		}
	}
}

void fragment() {
	vec3 colour;
#ifdef ZONE_CUBE_EDGES
	float way;
	// From an eye in the cube that is where its ray comes out: the first plane it comes through. Else the last of the near faces' planes that it comes through is where it comes in, if it is within the cube there
	bool inside = v_near.x == 0.0;
	float size = abs(zone_body[v_row + 1].x), from = max(-1.1, -v_metres.x / v_metres.y), s;
	vec3 a0 = v_a0.xyz + from * (v_a1.xyz + from * v_a2.xyz), a1 = v_a1.xyz + 2.0 * from * v_a2.xyz, near = inside ? vec3(1.0) : v_near;
	vec3 to3 = geo_leaves(near * a0 - size, near * a1, near * v_a2.xyz);
	int axis;
	if (inside) {
		to3 = min(to3, geo_leaves(-a0 - size, -a1, -v_a2.xyz));
		axis = to3.x <= min(to3.y, to3.z) ? 0 : (to3.y <= to3.z ? 1 : 2);
		s = from + min(to3.x, min(to3.y, to3.z));
	} else {
		// (a plane that it is under from the beginning it has come through)
		to3 = mix(to3, vec3(-1.0), lessThan(near * a0, vec3(size)));
		axis = to3.x >= max(to3.y, to3.z) ? 0 : (to3.y >= to3.z ? 1 : 2);
		s = from + max(to3.x, max(to3.y, to3.z));
	}
	vec4 p = v_a0 + s * (v_a1 + s * v_a2), d = v_a1 + 2.0 * s * v_a2;
	vec2 on = axis == 0 ? p.yz : axis == 1 ? p.xz : p.xy;
	if (s < from || s > 1.1 || !inside && max(abs(on.x), abs(on.y)) > size) discard;
	// its dark edges, as above, by how the place goes on the face from pixel to pixel
	vec3 gx = dFdx(v_a0.xyz) + s * (dFdx(v_a1.xyz) + s * dFdx(v_a2.xyz)), gy = dFdy(v_a0.xyz) + s * (dFdy(v_a1.xyz) + s * dFdy(v_a2.xyz)), back = d.xyz / d[axis];
	gx -= gx[axis] * back;
	gy -= gy[axis] * back;
	vec2 dx = axis == 0 ? gx.yz : axis == 1 ? gx.xz : gx.xy, dy = axis == 0 ? gy.yz : axis == 1 ? gy.xz : gy.xy, edge = clamp((0.96 * size - abs(on)) / max(1.27 * sqrt(dx * dx + dy * dy), vec2(1e-5 * size)) + 0.5, 0.0, 1.0);
	mat4 axes = mat4(zone_body[v_row + 2], zone_body[v_row + 3], zone_body[v_row + 4], zone_body[v_row + 5]);
	vec4 C = zone_body[v_row], w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w), n4 = vec4(0.0), N = zone_normal(p, vec4(C.xyz, 0.0) * axes, C.w, w), up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z);
	n4[axis] = p[axis] < 0.0 ? -1.0 : 1.0;
	float l = zone_l(C.w + dot(p, w)), n_off = dot(n4, N), per_ = inversesqrt(max(1.0 - n_off * n_off, 1e-6));
	vec4 sun = look_sun4(l) * axes;
	sun *= inversesqrt(max(dot(sun, sun), 1e-6));
	float sun_off = dot(sun, N), up_off = dot(up, N);
	way = v_metres.x + s * v_metres.y;
	colour = mix(0.45, 1.0, min(edge.x, edge.y)) * look_body(zone_body[v_row + 1].yzw, per_ * inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n4, sun) - n_off * sun_off), per_ * inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n4, up) - n_off * up_off), -inversesqrt(dot(d, d)) * dot(n4, d), l);
	vec3 ray = normalize(view_rays(PROJECTION_MATRIX) * vec3(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, 1.0));
	DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, ray, way) - v_piece * (1.5 / 16777216.0);
#elif defined(ZONE_CUBE_MIDDLES)
	// (the dark edges as zone_colour has them: mixed over a pixel, as wide across either pair as it is on the face; 1.27: a square's width, the mean of all ways across it, to the circle's)
	vec2 dx = dFdx(v_on), dy = dFdy(v_on), edge = clamp((0.96 - abs(v_on)) / max(1.27 * sqrt(dx * dx + dy * dy), vec2(1e-5)) + 0.5, 0.0, 1.0);
	colour = mix(0.45, 1.0, min(edge.x, edge.y)) * look_lit(v_low, v_high, v_own, v_lit.x, v_lit.y, v_lit.z);
#else
	vec4 w = vec4(0.0, 0.0, 0.0, 1.0), p = v_p * (v_own.w * inversesqrt(dot(v_p, v_p))), N = zone_normal(p, v_c, v_w, w), n = p / v_own.w, up = vec4(0.0, 0.0, 1.0, 0.0);
	float l = zone_l(v_w + p.w), n_off = dot(n, N), per_ = inversesqrt(max(1.0 - n_off * n_off, 1e-6));
	vec4 sun = look_sun4(l);
	float sun_off = dot(sun, N), up_off = dot(up, N);
	colour = look_body(v_own.rgb, per_ * inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n, sun) - n_off * sun_off), per_ * inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n, up) - n_off * up_off), -per_ * inversesqrt(dot(v_d, v_d)) * dot(n, v_d), l);
#endif
#ifdef LINES
	// (nothing else of the floor's texture is before them: ZONE_WALLS)
	mediump vec4 line;
#ifdef ZONE_CUBE_EDGES
	behind(FRAGCOORD.xy, int(VIEW_INDEX), way, line);
#else
	behind(FRAGCOORD.xy, int(VIEW_INDEX), v_way, line);
#endif
	colour = colour * (1.0 - line.a) + line.rgb;
#endif
	ALBEDO = colour;
}
