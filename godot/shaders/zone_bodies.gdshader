shader_type spatial;
// The bodies in the curved zone: the cells of their pictures that foveation's ZONE_CELLS listed (zone_passes.gdshaderinc). In each pixel its ray's way next to the
// body comes evenly from the cell's corners, and zone_cell finds where it enters the body. At the depth of the light's way there, so that these and the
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
uniform sampler2D zone_halves : filter_nearest, repeat_disable;
uniform vec4 zone_body[6 * BODY_SLOTS];     // Renderer.set_objects: C, (size, a cube's below 0; colour), its four axes

varying vec4 v_a0;              // the way by the body, zone_cell's
varying vec4 v_a1;
varying vec4 v_a2;
varying vec4 v_a3;
varying vec4 v_m;
varying vec3 v_at;              // how far round the cell and across it, 0..1; how far the way goes along the cylinder each turn
varying flat vec4 v_round;      // how far v_a0 bows between the corners
varying flat vec4 v_across;
varying flat vec4 v_round_m;    // and v_m; w: the first two numbers of this eye's second texel of fov_warp (behind.gdshaderinc),
varying flat vec4 v_across_m;
varying flat vec4 v_warp;       // and its first texel
varying flat vec4 v_of;         // the body's size and colour
varying flat vec4 v_c;          // by its axes: its centre, w's direction, the suns' and up
varying flat vec4 v_w;
varying flat vec4 v_sun_a;
varying flat vec4 v_sun_b;
varying flat vec4 v_up;

void vertex() {
	int k = int(VERTEX.y + 0.5), corner = int(VERTEX.x + 0.5), v = int(VIEW_INDEX);
	vec4 of = texelFetch(zone_cells, ivec2(ZONE_CELL * k + 16, INSTANCE_ID), 0);
	POSITION = vec4(2.0, 2.0, 0.0, 1.0);
	// this frame's (its stamp), and this eye's
	if (of.z == texelFetch(fov_warp, ivec2(2, v), 0).z && int(of.y) == v) {
		ivec2 at = ivec2(ZONE_CELL * k + 4 * corner, INSTANCE_ID), half_at = ivec2(ZONE_HALVES * k, INSTANCE_ID);
		vec4 ray = texelFetch(zone_cells, at, 0);
		v_at = vec3(ray.w, float(corner / 2), texelFetch(zone_halves, half_at + ivec2(10 + corner / 2, 0), 0).w);
		POSITION = PROJECTION_MATRIX * vec4(ray.xyz, 0.0);
		// (nothing of the camera's near and far planes: the depth is the pixel's)
		POSITION.z = 0.5 * POSITION.w;
		v_a0 = texelFetch(zone_cells, at + ivec2(1, 0), 0);
		v_a1 = texelFetch(zone_cells, at + ivec2(2, 0), 0);
		v_m = texelFetch(zone_cells, at + ivec2(3, 0), 0);
		v_a2 = texelFetch(zone_halves, half_at + ivec2(2 * corner, 0), 0);
		v_a3 = texelFetch(zone_halves, half_at + ivec2(2 * corner + 1, 0), 0);
		v_round = texelFetch(zone_halves, half_at + ivec2(8, 0), 0);
		v_across = texelFetch(zone_halves, half_at + ivec2(9, 0), 0);
		vec4 warp = texelFetch(fov_warp, ivec2(1, v), 0);
		v_warp = texelFetch(fov_warp, ivec2(0, v), 0);
		v_round_m = vec4(texelFetch(zone_halves, half_at + ivec2(10, 0), 0).xyz, warp.x);
		v_across_m = vec4(texelFetch(zone_halves, half_at + ivec2(11, 0), 0).xyz, warp.y);
		int i = 6 * int(of.x);
		mat4 axes = mat4(zone_body[i + 2], zone_body[i + 3], zone_body[i + 4], zone_body[i + 5]);
		v_of = zone_body[i + 1];
		v_c = zone_body[i] * axes;
		v_w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w);
		v_sun_a = look_sun4(1e6) * axes;
		v_sun_b = look_sun4(-1e6) * axes;
		v_up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z);
	}
}

void fragment() {
	vec2 bow = 4.0 * v_at.xy * (1.0 - v_at.xy);
	vec4 p, d;
	float way;
	if (!zone_cell(v_of.x, v_a0 + bow.x * v_round + bow.y * v_across, v_a1, v_a2, v_a3, v_m + vec4(bow.x * v_round_m.xyz + bow.y * v_across_m.xyz, 0.0), v_at.z, v_w, p, d, way) 
			|| behind(FRAGCOORD.xy, v_warp, vec4(v_round_m.w, v_across_m.w, 0.0, 0.0), int(VIEW_INDEX), way)) discard;
	// a cube's edges, mixed over a pixel (body.gdshaderinc)
	float size = abs(v_of.x), dark = 1.0;
	vec4 n = p;
	if (v_of.x < 0.0) {
		vec3 a = abs(p.xyz), box = p.xyz / size;
		n = a.x >= a.y && a.x >= a.z ? vec4(p.x, 0.0, 0.0, 0.0) : (a.y >= a.z ? vec4(0.0, p.y, 0.0, 0.0) : vec4(0.0, 0.0, p.z, 0.0));
		dark = mix(0.45, 1.0, clamp((look_box_edge(box) - 0.04) / max(way * 2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x * size), 1e-5) + 0.5, 0.0, 1.0));
	}
	// The space's normal there and its l, by the profile (geo_sdf, geo_l_of)
	p += v_c;
	float w = dot(p, v_w), rho = sqrt(max(dot(p, p) - w * w, 1e-12)), high = abs(w);
	vec2 bend = max(vec2(g_prof2.x - rho, high - g_prof.z + g_prof.y * geo_sin(g_prof2.w)), vec2(0.0));
	float l = rho >= g_prof2.x ? g_prof.w + rho - g_prof2.x : (bend.y == 0.0 ? high : g_prof.z + g_prof.y * (geo_atan2(bend.y, bend.x) - g_prof2.w));
	bend *= inversesqrt(max(dot(bend, bend), 1e-20));
	vec4 N = bend.x / rho * (p - w * v_w) - (w < 0.0 ? -bend.y : bend.y) * v_w;
	l = w < 0.0 ? -l : l;
	vec4 sun = mix(v_sun_b, v_sun_a, look_side(l)), up = v_up - dot(v_up, N) * N;
	sun -= dot(sun, N) * N;
	n -= dot(n, N) * N;
	n *= inversesqrt(max(dot(n, n), 1e-20));
	ALBEDO = dark * look_body(v_of.yzw, dot(n, sun) * inversesqrt(max(dot(sun, sun), 1e-12)), dot(n, up) * inversesqrt(max(dot(up, up), 1e-12)), -dot(n, d) * inversesqrt(dot(d, d)), l);
	DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(geo_view_rays(PROJECTION_MATRIX) * vec3(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, 1.0)), way);
}
