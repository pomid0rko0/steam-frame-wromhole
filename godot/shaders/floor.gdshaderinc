// The floor, the sky and what is seen through the curved zone, per pixel (floor.gdshader;
// floor_gravity.gdshader defines GRAVITY: the floor coloured by gravity, docs/gravity.md «Показ»).
// A quad over the whole view behind everything: the bodies seen straight and those in the curved
// zone (body.gdshaderinc) are drawn first, and where they are this never runs. Nothing it draws hides
// one of them: a body seen straight is before the zone along its ray, a body in the zone before the
// way out of it (one that sticks out of it has the bodies before that part drawn as the zone's too:
// Renderer._zone_bodies), and the floor never hides what stands on it. So its depth is the far plane's: it
// writes nothing new. Opaque (Godot puts depth_draw_never into the transparent pass, after the
// stereo check's overlay), drawn after the bodies (Renderer.FLOOR_PRIORITY).
//
// Per pixel: the ray's way out of the zone (geo_exit, geo.gdshaderinc), then along the straight line
// what it meets (lens_trace, lens.gdshaderinc) and its colour. Each eye (geo_eye) is worked out per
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

void vertex() {
	// a quad over the whole view at the far plane (reversed depth: 0), so that any body's depth wins;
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
	// lose low bits that change the turn near a critical ray. geo_exit normalizes D.
	vec2 clip = FRAGCOORD.xy / VIEWPORT_SIZE * 2.0 - 1.0;
	vec4 D = clip.x * v_dx + clip.y * v_dy + v_d0;
	// Two pixels' turn (lens_near) only needs the change between neighbours.
	float ang = 2.0 * length(fwidth(normalize(v_ray)));
	vec3 pos, dir;
	float sheet, way;
	bool lensed = geo_exit(v_el, v_eye, v_en, D, pos, dir, sheet, way);
	LensSeen s = lens_trace(pos, dir, sheet, way, lensed || lens_near(v_el, v_eye.x, D, ang));
	// the floor's pattern and a cube's edges from their neighbours' (outside any branch)
	vec3 a = look_ground_at(lens_floor_xy(pos, dir, sheet));
	float e = dot(s.box, s.box) > 0.0 ? look_box_edge(s.box) : -1.0;
	// Match the compute pass's differences within each row and column of a 2x2 square.
	// Coarse derivatives can share one row's or column's footprint with the other.
	ALBEDO = lens_colour(s, a, dFdxFine(a), dFdyFine(a), vec2(e, fwidthFine(e)), 1.0);
	if (lens_mark) ALBEDO = lensed ? vec3(0.0, 0.0, 1.0) : vec3(0.0);
}
