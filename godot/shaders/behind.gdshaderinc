// Whether the floor's quad shows something in front of what is being drawn. The floor and the bodies out of the
// curved zone seen through it are only colour on that quad (floor_sample.gdshader), drawn
// last and on the far plane: the depth buffer never holds them. The texture it is drawn from has the light's
// way to what it shows. Writing it as the
// quad's depth instead costs the headset the early depth test, so half a millisecond a frame.
// One read a pixel, of the four texels its colour is mixed of. The ways must not be
// filtered as that is: with the sky's 65000 m in one a body's edge would hide nothing. So each says how much nearer it is, up to a tenth of the way, by its share of
// the colour: over one surface that is where the two really cross, and at its edge what half of the colour hides is hidden.
// The includer writes BEHIND_VERTEX in vertex() (Godot lets only that write a varying). In fragment(), way being the
// light's way to what it draws there, BEHIND(way) is true behind anything there. (BEHIND_BY_ITSELF, a body in the zone: it has no varyings left,
// and asks behind() by its own.)
#include "res://shaders/fov_sample.gdshaderinc"
// how much nearer, as a share of the way: the texture's half floats are off by 0.05 %. A field line's flat piece has its way straight between its corners, up to
// 0.8 % more than the light's next to the photon sphere (a row of a line's pixels was gone there); a body that is partly under the floor would show that much of it
#ifdef BEHIND_BY_ITSELF
const float BEHIND_NEARER = 0.001;
#else
const float BEHIND_NEARER = 0.01;
#endif
const float BEHIND_FAR = 0.1;
// p: the pixel (FRAGCOORD.xy); w0, w1: eye v's first two texels of fov_warp
#ifdef BEHIND_BY_ITSELF
// The picture breaks at two circles round the eye's direction off the throat: at the zone's edge, and where the rays wind round the throat for ever. A texel past one
// of them from the pixel shows what the pixel's ray does not come near (the floor under a throat that is all over it, say), and has no say. t and along: the pixel's
// ray across that direction and along it, tx, ax and ty, ay how much more of these the next pixel to the right has and the next one down. breaks: the circles' cosines
bool behind(vec2 p, vec4 w0, vec4 w1, int v, float way, vec4 t, float along, vec4 tx, float ax, vec4 ty, float ay, vec2 breaks) {
	vec2 q = p - w0.xy, at = fov_place(q, w0, w1) - 0.5, corner = floor(at), f = at - corner, g = 1.0 - f;
	vec4 far = textureGather(fov_tex, vec3((corner + 1.0) / vec2(textureSize(fov_tex, 0).xy), float(v)), 3), share = vec4(g.x * f.y, f.x * f.y, f.x * g.y, g.x * g.y);
	// how many pixels a texel is, along the way from the gaze and across it (fov_place)
	float r = max(length(q), 1e-3), coarse = w1.y * max(r - w1.x, 0.0), wide = sqrt(1.0 + coarse * coarse), high = r / max(length(at + 0.5 - w0.zw), 1e-3);
	q /= r;
	bvec2 own = greaterThan(vec2(along), breaks * sqrt(dot(t, t) + along * along));
	for (int i = 0; i < 4; i++) {
		vec2 to = vec2(i == 1 || i == 2 ? 1.0 : 0.0, i < 2 ? 1.0 : 0.0) - f;
		to = to * high + q * (dot(q, to) * (wide - high));
		vec4 t_ = t + to.x * tx + to.y * ty;
		float along_ = along + to.x * ax + to.y * ay;
		if (any(notEqual(greaterThan(vec2(along_), breaks * sqrt(dot(t_, t_) + along_ * along_)), own))) share[i] = 0.0;
	}
	return dot(share, clamp(way * (1.0 - BEHIND_NEARER) - far, -BEHIND_FAR * way, BEHIND_FAR * way)) > 0.0;
}
#else
bool behind(vec2 p, vec4 w0, vec4 w1, int v, float way) {
	vec2 at = fov_place(p - w0.xy, w0, w1) - 0.5, corner = floor(at), f = at - corner, g = 1.0 - f;
	vec4 far = textureGather(fov_tex, vec3((corner + 1.0) / vec2(textureSize(fov_tex, 0).xy), float(v)), 3);
	return dot(vec4(g.x * f.y, f.x * f.y, f.x * g.y, g.x * g.y), clamp(way * (1.0 - BEHIND_NEARER) - far, -BEHIND_FAR * way, BEHIND_FAR * way)) > 0.0;
}
varying flat vec4 v_w0;
varying flat vec4 v_w1;
#define BEHIND_VERTEX \
	v_w0 = texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0); \
	v_w1 = texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0);
#define BEHIND(way) behind(FRAGCOORD.xy, v_w0, v_w1, int(VIEW_INDEX), way)
#endif
