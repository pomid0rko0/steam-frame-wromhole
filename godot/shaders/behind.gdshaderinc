// Whether what the floor's quad shows is in front of what is being drawn. The floor in the curved zone, the bodies out in the
// flat universes seen through it, and the gravity view's field lines are only colour on that quad (floor_sample.gdshader), drawn last and on the far plane: the depth
// buffer never holds them, and writing it there costs the headset the early depth test, so half a millisecond a frame.
// The texture the quad is drawn from has the light's way to the floor, the sky or the body it shows (fov_sample.gdshaderinc), below nought where a line covers any of the texel. Bodies seen straight and those in
// the zone are meshes, and the depth test orders them.
// What is itself under the floor the includer drops by its height (v_h). The ways do not tell: next to the floor those to it and to a thing on it
// are all but the same, and any slack that keeps the thing whole over the floor shows as much of it below.
// LINES: the program for while the field lines are shown (Renderer.with_lines). With none there, a program that could tell them too, by a number given to it, costs the headset 0.08 ms of a frame
// with two balls in the hands: the code it goes round has its registers, its waits and its inputs all the same.
#include "res://shaders/fov_sample.gdshaderinc"
#ifdef LINES
uniform sampler2DArray line_tex : filter_nearest, repeat_disable;     // what the lines bring to each such texel, how much of it they cover and the way to them (field_lines.gdshaderinc's line_img)
#endif
#if defined(ZONE) && !defined(LINES)
// A body in the zone stands on the floor, and may stick out past what else the quad shows. Between texels the way is filtered as the colour
// is, or the line where they meet would be as jagged as the texels are coarse. to: from the eye to the
// point, as long as the light's way.
// Only the floor can be in front of it there. The sky and the bodies out in the flat universes are past the zone, and its own images past the
// meshes' come later on the same ray (docs/geometry.md, «Хвост»). So with the floor under the zone there is nothing to ask,
// and a dozen toys in the throat do not pay for it.
bool behind_background(vec3 to, vec2 pixel, int v) {
	if (g_lift >= g_prof2.x) return false;
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	return length(to) > textureLod(fov_tex, vec3(fov_place(pixel - w0.xy, w0, w1) / w1.zw, float(v)), 0.0).a;
}
#elif !defined(BEAM)
// A body where a field line may be before it, in the zone or seen straight. ground: so may the floor, in the zone; where it is, before is true.
// Each of the four texels a pixel mixes says by its share how much nearer the floor is or how much further, up to a tenth of the way. (The ways themselves must not be mixed: one far nearer in
// one of them says nothing of the others.) Over one surface that is where the two really meet, as smooth as the colour, and at an edge it is where half of the colour is.
// A line has no such edge: it is a texel or two wide, so a pixel that were all the line's or all the body's would leave it in teeth as long as the texels, and torn where none has half of a pixel.
// The body is mixed with it as the floor is: what the lines before it bring of the colour is the result's, and in .a how much of the pixel they cover.
mediump vec4 lines_before(vec3 to, bool ground, vec2 pixel, int v, out bool before) {
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	vec2 at = fov_place(pixel - w0.xy, w0, w1);
	vec2 corner = floor(at - 0.5);
	mediump vec2 f = at - 0.5 - corner;
	vec3 place = vec3((corner + 1.0) / w1.zw, float(v));
	float one = inversesqrt(dot(to, to));
	vec4 there = textureGather(fov_tex, place, 3) * one;
	mediump vec4 share = vec4(1.0 - f.x, f.x, f.x, 1.0 - f.x) * vec4(f.y, f.y, 1.0 - f.y, 1.0 - f.y);
	before = ground && dot(share, clamp(5.0 - 5.0 * abs(there), -0.5, 0.5)) > 0.0;
	if (min(min(there.x, there.y), min(there.z, there.w)) >= 0.0) return vec4(0.0);
	vec4 way = textureGather(line_tex, place, 1);
	share *= vec4(lessThan(there, vec4(0.0))) * vec4(lessThan(way * one, vec4(1.0)));
	uvec4 line = uvec4(textureGather(line_tex, place, 0)) | (floatBitsToUint(way) << uvec4(24u));
	mediump vec4 a = unpackUnorm4x8(line.x), b = unpackUnorm4x8(line.y), c = unpackUnorm4x8(line.z), d = unpackUnorm4x8(line.w);
	return share.x * a + share.y * b + share.z * c + share.w * d;
}
#else
// For the pointing beams, by the texel a fragment is in: filtered with the sky's 65000 m a body's edge would hide
// nothing. They end on the floor, are flat pieces of images that bend, up to a pixel off them, and the texel's ray is up to half a texel beside theirs. So
// the way there counts to within what it changes by to the next texel, along x and along y, on the side where it changes less (past a body's edge it leaps):
// with no slack the beams end in the air over the floor, by as much as the texels are coarse. A field line, a texel or two wide, says it by itself: where it covers the most of the texel.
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
	const ivec3 X = ivec3(1, 0, 0), Y = ivec3(0, 1, 0);
#ifdef LINES
	if (to < 0.0) {
		float line = texelFetch(line_tex, at, 0).y;
		if (line < near && (floatBitsToUint(line) & 255u) > 127u) return true;
		to = -to;
	}
#endif
	if (to >= near) return false;
	vec4 next = vec4(texelFetch(fov_tex, at + X, 0).a, texelFetch(fov_tex, at - X, 0).a, texelFetch(fov_tex, at + Y, 0).a, texelFetch(fov_tex, at - Y, 0).a);
#ifdef LINES
	next = abs(next);
#endif
	next = abs(next - to);
	return to + min(next.x, next.y) + min(next.z, next.w) < near;
}
#define BEHIND(way) behind_quad(way, FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX))
#endif
