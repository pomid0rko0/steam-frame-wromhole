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
uniform vec4 zone_body[ZONE_BODY * BODY_SLOTS];     // Renderer.set_objects: C, (size, a cube's below 0; colour), its four axes

// zone_pixel's, by the body's axes. (Those that may, packed: there is no room for more varyings)
varying vec4 v_t;
varying vec4 v_along;           // along; this eye's second texel of fov_warp, what fov_place takes of it; size, further from nought by ZONE_WITHIN if the eye is in the body
varying flat uvec4 v_warp;      // and its first, whole numbers two and two; the last of v_light and what v_h01's slopes are shares of; zone_pixel's most
varying flat vec4 v_span;
varying flat vec4 v_spin;
varying flat vec4 v_q0;
varying flat vec4 v_q1;
varying flat vec4 v_q2;
varying flat uvec4 v_h01;
varying flat uvec4 v_h23;
varying flat uvec4 v_h45;
varying flat uvec4 v_h6;        // and how far up w the body's centre is, and to where nothing of the floor's texture is before it (Foveation._open)
varying flat vec4 v_side;
varying flat uvec4 v_en_w;
varying flat vec4 v_c;          // that off w's axis
varying flat uvec4 v_sun_up;    // the directions to the sun and up, unit vectors
varying flat uvec4 v_light;     // its colour by the horizon's light, by the zenith's, and its own, two of the nine numbers each

const float ZONE_WITHIN = 64.0;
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
			int i = ZONE_BODY * (which & 15);
			float el;
			vec3 en;
			vec4 ex, ey, ez;
			geo_eye(v, el, en, ex, ey, ez);
			vec4 C = zone_body[i];
			vec3 off = C.xyz - dot(C.xyz, en) * en;
			float side = length(off);
			vec3 t = side > 1e-6 ? off / side : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), u = cross(en, t);
			float past = zone_past(2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x));
			vec3 ray = zone_corner(int(VERTEX.x + 0.5), cell.y, cell.w, of, texelFetch(zone_ways, row + ivec2(4, 0), 0), past);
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
			v_span = vec4(geo_sincos(of.x).yx, 1.0 / of.y, side);
			v_spin = texelFetch(zone_ways, row + ivec2(5, 0), 0);
			v_q0 = texelFetch(zone_ways, row, 0);
			v_q1 = texelFetch(zone_ways, row + ivec2(1, 0), 0);
			v_q2 = texelFetch(zone_ways, row + ivec2(2, 0), 0);
			vec4 slope = texelFetch(zone_ways, row + ivec2(6, 0), 0);
			v_h01 = zone_pack_slope(slope, texelFetch(zone_halves, half_row, 0));
			v_h23 = zone_pack(texelFetch(zone_halves, half_row + ivec2(1, 0), 0), texelFetch(zone_halves, half_row + ivec2(2, 0), 0));
			v_h45 = zone_pack(texelFetch(zone_halves, half_row + ivec2(3, 0), 0), texelFetch(zone_halves, half_row + ivec2(4, 0), 0));
			vec4 to_end = texelFetch(zone_halves, half_row + ivec2(5, 0), 0);
			v_h6 = uvec4(packHalf2x16(to_end.xy), packHalf2x16(to_end.zw), floatBitsToUint(C.w), floatBitsToUint(texelFetch(fov_warp, ivec2(2, v), 0).w));
			v_side = vec4(side * t, 0.0) * axes;
			v_en_w = zone_pack_unit(vec4(en, 0.0) * axes, w);
			v_c = vec4(C.xyz, 0.0) * axes;
			// (the light is that at the body's centre: within a body it changes by less than is to be seen)
			vec3 nc, horizon, zenith, own = zone_body[i + 1].yzw;
			float l = geo_l_of(C, nc);
			look_ambient(l, horizon, zenith);
			horizon *= own;
			zenith *= own;
			v_sun_up = zone_pack_unit(normalize(look_sun4(l)) * axes, vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z));
			v_light = zone_pack(vec4(horizon, zenith.x), vec4(zenith.yz, own.xy));
			uvec4 place = uvec4(texelFetch(fov_warp, ivec2(0, v), 0));
			v_warp = uvec4(place.x | place.y << 16u, place.z | place.w << 16u, packHalf2x16(vec2(own.z, zone_slope_most(slope))), floatBitsToUint(zone_most(past, of.y)));
		}
	}
}

void fragment() {
	vec4 p, d, w4 = zone_second_unit(v_en_w);
	bool within = abs(v_along.w) > 0.5 * ZONE_WITHIN;
	vec2 own_slope = unpackHalf2x16(v_warp.z);
	float way, size = v_along.w - (within ? sign(v_along.w) * ZONE_WITHIN : 0.0);
	if (!zone_pixel(v_t, v_along.x, v_span, uintBitsToFloat(v_warp.w), v_spin, v_q0, v_q1, v_q2, zone_slope(v_h01, own_slope.y), zone_second(v_h01), zone_first(v_h23), zone_second(v_h23), zone_first(v_h45), zone_second(v_h45),
			zone_first(v_h6.xyxy), size, within, zone_first_unit(v_en_w), v_side, w4, p, d, way)) discard;
	vec4 up = zone_second_unit(v_sun_up);
	if (way > uintBitsToFloat(v_h6.w) && behind(FRAGCOORD.xy, vec4(uvec4(v_warp.x & 0xffffu, v_warp.x >> 16u, v_warp.y & 0xffffu, v_warp.y >> 16u)), v_along.yzyz, int(VIEW_INDEX), way, g_lift + dot(p + v_c, up))) discard;
	// a cube's edges, mixed over a pixel (body.gdshaderinc)
	float dark = 1.0;
	vec4 n = p / size;
	if (size < 0.0) {
		vec3 a = abs(p.xyz), box = p.xyz / -size, to = vec3(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0, p.z < 0.0 ? -1.0 : 1.0);
		n = vec4(a.x >= a.y && a.x >= a.z ? vec3(to.x, 0.0, 0.0) : (a.y >= a.z ? vec3(0.0, to.y, 0.0) : vec3(0.0, 0.0, to.z)), 0.0);
		dark = mix(0.45, 1.0, clamp((look_box_edge(box) - 0.04) / max(way * 2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x * -size), 1e-5) + 0.5, 0.0, 1.0));
	}
	// lit in the space: by what of its normal, of the sun's direction and of up is along that, off its own normal N, each a unit vector
	vec4 N = zone_normal(p, v_c, uintBitsToFloat(v_h6.z), w4), sun = zone_first_unit(v_sun_up), a = zone_first(v_light), b = zone_second(v_light);
	float n_off = dot(n, N), sun_off = dot(sun, N), up_off = dot(up, N), per = inversesqrt(max(1.0 - n_off * n_off, 1e-6));
	ALBEDO = dark * look_lit(a.xyz, vec3(a.w, b.xy), vec3(b.zw, own_slope.x), per * inversesqrt(max(1.0 - sun_off * sun_off, 1e-6)) * (dot(n, sun) - n_off * sun_off),
			per * inversesqrt(max(1.0 - up_off * up_off, 1e-6)) * (dot(n, up) - n_off * up_off), -per * inversesqrt(dot(d, d)) * dot(n, d));
	DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(geo_view_rays(PROJECTION_MATRIX) * vec3(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, 1.0)), way);
}
