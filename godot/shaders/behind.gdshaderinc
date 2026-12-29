// Whether what the floor's quad shows is in front of what is being drawn. The floor in the curved zone, and the bodies out in the
// flat universes seen through it, are only colour on that quad (floor_sample.gdshader), drawn last and on the far plane: the depth
// buffer never holds them, and writing it there costs the headset the early depth test, so half a millisecond a frame.
// The texture the quad is drawn from has the light's way to what it shows (fov_sample.gdshaderinc). Bodies seen straight and those in
// the zone are meshes, and the depth test orders them.
#include "res://shaders/fov_sample.gdshaderinc"
#ifdef ZONE
// A body in the zone stands on the floor, and may stick out past what else the quad shows. Between texels the way is filtered as the colour
// is, or the line where they meet would be as jagged as the texels are coarse. to: from the eye to the
// point, as long as the light's way.
bool behind_background(vec3 to, vec2 pixel, int v) {
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	return length(to) > textureLod(fov_tex, vec3(fov_place(pixel - w0.xy, w0, w1) / w1.zw, float(v)), 0.0).a;
}
#else
// For the field lines and the pointing beams, by the texel a fragment is in: filtered with the sky's 65000 m a body's edge would hide
// nothing. They end on the floor, and are flat pieces of images that bend, up to a pixel off them; next to the throat the way to the floor changes by a
// hundredth over that. So the way there counts to within what it changes by over a pixel, along x and along y: by the next texel's, on the side where it
// changes less (past a body's edge it leaps), over the pixels a texel spans there.
// The includer writes BEHIND_VERTEX in vertex() (Godot lets only that write a varying) and in fragment() discards where BEHIND(way) is true,
// way the light's way to what it draws there.
// how much nearer besides, as a share of the way: the texture's half floats are off by 0.05 %
const float BEHIND_NEARER = 0.002;
varying flat vec4 v_w0;         // this eye's first two texels of fov_warp
varying flat vec4 v_w1;
#define BEHIND_VERTEX \
	v_w0 = texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0); \
	v_w1 = texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0);
bool behind_quad(float way, vec2 pixel, vec4 w0, vec4 w1, int v) {
	ivec3 at = ivec3(ivec2(fov_place(pixel - w0.xy, w0, w1)), v);
	float to = texelFetch(fov_tex, at, 0).a, near = way * (1.0 - BEHIND_NEARER);
	if (to >= near) return false;
	const ivec3 X = ivec3(1, 0, 0), Y = ivec3(0, 1, 0);
	vec4 next = abs(vec4(texelFetch(fov_tex, at + X, 0).a, texelFetch(fov_tex, at - X, 0).a, texelFetch(fov_tex, at + Y, 0).a, texelFetch(fov_tex, at - Y, 0).a) - to);
	float past = w1.y * max(length(pixel - w0.xy) - w1.x, 0.0);     // docs/geometry.md, «Фовеация»: a texel is sqrt(1 + past^2) pixels long
	return to + (min(next.x, next.y) + min(next.z, next.w)) * inversesqrt(1.0 + past * past) < near;
}
#define BEHIND(way) behind_quad(way, FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX))
#endif
