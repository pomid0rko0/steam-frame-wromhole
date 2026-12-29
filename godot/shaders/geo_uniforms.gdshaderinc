// The uniforms geo.gdshaderinc reads, for Godot's shaders (Renderer sets them: the throat's
// tables with its radii, its numbers with its length and height too, the head every frame).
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
uniform float head_l;
uniform vec3 head_n;
uniform vec4 head_f[3];
uniform vec3 head_pos;
