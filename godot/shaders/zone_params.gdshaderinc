// What ZoneSections' compute shaders are told of the space, the head and the eyes once a frame (its _ubo), and
// geo.gdshaderinc's names for it. A part of a compute shader's source, not a Godot shader's: zone_sections.gd puts it into
// zone_sections.gdshaderinc, vertex_watch.gd into its own, which reads the same buffer: with an order of its own
// it would read other numbers after a change here, and no compiler would say so.
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 space[4];      // the throat's numbers (WormholeSpace.numbers)
	vec4 tabx;          // g_tabx
	vec4 head_nl;       // head_n, head_l
	vec4 head_p;        // head_pos
	vec4 head_fr[3];    // head_f
	mat4 inv_view;      // INV_VIEW_MATRIX
	vec4 eye_off[2];    // each eye's EYE_OFFSET
	vec4 px;            // a pixel's angle at the middle of each eye's picture, rad; what share of one is culled
	mat4 proj[2];       // each eye's PROJECTION_MATRIX
	vec4 view;          // the pictures' size in pixels
} zp;

#define g_prof zp.space[0]
#define g_prof2 zp.space[1]
#define g_tabx zp.tabx
#define head_l zp.head_nl.w
#define head_n zp.head_nl.xyz
#define head_f zp.head_fr
#define head_pos zp.head_p.xyz
#define g_lift zp.space[2].x
