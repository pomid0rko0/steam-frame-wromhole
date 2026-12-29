shader_type spatial;
// The bodies in the curved zone: the cells of their pictures that foveation's ZONE_CELLS listed (zone_passes.gdshaderinc). Each pixel finds its ray's way next to the
// body, and where that enters it (zone_cell.gdshaderinc). At the depth of the light's way there, so that these and the
// bodies seen straight hide one another by the pixel. What the floor's quad shows nearer hides them by its texture (behind.gdshaderinc).
// The mesh (Renderer._cells_mesh): ZONE_QUADS cells an instance, VERTEX.x the corner, VERTEX.y which of them.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#include "res://shaders/view.gdshaderinc"
#define BEHIND_BY_ITSELF
#include "res://shaders/behind.gdshaderinc"
#include "res://shaders/zone_cell.gdshaderinc"
uniform sampler2D zone_cells : filter_nearest, repeat_disable;
uniform sampler2D zone_ways : filter_nearest, repeat_disable;
uniform sampler2D zone_halves : filter_nearest, repeat_disable;
uniform vec4 zone_body[6 * BODY_SLOTS];     // Renderer.set_objects: C, (size, a cube's below 0; colour), its four axes

// zone_pixel's, by the body's axes. (Those that may, two half floats a number: there is no room for more varyings)
varying vec4 v_t;
varying vec4 v_along;           // along; this eye's second texel of fov_warp, what fov_place takes of it; size, further from nought by ZONE_WITHIN if the eye is in the body
varying flat vec4 v_warp;       // and its first
varying flat vec4 v_span;
varying flat vec4 v_spin;
varying flat vec4 v_q0;
varying flat vec4 v_q1;
varying flat vec4 v_q2;
varying flat uvec4 v_h01;
varying flat uvec4 v_h23;
varying flat uvec4 v_h45;
varying flat uvec4 v_h67;
varying flat vec4 v_side;
varying flat uvec4 v_en_w;
varying flat vec4 v_c;          // the body's centre
varying flat uvec4 v_suns;      // the directions to the two universes' suns
varying flat uvec4 v_up_of;     // and up; its colour, w of its centre

const float ZONE_WITHIN = 64.0;
uvec4 zone_pack(vec4 a, vec4 b) { return uvec4(packHalf2x16(a.xy), packHalf2x16(a.zw), packHalf2x16(b.xy), packHalf2x16(b.zw)); }
vec4 zone_first(uvec4 a) { return vec4(unpackHalf2x16(a.x), unpackHalf2x16(a.y)); }
vec4 zone_second(uvec4 a) { return vec4(unpackHalf2x16(a.z), unpackHalf2x16(a.w)); }

void vertex() {
	int k = int(VERTEX.y + 0.5) + ZONE_QUADS * INSTANCE_ID, v = int(VIEW_INDEX);
	vec4 cell = texelFetch(zone_cells, ivec2(k % CELL_ROW, k / CELL_ROW), 0);
	int n = int(cell.x);
	ivec2 row = ivec2(ZONE_WAY * (n % ZONE_ROW), n / ZONE_ROW), half_row = ivec2(ZONE_WAY_HALF * (n % ZONE_ROW), n / ZONE_ROW);
	POSITION = vec4(2.0, 2.0, 0.0, 1.0);
	// this frame's (its stamp),
	if (cell.z == texelFetch(fov_warp, ivec2(2, v), 0).z) {
		vec4 of = texelFetch(zone_ways, row + ivec2(3, 0), 0);
		int which = int(of.z);
		// and this eye's
		if ((which >> 4 & 1) == v) {
			int i = 6 * (which & 15);
			float el;
			vec3 en;
			vec4 ex, ey, ez;
			geo_eye(v, el, en, ex, ey, ez);
			vec4 C = zone_body[i];
			vec3 off = C.xyz - dot(C.xyz, en) * en;
			float side = length(off);
			vec3 t = side > 1e-6 ? off / side : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), u = cross(en, t);
			vec3 ray = zone_corner(int(VERTEX.x + 0.5), cell.y, of, texelFetch(zone_ways, row + ivec2(4, 0), 0));
			vec4 to = vec4((el < 0.0 ? -1.0 : 1.0) * ray.x, ray.y * t + ray.z * u);
			POSITION = PROJECTION_MATRIX * vec4(dot(to, ex), dot(to, ey), dot(to, ez), 0.0);
			// (nothing of the camera's near and far planes: the depth is the pixel's)
			POSITION.z = 0.5 * POSITION.w;
			mat4 axes = mat4(zone_body[i + 2], zone_body[i + 3], zone_body[i + 4], zone_body[i + 5]);
			vec4 warp = texelFetch(fov_warp, ivec2(1, v), 0), w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w);
			// (for the other side of the eye's direction the plane's way across it is the body's, its other way round)
			v_t = (which > 31 ? -1.0 : 1.0) * vec4(ray.y * t + ray.z * u, 0.0) * axes;
			float size = zone_body[i + 1].x;
			vec4 eye = vec4(geo_eye_r(v).x * en, geo_eye_w(el, geo_eye_r(v).y)) - C;
			bool within = size > 0.0 ? dot(eye, eye) < size * size : all(lessThan(abs(eye * axes), vec4(-size)));
			v_along = vec4(ray.x, warp.xy, size + (within ? (size < 0.0 ? -ZONE_WITHIN : ZONE_WITHIN) : 0.0));
			v_warp = texelFetch(fov_warp, ivec2(0, v), 0);
			v_span = vec4(geo_sincos(of.x).yx, 1.0 / of.y, side);
			v_spin = texelFetch(zone_ways, row + ivec2(5, 0), 0);
			v_q0 = texelFetch(zone_ways, row, 0);
			v_q1 = texelFetch(zone_ways, row + ivec2(1, 0), 0);
			v_q2 = texelFetch(zone_ways, row + ivec2(2, 0), 0);
			v_h01 = zone_pack(texelFetch(zone_halves, half_row, 0), texelFetch(zone_halves, half_row + ivec2(1, 0), 0));
			v_h23 = zone_pack(texelFetch(zone_halves, half_row + ivec2(2, 0), 0), texelFetch(zone_halves, half_row + ivec2(3, 0), 0));
			v_h45 = zone_pack(texelFetch(zone_halves, half_row + ivec2(4, 0), 0), texelFetch(zone_halves, half_row + ivec2(5, 0), 0));
			v_h67 = zone_pack(texelFetch(zone_halves, half_row + ivec2(6, 0), 0), texelFetch(zone_halves, half_row + ivec2(7, 0), 0));
			v_side = vec4(side * t, 0.0) * axes;
			v_en_w = zone_pack(vec4(en, 0.0) * axes, w);
			v_c = C * axes;
			v_suns = zone_pack(look_sun4(1e6) * axes, look_sun4(-1e6) * axes);
			v_up_of = zone_pack(vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z), vec4(zone_body[i + 1].yzw, C.w));
		}
	}
}

