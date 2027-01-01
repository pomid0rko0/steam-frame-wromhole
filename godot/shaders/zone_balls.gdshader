shader_type spatial;
// The balls in the curved zone, by the cells that know the turn of the cylinder they show (zone_balls_turns.gdshader: the others).
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) false
#define ZONE_KNOWN
#include "res://shaders/zone_bodies.gdshaderinc"
