// Whether what the floor's quad shows is in front of what is being drawn. The floor in the curved zone, and the bodies out in the
// flat universes seen through it, are only colour on that quad (floor_sample.gdshader), drawn last and on the far plane: the depth
// buffer never holds them, and writing it there costs the headset the early depth test, so half a millisecond a frame.
// The texture the quad is drawn from has the light's way to what it shows, below nought to a body (fov_sample.gdshaderinc). Bodies seen straight are
// meshes, and the depth test orders them.
// What is itself under the floor the includer drops by its height (v_h). The ways do not tell: next to the floor those to it and to a thing on it
// are all but the same, and any slack that keeps the thing whole over the floor shows as much of it below.
#include "res://shaders/fov_sample.gdshaderinc"
#ifdef BEHIND_BY_ITSELF
// A body in the zone, by its own way. (It takes fov_warp's two texels when it needs them: varyings would keep registers through all its way to there, and with
// those the headset has fewer pixels under way at once)
// One read a pixel, of the four texels its colour is mixed of. The ways must not be filtered as that is: with the sky's 65000 m in one a body's edge would hide
// nothing. So each says how much nearer it is, up to a tenth of the way, by its share of the colour: over one surface that is where the two really cross, and at its
// edge what half of the colour hides is hidden.
// how much nearer besides, as a share of the way: the texture's half floats are off by 0.05 %, and a body that is partly under the floor shows that much of it
const float BEHIND_NEARER = 0.001;
const float BEHIND_FAR = 0.1;
// p: the pixel (FRAGCOORD.xy). In y, by the floor and by the bodies out in the flat universes; in x by those alone (a hand's ball before a body that sticks out of the zone): what hides
// a body where the pixel's own ray does not come to the floor before it (zone_floor_may), though a texel's ray next to it does, past the edge of the zone or on another turn round the throat
bvec2 behind(vec2 p, int v, float way) {
	vec4 w0 = texelFetch(fov_warp, ivec2(0, v), 0), w1 = texelFetch(fov_warp, ivec2(1, v), 0);
	vec2 at = fov_place(p - w0.xy, w0, w1) - 0.5, corner = floor(at), f = at - corner, g = 1.0 - f;
	vec4 far = textureGather(fov_tex, vec3((corner + 1.0) / vec2(textureSize(fov_tex, 0).xy), float(v)), 3);
	vec4 share = vec4(g.x * f.y, f.x * f.y, f.x * g.y, g.x * g.y), nearer = clamp(way * (1.0 - BEHIND_NEARER) - abs(far), -BEHIND_FAR * way, BEHIND_FAR * way);
	return greaterThan(vec2(dot(share, mix(nearer, vec4(-BEHIND_FAR * way), greaterThanEqual(far, vec4(0.0)))), dot(share, nearer)), vec2(0.0));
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
	float to = abs(texelFetch(fov_tex, at, 0).a), near = way * (1.0 - BEHIND_NEARER);
	if (to >= near) return false;
	const ivec3 X = ivec3(1, 0, 0), Y = ivec3(0, 1, 0);
	vec4 next = abs(abs(vec4(texelFetch(fov_tex, at + X, 0).a, texelFetch(fov_tex, at - X, 0).a, texelFetch(fov_tex, at + Y, 0).a, texelFetch(fov_tex, at - Y, 0).a)) - to);
	return to + min(next.x, next.y) + min(next.z, next.w) < near;
}
#define BEHIND(way) behind_quad(way, FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX))
#endif
