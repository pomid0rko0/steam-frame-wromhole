// What ZoneSections' compute shaders are told of the space and the eyes once a frame (its _ubo), and
// geo.gdshaderinc's names for it. A part of a compute shader's source, not a Godot shader's: zone_sections.gd puts it into
// zone_sections.gdshaderinc, vertex_watch.gd into its own, which reads the same buffer: with an order of its own
// it would read other numbers after a change here, and no compiler would say so.
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 space[4];      // the throat's numbers (WormholeSpace.numbers)
	vec4 tabx;          // g_tabx
	vec4 eyes[10];      // SpaceEyes.rows: each eye's (el, en), ex, ey, ez, (r, the root of u, r - rho0)
	vec4 eye_off[2];    // each eye's EYE_OFFSET
	vec4 px;            // a pixel's angle at the middle of each eye's picture, rad; what share of one is culled
	mat4 proj[2];       // each eye's PROJECTION_MATRIX
	vec4 view;          // the pictures' size in pixels
} zp;

#define g_prof zp.space[0]
#define g_prof2 zp.space[1]
#define g_tabx zp.tabx
#define g_lift zp.space[2].x
