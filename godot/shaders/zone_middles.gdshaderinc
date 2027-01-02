// The middles of the bodies in the curved zone: places of the picture every ray of which comes into a body by one face, far from its edges, over the floor and before all else (ZONE_WALLS, zone_passes.gdshaderinc).
// There only the light and the depth go from pixel to pixel, and little: so the four corners' rays are worked out, each where it enters, by one equation as its face is known, and the pixels are between them as a mesh's are.
// All the rest of a body, its edges and outline, each pixel looks for itself (zone_bodies.gdshaderinc). docs/geometry.md, «Середины»
#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#include "res://shaders/zone_cell.gdshaderinc"
#include "res://shaders/zone_face.gdshaderinc"
uniform sampler2D zone_middles : filter_nearest, repeat_disable;
uniform sampler2D zone_ways : filter_nearest, repeat_disable;
uniform sampler2D zone_halves : filter_nearest, repeat_disable;
#ifdef LINES
#define BEHIND_BY_ITSELF
#include "res://shaders/behind.gdshaderinc"
#ifndef ZONE_EDGES
varying float v_way;
#endif
#else
uniform sampler2D fov_warp : filter_nearest, repeat_disable;
#endif
uniform vec4 zone_body[ZONE_BODY * BODY_SLOTS];
#ifdef ZONE_EDGES
// The place's rays next to the cube, by its axes and the powers of t, as the corners' are (zone_passes.gdshaderinc's Edge); and the metres on
varying vec4 v_a0;
varying vec4 v_a1;
varying vec4 v_a2;
varying vec4 v_a3;
varying flat vec3 v_of;     // zone_here's piece
varying vec3 v_metres;
varying flat vec4 v_eye;    // the eye from its centre, by its axes
varying flat int v_row;     // whose row in zone_body, and how many pieces of the way on (zone_bodies.gdshaderinc)
varying flat float v_piece;
#else
varying vec3 v_lit;         // look_lit's n . sun, n . up, n . toward the eye
varying vec3 v_low;         // and the sky's light on it from below and from above
varying vec3 v_high;
varying flat vec3 v_own;
#ifdef ZONE_CUBE_MIDDLES
varying vec2 v_on;          // where on the face, -1..1 of half the cube
#endif
#endif

void vertex() {
	int k = int(VERTEX.y + 0.5) + ZONE_QUADS * INSTANCE_ID, v = int(VIEW_INDEX), j = int(VERTEX.x + 0.5);
#ifdef ZONE_EDGES
	const int first = (ZONE_CUBE(0.0) ? 2 : 3) * MIDDLE_ROOM / CELL_ROW;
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
			vec4 aside = geo_aside(C.xyz, en);
			float side = aside.w;
			vec3 t = aside.xyz;
			vec2 at, sc;
			float chi = zone_face_corner(j, middle, of, zone_past(2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x)), sc, at);
			vec3 f1 = WALLS_FROM(en), round_ = at.y * f1 + at.x * cross(en, f1);
			vec4 to = vec4((el < 0.0 ? -1.0 : 1.0) * sc.y, sc.x * round_);
			float size = abs(zone_body[i + 1].x);
#ifdef ZONE_CUBE_MIDDLES
			mat4 axes = mat4(zone_body[i + 2], zone_body[i + 3], zone_body[i + 4], zone_body[i + 5]);
#else
			mat4 axes = mat4(1.0);
#endif
			vec4 w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w), eye = (vec4(geo_eye_r(v).x * en, geo_eye_w(el, geo_eye_r(v).y)) - C) * axes;
			ZoneFaceRows rows = ZoneFaceRows(texelFetch(zone_ways, row, 0), texelFetch(zone_ways, row + ivec2(1, 0), 0), texelFetch(zone_ways, row + ivec2(2, 0), 0), of, texelFetch(zone_ways, row + ivec2(5, 0), 0),
					texelFetch(zone_ways, row + ivec2(6, 0), 0), texelFetch(zone_halves, half_row, 0), texelFetch(zone_halves, half_row + ivec2(1, 0), 0), texelFetch(zone_halves, half_row + ivec2(2, 0), 0),
					texelFetch(zone_halves, half_row + ivec2(3, 0), 0), texelFetch(zone_halves, half_row + ivec2(4, 0), 0), texelFetch(zone_halves, half_row + ivec2(5, 0), 0));
			ZoneFaceWay a = zone_face_way(middle, rows, chi, round_, axes, en, t, side);
#ifdef ZONE_EDGES
			v_a0 = a.a0;
			v_a1 = a.a1;
			v_a2 = a.a2;
			v_a3 = a.a3;
			v_of = texelFetch(zone_halves, half_row + ivec2(5, 0), 0).xyz;
			v_metres = a.metres;
			v_eye = eye;
			v_row = i;
			v_piece = texelFetch(zone_ways, row + ivec2(4, 0), 0).w;
			POSITION = PROJECTION_MATRIX * vec4(length(eye) * vec3(dot(to, ex), dot(to, ey), dot(to, ez)) + EYE_OFFSET, 1.0);
			POSITION.z = min(POSITION.z, POSITION.w);
#else
			// where it comes through the face
#ifdef ZONE_CUBE_MIDDLES
			float s = zone_face_through(middle, a, size, true, false);
			int axis = int(middle.z) & 3;
			float up_ = (int(middle.z) & 4) != 0 ? 1.0 : -1.0;
#else
			float s = zone_face_through(middle, a, size, false, zone_face_inside(eye, size, false));
#endif
			vec4 p = a.a0 + s * (a.a1 + s * (a.a2 + s * a.a3)), d = a.a1 + s * (2.0 * a.a2 + 3.0 * s * a.a3);
			float way = a.metres.x + s * a.metres.y;
