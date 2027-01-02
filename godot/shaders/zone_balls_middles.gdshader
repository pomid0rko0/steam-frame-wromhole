shader_type spatial;
// The middles of the balls in the curved zone.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) false
#include "res://shaders/zone_middles.gdshaderinc"
