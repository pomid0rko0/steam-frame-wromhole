// What the worlds look like: the floor, the sky and the light on bodies. Colours are linear (Godot
// shows them through its sRGB output). Universe A is warm, B cool; the light of the throat is
// blended between the two along l, so a ball in the middle is lit half by each sky.
//
// mediump is for the floor's and the sky's colours and the shares they are mixed in: the headset
// works those out in 16 bits, two for the time of one in a wave of 128 (foveation.gdshaderinc). Their
// 11 bits are finer than the picture's 8. A place on the floor, its footprint and the way to the
// sun's edge need all 32: 14 m away 11 bits are 8 mm. Mesa's software renderer, the tests', works
// everything out in 32, so no test sees a place that was left with too few.

const vec3 LOOK_FLOOR_A[2] = vec3[2](vec3(0.7874, 0.6038, 0.4064), vec3(0.6559, 0.4624, 0.2846));
const vec3 LOOK_FLOOR_B[2] = vec3[2](vec3(0.6383, 0.7106, 0.7874), vec3(0.4624, 0.5542, 0.6739));
const vec3 LOOK_ZENITH_A = vec3(0.2957, 0.1873, 0.3672);
const vec3 LOOK_HORIZON_A = vec3(1.0, 0.6739, 0.3931);
const vec3 LOOK_ZENITH_B = vec3(0.0397, 0.1626, 0.7106);
const vec3 LOOK_HORIZON_B = vec3(0.5071, 0.7293, 1.0);
const vec3 LOOK_SUN = vec3(1.0, 0.9551, 0.8276);
// each universe's sun, in its own chart
const vec3 LOOK_SUN_A = vec3(0.4472, -0.5367, 0.7155);
const vec3 LOOK_SUN_B = vec3(-0.5345, 0.2673, 0.8018);
const float LOOK_SUN_COS = 0.99863;      // cos 3 degrees: the sun's disc
const float LOOK_HAZE = 70.0;            // m: the floor fades to the horizon's colour over this
const float LOOK_LINE = 0.6;             // px: half the width of the floor's white lines

// a box-filtered checker of unit cells at p, iw the inverse of its footprint (1 / fwidth)
mediump float look_checker(vec2 p, vec2 w, vec2 iw) {
	mediump vec2 i = 2.0 * (abs(fract((p - 0.5 * w) * 0.5) - 0.5) - abs(fract((p + 0.5 * w) * 0.5) - 0.5)) * iw;
	return 0.5 - 0.5 * i.x * i.y;
}

// the floor's colour from its pattern coordinates q (a chart's x, y: a checker of metre cells with
// white lines) and their footprints fw (per pixel), the pixel px of the picture's pixels across (1
// but in foveation's coarser texels); base: the checker's two colours
mediump vec3 look_floor(vec2 q, vec2 fw, mediump float px, mediump vec3 lightc, mediump vec3 darkc) {
	fw = max(fw, vec2(1e-4));
	mediump vec2 iw = 1.0 / fw;
	mediump float wide = min(max(fw.x, fw.y), 1.0);
	// in a coarser pixel the cells' edges filtered wider: a pixel's box alone leaves steps once the
	// coarse pixels are spread over the picture's
	mediump float soft = 1.0 + 0.5 * smoothstep(1.0, 2.0, px);
	vec2 fc = fw * soft;
	mediump float chk = look_checker(q, fc, 1.0 / fc);
	mediump vec3 col = mix(darkc, lightc, mix(0.5, chk, 1.0 - smoothstep(0.35, 0.8, wide)));
	// white lines a picture's pixel wide (in a coarser pixel thinner than it: then they cover their
	// share of it), both kinds fading where either crowds: far off and at a grazing angle the rings
	// crowd first, and the radial lines left alone there stood out (check_grid.gdshader stops where
	// either crowds too)
	mediump float h = LOOK_LINE / px;
	mediump vec2 off = abs(fract(q + 0.5) - 0.5);
	mediump vec2 cov = clamp(min(h + 0.5 - off * iw, 2.0 * h), 0.0, 1.0);
	mediump float line = max(cov.x, cov.y) * (1.0 - smoothstep(0.15, 0.35, wide));
	return mix(col, vec3(1.0), 0.75 * line);
}

