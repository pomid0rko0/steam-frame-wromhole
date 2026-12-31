shader_type spatial;
// The cubes in the curved zone.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) true
#include "res://shaders/zone_bodies.gdshaderinc"
