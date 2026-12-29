// Whether the floor's quad shows something in front of what is being drawn, for the field lines and
// the pointing beams. The bodies out in the flat universes, seen through the curved zone, are only
// colour on that quad (floor.gdshaderinc), drawn last and on the far plane: the depth buffer never
// holds them, so a line far behind one would be drawn over it. Nor does it hold the floor, but for one
// that goes through the zone, without foveation (floor.gdshaderinc). What is itself under the floor the
// includer drops by its height (v_h): the ways to a line's end and to the floor there are all but the
// same, and a flat piece of a much bent image is off by more. Without foveation this then asks only for the
// light that goes under the floor on its way. Foveation's texture has the way to the floor too, and so a
// few pixels of a far image's end may go. Bodies seen straight and those in the zone are meshes, and the
// depth test orders them.
// The includer writes BEHIND_VERTEX(el, en, ex, ey, ez) in vertex(), this eye as geo_eye gives it,
// and in fragment() discards where BEHIND(way) is true, way the light's way to what it draws there
// (macros: Godot lets only vertex() write a varying). After geo.gdshaderinc and look.gdshaderinc.
//   FOV_SAMPLE (while foveation is on): the texture the quad is drawn from holds the light's way to
//     what it shows: one read a pixel, of the texel it is in. Between texels the way must not be
//     filtered as the colour is: with the sky's 65000 m in it a body's edge would hide nothing.
//   Else: the pixel's own ray through the zone, as floor.gdshaderinc follows it.
#ifdef FOV_SAMPLE
#include "res://shaders/fov_sample.gdshaderinc"
// how much nearer, as a share of the way: the texture's half floats are off by 0.05 %, and what
// stands on the floor must not go under it by that
const float BEHIND_NEARER = 0.002;
varying flat vec4 v_w0;         // this eye's first two texels of fov_warp
varying flat vec4 v_w1;
#define BEHIND_VERTEX(el, en, ex, ey, ez) \
	v_w0 = texelFetch(fov_warp, ivec2(0, int(VIEW_INDEX)), 0); \
	v_w1 = texelFetch(fov_warp, ivec2(1, int(VIEW_INDEX)), 0);
#define BEHIND(way) (texelFetch(fov_tex, ivec3(ivec2(fov_place(FRAGCOORD.xy - v_w0.xy, v_w0, v_w1)), int(VIEW_INDEX)), 0).a \
	< (way) * (1.0 - BEHIND_NEARER))
#else
#include "res://shaders/view.gdshaderinc"
#include "res://shaders/lens_uniforms.gdshaderinc"
#define LENS_PLANE_CULL
#include "res://shaders/lens.gdshaderinc"
varying flat vec4 v_be;         // this eye, and the ray of clip (x, y, 1), as floor.gdshaderinc has them
varying flat vec3 v_eye_r;
varying flat vec4 v_dx;
varying flat vec4 v_dy;
varying flat vec4 v_d0;
#define BEHIND_VERTEX(el, en, ex, ey, ez) \
	mat3 rays = geo_view_rays(PROJECTION_MATRIX); \
	v_be = vec4(en, el); \
	v_eye_r = vec3(geo_r(abs(el)), sqrt(geo_u(abs(el))), geo_dr(abs(el))); \
	v_dx = rays[0].x * ex + rays[0].y * ey + rays[0].z * ez; \
	v_dy = rays[1].x * ex + rays[1].y * ey + rays[1].z * ez; \
	v_d0 = rays[2].x * ex + rays[2].y * ey + rays[2].z * ez;
bool behind_quad(float way, float el, vec3 eye, vec3 en, vec4 D) {
	vec3 t, pos, dir;
	float ca, sa, b, gap, sigma;
	vec2 path;
	if (!geo_exit_ray(el, eye, en, D, ca, sa, t, b, gap, sigma)) return false;
	// under the floor before the zone: nothing shows past the way into it
	if (geo_floor_before(el, eye, en, t, ca, sa, b, gap, path)) return way > path.y;
	vec3 w = geo_exit_way(abs(el), eye, b, sigma, gap, ca >= 0.0);
	geo_exit_at(en, t, b, w.x, pos, dir);
	LensSeen s = lens_trace(pos, dir, (el < 0.0) == (w.z > 0.5) ? 1.0 : -1.0, w.y, true);
	return s.kind == 2 && s.way < way;
}
#define BEHIND(way) behind_quad(way, v_be.w, v_eye_r, v_be.xyz, \
	(FRAGCOORD.x / VIEWPORT_SIZE.x * 2.0 - 1.0) * v_dx + (FRAGCOORD.y / VIEWPORT_SIZE.y * 2.0 - 1.0) * v_dy + v_d0)
#endif
