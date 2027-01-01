// What the worlds look like: the floor, the sky and the light on bodies (after geo.gdshaderinc's
// uniforms: g_prof, g_prof2, g_lift, and with GRAVITY g_beta, g_grav, g_gravtab). Colours are linear (Godot
// shows them through its sRGB output). Universe A is warm, B cool; the light of the throat is
// blended between the two along l, so a ball in the middle is lit half by each sky.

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
const float LOOK_SUN_COS = 0.99863;      // cos and sin of 3 degrees: the sun's disc
const float LOOK_SUN_SIN = 0.05234;
const float LOOK_HAZE = 70.0;            // m: the floor fades to the horizon's colour over this
const float LOOK_LINE = 0.6;             // px: half the width of the floor's white lines
// A pass whose rays meet the floor out in the flat universes only (RAYS without FLOOR_IN_ZONE) goes without what is only for the floor in the curved
// zone: with the zone's gravity in its program its rays took the headset a third longer, though none of them ran it.
#if defined(FLOOR_IN_ZONE) || defined(FILL)
#define LOOK_IN_ZONE
#endif

// a box-filtered checker of unit cells at p, iw the inverse of its footprint (1 / fwidth)
float look_checker(vec3 p, vec3 w, vec3 iw) {
	vec3 i = 2.0 * (abs(fract((p - 0.5 * w) * 0.5) - 0.5) - abs(fract((p + 0.5 * w) * 0.5) - 0.5)) * iw;
	return 0.5 - 0.5 * i.x * i.y * i.z;
}

// The floor's pattern: the cells of a block of R^4's (x, y, w) that the floor cuts through
// (docs/geometry.md, «Пол»): q = (x, y, h - |w| + 1/2). Out in a flat universe w = +-h, the third is 1/2,
// the middle of its cell, and the pattern is the chart's: a checker of metre cells with white lines
// (the same lines in chart B, its x mirrored). In the curved zone the floor leaves the sheet along
// w, and the third coordinate's cells and lines come in: rings across the floor of the throat every
// metre along it, where x and y stand still.
// The floor's colour from q and its footprints fw (per pixel), the pixel px of the picture's pixels
// across (1 but in foveation's coarser texels); base: the checker's two colours
vec3 look_floor(vec3 q, vec3 fw, float px, vec3 lightc, vec3 darkc) {
	fw = max(fw, vec3(1e-4));
	vec3 iw = 1.0 / fw;
	float wide = max(fw.x, max(fw.y, fw.z));
	// in a coarser pixel the cells' edges filtered wider: a pixel's box alone leaves steps once the
	// coarse pixels are spread over the picture's
	vec3 fc = fw * (1.0 + 0.5 * smoothstep(1.0, 2.0, px));
	float chk = look_checker(q, fc, 1.0 / fc);
	vec3 col = mix(darkc, lightc, mix(0.5, chk, 1.0 - smoothstep(0.35, 0.8, wide)));
	// white lines a picture's pixel wide (in a coarser pixel thinner than it: then they cover their
	// share of it), every kind fading where any crowds: far off and at a grazing angle the rings
	// crowd first, and the radial lines left alone there stood out (check_grid.gdshader stops where
	// either crowds too)
	float h = LOOK_LINE / px;
	vec3 cov = clamp(min(h + 0.5 - abs(fract(q + 0.5) - 0.5) * iw, 2.0 * h), 0.0, 1.0);
	float line = max(cov.x, max(cov.y, cov.z)) * (1.0 - smoothstep(0.15, 0.35, wide));
	return mix(col, vec3(1.0), 0.75 * line);
}

