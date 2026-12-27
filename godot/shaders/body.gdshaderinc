// Bodies: meshes drawn by Godot's rasterizer, each vertex put where the eye of this view sees it,
// at the length of the light's way there along that direction, so depth orders bodies by how far
// light goes. The pixel then only shades. docs/geometry.md, «Как рисуется кадр».
//   DIRECT (toy_ball.gdshader, toy_cube.gdshader) and STATIC: bodies out in a flat universe, seen
//     straight: only from an eye out in the same universe, by the straight line from it (an
//     ordinary camera); a fragment whose line of sight goes through the curved zone's ball is
//     dropped: that part of the view is the lens's (foveation.gdshaderinc, which draws these bodies
//     there along the rays that come out of the zone, and the bodies in it: zone_rays.gdshaderinc).
//   FIRST (first_ball.gdshader, first_cube.gdshader): toys in the curved zone, or reaching into it, by
//     the image light turns to by less than pi, each vertex along that geodesic: what is held or stands
//     near, sharp at the full resolution wherever the eye looks. Renderer draws those whose whole such
//     image is one piece, and the rays (zone_rays.gdshaderinc) their other images. Round the far side
//     of the eye's axis it closes into a ring with the next one: such a body is the rays' alone.
//   Else: each vertex along its geodesics (geo_see_image), every image.
//   TOY: balls (BALL) and cubes (CUBE) of the physics (ball_world.gd), one MultiMesh each. An
//     instance: its centre C (a point of R^4) and body axes E1, E2 packed in the transform's 12
//     numbers (Renderer.pack), E3 from them and the space's normal; INSTANCE_CUSTOM = (colour,
//     radius or half size). A ball is the space's points at chord distance radius from C
//     (BallWorld's ball); a cube its 4D box cut by the space: the points whose offsets from C
//     along E1, E2, E3 are within the half size. With DIRECT the entire body is in a flat sheet:
//     the unit sphere or cube [-1, 1]^3 scaled and turned in xyz, w constant.
//     Below the floor they are hidden: the floor hides whatever is below it.
//   STATIC (scene.gdshader): the scene's objects, vertices in chart coordinates of universe
//     sheet (A +1, B -1), all in the flat sheets.
//   BEAM: one instance per image, each vertex by its own plane through the centre.
//   ARROWS (arrows.gdshader): the gravity view's field lines with their arrows, in chunks (below,
//     line_view), unlit, in their colour, but for their outline (arrow_rim): the pixels neither
//     inside the coloured part (three numbers all at least 0) nor inside the line's (two; Renderer.
//     _line_chunks); an arrow, coloured over its line, a hair nearer the eye in depth; each vertex's
//     place in the view of each eye and image worked out by FieldLines.
//   BEAM (beam.gdshader): a hand's pointing beam (Renderer.set_beam), a tube round a line of up to
//     BEAM_POINTS points of R^4 (beam_p, beam_n of them), beam_r[i] in radius at point i; its mesh
//     (Renderer._beam_mesh) a ring a point, VERTEX.x the point, VERTEX.y the angle round it from
//     up (R^4's z, else x, made orthogonal to the line and the space's normal). Unlit, in beam_col;
//     below the floor hidden.
// Lit in R^4: the normal of the surface and the sun (look_sun4) as tangent vectors at the point. A
// cube is lit by the face each pixel is on (its largest box coordinate): a vertex on an edge is on
// two faces, and a normal of either in it would be spread over the other's triangles (along every
// edge of a cube).
#if defined(STATIC) && !defined(DIRECT)
#define DIRECT
#endif
#ifdef DIRECT
#define GEO_EYE_FLAT
#endif
#if defined(ARROWS) || defined(BEAM)
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;
#else
render_mode unshaded, cull_back, fog_disabled, shadows_disabled;
#endif

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"

