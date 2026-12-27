// The floor in the curved zone hides what the light passes it on the way to, over the floor or not. Under foveation the
// mesh's own pixels ask the foveation texture how far the floor is there: the quad that shows it covers the whole view,
// and writing its depth instead costs the headset the early depth test, so half a millisecond a frame
// (docs/geometry.md, «Фовеация»). Without foveation the quad does write it (floor.gdshaderinc).
#include "res://shaders/fov_texel.gdshaderinc"
uniform bool floor_hides = false;   // Renderer: foveation on and the floor in the zone
uniform sampler2DArray fov_tex : filter_linear, repeat_disable;
uniform sampler2D fov_warp : filter_nearest, repeat_disable;   // as floor_sample.gdshader's
varying vec3 v_way;                 // from the eye to the point, in the camera's space: as long as the light's way

bool floor_before(vec2 pixel, int v) {
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	return length(v_way) > textureLod(fov_tex, vec3(fov_texel(pixel - w0.xy, w0, w1) / w1.zw, float(v)), 0.0).a;
}
