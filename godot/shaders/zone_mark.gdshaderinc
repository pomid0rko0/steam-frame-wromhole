// Not in the game: the zone's bodies for the check of the picture in flight (BenchPixels), which draws half of its pictures with
// ZONE_MARK. VertexWatch works each vertex out once more in a program of its own, so it can't tell what this one, the game's, has
// made of the same numbers. Here every pixel drawn is asked. Green: one the game drops for its numbers. Cyan: a corner of its
// triangle was put where the light from its node does not come in, as one thrown aside, or its point is not the node's. Else plain
// blue, by which PixelWatch finds whether a body is where VertexWatch says one has to be; the red body (PixelWatch.MARK) stays red.
// A corner, not the pixel's own point: within a flat triangle that point rightly is tens of pixels off its light's place, where
// the picture of the body bends. Every other pixel asks for the triangle's first corner, whose numbers come exact, however thin the
// triangle is; the others for the corner nearest to them.
uniform int mark_throw = -1;        // an eye whose bodies each get a vertex thrown aside, one of issue #77's: the watch has to see it
uniform vec2 mark_grid = vec2(1.0); // the mesh's columns and rows (BenchPixels._mark)
#include "res://shaders/view.gdshaderinc"
const float MARK_OFF = 1e-3;        // rad: the headset's pixel
const float MARK_NEAR = 5e-3;       // rad: and of the corner nearest to a pixel, by numbers spread over the triangle: five times the most those of right
									// pictures are off by, and more the thinner the triangle is, as they are. A spike is tens of times longer
const float MARK_POINT = 1e-4;      // m
const float MARK_THIN = 16.0;       // of a triangle so many times thinner than a pixel, only the first corner: a number spread over one is
									// rounded the more the thinner it is, and there a node's would be another's
varying flat vec4 v_first;          // the first corner's point (R^4)
varying flat vec4 v_there;          // the way from the eye to where the game has put it, by the camera; the numbers below as one, a float32 whole
// Of all three: each vertex has one of three colours, no two of a triangle's the same, and sends only for its colour. Spread over the
// triangle, that is the corner's by how near it is, which is the length of what is left of the unit vector
varying vec4 v_to0;                 // the way likewise, the node's column
varying vec4 v_to1;
varying vec4 v_to2;
varying vec3 v_rows;                // the nodes' rows
#define ZONE_MARK_VERTEX(P, node, slot, image) \
	v_first = P; \
	v_there = vec4(normalize(geo_view_rays(PROJECTION_MATRIX) * POSITION.xyw), float((slot * ZONE_IMAGES + image) * 8192 + node.x * 64 + node.y)); \
	int mark_colour = (int(VERTEX.x * mark_grid.x + 0.5) + 2 * int(VERTEX.y * mark_grid.y + 0.5)) % 3; \
	v_to0 = mark_colour == 0 ? vec4(v_there.xyz, float(node.x)) : vec4(0.0); \
	v_to1 = mark_colour == 1 ? vec4(v_there.xyz, float(node.x)) : vec4(0.0); \
	v_to2 = mark_colour == 2 ? vec4(v_there.xyz, float(node.x)) : vec4(0.0); \
	v_rows = float(node.y) * vec3(mark_colour == 0 ? 1.0 : 0.0, mark_colour == 1 ? 1.0 : 0.0, mark_colour == 2 ? 1.0 : 0.0);

// How many times thinner than a pixel the triangle is: how much what is sent for a corner changes from one pixel to the next (of the vectors,
// not of their lengths: past the triangle's edge those grow again). Outside any branch
float mark_thin() {
	return max(length(dFdx(v_to0.xyz)) + length(dFdy(v_to0.xyz)), max(length(dFdx(v_to1.xyz)) + length(dFdy(v_to1.xyz)),
			length(dFdx(v_to2.xyz)) + length(dFdy(v_to2.xyz))));
}

bool zone_astray(ivec2 pixel, float thin, mat4 inv_view, vec3 eye_off, int v) {
	float el;
	vec3 en;
	vec4 ex, ey, ez, arrive;
#ifdef ZONE_CYLINDER
	// its materials have no head's pose (Renderer.materials), as in vertex()
	int last = textureSize(zone_cull, 0).y - 1;
	vec4 eye = texelFetch(zone_cull, ivec3(0, last, v), 0);
	el = eye.x;
	en = eye.yzw;
	ex = texelFetch(zone_cull, ivec3(1, last, v), 0);
	ey = texelFetch(zone_cull, ivec3(2, last, v), 0);
	ez = texelFetch(zone_cull, ivec3(3, last, v), 0);
#else
	geo_eye(inv_view, eye_off, el, en, ex, ey, ez);
#endif
	float most = MARK_OFF;
	vec3 d = v_there.xyz;
	int whole = int(v_there.w + 0.5), image = whole / 8192 % ZONE_IMAGES, slot = whole / 8192 / ZONE_IMAGES;
	ivec2 node = ivec2(whole % 8192 / 64, whole % 64);
	// How near the corners are: together 1. In a triangle of next to no area all that is spread over it may come out as anything, then
	// they are not, or a node's numbers are not whole
	vec3 near = vec3(length(v_to0.xyz), length(v_to1.xyz), length(v_to2.xyz));
	bool first = ((pixel.x + pixel.y) & 1) == 0 || !(thin < MARK_THIN && abs(near.x + near.y + near.z - 1.0) < MARK_OFF);
	if (!first) {
		bool zero = near.x >= max(near.y, near.z), one = !zero && near.y >= near.z;
		vec4 to = zero ? v_to0 / near.x : (one ? v_to1 / near.y : v_to2 / near.z);
		vec2 at = vec2(to.w, zero ? v_rows.x / near.x : (one ? v_rows.y / near.y : v_rows.z / near.z));
		if (max(abs(at.x - round(at.x)), abs(at.y - round(at.y))) < 64.0 * MARK_OFF) {
			d = to.xyz;
			node = ivec2(round(at));
			most = MARK_NEAR * (1.0 + thin);
		} else {
			first = true;
		}
	}
	int row = slot * zone_slot_rows + zone_row + node.y;
	vec4 na = texelFetch(zone_nodes, ivec3(2 * node.x, row, v), 0);
	vec3 t = vec3(na.zw, texelFetch(zone_nodes, ivec3(2 * node.x + 1, row, v), 0).x);
	float alpha = clamp(na.y, 0.0, GEO_PI), len, fell;
	if (first && !(distance(v_first, zone_point(na.x, alpha, en, t)) < MARK_POINT)) return true;
	vec2 sc = geo_sincos(alpha);
	vec4 to = zone_path_see(zone_paths, slot * ZONE_PL, v, el, en, na.x, sc.y * en + sc.x * t, t, alpha, image, len, arrive, fell);
	return !(distance(to, d.x * ex + d.y * ey + d.z * ez) < most);
}

vec3 zone_mark(vec3 col, bool off, bool astray) {
	return off ? vec3(0.0, 1.0, 0.0) : astray ? vec3(0.0, 1.0, 1.0) : (v_col.g + v_col.b == 0.0 ? col : vec3(0.0, 0.0, 1.0));
}
