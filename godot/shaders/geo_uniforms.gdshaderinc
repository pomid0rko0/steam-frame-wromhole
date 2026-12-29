// The uniforms geo.gdshaderinc reads, for Godot's shaders (Renderer sets them: the throat's
// tables with its radii, its numbers with its length and height too), and the eyes (SpaceEyes,
// every frame).
#include "res://shaders/layout.gdshaderinc"
uniform vec4 g_space[4];           // the throat's numbers (WormholeSpace.numbers)
#define g_prof g_space[0]
#define g_prof2 g_space[1]
#define g_lift g_space[2].x        // the throat's centre above the floor
#define g_beta g_space[2].y        // gravity's dipole outside (look.gdshaderinc, look_grav_floor)
#define g_grav g_space[3]          // gravity on the throat's cylinder and on a fillet (look.gdshaderinc, look_grav_at)
uniform vec4 g_tabx;
#ifdef GRAVITY
uniform sampler2D g_gravtab : filter_linear, repeat_disable;
#endif
uniform sampler2D g_tab : filter_nearest, repeat_disable;
uniform sampler2D space_eyes : filter_nearest, repeat_disable;   // SpaceEyes.tex

// Eye v (VIEW_INDEX) in the space: its l and n, and the camera's axes (right, up, back) there,
// tangent vectors. Under multiview Godot has one camera for both eyes, set back so that its frustum
// holds both, each eye at EYE_OFFSET in its space (the eye's own turn is in its projection). So a
// point's place in the camera's space is EYE_OFFSET plus its direction from the eye along those axes.
// Worked out once a frame for everything that draws: SpaceEyes says why.
void geo_eye(int v, out float el, out vec3 en, out vec4 ex, out vec4 ey, out vec4 ez) {
	vec4 at = texelFetch(space_eyes, ivec2(0, v), 0);
	el = at.x;
	en = at.yzw;
	ex = texelFetch(space_eyes, ivec2(1, v), 0);
	ey = texelFetch(space_eyes, ivec2(2, v), 0);
	ez = texelFetch(space_eyes, ivec2(3, v), 0);
}
// its r, the root of its u on the fillet, r - rho0 (geo_r, geo_u, geo_dr)
vec3 geo_eye_r(int v) { return texelFetch(space_eyes, ivec2(4, v), 0).xyz; }
