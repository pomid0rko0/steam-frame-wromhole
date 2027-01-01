// Bodies: meshes drawn by Godot's rasterizer, each vertex put where the eye of this view sees it,
// at the length of the light's way there along that direction, so depth orders bodies by how far
// light goes. The pixel then only shades. docs/geometry.md, «Как рисуется кадр».
// They are out in a flat universe, seen straight: only from an eye out in the same universe, by the straight line from it (an
// ordinary camera). A fragment whose line of sight goes through the curved zone's ball is
// dropped: that part of the view is the lens's (lens.gdshaderinc, which draws these bodies
// there along the rays that come out of the zone). Those in the zone are zone_bodies.gdshaderinc's.
//   TOY: balls (BALL) and cubes (CUBE) of the physics (ball_world.gd), one MultiMesh each. An
//     instance: its centre C (a point of R^4) and body axes E1, E2 packed in the transform's 12
//     numbers (Renderer.pack), E3 from them and the space's normal; INSTANCE_CUSTOM = (colour,
//     radius or half size). A ball is the space's points at chord distance radius from C
//     (BallWorld's ball); a cube its 4D box cut by the space: the points whose offsets from C
//     along E1, E2, E3 are within the half size. The entire body is in a flat sheet:
//     the unit sphere or cube [-1, 1]^3 scaled and turned in xyz, w constant.
//     Below the floor they are hidden: the floor hides whatever is below it. A field line in front of them is mixed over them, as over the scene's objects (behind.gdshaderinc).
//   STATIC (scene.gdshader): the scene's objects, vertices in chart coordinates of universe
//     sheet (A +1, B -1), all in the flat sheets.
// Lit in R^4: the normal of the surface and the sun (look_sun4) as tangent vectors at the point. A
// cube is lit by the face each pixel is on (its largest box coordinate): a vertex on an edge is on
// two faces, and a normal of either in it would be spread over the other's triangles.
// No face is culled. With a body at the face one eye may be inside it, or so near that the near plane cuts its near side
// open: all that eye has of the body are the faces turned away, and with cull_back the body would be gone from it and stay
// in the other eye.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#include "res://shaders/geo_uniforms.gdshaderinc"
#include "res://shaders/geo.gdshaderinc"
#include "res://shaders/look.gdshaderinc"

#ifdef STATIC
uniform float sheet = 1.0;       // the universe: A +1, B -1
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
varying vec3 v_p;       // the point (R^4's xyz)
varying flat vec3 v_eye;     // the eye (R^4's xyz)
#ifdef TOY
varying vec3 v_box;     // a cube's point in its own coordinates [-1, 1]^3
#endif
#ifdef LINES
#include "res://shaders/behind.gdshaderinc"
#endif

void vertex() {
	vec4 P;
#ifndef CUBE
	vec4 nrm;
#endif
#ifdef TOY
	vec4 C = vec4(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].x);
	vec4 E1 = vec4(MODEL_MATRIX[1].yz, MODEL_MATRIX[2].xy);
	vec4 E2 = vec4(MODEL_MATRIX[2].z, MODEL_MATRIX[3].xyz);
	vec4 E3;
	P = geo_flat_vertex(C, E1, E2, VERTEX, INSTANCE_CUSTOM.a, E3);
#ifdef BALL
	nrm = P - C;
#endif
#else
	vec3 xc = VERTEX - vec3(0.0, 0.0, g_lift);
	float h = g_prof.z - g_prof.y * geo_sin(g_prof2.w) + g_prof.y;
	P = sheet > 0.0 ? vec4(xc, h) : vec4(-xc.x, xc.yz, -h);
	nrm = vec4(sheet > 0.0 ? NORMAL.x : -NORMAL.x, NORMAL.yz, 0.0);
#endif
	float pl = sign(P.w) * (g_prof.w + length(P.xyz) - g_prof2.x);
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(int(VIEW_INDEX), el, en, ex, ey, ez);
	// straight from an eye out in the same flat universe; from anywhere else not at all (all its
	// corners off the view's right edge): the floor's pass draws them then, by the same l of the eye
	float side = el < 0.0 ? -1.0 : 1.0;
	vec3 xe = geo_eye_r(int(VIEW_INDEX)).x * en;
	vec3 d3 = P.xyz - xe;
	v_p = P.xyz;
	v_eye = xe;
	vec4 arrive = vec4(normalize(d3), 0.0);
	if (abs(el) >= g_prof.w && P.w * side > 0.0) {
		vec4 Dv = vec4(side * dot(d3, en), d3 - dot(d3, en) * en);
		POSITION = PROJECTION_MATRIX * vec4(EYE_OFFSET + vec3(dot(Dv, ex), dot(Dv, ey), dot(Dv, ez)), 1.0);
	} else {
		POSITION = vec4(2.0, 0.0, 0.5, 1.0);
	}
	vec4 Np = vec4(0.0, 0.0, 0.0, -sign(P.w));
#ifdef TOY
	v_col = INSTANCE_CUSTOM.rgb;
#ifdef CUBE
	v_box = VERTEX;
#endif
#else
	v_col = COLOR.rgb;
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
}

void fragment() {
#ifdef TOY
	if (v_h < 0.0) discard;
#endif
	// the line of sight through the curved zone's ball: the lens's
	if (geo_through_ball(v_eye, v_p - v_eye)) discard;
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
#ifdef LINES
	// (the field lines are at x = 0: none is before what is on the eye's side of that)
	if (v_eye.x * v_p.x < 0.0) {
		mediump vec4 line = lines_before(length(v_p - v_eye), FRAGCOORD.xy, int(VIEW_INDEX));
		col = col * (1.0 - line.a) + line.rgb;
	}
#endif
	ALBEDO = col;
}