// the sky of universe side (+1 A, -1 B) toward its chart direction d
mediump vec3 look_sky(vec3 d, float side) {
	mediump vec3 zen = side > 0.0 ? LOOK_ZENITH_A : LOOK_ZENITH_B;
	mediump vec3 hor = side > 0.0 ? LOOK_HORIZON_A : LOOK_HORIZON_B;
	mediump vec3 light = LOOK_SUN;
	vec3 sun = side > 0.0 ? LOOK_SUN_A : LOOK_SUN_B;
	mediump float up = clamp(d.z, 0.0, 1.0);
	mediump vec3 col = mix(hor, zen, pow(up, 0.6));
	float cs = dot(d, sun);
	float c2 = max(cs, 0.0);
	c2 *= c2; c2 *= c2; c2 *= c2; c2 *= c2; c2 *= c2; c2 *= c2;     // ^64
	mediump float glow = 0.25 * c2;
	mediump float disc = smoothstep(LOOK_SUN_COS - 0.00004, LOOK_SUN_COS + 0.00004, cs);
	col += light * glow;
	col = mix(col, light * 1.2, disc);
	return col;
}

// gravity on the floor and the arrows: a colour that runs smoothly with g along optozorax's palette
// (docs/gravity.md, «Показ»): dark blue where there is none, purple, orange, yellow at 1 g, then red,
// white at 10 g; over it the field's contours, every 0.1 g below 1 g and every tenth of a decade
// above, and the one at 1 g, Earth's gravity, darker and wider. look_grav_level(g) is the contours'
// coordinate (a contour at each whole number, 1 g at 10); Renderer._gravity_color is the same colour.
float look_grav_level(float g) {
	return g < 1.0 ? 10.0 * g : 10.0 + 4.342944819 * log(g);
}
vec3 look_grav_colour(float t) {
	float u = clamp(t / 10.0, 0.0, 1.0);
	vec3 c = u < 0.5 ? mix(vec3(0.03, 0.03, 0.10), vec3(0.45, 0.08, 0.50), u * 2.0)
			: mix(vec3(0.45, 0.08, 0.50), vec3(0.95, 0.40, 0.12), u * 2.0 - 1.0);
	c = mix(c, vec3(0.95, 0.80, 0.18), smoothstep(0.85, 1.0, u));
	if (t > 10.0) {
		float v = clamp((t - 10.0) / 10.0, 0.0, 1.0);
		c = v < 0.5 ? mix(vec3(0.95, 0.80, 0.18), vec3(0.95, 0.12, 0.05), v * 2.0)
				: mix(vec3(0.95, 0.12, 0.05), vec3(1.0), v * 2.0 - 1.0);
	}
	return c;
}
// the contours over a floor colour col at level t (look_grav_level), its footprint fw (per pixel,
// px of the picture's pixels across: look_floor), as wide in the picture's pixels anywhere, fading
// where they crowd
vec3 look_grav_contours(vec3 col, float t, float fw, float px) {
	fw = max(fw, 1e-5);
	float d = abs(fract(t + 0.5) - 0.5) / fw;
	float h = LOOK_LINE / px;
	float thin = clamp(min(h + 0.5 - d, 2.0 * h), 0.0, 1.0) * (1.0 - smoothstep(0.15, 0.35, fw));
	float one = clamp(min(2.0 * h + 0.5 - abs(t - 10.0) / fw, 4.0 * h), 0.0, 1.0);
	return col * (1.0 - 0.4 * thin) * (1.0 - 0.85 * one);
}

