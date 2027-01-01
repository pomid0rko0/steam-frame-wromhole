// The bodies in the curved zone: the cells of their pictures that foveation's ZONE_CELLS listed (zone_passes.gdshaderinc), in four draws, of the balls and of the cubes, and of either the cells
// that know which turn of the cylinder they show and those that do not (zone_balls.gdshader, zone_balls_turns.gdshader), each with a program that knows which (ZONE_CUBE, ZONE_KNOWN, ZONE_SEARCH). In one the pixels took a ninth longer on the headset, and past some four thousand
// words of it (16 KB) half as long again: a core keeps no more of it at hand. Each pixel finds its ray's way next to the
// body, and where that enters it (zone_cell.gdshaderinc). At the depth of the light's way there, so that these and the
// bodies seen straight hide one another by the pixel. What the floor's quad shows nearer hides them by its texture, and a field line before them is mixed over them (behind.gdshaderinc).
// The mesh (Renderer._cells_mesh): ZONE_QUADS cells an instance, VERTEX.x the corner, VERTEX.y which of them.

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"
#define BEHIND_BY_ITSELF
#include "res://shaders/behind.gdshaderinc"
#include "res://shaders/zone_cell.gdshaderinc"
uniform float view_far = 4000.0;   // m, Main.FAR
// Multiply (clip.x, clip.y, 1) by this matrix for the ray from the eye in camera space.
// It points to where P gives w = 1. Only P's rows x, y and w matter, whatever the depth row.
mat3 view_rays(mat4 P) {
	return inverse(mat3(P[0].xyw, P[1].xyw, P[2].xyw));
}
// A body stands at the distance travelled by the light. Beyond half the
// far plane continue in inverse distance to keep even long paths ordered.
float view_depth(mat4 P, vec3 eye_offset, vec3 d, float way) {
	float lc = min(way, 0.5 * view_far);
	vec4 c = P * vec4(eye_offset + lc * d, 1.0);
	return c.z / c.w * (lc / max(way, 1e-6));
}
uniform sampler2D zone_cells : filter_nearest, repeat_disable;
uniform sampler2D zone_ways : filter_nearest, repeat_disable;
uniform sampler2D zone_halves : filter_nearest, repeat_disable;
uniform vec4 zone_body[ZONE_BODY * BODY_SLOTS];     // Renderer.set_objects: C, (size, a cube's below 0; colour), its four axes

// zone_pixel's, by the body's axes. (Those that may, packed: a pixel has them all in registers before it does anything, those that only its colour needs all along. With more than 24 vectors
// of registers the headset has fewer pixels under way at once, and each waits for the others: with 47 the bodies took half as long again)
varying vec4 v_t;
varying vec2 v_along;           // along; size, further from nought by ZONE_WITHIN if the eye is in the body
varying flat vec4 v_span;
varying flat vec4 v_spin;
varying flat vec4 v_q0;
varying flat vec4 v_q1;
varying flat vec4 v_q2;
varying flat uvec4 v_h01;
varying flat uvec4 v_h23;
varying flat uvec4 v_h45;
varying flat uvec4 v_h6;        // and what v_h01's slopes are shares of with its colour's blue, two half floats; zone_pixel's most
varying flat vec4 v_side;
varying flat uvec4 v_en_w;
varying flat uvec4 v_c;         // where the body's centre is: that off w's axis, half floats; how high up, z, and up w
varying flat uvec4 v_goes;      // zone_goes' at and by, half floats; to where nothing of the floor's texture is before the body (Foveation._open)
varying flat uvec4 v_light;     // up, a unit vector; its colour's red and green, two half floats; zone_round, its half float below nought if the body is on the other side
varying flat uvec4 v_suns;      // the directions to universe A's sun and to B's, unit vectors

