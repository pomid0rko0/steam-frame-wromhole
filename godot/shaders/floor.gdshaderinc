// The floor, the sky and what is seen through the curved zone, per pixel (floor.gdshader and its
// variants: GRAVITY colours the floor by gravity, docs/gravity.md «Показ», FLOOR_IN_ZONE looks for
// it in the curved zone too, lens.gdshaderinc).
// An opaque quad drawn after the bodies (Renderer.FLOOR_PRIORITY). In the zone a ray can meet the
// floor before a body even when that body is entirely above the floor. There both use the depth of
// the light's path from this eye (view.gdshaderinc). With the floor out of the zone nothing the
// quad draws hides a body: one seen straight is before the zone along its ray, one in the zone
// before the way out of it (one that sticks out of it has the bodies before that part drawn as the
// zone's too: Renderer._zone_bodies), and the floor never hides what stands on it. Then it stays on
// the far plane and keeps the early depth test.
//
// Per pixel: the ray's way across the zone (geo_exit_ray, geo_exit_way: geo.gdshaderinc), then what
// it meets (lens_seen, lens.gdshaderinc) and its colour. Each eye (geo_eye) is worked out per
// corner in vertex() and handed on flat. Under foveation (foveation.gd) the same per texel of its
// texture (foveation.gdshaderinc), and the quad is drawn with floor_sample.gdshader instead.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/lens_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#define LENS_PLANE_CULL
#include "res://shaders/lens.gdshaderinc"

varying flat float v_el;
varying flat vec3 v_eye;      // the eye's r, the root of its u on the fillet, r - rho0 (geo_r, geo_u, geo_dr)
varying flat vec3 v_en;
varying flat vec4 v_dx;     // clip to tangent space at this eye: x, y and constant columns
varying flat vec4 v_dy;
varying flat vec4 v_d0;
varying vec3 v_ray;        // interpolated camera ray, only for the angular margin at the lens
uniform bool lens_mark = false;    // tests: blue where the ray goes through the curved zone, else black
#include "res://shaders/view.gdshaderinc"

void vertex() {
	// a quad over the whole view at the far plane (reversed depth: 0);
	// each corner's ray from the eye (geo_eye: in multiview not from the camera's origin)
	POSITION = vec4(VERTEX.xy, 0.0, 1.0);
	mat3 rays = geo_view_rays(PROJECTION_MATRIX);
	v_ray = rays * vec3(VERTEX.xy, 1.0);
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(INV_VIEW_MATRIX, EYE_OFFSET, el, en, ex, ey, ez);
	v_el = el;
	v_eye = vec3(geo_r(abs(el)), sqrt(geo_u(abs(el))), geo_dr(abs(el)));
	v_en = en;
	// Compose with the eye frame here so the fragment needs only two multiply-adds.
	v_dx = rays[0].x * ex + rays[0].y * ey + rays[0].z * ez;
	v_dy = rays[1].x * ex + rays[1].y * ey + rays[1].z * ez;
	v_d0 = rays[2].x * ex + rays[2].y * ey + rays[2].z * ez;
}

void fragment() {
	// Evaluate at the pixel centre as in foveation.gdshaderinc. Interpolation can
	// lose low bits that change the turn near a critical ray. geo_exit_ray normalizes D.
	vec2 clip = FRAGCOORD.xy / VIEWPORT_SIZE * 2.0 - 1.0;
	vec4 D = clip.x * v_dx + clip.y * v_dy + v_d0;
	vec3 d = normalize(v_ray);
	// Two pixels' turn (lens_near) only needs the change between neighbours.
	float ang = 2.0 * length(fwidth(d));
	float ca, sa, b, gap, sigma;
	vec3 t;
	bool lensed = geo_exit_ray(v_el, v_eye, v_en, D, ca, sa, t, b, gap, sigma);
	vec3 w = vec3(0.0);
	if (lensed) w = geo_exit_way(abs(v_el), v_eye, b, sigma, gap, ca >= 0.0);
#ifdef FLOOR_IN_ZONE
	bool through = lensed;
#else
	// a zone wholly under the floor: a ray to it meets the floor first
	bool through = lensed && g_lift > 0.0;
#endif
	LensSeen s = lens_seen(v_el, v_eye, v_en, t, ca, sa, b, gap, sigma, through, w, lens_near(v_el, v_eye.x, D, ang));
	// the floor's pattern and a cube's edges from their neighbours' (outside any branch)
	vec4 a = s.a;
	float e = dot(s.box, s.box) > 0.0 ? look_box_edge(s.box) : -1.0;
	// Match the compute pass's differences within each row and column of a 2x2 square.
	// Coarse derivatives can share one row's or column's footprint with the other.
	ALBEDO = lens_colour(s, dFdxFine(a), dFdyFine(a), vec2(e, fwidthFine(e)), 1.0);
	if (lens_mark) ALBEDO = lensed ? vec3(0.0, 0.0, 1.0) : vec3(0.0);
#ifdef FLOOR_IN_ZONE
	DEPTH = s.kind == 0 ? 0.0 : view_depth(PROJECTION_MATRIX, EYE_OFFSET, d, s.way);
#endif
}