// the sky of universe side (+1 A, -1 B) toward its chart direction d, without the sun's disc: that is drawn as the bodies are (lens.gdshaderinc)
vec3 look_sky(vec3 d, float side) {
	vec3 zen = side > 0.0 ? LOOK_ZENITH_A : LOOK_ZENITH_B;
	vec3 hor = side > 0.0 ? LOOK_HORIZON_A : LOOK_HORIZON_B;
	vec3 sun = side > 0.0 ? LOOK_SUN_A : LOOK_SUN_B;
	float up = clamp(d.z, 0.0, 1.0);
	vec3 col = mix(hor, zen, pow(up, 0.6));
	float cs = dot(d, sun);
	float c2 = max(cs, 0.0);
	c2 *= c2; c2 *= c2; c2 *= c2; c2 *= c2; c2 *= c2; c2 *= c2;     // ^64
	col += LOOK_SUN * (0.25 * c2);
	return col;
}

// gravity on the floor and the arrows: a colour that runs smoothly with g along optozorax's palette
// (docs/gravity.md, «Показ»): dark blue where there is none, purple, orange, yellow at 1 g, then red,
// white at 10 g; over it the field's contours (look_grav_floor). look_grav_level(g) is the contours'
// coordinate (a contour at each whole number, 1 g at 10); Renderer._gravity_color is the same colour.
float look_grav_level(float g) {
	return g < 1.0 ? 10.0 * g : 10.0 + 4.342944819 * log(g);
}
vec3 look_grav_colour(float t) {
	// from each colour to the next in its turn, the way there clamped
	vec4 to = clamp(vec4(0.2 * t, 0.2 * t - 1.0, 0.2 * t - 2.0, 0.2 * t - 3.0), 0.0, 1.0);
	vec3 c = vec3(0.03, 0.03, 0.10) + to.x * vec3(0.42, 0.05, 0.40) + to.y * vec3(0.50, 0.32, -0.38);
	return mix(c, vec3(0.95, 0.80, 0.18), smoothstep(8.5, 10.0, t)) + to.z * vec3(0.0, -0.68, -0.13) + to.w * vec3(0.05, 0.88, 0.95);
}
// how much of universe A's light and colours a point at l has: 1 out in A, 0 out in B, between
// them within 1.5 m of the throat's middle (within the curved zone, if that is shorter): the floor's
// colours (look_ground) and the light on a body (look_sun4, look_ambient)
const float LOOK_BOTH = 1.5;
float look_side(float l) {
	float w = min(LOOK_BOTH, g_prof.w);
	return smoothstep(-w, w, l);
}

// light on a body at l: the sun's direction there as a vector of R^4 (each universe's sun, A's in
// its chart = R^4's xyz, B's mirrored), blended across the throat, and the ambient colour
vec4 look_sun4(float l) {
	vec4 a = vec4(LOOK_SUN_A, 0.0);
	vec4 b = vec4(-LOOK_SUN_B.x, LOOK_SUN_B.yz, 0.0);
	return mix(b, a, look_side(l));
}

void look_ambient(float l, out vec3 horizon, out vec3 zenith) {
	float k = look_side(l);
	zenith = 0.45 * mix(LOOK_ZENITH_B, LOOK_ZENITH_A, k);
	horizon = 0.45 * mix(LOOK_HORIZON_B, LOOK_HORIZON_A, k);
}

// the same with the ambient light on it worked out: the horizon's, the zenith's
vec3 look_lit(vec3 horizon, vec3 zenith, vec3 albedo, float nl, float up, float nv) {
	float rim = 1.0 - clamp(nv, 0.0, 1.0);
	return mix(horizon, zenith, 0.5 + 0.5 * up) + albedo * (0.75 * LOOK_SUN * max(nl, 0.0) + 0.25 * rim * rim * rim);
}

// a body's colour: albedo lit by the sun (nl = n . sun), the sky (up = n . up) and a soft rim
// toward the edge (nv = n . toward the eye). All of it scales the albedo, so a body keeps its hue
// to the edge (the stereo checks find the balls by it).
vec3 look_body(vec3 albedo, float nl, float up, float nv, float l) {
	vec3 horizon, zenith;
	look_ambient(l, horizon, zenith);
	return look_lit(albedo * horizon, albedo * zenith, albedo, nl, up, nv);
}