const float ZONE_WITHIN = 64.0;
#ifdef ZONE_SEARCH
#define ZONE_LIST 2
#else
#define ZONE_LIST 0
#endif
void vertex() {
	int k = int(VERTEX.y + 0.5) + ZONE_QUADS * INSTANCE_ID, v = int(VIEW_INDEX);
	vec4 cell = texelFetch(zone_cells, zone_cell_at(k, (ZONE_CUBE(1.0) ? 1 : 0) + ZONE_LIST), 0);
	int n = zone_cell_stretch(cell);
	ivec2 row = ivec2(ZONE_WAY * (n % ZONE_ROW), n / ZONE_ROW), half_row = ivec2(ZONE_WAY_HALF * (n % ZONE_ROW), n / ZONE_ROW);
	POSITION = vec4(2.0, 2.0, 0.0, 1.0);
	// this frame's (its stamp),
	if (cell.z == texelFetch(fov_warp, ivec2(2, v), 0).z) {
		vec4 of = texelFetch(zone_ways, row + ivec2(3, 0), 0);
		int which = int(of.z);
		// and this eye's
		if ((which >> 4 & 1) == v) {
			int i = ZONE_BODY * (which & 15);
			float el;
			vec3 en;
			vec4 ex, ey, ez;
			geo_eye(v, el, en, ex, ey, ez);
			vec4 C = zone_body[i];
			vec3 off = C.xyz - dot(C.xyz, en) * en;
			float side = length(off);
			vec3 t = side > 1e-6 ? off / side : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0))), u = cross(en, t);
			float past = zone_past(2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x));
			vec4 reach = texelFetch(zone_ways, row + ivec2(4, 0), 0);
			vec3 ray = zone_corner(int(VERTEX.x + 0.5), cell, of, reach, past);
			vec4 to = vec4((el < 0.0 ? -1.0 : 1.0) * ray.x, ray.y * t + ray.z * u);
			POSITION = PROJECTION_MATRIX * vec4(dot(to, ex), dot(to, ey), dot(to, ez), 0.0);
			// Nothing of the camera's near and far planes: the depth is the pixel's. Where two pieces of the way meet (zone_path) both may show where the ray comes in, some millimetres apart, and some hundred metres on that is
			// one depth to a buffer of 24 bits: then the one drawn last was seen, and which that is changes from frame to frame. So each piece is a step and a half of it behind the
			// one before, counted from the eye's own: the first of two that meet is seen, and never a body for a nearer one (docs/geometry.md, «Вход в тело»)
			POSITION.z = (0.5 - 0.0625 * reach.w) * POSITION.w;
			float size = zone_body[i + 1].x;
			mat4 axes = zone_axes(ZONE_CUBE(size), mat4(zone_body[i + 2], zone_body[i + 3], zone_body[i + 4], zone_body[i + 5]), en, t);
			vec4 w = vec4(axes[0].w, axes[1].w, axes[2].w, axes[3].w);
			// (for the other side of the eye's direction the plane's way across it is the body's, its other way round)
			float other = (which & 32) != 0 ? -1.0 : 1.0;
			v_t = other * vec4(ray.y * t + ray.z * u, 0.0) * axes;
			vec4 eye = vec4(geo_eye_r(v).x * en, geo_eye_w(el, geo_eye_r(v).y)) - C;
			bool within = ZONE_CUBE(size) ? all(lessThan(abs(eye * axes), vec4(-size))) : dot(eye, eye) < size * size;
			v_along = vec2(ray.x, size + (within ? (ZONE_CUBE(size) ? -ZONE_WITHIN : ZONE_WITHIN) : 0.0));
			v_span = vec4(geo_sincos(of.x).yx, 1.0 / of.y, side);
			v_spin = zone_cell_spin(cell, of, texelFetch(zone_ways, row + ivec2(5, 0), 0));
			v_q0 = texelFetch(zone_ways, row, 0);
			v_q1 = texelFetch(zone_ways, row + ivec2(1, 0), 0);
			v_q2 = texelFetch(zone_ways, row + ivec2(2, 0), 0);
			vec4 slope = texelFetch(zone_ways, row + ivec2(6, 0), 0);
			vec4 h1 = texelFetch(zone_halves, half_row, 0), h2 = texelFetch(zone_halves, half_row + ivec2(1, 0), 0), h3 = texelFetch(zone_halves, half_row + ivec2(2, 0), 0);
			vec4 h4 = texelFetch(zone_halves, half_row + ivec2(3, 0), 0), h5 = texelFetch(zone_halves, half_row + ivec2(4, 0), 0), h6 = texelFetch(zone_halves, half_row + ivec2(5, 0), 0);
			// A pixel's search ends by comparisons, and none with what is no number ever says so; nor is a turn more of what is past a float32's digits any more. The GPU has such a one wrong now
			// and then (zone_black_test), and all pixels of that cell then went through every round there is, some thousand times what they cost. So these are asked here, by their bits, once a cell
			vec4 all_ = abs(of) + abs(reach) + abs(v_spin) + abs(v_q0) + abs(v_q1) + abs(v_q2) + abs(slope) + abs(h1) + abs(h2) + abs(h3) + abs(h4) + abs(h5) + abs(h6);
			if ((floatBitsToUint(all_.x + all_.y + all_.z + all_.w) & 0x7fffffffu) > floatBitsToUint(ZONE_SOUND)) POSITION = vec4(2.0, 2.0, 0.0, 1.0);
			v_h01 = zone_pack_slope(slope, h1);
			v_h23 = zone_pack(h2, h3);
			vec3 goes_at, goes_by;
			zone_spread(reach, v_spin, v_q1, v_q2, zone_second(v_h01), zone_first(v_h23), goes_at, goes_by);
			v_goes = uvec4(packHalf2x16(goes_at.xy), packHalf2x16(goes_by.xy), packHalf2x16(vec2(goes_at.z, goes_by.z)), floatBitsToUint(texelFetch(fov_warp, ivec2(2, v), 0).w));
			vec4 c = vec4(C.xyz, 0.0) * axes;
			v_c = uvec4(packHalf2x16(c.xy), packHalf2x16(c.zw), floatBitsToUint(C.z), floatBitsToUint(C.w));
			v_h45 = zone_pack(h4, h5);
			vec3 own = zone_body[i + 1].yzw;
			v_h6 = uvec4(packHalf2x16(h6.xy), packHalf2x16(h6.zw), packHalf2x16(vec2(own.z, zone_slope_most(slope))), floatBitsToUint(zone_most(past, of.y)));
			v_side = vec4(side * t, 0.0) * axes;
			v_en_w = zone_pack_unit(vec4(en, 0.0) * axes, w);
			v_suns = zone_pack_unit(look_sun4(1e6) * axes, look_sun4(-1e6) * axes);
			vec4 up = vec4(axes[0].z, axes[1].z, axes[2].z, axes[3].z);
			v_light = uvec4(zone_pack_unit(up, up).xy, packHalf2x16(own.xy), zone_round(g_lift, geo_eye_r(v).x, en.z, of) | (other < 0.0 ? 32768u : 0u));
		}
	}
}

