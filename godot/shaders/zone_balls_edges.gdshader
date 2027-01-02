shader_type spatial;
// The places of a near ball's picture that have its outline in them, in the curved zone.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) false
#define ZONE_EDGES
#include "res://shaders/zone_middles.gdshaderinc"
