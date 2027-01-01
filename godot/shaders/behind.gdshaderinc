// Whether what the floor's quad shows is in front of what is being drawn. The floor in the curved zone, the bodies out in the
// flat universes seen through it, and the gravity view's field lines are only colour on that quad (floor_sample.gdshader), drawn last and on the far plane: the depth
// buffer never holds them, and writing it there costs the headset the early depth test, so half a millisecond a frame.
// The texture the quad is drawn from has the light's way to the floor, the sky or the body it shows (fov_sample.gdshaderinc), below nought to a body and where a line covers any of the texel:
// then its last digit is one, and line_tex tells of the line and whether there is a body behind it. Bodies seen straight and those in the zone are meshes, and the depth test orders them.
// What is itself under the floor the includer drops by its height (v_h). The ways do not tell: next to the floor those to it and to a thing on it
// are all but the same, and any slack that keeps the thing whole over the floor shows as much of it below.
// LINES: the program for while the field lines are shown (Renderer.with_lines). With none there, a program that could tell them too, by a number given to it, costs the headset 0.08 ms of a frame
// with two balls in the hands: the code it goes round has its registers, its waits and its inputs all the same.
#include "res://shaders/fov_sample.gdshaderinc"
#ifdef LINES
uniform sampler2DArray line_tex : filter_nearest, repeat_disable;     // what the lines bring to each such texel, how much of it they cover and the way to them (field_lines.gdshaderinc's line_img)
// Which of four of the texture's ways are of a texel that a line covers some of
bvec4 lines_there(vec4 far) {
	uvec2 last = uvec2(packHalf2x16(far.xy), packHalf2x16(far.zw));
	return notEqual(uvec4(last.x & 0x8001u, last.x >> 16u & 0x8001u, last.y & 0x8001u, last.y >> 16u & 0x8001u) / 0x8001u, uvec4(0u));
}
#endif
#ifndef BEAM
// The four texels that a pixel's colour is mixed of, at (x, y) in the picture of eye v: where they are, and each one's share. Both bodies below ask for each by itself. The ways must not be mixed: with the
// sky's 65000 m in one a body's edge would hide nothing
vec3 behind_four(vec2 pixel, int v, out mediump vec4 share) {
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	vec2 at = fov_place(pixel - w0.xy, w0, w1) - 0.5, corner = floor(at);
	mediump vec2 f = at - corner, g = 1.0 - f;
	share = vec4(g.x * f.y, f.x * f.y, f.x * g.y, g.x * g.y);
	return vec3((corner + 1.0) / w1.zw, float(v));
}
#ifdef LINES
// What the lines before a body way metres on bring to the pixel's colour, and in .a how much of it they cover. A line has no such edge as a floor or a body has, where a pixel is the one's or the other's: it is a
// texel or two wide, and so it would be left in teeth as long as the texels, and torn where none has half of a pixel. The body is mixed with it as the floor is.
// there: where there is any (lines_there); what: of the lines the red, green and blue, and if they are over a body in the texture one less than nought less that
mediump vec4 lines_over(vec3 place, mediump vec4 share, bvec4 there, vec4 what, float way) {
	vec4 to = textureGather(line_tex, place, 1);
	share *= vec4(there) * vec4(lessThan(to, vec4(way)));
	uvec4 line = uvec4(abs(what) - vec4(lessThan(what, vec4(0.0)))) | (floatBitsToUint(to) << uvec4(24u));
	mediump vec4 a = unpackUnorm4x8(line.x), b = unpackUnorm4x8(line.y), c = unpackUnorm4x8(line.z), d = unpackUnorm4x8(line.w);
	return share.x * a + share.y * b + share.z * c + share.w * d;
}
#endif
#endif
#ifdef BEHIND_BY_ITSELF
// A body in the zone, by its own way. (It takes fov_warp's two texels when it needs them: varyings would keep registers through all its way to there, and with
// those the headset has fewer pixels under way at once)
// Each of the four says how much nearer it is, up to a tenth of the way, by its share of the colour: over one surface that is where the two really cross, and at its
// edge what half of the colour hides is hidden.
// how much nearer besides, as a share of the way: the texture's half floats are off by 0.05 %, and a body that is partly under the floor shows that much of it
const float BEHIND_NEARER = 0.001;
const float BEHIND_FAR = 0.1;
// p: the pixel (FRAGCOORD.xy). In y, by the floor and by the bodies out in the flat universes; in x by those alone (a hand's ball before a body that sticks out of the zone): what hides
// a body where the pixel's own ray does not come to the floor before it (zone_floor_may), though a texel's ray next to it does, past the edge of the zone or on another turn round the throat.
// line: lines_over (nought of a program without them)
bvec2 behind(vec2 p, int v, float way, out mediump vec4 line) {
	mediump vec4 share;
	vec3 place = behind_four(p, v, share);
	vec4 far = textureGather(fov_tex, place, 3), nearer = clamp(way * (1.0 - BEHIND_NEARER) - abs(far), -BEHIND_FAR * way, BEHIND_FAR * way);
	bvec4 body = lessThan(far, vec4(0.0));
	line = vec4(0.0);
#ifdef LINES
	bvec4 there = lines_there(far);
	if (any(there)) {
		vec4 what = textureGather(line_tex, place, 0);
		line = lines_over(place, share, there, what, way);
		body = lessThan(mix(far, what, there), vec4(0.0));
	}
#endif
	return greaterThan(vec2(dot(share, mix(vec4(-BEHIND_FAR * way), nearer, body)), dot(share, nearer)), vec2(0.0));
}
#elif !defined(BEAM)
// A body seen straight: only a field line may be before it
mediump vec4 lines_before(float way, vec2 pixel, int v) {
	mediump vec4 share;
	vec3 place = behind_four(pixel, v, share);
	bvec4 there = lines_there(textureGather(fov_tex, place, 3));
	if (!any(there)) return vec4(0.0);
	return lines_over(place, share, there, textureGather(line_tex, place, 0), way);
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
	if (lines_there(vec4(to)).x) {
		float line = texelFetch(line_tex, at, 0).y;
		if (line < near && (floatBitsToUint(line) & 255u) > 127u) return true;
	}
#endif
	to = abs(to);
	if (to >= near) return false;
	vec4 next = abs(abs(vec4(texelFetch(fov_tex, at + X, 0).a, texelFetch(fov_tex, at - X, 0).a, texelFetch(fov_tex, at + Y, 0).a, texelFetch(fov_tex, at - Y, 0).a)) - to);
	return to + min(next.x, next.y) + min(next.z, next.w) < near;
}
#define BEHIND(way) behind_quad(way, FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX))
#endif