#ifdef STATIC
uniform float sheet = 1.0;       // the universe: A +1, B -1
#endif
#ifdef BEAM
#define BEAM_POINTS 48           // Renderer.BEAM_POINTS
uniform vec4 beam_p[BEAM_POINTS];
uniform float beam_r[BEAM_POINTS];
uniform int beam_n = 0;
uniform vec3 beam_col : source_color = vec3(1.0);
#endif
#ifdef ARROWS
uniform vec3 arrow_rim : source_color = vec3(0.02);   // the outline's colour (Renderer.ARROW_RIM_COLOR)
// drawn in chunks (Renderer.line_chunks, line_mesh: VERTEX.x the vertex's place in its chunk), an
// instance a chunk's image that FieldLines' LINE_LISTS found drawn: (chunk, image) at texel
// INSTANCE_ID of line_list in row-major order. In line_view, one row per chunk containing
// LINE_CV vertices for each image and eye: (EYE_OFFSET + len dir, fell). Each vertex's
// colour and ways inside the coloured parts at (3 its place + 0, 1, 2, chunk) of line_data
const int LINE_CV = 18;          // Renderer.LINE_CV
uniform sampler2D line_view : filter_nearest, repeat_disable;
uniform sampler2D line_data : filter_nearest, repeat_disable;
uniform sampler2D line_list : filter_nearest, repeat_disable;
#endif

#ifdef CUBE
// each face axis's normal (the axis, tangent at the point, unit) against the sun, up and the
// light's way in (n . sun, n . up, -n . ray): the fragment takes its face's
varying vec3 v_lit1;
varying vec3 v_lit2;
varying vec3 v_lit3;
#else
varying vec4 v_n;       // the surface's normal (R^4)
varying vec4 v_sun;     // toward the sun (R^4, tangent there)
varying vec4 v_up;      // up (R^4, tangent there)
varying vec4 v_ray;     // the light's way in (R^4)
#endif
varying float v_l;
varying float v_h;      // upper bound on the lowest height on the way here
varying vec3 v_col;
#ifdef DIRECT
varying vec3 v_p;       // the point (R^4's xyz)
varying flat vec3 v_eye;     // the eye (R^4's xyz)
#endif
#ifdef TOY
varying vec3 v_box;     // a cube's point in its own coordinates [-1, 1]^3
#endif
#ifdef ARROWS
varying vec3 v_inner;   // how far inside the coloured part (CUSTOM0), and inside its line's (UV2)
varying vec2 v_line;
#endif


#ifdef FIRST
// the point of the space on the line Q0 + c N nearest c = 0 (N about normal there): Newton on c
vec4 geo_onto(vec4 Q0, vec4 N) {
	float c = 0.0;
	for (int i = 0; i < 4; i++) {
		vec4 Q = Q0 + c * N;
		float rho = length(Q.xyz);
		vec3 s = geo_sdf(rho, Q.w);
		c -= s.x / (s.y * dot(Q.xyz, N.xyz) / rho + s.z * N.w);
	}
	return Q0 + c * N;
}
#endif

void vertex() {
	vec4 P;
#ifndef CUBE
	vec4 nrm;
#endif
#if defined(TOY)
	vec4 C = vec4(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].x);
	vec4 E1 = vec4(MODEL_MATRIX[1].yz, MODEL_MATRIX[2].xy);
	vec4 E2 = vec4(MODEL_MATRIX[2].z, MODEL_MATRIX[3].xyz);
	vec4 E3;
#ifdef FIRST
	// onto the space along its normal at the centre: a cube's slabs hold along it, a ball's points are
	// drawn in to stay at its radius
	float size = INSTANCE_CUSTOM.a;
	vec4 Nc = geo_normal(C);
	E3 = -geo_cross4(E1, E2, Nc);
	vec4 x = size * (VERTEX.x * E1 + VERTEX.y * E2 + VERTEX.z * E3);
	P = geo_onto(C + x, Nc);
#ifdef BALL
	for (int i = 0; i < 2; i++) {
		float off = dot(P - C, Nc);
		P = geo_onto(C + x * (sqrt(max(size * size - off * off, 0.0)) / size), Nc);
	}
#endif
#else
	P = geo_flat_vertex(C, E1, E2, VERTEX, INSTANCE_CUSTOM.a, E3);
#endif
#ifdef BALL
	nrm = P - C;
#endif
#elif defined(ARROWS)
	P = vec4(0.0);
	nrm = vec4(0.0);