void fragment() {
	// (zone_axes: a ball's are these themselves)
	bool cube = ZONE_CUBE(v_along.y);
	vec4 p, d, spread, en = cube ? zone_first_unit(v_en_w) : vec4(1.0, 0.0, 0.0, 0.0), w4 = cube ? zone_second_unit(v_en_w) : vec4(0.0, 0.0, 0.0, 1.0), across = cube ? v_t : vec4(0.0, v_t.yz, 0.0),
			side = cube ? v_side : vec4(0.0, v_span.w, 0.0, 0.0), c = cube ? zone_first(v_c) : vec4(unpackHalf2x16(v_c.x), 0.0, 0.0);
	bool within = abs(v_along.y) > 0.5 * ZONE_WITHIN;
	vec2 blue_slope = unpackHalf2x16(v_h6.z);
	float way, turn, place, size = v_along.y - (within ? sign(v_along.y) * ZONE_WITHIN : 0.0), pixel = 2.0 / (PROJECTION_MATRIX[0].x * VIEWPORT_SIZE.x);
	if (!zone_pixel(across, v_along.x, v_span, uintBitsToFloat(v_h6.w), v_spin, v_q0, v_q1, v_q2, zone_slope(v_h01, blue_slope.y), zone_second(v_h01), zone_first(v_h23), zone_second(v_h23), zone_first(v_h45), zone_second(v_h45),
			zone_first(v_h6.xyxy), size, within, en, side, c, uintBitsToFloat(v_c.w), w4, pixel, p, d, way, turn, place, spread)) discard;
	vec4 up = zone_first_unit(v_light);
	// (the floor hides what is under it; and what else it does, its texture tells)
	if (g_lift + uintBitsToFloat(v_c.z) + dot(p, up) < 0.0) discard;
	vec4 t = across * inversesqrt(max(dot(across, across), GEO_TINY20));
	mediump vec4 line;
#ifdef LINES
	// (a line may be before what nothing else in the texture is)
	{
#else
	if (way > uintBitsToFloat(v_goes.w)) {
#endif
		// Where the ray's own way tells whether it goes under the floor before, the texture is not asked: with foveation a texel is many pixels, and far repeats thinner than one stood over the floor.
		// (To the eye's other side the way goes round the other way)
		float side_ = (v_light.w & 32768u) != 0u ? -1.0 : 1.0;
		vec4 at = p + c;
		int floor_ = zone_floor(g_lift, dot(en, up), side_ * dot(t, up), vec2(dot(at, en), side_ * dot(at, t)), v_light.w, turn);
		if (floor_ == 2) discard;
		bvec2 hidden = behind(FRAGCOORD.xy, int(VIEW_INDEX), way, line);
		if (hidden.x || hidden.y && floor_ == 1) discard;
	}
	vec2 goes = unpackHalf2x16(v_goes.x), goes_by = unpackHalf2x16(v_goes.y), goes_z = unpackHalf2x16(v_goes.z);
	vec3 ray = normalize(view_rays(PROJECTION_MATRIX) * vec3(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, 1.0));
	// (a pixel takes less the farther off the picture's middle: by the cosine across to there, by its square along)
	vec3 colour = zone_colour(vec3(unpackHalf2x16(v_light.z), blue_slope.x), size, p, d, c, uintBitsToFloat(v_c.w), up, w4, v_suns, en, t,
			zone_goes(vec3(goes, goes_z.x), vec3(goes_by, goes_z.y), place, turn, spread), pixel * -ray.z * sqrt(-ray.z));
#ifdef LINES
	colour = colour * (1.0 - line.a) + line.rgb;
#endif
	ALBEDO = colour;
	DEPTH = view_depth(PROJECTION_MATRIX, EYE_OFFSET, ray, way) - (0.5 - FRAGCOORD.z) * (1.5 * 16.0 / 16777216.0);
}
