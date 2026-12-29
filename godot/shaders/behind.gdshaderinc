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
// how much nearer, as a share of the way. A body: the texture's half floats are off by 0.05 %. The floor: what stands on it
// must not go under it, and a field line's flat piece has its way straight between its corners, up to 0.8 % more than the
// light's next to the photon sphere (a row of a line's pixels was gone there)
const float BEHIND_NEARER = 0.002;
const float BEHIND_FLOOR_NEARER = 0.01;
varying flat vec4 v_w0;         // this eye's first two texels of fov_warp
varying flat vec4 v_w1;
#define BEHIND_VERTEX \
	v_w0 = texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0); \
	v_w1 = texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0);
// Where the texels are wider than the pixels, a body's outline is drawn by the pixel at its own depth (zone_outline.gdshader):
// there it hides nothing here, only where all four texels round the pixel show it.
bool behind_shown(vec2 q, vec4 w0, vec4 w1, int v, float way, bool zone_only) {
	vec2 at = fov_place(q, w0, w1);
	float a = texelFetch(fov_tex, ivec3(ivec2(at), v), 0).a;
	if (a >= 0.0) return !zone_only && a < way * (1.0 - BEHIND_FLOOR_NEARER);
	way *= 1.0 - BEHIND_NEARER;
	if (-a >= way || w1.y * (length(q) - w1.x) < 0.02) return -a < way;        // (zone_passes.gdshaderinc, ZONE_COARSE)
	ivec3 low = ivec3(ivec2(floor(at - 0.5)), v);
	for (int k = 0; k < 4; k++) if (texelFetch(fov_tex, low + ivec3(k & 1, k >> 1, 0), 0).a >= 0.0) return false;
	return true;
}
#define BEHIND(way) behind_shown(FRAGCOORD.xy - v_w0.xy, v_w0, v_w1, int(VIEW_INDEX), way, false)
#define BEHIND_ZONE(way) behind_shown(FRAGCOORD.xy - v_w0.xy, v_w0, v_w1, int(VIEW_INDEX), way, true)
