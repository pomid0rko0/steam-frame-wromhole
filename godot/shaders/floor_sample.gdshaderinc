// The foveation texture (floor_sample.gdshader, floor_sample_in_zone.gdshader) holds linear display
// colour and the path length to the surface at each sample. The quad projects it with the same
// camera as the full-resolution meshes, using each eye's warp (foveation.gd). With FLOOR_IN_ZONE
// it writes depths, as floor.gdshaderinc does.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/view.gdshaderinc"

varying vec3 v_ray;
uniform sampler2DArray fov_tex : filter_linear, repeat_disable;
uniform sampler2D fov_warp : filter_nearest, repeat_disable;   // per eye (a row): (g, c), (r0, m, texels across, down), (pixels across, down) (foveation.gd)
uniform bool fov_probe = false;    // tests: how far from its place each pixel took its colour (foveation.gd's probe)

varying vec2 v_q;               // the pixel's place from g, in pixels
varying flat vec4 v_w0;         // this eye's (g, c)
varying flat vec4 v_w1;         // its (r0, m, the texels across, down)

void vertex() {
	// a quad over the whole view at the far plane (reversed depth: 0)
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
	v_ray = geo_view_rays(PROJECTION_MATRIX) * vec3(VERTEX.xy, 1.0);
	int v = int(VIEW_INDEX);
	v_w0 = texelFetch(fov_warp, ivec2(0, v), 0);
	v_w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	v_q = (VERTEX.xy * 0.5 + 0.5) * texelFetch(fov_warp, ivec2(2, v), 0).xy - v_w0.xy;
}

void fragment() {
	// the pixel r from g: at c + (p - g) F(r) / r in the texture
	vec2 q = v_q;
	float r = length(q);
	float k = r > v_w1.x ? (v_w1.x + asinh(v_w1.y * (r - v_w1.x)) / v_w1.y) / r : 1.0;
	vec4 t = textureLod(fov_tex, vec3((v_w0.zw + k * q) / v_w1.zw, float(VIEW_INDEX)), 0.0);
	ALBEDO = t.rgb;
#ifdef FLOOR_IN_ZONE
	// Length in metres, with the sky at the far limit (FOV_SKY).
	DEPTH = t.a >= 65000.0 || fov_probe ? 0.0 : view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(v_ray), t.a);
#endif
	if (fov_probe) {
		// the place the texture holds there (phases over 256 pixels, foveation.gdshaderinc's
		// FOV_PROBE) against this pixel's own: blue, and red by the larger error, 0.5 px full
		vec2 e = vec2(atan(t.y, t.x), atan(t.w, t.z)) - 6.2831853 * (q + v_w0.xy) / 256.0;
		e = mod(e + 3.14159265, 6.2831853) - 3.14159265;
		ALBEDO = vec3(min(max(abs(e.x), abs(e.y)) * 256.0 / 6.2831853 / 0.5, 1.0), 0.0, 1.0);
	}
}
