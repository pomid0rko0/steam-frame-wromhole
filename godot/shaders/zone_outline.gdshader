shader_type spatial;
// Where the foveation texture's texels are wider than the pixels, the outlines of the bodies in the curved zone and images
// thinner than a texel: over the floor's quad, in the squares between four texels' middles that foveation's ZONE_CELLS listed,
// the colours found by a ray a pixel (zone_passes.gdshaderinc). At the depth of the light's way to the body, so
// that it and the bodies seen straight hide one another by the pixel.
// The mesh (Renderer._outline_mesh): OUTLINE_QUADS squares an instance, VERTEX.xy the corner, VERTEX.z which of them.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/layout.gdshaderinc"
#include "res://shaders/view.gdshaderinc"
#include "res://shaders/fov_sample.gdshaderinc"
uniform sampler2D zone_cells : filter_nearest, repeat_disable;
uniform sampler2D zone_pixels : filter_nearest, repeat_disable;

varying vec3 v_ray;             // the pixel's ray in the camera's space
varying flat vec4 v_of;         // the square's first pixel, how many rays it is across, how many pixels a ray is for each way
varying flat float v_to;        // and the first one's place in zone_pixels, by eights
varying flat float v_clear;     // over nought: none of its four texels shows a body

void vertex() {
	int k = OUTLINE_QUADS * INSTANCE_ID + int(VERTEX.z + 0.5), v = int(VIEW_INDEX);
	vec4 cell = texelFetch(zone_cells, ivec2(k % 256, k / 256), 0), w0 = texelFetch(fov_warp, ivec2(0, v), 0);
	vec4 w1 = texelFetch(fov_warp, ivec2(1, v), 0), pic = texelFetch(fov_warp, ivec2(2, v), 0);
	// this frame's (its stamp), and this eye's
	POSITION = vec4(2.0, 2.0, 0.0, 1.0);
	if (floor(cell.w / 64.0) == pic.z && int(cell.y) % 2 == v) {
		// the corner is a texel's middle: back through the warp (docs/geometry.md, «Фовеация»)
		vec2 q = vec2(mod(cell.x, 4096.0), floor(cell.x / 4096.0)) + 0.5 + VERTEX.xy - w0.zw;
		float rho = length(q), t = w1.y * max(rho - w1.x, 0.0);
		vec2 clip = (q * (rho > w1.x ? (w1.x + sinh(t) / w1.y) / rho : 1.0) + w0.xy) / pic.xy * 2.0 - 1.0;
		POSITION = vec4(clip, 0.0, 1.0);
		v_ray = geo_view_rays(PROJECTION_MATRIX) * vec3(clip, 1.0);
		v_clear = cell.z < 0.0 ? 1.0 : 0.0;
		float first = abs(cell.z) - v_clear;
		v_of = vec4(mod(first, 4096.0), floor(first / 4096.0), float(int(cell.w) / 2 % 32), float(1 + int(cell.w) % 2));
		v_to = float(int(cell.y) / 2);
	}
}

void fragment() {
	ivec2 p = (ivec2(FRAGCOORD.xy) - ivec2(v_of.xy)) / int(v_of.w);
	int at = 8 * int(v_to) + p.y * int(v_of.z) + clamp(p.x, 0, int(v_of.z) - 1);
	vec4 seen = texelFetch(zone_pixels, ivec2(at % OUTLINE_ACROSS, at / OUTLINE_ACROSS), 0);
	// (the floor's quad has the background there)
	if (v_clear > 0.0 && seen.a <= 0.0) discard;
	ALBEDO = seen.rgb;
	DEPTH = seen.a > 0.0 ? view_depth(PROJECTION_MATRIX, EYE_OFFSET, normalize(v_ray), seen.a) : 0.0;
}
