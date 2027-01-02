shader_type spatial;
// The places of a near cube's picture that have an edge in them, in the curved zone.
render_mode unshaded, cull_disabled, fog_disabled, shadows_disabled;

#define ZONE_CUBE(size) true
#define ZONE_CUBE_MIDDLES
#define ZONE_CUBE_EDGES
#include "res://shaders/zone_middles.gdshaderinc"
