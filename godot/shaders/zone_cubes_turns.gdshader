shader_type spatial;
// The cubes in the curved zone, by the cells whose pixels have to find the turn of the cylinder.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) true
#define ZONE_SEARCH
#include "res://shaders/zone_bodies.gdshaderinc"
