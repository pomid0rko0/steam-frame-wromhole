// Whether what the floor's quad shows is in front of what is being drawn. The floor in the curved zone, and the bodies out in the
// flat universes seen through it, are only colour on that quad (floor_sample.gdshader), drawn last and on the far plane: the depth
// buffer never holds them, and writing it there costs the headset the early depth test, so half a millisecond a frame.
// The texture the quad is drawn from has the light's way to what it shows (fov_sample.gdshaderinc). Bodies seen straight and those in
// the zone are meshes, and the depth test orders them.
// What is itself under the floor the includer drops by its height (v_h). The ways do not tell: next to the floor those to it and to a thing on it
// are all but the same, and any slack that keeps the thing whole over the floor shows as much of it below.
#include "res://shaders/fov_sample.gdshaderinc"
#ifdef ZONE
// A body in the zone stands on the floor, and may stick out past what else the quad shows. Between texels the way is filtered as the colour
// is, or the line where they meet would be as jagged as the texels are coarse. to: from the eye to the
// point, as long as the light's way.
// TRIAL: OFF asks only with the floor in the zone (main's floor_hides), FLAT has the eye's two rows from the vertices
#ifdef TRIAL_OFF
uniform bool floor_hides = false;
#define TRIAL_ASKS floor_hides &&
#else
#define TRIAL_ASKS
#endif
#ifdef TRIAL_FLAT
varying flat vec4 v_w0;
varying flat vec4 v_w1;
#define TRIAL_ROWS v_w0, v_w1
#else
#define TRIAL_ROWS texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0), texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0)
#endif
bool behind_background(vec3 to, vec2 pixel, vec4 w0, vec4 w1, int v) {
	return length(to) > textureLod(fov_tex, vec3(fov_place(pixel - w0.xy, w0, w1) / w1.zw, float(v)), 0.0).a;
}
#else
// For the field lines and the pointing beams, by the texel a fragment is in: filtered with the sky's 65000 m a body's edge would hide
// nothing. They end on the floor, are flat pieces of images that bend, up to a pixel off them, and the texel's ray is up to half a texel beside theirs. So
// the way there counts to within what it changes by to the next texel, along x and along y, on the side where it changes less (past a body's edge it leaps):
// with no slack the lines end in the air over the floor, by as much as the texels are coarse.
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
#ifdef TRIAL_ONE
	return true;
#endif
	const ivec3 X = ivec3(1, 0, 0), Y = ivec3(0, 1, 0);
	vec4 next = abs(vec4(texelFetch(fov_tex, at + X, 0).a, texelFetch(fov_tex, at - X, 0).a, texelFetch(fov_tex, at + Y, 0).a, texelFetch(fov_tex, at - Y, 0).a) - to);
	return to + min(next.x, next.y) + min(next.z, next.w) < near;
}
#define BEHIND(way) behind_quad(way, FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX))
#endif
