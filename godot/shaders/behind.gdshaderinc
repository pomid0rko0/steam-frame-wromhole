// Whether what the floor's quad shows is in front of what is being drawn. The floor in the curved zone, the bodies out in the
// flat universes seen through it, and the gravity view's field lines are only colour on that quad (floor_sample.gdshader), drawn last and on the far plane: the depth
// buffer never holds them, and writing it there costs the headset the early depth test, so half a millisecond a frame.
// The texture the quad is drawn from has the light's way to what it shows (fov_sample.gdshaderinc), below nought to a line. Bodies seen straight and those in
// the zone are meshes, and the depth test orders them.
// What is itself under the floor the includer drops by its height (v_h). The ways do not tell: next to the floor those to it and to a thing on it
// are all but the same, and any slack that keeps the thing whole over the floor shows as much of it below.
#include "res://shaders/fov_sample.gdshaderinc"
uniform bool behind_lines = false;      // the field lines are shown (Renderer.set_gravity_view)
#ifndef BEAM
// A body, in the curved zone (ZONE) or seen straight, as long a way off as the light's: to, from the eye to the point. By the four texels its colour would be mixed of there, each by
// its share. The ways themselves must not be mixed as the colours are: with the sky's 65000 m in one, or with one of a line far nearer, that says nothing. So each says how much
// nearer or further it is, up to a tenth of the way: over one surface that is where the two really meet, as smooth as the colour, and at an edge it is where half of the colour is.
// Only the lines, and in a throat that the floor goes through the floor, can be in front of a body: the sky and the bodies out in the flat universes are past the zone, and its own
// images past the meshes' come later on the same ray (docs/geometry.md, «Хвост»). So without either (lines: one may be) there is nothing to ask,
// and a dozen toys in the throat, or one at the eyes, do not pay for it.
bool behind_background(vec3 to, bool lines, vec2 pixel, int v) {
#ifdef ZONE
	bool ground = g_lift < g_prof2.x;
#else
	const bool ground = false;
#endif
	if (!ground && !lines) return false;
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	vec2 at = fov_place(pixel - w0.xy, w0, w1) - 0.5, corner = floor(at), f = at - corner, g = 1.0 - f;
	vec4 there = textureGather(fov_tex, vec3((corner + 1.0) / w1.zw, float(v)), 3);
	if (!ground) there += step(vec4(0.0), there) * 1e6;
	float way = length(to);
	return dot(vec4(g.x * f.y, f.x * f.y, f.x * g.y, g.x * g.y), clamp(way - abs(there), -0.1 * way, 0.1 * way)) > 0.0;
}
#else
// For the pointing beams, by the texel a fragment is in: filtered with the sky's 65000 m a body's edge would hide
// nothing. They end on the floor, are flat pieces of images that bend, up to a pixel off them, and the texel's ray is up to half a texel beside theirs. So
// the way there counts to within what it changes by to the next texel, along x and along y, on the side where it changes less (past a body's edge it leaps):
// with no slack the beams end in the air over the floor, by as much as the texels are coarse. A field line, a texel or two wide, says it by itself.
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
	if (abs(to) >= near) return false;
	if (to < 0.0) return true;
	const ivec3 X = ivec3(1, 0, 0), Y = ivec3(0, 1, 0);
	vec4 next = abs(abs(vec4(texelFetch(fov_tex, at + X, 0).a, texelFetch(fov_tex, at - X, 0).a, texelFetch(fov_tex, at + Y, 0).a, texelFetch(fov_tex, at - Y, 0).a)) - to);
	return to + min(next.x, next.y) + min(next.z, next.w) < near;
}
#define BEHIND(way) behind_quad(way, FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX))
#endif
