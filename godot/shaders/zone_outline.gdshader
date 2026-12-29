shader_type spatial;
// Where the foveation texture's texels are wider than the pixels, the outlines of the bodies in the curved zone and images
// thinner than a texel: a ray a pixel (zone_look.gdshaderinc), over the floor's quad, in the squares between four texels'
// middles that foveation's ZONE_CELLS listed (zone_passes.gdshaderinc). At the depth of the light's way to the body, so
// that it and the bodies seen straight hide one another by the pixel. Beside a body the background the texture has there,
// not mixed with the body's own texels: what they hide is in its layers past the eyes'.
// The mesh (Renderer._outline_mesh): OUTLINE_QUADS squares an instance, VERTEX.xy the corner, VERTEX.z which of them.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#include "res://shaders/view.gdshaderinc"
#include "res://shaders/fov_sample.gdshaderinc"
uniform sampler2D zone_cells : filter_nearest, repeat_disable;
uniform sampler2D zone_spans : filter_nearest, repeat_disable;
uniform sampler2D zone_nears : filter_nearest, repeat_disable;
#define NEAR_SEARCH
#define NEAR_ROW(n, row) texelFetch(zone_nears, near_texel(n, row), 0)
#define ZONE_SPAN_AT(v, i, k) texelFetch(zone_spans, ivec2(int(k), BODY_SLOTS * (v) + (i)), 0)
#define ZONE_ROW(i, k) texelFetch(zone_nears, ivec2(6 * (i) + (k), textureSize(zone_nears, 0).y - 1), 0)
#include "res://shaders/zone_body.gdshaderinc"
#include "res://shaders/zone_near.gdshaderinc"
#include "res://shaders/zone_look.gdshaderinc"

varying vec4 v_D;               // the pixel's ray, a tangent vector at the eye, and in the camera's space
varying vec3 v_ray;
varying flat vec4 v_e;          // the eye: l, n; its zone_parts and zone_places
varying flat vec2 v_parts;
varying flat vec4 v_places;
varying vec2 v_q;               // the pixel's place from g, in pixels
varying flat vec4 v_w0;         // this eye's first two texels of fov_warp
varying flat vec4 v_w1;
varying flat uint v_bodies;

void vertex() {
	int k = OUTLINE_QUADS * INSTANCE_ID + int(VERTEX.z + 0.5), v = int(VIEW_INDEX);
	vec4 cell = texelFetch(zone_cells, ivec2(k % 256, k / 256), 0);
	v_w0 = texelFetch(fov_warp, ivec2(0, v), 0);
	v_w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	vec4 pic = texelFetch(fov_warp, ivec2(2, v), 0);
	v_bodies = uint(cell.z);
	// this frame's (its stamp), and this eye's
	POSITION = vec4(2.0, 2.0, 0.0, 1.0);
	if (cell.w == pic.z && int(cell.y) == v) {
		// the corner is a texel's middle: back through the warp (docs/geometry.md, «Фовеация»)
		vec2 q = vec2(mod(cell.x, 4096.0), floor(cell.x / 4096.0)) + 0.5 + VERTEX.xy - v_w0.zw;
		float rho = length(q), t = v_w1.y * max(rho - v_w1.x, 0.0);
		v_q = q * (rho > v_w1.x ? (v_w1.x + sinh(t) / v_w1.y) / rho : 1.0);
		vec2 clip = (v_q + v_w0.xy) / pic.xy * 2.0 - 1.0;
		POSITION = vec4(clip, 0.0, 1.0);
		float el;
		vec3 en;
		vec4 ex, ey, ez;
		geo_eye(INV_VIEW_MATRIX, EYE_OFFSET, el, en, ex, ey, ez);
		v_e = vec4(el, en);
		v_parts = zone_parts(geo_r(abs(el)));
		v_places = zone_places(v_parts);
		v_ray = geo_view_rays(PROJECTION_MATRIX) * vec3(clip, 1.0);
		v_D = v_ray.x * ex + v_ray.y * ey + v_ray.z * ez;
	}
}

void fragment() {
	int v = int(VIEW_INDEX);
	vec2 at = fov_place(v_q, v_w0, v_w1);
	ZoneSeen s = zone_seen(v, v_e, v_parts, v_places, v_D, v_bodies, 1e9, 0.0);
	// the background of the four, and the way there: by its inverse, which over a flat floor is a line across the picture
	vec2 f = at - 0.5, share = fract(f);
	ivec2 low = ivec2(floor(f));
	vec3 back = vec3(0.0);
	float near = 0.0, nearest = 0.0;
	for (int k = 0; k < 4; k++) {
		ivec2 o = ivec2(k & 1, k >> 1);
		vec4 t = texelFetch(fov_tex, ivec3(low + o, v), 0);
		if (t.a < 0.0) t = texelFetch(fov_tex, ivec3(low + o, v + 2), 0);
		vec2 w = mix(1.0 - share, share, vec2(o));
		back += w.x * w.y * t.rgb;
		if (t.a > 0.0) {
			near += w.x * w.y / t.a;
			nearest = max(nearest, 1.0 / t.a);
		}
	}
	// within a texel or two of the ray that winds for ever the ways of four texels are of different turns: there by the least
	float px = 2.0 / (VIEWPORT_SIZE.x * PROJECTION_MATRIX[0][0]);
	if (s.off < 2.0 * px * (1.0 + v_w1.y * length(v_q))) near = nearest;
	ALBEDO = back;
	DEPTH = 0.0;
	if (s.left != 0u) {
		// past the stretches the texels know
		ALBEDO = textureLod(fov_tex, vec3(at / v_w1.zw, float(v)), 0.0).rgb;
		float seen = texelFetch(fov_tex, ivec3(ivec2(at), v), 0).a;
		if (seen < 0.0) DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(v_ray), -seen);
	} else if (s.body >= 0 && s.way * near < 1.0) {
		float edge;
		int face;
		vec3 col = zone_shade(s.body, v_e.yzw, s.t, s.at, s.dp, s.on, edge, face);
		// a cube's dark edges, over a pixel
		if (edge >= 0.0) col *= mix(0.45, 1.0, clamp((edge - 0.04) / max(s.way * px / abs(ZONE_ROW(s.body, 3).x), 1e-5) + 0.5, 0.0, 1.0));
		ALBEDO = min(col, vec3(1.0));
		DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(v_ray), s.way);
	}
}
