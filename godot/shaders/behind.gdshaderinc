// Whether the floor's quad shows something in front of what is being drawn. The floor and the bodies out of the
// curved zone seen through it are only colour on that quad (floor_sample.gdshader), drawn
// last and on the far plane: the depth buffer never holds them. The texture it is drawn from has the light's
// way to what it shows: one read a pixel, of the texel it is in. Between texels the way must not be
// filtered as the colour is: with the sky's 65000 m in it a body's edge would hide nothing. Writing it as the
// quad's depth instead costs the headset the early depth test, so half a millisecond a frame.
// The includer writes BEHIND_VERTEX in vertex() (Godot lets only that write a varying). In fragment(), way being the
// light's way to what it draws there, BEHIND(way) is true behind anything there. (BEHIND_BY_ITSELF: it has no varyings left,
// and asks behind() by its own.)
#include "res://shaders/fov_sample.gdshaderinc"
// how much nearer, as a share of the way. The texture's half floats are off by 0.05 %, what stands on the floor
// must not go under it, and a field line's flat piece has its way straight between its corners, up to 0.8 % more than the
// light's next to the photon sphere (a row of a line's pixels was gone there)
const float BEHIND_NEARER = 0.01;
// p: the pixel (FRAGCOORD.xy); w0, w1: eye v's first two texels of fov_warp
bool behind(vec2 p, vec4 w0, vec4 w1, int v, float way) {
	return texelFetch(fov_tex, ivec3(ivec2(fov_place(p - w0.xy, w0, w1)), v), 0).a < way * (1.0 - BEHIND_NEARER);
}
#ifndef BEHIND_BY_ITSELF
varying flat vec4 v_w0;
varying flat vec4 v_w1;
#define BEHIND_VERTEX \
	v_w0 = texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0); \
	v_w1 = texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0);
#define BEHIND(way) behind(FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX), way)
#endif