void fragment() {
	vec4 p, d, w4 = zone_second(v_en_w), of = zone_second(v_up_of);
	bool within = abs(v_along.w) > 0.5 * ZONE_WITHIN;
	float way, size = v_along.w - (within ? sign(v_along.w) * ZONE_WITHIN : 0.0);
	if (!zone_pixel(v_t, v_along.x, v_span, v_spin, v_q0, v_q1, v_q2, zone_first(v_h01), zone_second(v_h01), zone_first(v_h23), zone_second(v_h23), zone_first(v_h45), zone_second(v_h45),
			zone_first(v_h67), zone_second(v_h67), size, within, zone_first(v_en_w), v_side, w4, p, d, way) || behind(FRAGCOORD.xy, v_warp, v_along.yzyz, int(VIEW_INDEX), way)) discard;
	// a cube's edges, mixed over a pixel (body.gdshaderinc)
	float dark = 1.0;
	vec4 n = p;
	if (size < 0.0) {
		vec3 a = abs(p.xyz), box = p.xyz / -size;
		n = a.x >= a.y && a.x >= a.z ? vec4(p.x, 0.0, 0.0, 0.0) : (a.y >= a.z ? vec4(0.0, p.y, 0.0, 0.0) : vec4(0.0, 0.0, p.z, 0.0));
		dark = mix(0.45, 1.0, clamp((look_box_edge(box) - 0.04) / max(way * 2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x * -size), 1e-5) + 0.5, 0.0, 1.0));
	}
	// The space's normal there and its l, by the profile (geo_sdf, geo_l_of)
	float w = of.w + dot(p, w4);
	p += v_c;
	float rho = sqrt(max(dot(p, p) - w * w, 1e-12)), high = abs(w);
	vec2 bend = max(vec2(g_prof2.x - rho, high - g_prof.z + g_prof.y * geo_sin(g_prof2.w)), vec2(0.0));
	float l = rho >= g_prof2.x ? g_prof.w + rho - g_prof2.x : (bend.y == 0.0 ? high : g_prof.z + g_prof.y * (geo_atan2(bend.y, bend.x) - g_prof2.w));
	bend *= inversesqrt(max(dot(bend, bend), 1e-20));
	vec4 N = bend.x / rho * (p - w * w4) - (w < 0.0 ? -bend.y : bend.y) * w4;
	l = w < 0.0 ? -l : l;
	vec4 sun = mix(zone_second(v_suns), zone_first(v_suns), look_side(l)), up = zone_first(v_up_of);
	up -= dot(up, N) * N;
	sun -= dot(sun, N) * N;
	n -= dot(n, N) * N;
	n *= inversesqrt(max(dot(n, n), 1e-20));
	ALBEDO = dark * look_body(of.xyz, dot(n, sun) * inversesqrt(max(dot(sun, sun), 1e-12)), dot(n, up) * inversesqrt(max(dot(up, up), 1e-12)), -dot(n, d) * inversesqrt(dot(d, d)), l);
	DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(geo_view_rays(PROJECTION_MATRIX) * vec3(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, 1.0)), way);
}