#elif defined(BEAM)
	int last = max(beam_n - 1, 0);
	int i = clamp(int(VERTEX.x + 0.5), 0, last);
	vec4 C = beam_p[i];
	vec4 N = geo_normal(C);
	vec4 T = beam_p[min(i + 1, last)] - beam_p[max(i - 1, 0)];
	T = normalize(T - dot(T, N) * N);
	vec4 up = vec4(0.0, 0.0, 1.0, 0.0);
	vec4 e1 = up - dot(up, N) * N - dot(up, T) * T;
	if (dot(e1, e1) < 1e-4) {
		up = vec4(1.0, 0.0, 0.0, 0.0);
		e1 = up - dot(up, N) * N - dot(up, T) * T;
	}
	e1 = normalize(e1);
	vec4 e2 = geo_cross4(T, e1, N);
	P = C + beam_r[i] * (cos(VERTEX.y) * e1 + sin(VERTEX.y) * e2);      // off the space by its bend over a finger's width: geo_l_of puts it there
	nrm = vec4(0.0);
#else
	vec3 xc = VERTEX - vec3(0.0, 0.0, g_lift);
	float h = g_prof.z - g_prof.y * geo_sin(g_prof2.w) + g_prof.y;
	P = sheet > 0.0 ? vec4(xc, h) : vec4(-xc.x, xc.yz, -h);
	nrm = vec4(sheet > 0.0 ? NORMAL.x : -NORMAL.x, NORMAL.yz, 0.0);
#endif
	vec3 pn;
#ifdef ARROWS
	pn = vec3(1.0, 0.0, 0.0);       // its place in the view worked out already (below)
	float pl = 0.0;
#elif defined(DIRECT)
	float pl = sign(P.w) * (g_prof.w + length(P.xyz) - g_prof2.x);
#else
	float pl = geo_l_of(P, pn);
#endif
	// the place in the view first: what only the shading needs is worked out after the search,
	// not held through it
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(INV_VIEW_MATRIX, EYE_OFFSET, el, en, ex, ey, ez);
	vec4 arrive;
#ifdef DIRECT
	// straight from an eye out in the same flat universe; from anywhere else not at all (all its
	// corners off the view's right edge)
	float side = el < 0.0 ? -1.0 : 1.0;
	vec3 xe = geo_r(abs(el)) * en;
	vec3 d3 = P.xyz - xe;
	v_p = P.xyz;
	v_eye = xe;
	float fell = 0.0;
	arrive = vec4(normalize(d3), 0.0);
	if (abs(el) >= g_prof.w && P.w * side > 0.0) {
		vec4 Dv = vec4(side * dot(d3, en), d3 - dot(d3, en) * en);
		POSITION = PROJECTION_MATRIX * vec4(EYE_OFFSET + vec3(dot(Dv, ex), dot(Dv, ey), dot(Dv, ez)), 1.0);
	} else {
		POSITION = vec4(2.0, 0.0, 0.5, 1.0);
	}
#else
#ifdef ARROWS
	// worked out once a frame for each eye and image (FieldLines' LINES, as below)
	int cols = textureSize(line_list, 0).x;
	vec4 lc = texelFetch(line_list, ivec2(INSTANCE_ID % cols, INSTANCE_ID / cols), 0);
	int chunk = int(lc.x + 0.5), image = int(lc.y + 0.5), place = int(VERTEX.x + 0.5);
	vec4 lv = texelFetch(line_view, ivec2((2 * image + int(VIEW_INDEX)) * LINE_CV + place, chunk), 0);
	float fell = lv.w;
	arrive = vec4(0.0);
	POSITION = PROJECTION_MATRIX * vec4(lv.xyz, 1.0);
#else
	// image INSTANCE_ID of each vertex, by its own plane (a triangle across the axis
	// through the eye and the centre would join two images: a long thin line or tube there does)
	float c = dot(en, pn);
	float sd = length(cross(en, pn));
	vec3 t = sd > 1e-9 ? (pn - c * en) / sd : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	float len, fell;
#ifdef FIRST
	const int image = 0;
#else
	int image = INSTANCE_ID;
#endif
	vec4 dir = geo_see_image(el, en, pl, pn, t, geo_atan2(sd, c), image, len, arrive, fell);
	POSITION = PROJECTION_MATRIX * vec4(EYE_OFFSET + len * vec3(dot(dir, ex), dot(dir, ey), dot(dir, ez)), 1.0);
#endif
#endif
#ifdef ARROWS
	vec4 Np = vec4(0.0);
	v_col = texelFetch(line_data, ivec2(3 * place, chunk), 0).rgb;
	v_inner = texelFetch(line_data, ivec2(3 * place + 1, chunk), 0).xyz;
	v_line = texelFetch(line_data, ivec2(3 * place + 2, chunk), 0).xy;
