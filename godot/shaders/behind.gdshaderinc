// Whether the floor's quad shows something in front of what is being drawn. The floor, the bodies in the
// curved zone and those out of it seen through it are only colour on that quad (floor_sample.gdshader), drawn
// last and on the far plane: the depth buffer never holds them. The texture it is drawn from has the light's
// way to what it shows: one read a pixel, of the texel it is in. Between texels the way must not be
// filtered as the colour is: with the sky's 65000 m in it a body's edge would hide nothing. Writing it as the
// quad's depth instead costs the headset the early depth test, so half a millisecond a frame.
// The includer writes BEHIND_VERTEX in vertex() (Godot lets only that write a varying). In fragment(), way being the
// light's way to what it draws there, BEHIND(way) is true behind anything there, for the field lines and the pointing
// beams, and BEHIND_ZONE(way) behind a body in the zone, for the bodies seen straight: such a one may stick out of
// it. Theirs is below nought in the texture. The floor would eat into what stands on it, as its texels are coarse.
#include "res://shaders/fov_sample.gdshaderinc"
// how much nearer, as a share of the way: the texture's half floats are off by 0.05 %, and what
// stands on the floor must not go under it by that
const float BEHIND_NEARER = 0.002;
varying flat vec4 v_w0;         // this eye's first two texels of fov_warp
varying flat vec4 v_w1;
#define BEHIND_VERTEX \
	v_w0 = texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0); \
	v_w1 = texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0);
#define BEHIND_WAY (texelFetch(fov_tex, ivec3(ivec2(fov_place(FRAGCOORD.xy - v_w0.xy, v_w0, v_w1)), int(VIEW_INDEX)), 0).a)
#define BEHIND(way) (abs(BEHIND_WAY) < (way) * (1.0 - BEHIND_NEARER))
#define BEHIND_ZONE(way) (behind_zone(BEHIND_WAY, way))
bool behind_zone(float shown, float way) { return shown < 0.0 && -shown < way * (1.0 - BEHIND_NEARER); }
