shader_type spatial;
// The middles of the cubes' faces in the curved zone.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) true
#define ZONE_CUBE_MIDDLES
#include "res://shaders/zone_middles.gdshaderinc"