#ifdef GRAVITY
// f' and f / r of docs/gravity.md's f in the curved zone, at |l| = al, r = r(al); over: what they have over 1, y: 1 on the throat's cylinder and
// down to nought along the fillet (1 - (r - rho0) / R).
// On the cylinder f is a cosh(k l), on a fillet the two come by g_gravtab (WormholeSpace.gravity_table), and that of what differs from 1. g_grav = (a e^(k Lc) / 2, k, beta less
// that of an endless cylinder).
vec2 look_field_zone(float al, float r, out vec2 over, out float y) {
	vec2 f;
	if (al <= g_prof.z) {
		// (from the cylinder's end inwards: e^(k l) itself has no number in a long and narrow throat)
		float back = exp(-2.0 * g_grav.y * al);
		f = g_grav.x * exp(g_grav.y * (al - g_prof.z)) * vec2(g_grav.y * (1.0 - back), (1.0 + back) / r);
		over = f - 1.0;
		y = 1.0;
	} else {
		float n = float(textureSize(g_gravtab, 0).x), x = (al - g_prof.z) / (g_prof.w - g_prof.z);
		vec4 two = textureLod(g_gravtab, vec2((x * (n - 1.0) + 0.5) / n, 0.5), 0.0);
		y = clamp(1.0 - (r - g_prof.x) / g_prof.y, 0.0, 1.0);
		float w = y * y * y;
		w *= 2.0 - w;
		w *= 2.0 - w;           // 1 - (1 - y^3)^4 to its last digits: it goes to nought by the zone's edge
		over = w * two.xy + mix(g_beta, g_grav.z, w) * two.zw;
		f = 1.0 + over;
	}
	return f;
}
// And anywhere
vec2 look_field(float al, float r) {
	if (al >= g_prof.w) return 1.0 + g_beta / (r * r * r) * vec2(-2.0, 1.0);
	vec2 over;
	float y;
	return look_field_zone(al, r, over, y);
}

// Gravity on the floor at a (look_ground_at's, look_ground_in's): its level (look_grav_level), and what the field's contours leave of the floor's colour: every
// 0.1 g below 1 g and every tenth of a decade above, and the one at 1 g, Earth's gravity, darker and wider. Each is as wide in the picture's pixels
// anywhere, px of them a pixel (look_floor), fw metres of l; one fades where they crowd: a thin one by the levels a pixel, that of 1 g, a ring
// round the point under the throat's centre, by how much of the way across the ring a pixel of the picture is: there its two sides run together, as by the horizon. How far a contour is goes by metres of l and by how the field changes there (docs/gravity.md, «Линии уровня», has X and Y),
// never by the level's difference between two pixels: where the field stands almost still that has no digits, and any least one put for it makes
// the line as wide as the still place, all the floor at a length of 2.5 m (issue #400).
// The field is the length of (f' n_z, (f / r) (e_z - n_z n)). Out in a flat universe all that differs from 1 g is shares of
// beta / r^3, and beta is any number, nought too, as the throat's length goes: there X and Y are over it, so the line is the same at any beta.
// In the curved zone it goes by what differs from 1 g too: by f itself the line, next to the zone's edge, would be specks.
vec2 look_grav_floor(vec4 a, float fw, float px) {
	float s = inversesqrt(dot(a.xy, a.xy) + g_lift * g_lift);       // 1 / r
	float c = g_lift * g_lift * s * s, d = dot(a.xy, a.xy) * s * s;         // n_z^2, and the rest of 1
	// Out in a flat universe: X and Y; g^2 and its change a metre of l, over size^2; how much of the floor a metre of l is, times rho / r
	float b = g_beta * s * s * s, X = 2.0 - 6.0 * c + b * (1.0 + 3.0 * c), Y = 3.0 * s * (4.0 * c - b * (1.0 + 5.0 * c));
	float size = 1.0, g2 = 1.0 + b * X, more = b * (Y - 3.0 * s * X), slant = 1.0;
#ifdef LOOK_IN_ZONE
	float l = abs(a.w);
	if (l < g_prof.w) {
		// f' and f / r, what they have over 1; dr / dl and what it lacks of 1
		vec2 over;
		float y;
		vec2 f = look_field_zone(l, 1.0 / s, over, y);
		float rise = sqrt((1.0 - y) * (1.0 + y)), lack = y * y / (1.0 + rise);
		vec2 sq = over * (2.0 + over);
		X = c * sq.x + d * sq.y;
		Y = (2.0 * (1.0 + c) * (lack + over.x + over.y + over.x * over.y) + rise * ((1.0 + c) * sq.y - 3.0 * c * sq.x)) * s;
		// (in the middle of a long throat g is too little for the digits of 1 and its square for a float)
		float k = f.x / f.y;
		size = f.y;
		g2 = c * k * k + d;
		more = 2.0 * s * ((1.0 + c) * k - rise * (3.0 * c * k * k + d - c));
		slant = sqrt(d + rise * rise * c);
	}
#endif
	float i = inversesqrt(g2), g = size * g2 * i, t = look_grav_level(g);
	float crowd = 0.5 * abs(more) * i * i * (g < 1.0 ? t : 4.342944819) * fw;      // levels a pixel
	float n = t < 10.0 ? clamp(round(t), 1.0, 9.0) : max(round(t), 11.0), h = LOOK_LINE / px;
	float thin = clamp(min(2.0 * h, h + 0.5 - abs(t - n) / crowd), 0.0, 1.0) * (1.0 - smoothstep(0.15, 0.35, crowd));
	float one = clamp(min(4.0 * h, 2.0 * h + 0.5 - abs(X) / (abs(Y) * fw)), 0.0, 1.0) * (1.0 - smoothstep(0.15, 0.35, 0.5 * fw * slant * s / (px * d)));
	return vec2(t, (1.0 - 0.4 * thin) * (1.0 - 0.9 * one));
}
#endif