// light on a body at l: the sun's direction there as a vector of R^4 (each universe's sun, A's in
// its chart = R^4's xyz, B's mirrored), blended across the throat, and the ambient colour
vec4 look_sun4(float l) {
	vec4 a = vec4(LOOK_SUN_A, 0.0);
	vec4 b = vec4(-LOOK_SUN_B.x, LOOK_SUN_B.yz, 0.0);
	return mix(b, a, smoothstep(-1.5, 1.5, l));
}

vec3 look_ambient(float l, float up) {
	float k = smoothstep(-1.5, 1.5, l);
	vec3 zen = mix(LOOK_ZENITH_B, LOOK_ZENITH_A, k);
	vec3 hor = mix(LOOK_HORIZON_B, LOOK_HORIZON_A, k);
	return mix(hor, zen, 0.5 + 0.5 * up) * 0.45;
}

// a body's colour: albedo lit by the sun (nl = n . sun), the sky (up = n . up) and a soft rim
// toward the edge (nv = n . toward the eye). All of it scales the albedo, so a body keeps its hue
// to the edge (the stereo checks find the balls by it).
vec3 look_body(vec3 albedo, float nl, float up, float nv, float l) {
	float rim = 1.0 - clamp(nv, 0.0, 1.0);
	return albedo * (look_ambient(l, up) + 0.75 * LOOK_SUN * max(nl, 0.0) + 0.25 * rim * rim * rim);
}

// gravity on the floor (in g) rho metres along it from the point under the throat's centre:
// WormholeSpace.floor_gravity, from g_lift and g_beta
float look_grav_floor(float rho) {
	float r2 = rho * rho + g_lift * g_lift;
	float r1 = sqrt(r2);
	float r5 = r2 * r2 * r1;
	float along = 3.0 * g_beta * g_lift * rho / r5;
	float up = 1.0 + g_beta / (r2 * r1) - 3.0 * g_beta * g_lift * g_lift / r5;
	return length(vec2(along, up));
}

// The floor at chart point xy (the throat's centre over (0, 0)): (x, y, and with GRAVITY the
// gravity's level there, look_grav_level).
vec3 look_ground_at(vec2 xy) {
#ifdef GRAVITY
	return vec3(xy, look_grav_level(look_grav_floor(length(xy))));
#else
	return vec3(xy, 0.0);
#endif
}

// The floor's colour at a = look_ground_at(...) in universe sheet (+1 A, -1 B), way metres away,
// from its differences to the next pixel along x and along y (dx, dy: what dFdx and dFdy give); the
// pixel px of the picture's pixels across (look_floor)
mediump vec3 look_ground(vec3 a, vec3 dx, vec3 dy, float px, float sheet, float way) {
	vec3 fw = abs(dx) + abs(dy);
#ifdef GRAVITY
	mediump vec3 base = look_grav_colour(a.z);
	mediump vec3 col = look_grav_contours(look_floor(a.xy, fw.xy, px, base, base * 0.85), a.z, fw.z, px);   // the checker as brightness
#else
	mediump vec3 col = look_floor(a.xy, fw.xy, px, sheet > 0.0 ? LOOK_FLOOR_A[0] : LOOK_FLOOR_B[0], sheet > 0.0 ? LOOK_FLOOR_A[1] : LOOK_FLOOR_B[1]);
#endif
	mediump vec3 hor = sheet > 0.0 ? LOOK_HORIZON_A : LOOK_HORIZON_B;
	mediump float haze = min(way / LOOK_HAZE, 20.0);
	return mix(col, hor, 1.0 - exp(-haze));
}

// a toy cube's point in its own [-1, 1]^3 to 1 - its distance to the face's nearest edge (the
// cube's dark edges, body.gdshaderinc and look_seen)
float look_box_edge(vec3 box) {
	vec3 a = abs(box);
	float mid = a.x + a.y + a.z - max(max(a.x, a.y), a.z) - min(min(a.x, a.y), a.z);
	return 1.0 - mid;
}