#elif defined(BEAM)
	vec4 Np = N;
	v_col = beam_col;
#else
#ifdef DIRECT
	vec4 Np = vec4(0.0, 0.0, 0.0, -sign(P.w));
#else
	vec4 Np = geo_normal(P);
#endif
#if defined(TOY)
	v_col = INSTANCE_CUSTOM.rgb;
#endif
#ifdef TOY
#ifdef CUBE
	v_box = VERTEX;
#endif
#else
	v_col = COLOR.rgb;
#endif
#endif
	vec4 s4 = look_sun4(pl);
	vec4 sun = s4 - dot(s4, Np) * Np;
	vec4 up4 = vec4(0.0, 0.0, 1.0, 0.0) - Np.z * Np;
#ifdef CUBE
	// unit vectors here (up is none where the space's normal is up: nought, as is its light)
	vec4 sh = sun * inversesqrt(max(dot(sun, sun), 1e-12));
	vec4 uh = up4 * inversesqrt(max(dot(up4, up4), 1e-12));
	vec4 rh = arrive * inversesqrt(max(dot(arrive, arrive), 1e-12));
	vec4 a1 = E1 - dot(E1, Np) * Np, a2 = E2 - dot(E2, Np) * Np, a3 = E3 - dot(E3, Np) * Np;
	a1 *= inversesqrt(max(dot(a1, a1), 1e-12));
	a2 *= inversesqrt(max(dot(a2, a2), 1e-12));
	a3 *= inversesqrt(max(dot(a3, a3), 1e-12));
	v_lit1 = vec3(dot(a1, sh), dot(a1, uh), -dot(a1, rh));
	v_lit2 = vec3(dot(a2, sh), dot(a2, uh), -dot(a2, rh));
	v_lit3 = vec3(dot(a3, sh), dot(a3, uh), -dot(a3, rh));
#else
	v_n = nrm - dot(nrm, Np) * Np;
	v_sun = sun;
	v_up = up4;
	v_ray = arrive;
#endif
	v_l = pl;
	v_h = P.z + g_lift;
	// to find where the headset's GPU makes a ray of the search not finite (the PC's never do):
	// cyan where one was passed over, magenta where geo_see's stand-in took the vertex
	if (fell > 0.0) v_col = mix(v_col, fell > 0.75 ? vec3(1.0, 0.0, 1.0) : vec3(0.0, 1.0, 1.0), 0.7);
}

void fragment() {
#if defined(TOY) || defined(BEAM)
	if (v_h < 0.0) discard;
#endif
#ifdef DIRECT
	// the line of sight through the curved zone's ball: the lens's
	vec3 d = v_p - v_eye;
	float t = clamp(-dot(v_eye, d) / dot(d, d), 0.0, 1.0);
	vec3 m = v_eye + t * d;
	if (dot(m, m) < g_prof2.x * g_prof2.x) discard;
#endif
#ifdef ARROWS
	bool inside = min(v_inner.x, min(v_inner.y, v_inner.z)) >= 0.0 || min(v_line.x, v_line.y) >= 0.0;
	ALBEDO = inside ? v_col : arrow_rim;
#elif defined(BEAM)
	ALBEDO = v_col;
#else
#ifdef CUBE
	// the face this pixel is on: its largest box coordinate
	vec3 ab = abs(v_box);
	vec3 lit = ab.x >= ab.y && ab.x >= ab.z ? sign(v_box.x) * v_lit1 : (ab.y >= ab.z ? sign(v_box.y) * v_lit2 : sign(v_box.z) * v_lit3);
	vec3 col = look_body(v_col, lit.x, lit.y, lit.z, v_l);
	// dark edges: the distance to the face's nearest edge in pixels
	float e = look_box_edge(v_box);
	float fw = max(fwidth(e), 1e-5);
	col *= mix(0.45, 1.0, clamp((e - 0.04) / fw + 0.5, 0.0, 1.0));
#else
	vec4 n = normalize(v_n);
	float nl = dot(n, normalize(v_sun));
	float up = dot(n, normalize(v_up));
	float nv = -dot(n, normalize(v_ray));
	vec3 col = look_body(v_col, nl, up, nv, v_l);
#endif
	ALBEDO = col;
#endif
}
