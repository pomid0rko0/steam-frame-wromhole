// Not in the game: the zone's bodies for the check of the picture in flight (BenchPixels), which draws half of its pictures with
// ZONE_MARK. VertexWatch works each vertex out once more in a program of its own, so it can't tell what this one, the game's, has
// made of the same numbers. Here every pixel drawn is asked. Green: one the game drops for its numbers. Cyan: one whose place in the picture is
// not where the light from its point comes in, as all of a triangle with a vertex thrown aside. Else plain blue, by which PixelWatch finds
// whether a body is where VertexWatch says one has to be; the red body (PixelWatch.MARK) stays red.
uniform int mark_throw = -1;        // an eye whose bodies each get a vertex thrown aside, one of issue #77's: the watch has to see it
#include "res://shaders/view.gdshaderinc"
const float MARK_SURFACE = 0.15;    // of the size: so far out of its surface a point is no longer the body's
const float MARK_PX = 6.0;          // pixels: a flat triangle's inside is that far off its point's own place at most
const float MARK_TURN = 0.35;       // rad: 20 degrees, the widest step round the axis between two columns of a mesh (zone_mark's aside)
const float MARK_ASIDE = 0.03;      // or as far aside at the body, of its size: beside the axis a point's direction round it is nothing
varying vec4 v_at;                  // the point (R^4)
varying flat vec2 v_which;          // the body's slot, the image

bool zone_astray(vec2 clip, vec2 viewport, mat4 inv_view, vec3 eye_off, mat4 proj, int v) {
	float el;
	vec3 en, n;
	vec4 ex, ey, ez, arrive;
#ifdef ZONE_CYLINDER
	// its materials have no head's pose (Renderer.materials), as in vertex()
	int row_eye = textureSize(zone_cull, 0).y - 1;
	vec4 eye = texelFetch(zone_cull, ivec3(0, row_eye, v), 0);
	el = eye.x;
	en = eye.yzw;
	ex = texelFetch(zone_cull, ivec3(1, row_eye, v), 0);
	ey = texelFetch(zone_cull, ivec3(2, row_eye, v), 0);
	ez = texelFetch(zone_cull, ivec3(3, row_eye, v), 0);
#else
	geo_eye(inv_view, eye_off, el, en, ex, ey, ez);
#endif
	int slot = int(v_which.x + 0.5), image = int(v_which.y + 0.5), body_row = textureSize(zone_list, 0).y - 1;
	vec4 q = v_at - texelFetch(zone_list, ivec2(4 * slot, body_row), 0);
	float size = texelFetch(zone_list, ivec2(4 * slot + 3, body_row), 0).x;
#ifdef CUBE
	float off = max(abs(v_box.x), max(abs(v_box.y), abs(v_box.z)));
#else
	float off = length(q) / size;
#endif
	if (!(off < 1.0 + MARK_SURFACE)) return true;      // under it is well: a thin image's mesh goes straight through the body
	// The ray of the pixel goes on in its plane through the centre: the point has to be in it, turned from the eye as the image says
	mat3 rays = geo_view_rays(proj);
	vec3 d = rays * vec3(clip, 1.0);
	vec4 D = d.x * ex + d.y * ey + d.z * ez;
	vec3 u_ = D.yzw - dot(D.yzw, en) * en;
	if (dot(u_, u_) < 1e-12 * dot(d, d)) return false;
	vec3 u = normalize(u_);
	bool far = (image & 1) == 1;
	vec3 t = far ? -u : u;
	float l = geo_l_of(v_at, n), r = geo_r(abs(l)), len, fell;
	float beside = abs(dot(n, cross(en, u))), along = dot(n, t);
	if (along * r < -MARK_ASIDE * size) return true;
	float alpha = max(geo_atan2(along, dot(n, en)), 0.0);
	vec2 sc = geo_sincos(alpha);
	vec4 to = zone_path_see(zone_paths, slot * ZONE_PL, v, el, en, l, sc.y * en + sc.x * t, t, alpha, image, len, arrive, fell);
	vec4 c = proj * vec4(eye_off + len * vec3(dot(to, ex), dot(to, ey), dot(to, ez)), 1.0);
	float px = length((c.xy / c.w - clip) * 0.5 * viewport);
	// and out of the plane: the turn round the axis, as far as it goes in the picture. An image past the first is a ring, and of a
	// triangle along it, one of whose corners is near the axis on the body and the others far, the inside is turned by up to its own width
	float turn = geo_atan2(beside, along);
	float aside = beside * r < MARK_ASIDE * size || image > 0 && turn < MARK_TURN ? 0.0 : turn * length(u_) / length(d) * 0.5 * viewport.y * abs(proj[1].y);
	return !(c.w > 0.0 && max(px, aside) < MARK_PX);
}

vec3 zone_mark(vec3 col, bool off, bool astray) {
	return off ? vec3(0.0, 1.0, 0.0) : astray ? vec3(0.0, 1.0, 1.0) : (v_col.g + v_col.b == 0.0 ? col : vec3(0.0, 0.0, 1.0));
}