#ifdef LINES
			v_way = way;
#endif
			POSITION = PROJECTION_MATRIX * vec4(way * vec3(dot(to, ex), dot(to, ey), dot(to, ez)) + EYE_OFFSET, 1.0);
			// (by the pieces of the way, as the cells; and nothing of the camera's near plane, as they have it: zone_bodies.gdshaderinc)
			POSITION.z = min(POSITION.z, POSITION.w) - POSITION.w * texelFetch(zone_ways, row + ivec2(4, 0), 0).w * (1.5 / 16777216.0);
			float l;
#ifdef ZONE_CUBE_MIDDLES
			vec4 n4 = vec4(0.0);
			n4[axis] = up_;
			v_on = zone_face_along(p.xyz, axis) / size;
#else
			// (a ball's as far apart as its light goes evenly between them: zone_passes.gdshaderinc's MIDDLE_ARC)
			vec4 n4 = p / size;
#endif
			v_lit = zone_face_lit(n4, p, d, axes, C, l);
			v_own = zone_body[i + 1].yzw;
			vec3 low, high;
			look_ambient(l, low, high);
			v_low = low * zone_body[i + 1].yzw;
			v_high = high * zone_body[i + 1].yzw;
#endif
			// (a number a GPU got wrong is in all four corners, and there is no place then: its colour was none, black. As zone_bodies.gdshaderinc has it)
			vec4 all_ = abs(rows.w0) + abs(rows.w1) + abs(rows.w2) + abs(rows.w3) + abs(rows.w5) + abs(rows.w6) + abs(rows.h0) + abs(rows.h1) + abs(rows.h2) + abs(rows.h3) + abs(rows.h4) + abs(rows.h5);
			if ((floatBitsToUint(all_.x + all_.y + all_.z + all_.w) & 0x7fffffffu) > floatBitsToUint(ZONE_SOUND)) POSITION = vec4(2.0, 2.0, 0.0, 1.0);
		}
	}
}

void fragment() {
	vec3 colour;
#ifdef ZONE_EDGES
	float way;
	float size = abs(zone_body[v_row + 1].x), s;
	vec4 n4 = vec4(0.0);
	vec3 ray = normalize(view_rays(PROJECTION_MATRIX) * vec3(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, 1.0));
#ifdef ZONE_CUBE_MIDDLES
	mat4 axes = mat4(zone_body[v_row + 2], zone_body[v_row + 3], zone_body[v_row + 4], zone_body[v_row + 5]);
	int axis;
	if (!zone_face_meets(v_a0.xyz, v_a1.xyz, v_a2.xyz, v_a3.xyz, v_metres, v_eye, size, s, axis)) discard;
	if (!zone_face_here(s, v_a0, v_a1, v_a2, v_a3, axes, zone_body[v_row], v_of, (v_metres.x + s * v_metres.y) * 2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x), size, true, zone_face_inside(v_eye, size, true))) discard;
	vec4 p = v_a0 + s * (v_a1 + s * (v_a2 + s * v_a3)), d = v_a1 + s * (2.0 * v_a2 + 3.0 * s * v_a3);
	// (its dark edges by how the place goes on the face from pixel to pixel)
	vec3 gx = dFdx(v_a0.xyz) + s * (dFdx(v_a1.xyz) + s * dFdx(v_a2.xyz)), gy = dFdy(v_a0.xyz) + s * (dFdy(v_a1.xyz) + s * dFdy(v_a2.xyz));
	n4[axis] = p[axis] < 0.0 ? -1.0 : 1.0;
	float dark = zone_face_dark(zone_face_along(p.xyz, axis) / size, zone_face_goes(gx, d.xyz, axis) / size, zone_face_goes(gy, d.xyz, axis) / size), l;
#else
	const mat4 axes = mat4(1.0);
	if (!zone_face_meets_ball(v_a0, v_a1, v_a2, v_a3, v_metres, v_eye, size, s)) discard;
	if (!zone_face_here(s, v_a0, v_a1, v_a2, v_a3, axes, zone_body[v_row], v_of, (v_metres.x + s * v_metres.y) * 2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x), size, false, zone_face_inside(v_eye, size, false))) discard;
	vec4 p = v_a0 + s * (v_a1 + s * (v_a2 + s * v_a3)), d = v_a1 + s * (2.0 * v_a2 + 3.0 * s * v_a3);
	n4 = p / size;
	const float dark = 1.0;
	float l;
#endif
	vec3 lit = zone_face_lit(n4, p, d, axes, zone_body[v_row], l);
	way = v_metres.x + s * v_metres.y;
	colour = dark * look_body(zone_body[v_row + 1].yzw, lit.x, lit.y, lit.z, l);
	DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, ray, way) - v_piece * (1.5 / 16777216.0);
#elif defined(ZONE_CUBE_MIDDLES)
	colour = zone_face_dark(v_on, dFdx(v_on), dFdy(v_on)) * look_lit(v_low, v_high, v_own, v_lit.x, v_lit.y, v_lit.z);
#else
	colour = look_lit(v_low, v_high, v_own, v_lit.x, v_lit.y, v_lit.z);
#endif
#ifdef LINES
	// (nothing else of the floor's texture is before them: ZONE_WALLS)
	mediump vec4 line;
#ifdef ZONE_EDGES
	behind(FRAGCOORD.xy, int(VIEW_INDEX), way, line);
#else
	behind(FRAGCOORD.xy, int(VIEW_INDEX), v_way, line);
#endif
	colour = colour * (1.0 - line.a) + line.rgb;
#endif
	ALBEDO = colour;
}