// The flat floor of universe sheet (+1 A, -1 B) at R^4's point xy (the throat's centre over (0, 0)): its pattern's
// point (look_floor's q), and with GRAVITY its l.
vec4 look_ground_at(vec2 xy, float sheet) {
#ifdef GRAVITY
	return vec4(xy, 0.5, sheet * (g_prof.w + length(vec3(xy, g_lift)) - g_prof2.x));
#else
	return vec4(xy, 0.5, 0.0);
#endif
}

// And that of the floor in the curved zone at xy, wd off its sheet along w (GeoFloor), at l
vec4 look_ground_in(vec2 xy, float wd, float l) {
	return vec4(xy, wd + 0.5, l);
}

// The floor's colour at a (look_ground_at's or look_ground_in's),
// ab of it universe A's (look_side), way metres away, from its differences to the next pixel
// along x and along y (dx, dy: what dFdx and dFdy give); the pixel px of the picture's pixels
// across (look_floor)
vec3 look_ground(vec4 a, vec4 dx, vec4 dy, float px, float ab, float way) {
	vec4 fw = abs(dx) + abs(dy);
#ifndef LOOK_IN_ZONE
	a.z = 0.5;      // look_ground_at's, and so its neighbours': now the compiler knows, and leaves the pattern's third axis out
	fw.z = 0.0;
#endif
#ifdef GRAVITY
	vec2 g = look_grav_floor(a, fw.w, px);
	vec3 base = look_grav_colour(g.x), col = look_floor(a.xyz, fw.xyz, px, base, base * 0.85) * g.y;   // the checker as brightness
#else
	vec3 col = look_floor(a.xyz, fw.xyz, px, mix(LOOK_FLOOR_B[0], LOOK_FLOOR_A[0], ab), mix(LOOK_FLOOR_B[1], LOOK_FLOOR_A[1], ab));
#endif
	return mix(col, mix(LOOK_HORIZON_B, LOOK_HORIZON_A, ab), 1.0 - exp(-way / LOOK_HAZE));
}

// a toy cube's point in its own [-1, 1]^3 to 1 - its distance to the face's nearest edge (the
// cube's dark edges, body.gdshaderinc and look_seen)
float look_box_edge(vec3 box) {
	vec3 a = abs(box);
	float mid = a.x + a.y + a.z - max(max(a.x, a.y), a.z) - min(min(a.x, a.y), a.z);
	return 1.0 - mid;
}
