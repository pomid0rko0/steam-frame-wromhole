// The gravity view's field lines before they are drawn, for field_lines.gd: a compute shader's body, not a
// Godot shader's. It puts the header (the version, LINES or LINE_LISTS) before it and geo.gdshaderinc
// where it says. The eyes are those of the render camera, as the vertex shaders' (geo_eye).
layout(set = 0, binding = 0) uniform sampler2D g_tab;
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 prof;          // g_prof
	vec4 prof2;         // g_prof2
	vec4 tabx;          // g_tabx
	vec4 head_nl;       // head_n, head_l
	vec4 head_p;        // head_pos
	vec4 head_fr[3];    // head_f
	vec4 floor_;        // (g_lift, g_beta)
	mat4 inv_view;      // INV_VIEW_MATRIX
	vec4 eye_off[2];    // each eye's EYE_OFFSET
	mat4 proj[2];       // each eye's PROJECTION_MATRIX
	vec4 view;          // the pictures' size in pixels, what share of one is culled
} zp;
layout(push_constant, std430) uniform Kind {
	ivec4 counts;       // LINES: the vertices; LINE_LISTS: the chunks, their images, the views
} pc;
const int LINE_STEPS = 5;           // Renderer.LINE_STEPS, LINE_ARROWS, LINE_CV
const int LINE_ARROWS = 2;
const int LINE_CV = 2 * (LINE_STEPS + 1) + 3 * LINE_ARROWS;
// A row per chunk. More metres add rows, not vertices to a row.
ivec2 fl_line_texel(int v, int j, int z) {
	return ivec2((2 * j + z) * LINE_CV + v % LINE_CV, v / LINE_CV);
}
#ifdef LINES
// the field lines' vertices (Renderer.line_chunks: l, n.y, n.z, 1 for an arrow's) and where each is in
// the view of each eye, image by image (LINES' out, the lines' vertex shader's in: body.gdshaderinc,
// ARROWS, line_view)
layout(set = 1, binding = 0, std430) restrict readonly buffer LineIn { vec4 v[]; } line_in;
layout(set = 1, binding = 1, rgba32f) uniform restrict writeonly image2D line_out;
#else
// the field lines' vertices in the view (LINES' out), the chunks' images drawn (texel k: (chunk,
// image); the lines' vertex shader's in: body.gdshaderinc, ARROWS, line_list) and their draw command
layout(set = 1, binding = 0, rgba32f) uniform restrict readonly image2D line_view_img;
layout(set = 1, binding = 1, rgba32f) uniform restrict writeonly image2D line_list_img;
layout(set = 1, binding = 2, std430) buffer LineCmd { uint v[]; } line_cmd;
#endif

#define g_prof zp.prof
#define g_prof2 zp.prof2
#define g_tabx zp.tabx
#define head_l zp.head_nl.w
#define head_n zp.head_nl.xyz
#define head_f zp.head_fr
#define head_pos zp.head_p.xyz
#define g_lift zp.floor_.x

#include_geo

#ifdef LINES
// The gravity view's field lines: each vertex's place in the view of each eye, image by image (an
// invocation each: x the vertex, y the image, z the eye; pc.counts.x the vertices), as the vertex
// shader would put it (geo_see_image, the point at EYE_OFFSET + len dir; an arrow's a hair nearer,
// over its line): a search a vertex, image and eye once a frame here, not in each vertex shader the
// GPU runs on it. Out at fl_line_texel: that point, and fell (body.gdshaderinc's colours).
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uvec3 id = gl_GlobalInvocationID;
	if (int(id.x) >= pc.counts.x) return;
	vec4 q = line_in.v[id.x];
	vec3 pn = vec3(0.0, q.y, q.z);
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(zp.inv_view, zp.eye_off[id.z].xyz, el, en, ex, ey, ez);
	// Without this return lavapipe's optimizer (LLVM 21) makes the search below endless. An eye that is
	// not a number sees no lines anyway.
	if (!geo_finite(el)) return;
	// its plane through the centre, as the vertex shader's: a triangle across the axis through the
	// eye and the centre would join two images
	float c = dot(en, pn);
	float sd = length(cross(en, pn));
	vec3 t = sd > 1e-9 ? (pn - c * en) / sd : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
	float len, fell;
	vec4 arrive;
	vec4 dir = geo_see_image(el, en, q.x, pn, t, geo_atan2(sd, c), int(id.y), len, arrive, fell);
	len *= 1.0 - 1e-3 * q.w;
	vec3 pv = zp.eye_off[id.z].xyz + len * vec3(dot(dir, ex), dot(dir, ey), dot(dir, ez));
	imageStore(line_out, fl_line_texel(int(id.x), int(id.y), int(id.z)), vec4(pv, fell));
}
#else
// One workgroup: each chunk of the field lines (Renderer.line_chunks: pc.counts.x of them) in each of
// its pc.counts.y images, into the list of those drawn (line_list_img) and their count into the draw
// command (its second number), if in either eye (pc.counts.z views) a triangle of it (Renderer.
// line_mesh's) is in the picture (its corners' box, 2 pixels past the edges) and at least
// FieldLines.CULL_PX of a pixel across (its shortest height), or has a corner behind the eye and
// another before it (its rest may show); one with a corner not a number is not drawn at all.
layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;
shared uint s_count;
// vertex v of image j in eye z: its place in pixels from the picture's middle, and its clip w
vec3 fl_line_px(int v, int j, int z) {
	vec4 p = imageLoad(line_view_img, fl_line_texel(v, j, z));
	vec4 c = zp.proj[z] * vec4(p.xyz, 1.0);
	return vec3(0.5 * zp.view.xy * c.xy / c.w, c.w);
}
// the triangle of corners a, b, c drawn
bool fl_line_seen(vec3 a, vec3 b, vec3 c) {
	if (!geo_finite(a.x + a.y + a.z + b.x + b.y + b.z + c.x + c.y + c.z)) return false;
	int front = int(a.z > 0.0) + int(b.z > 0.0) + int(c.z > 0.0);
	if (front == 0) return false;
	if (front < 3) return true;
	vec2 lo = min(min(a.xy, b.xy), c.xy), hi = max(max(a.xy, b.xy), c.xy);
	vec2 edge = 0.5 * zp.view.xy + 2.0;
	if (any(greaterThan(lo, edge)) || any(lessThan(hi, -edge))) return false;
	float e = max(length(b.xy - a.xy), max(length(c.xy - b.xy), length(a.xy - c.xy)));
	float twice = abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x));
	return e > 0.0 && twice / e >= zp.view.z;
}
void main() {
	int tid = int(gl_LocalInvocationID.x);
	if (tid == 0) s_count = 0u;
	barrier();
	int n = pc.counts.x, images = pc.counts.y, views = pc.counts.z;
	for (int it = tid; it < n * images; it += 256) {
		int ch = it / images, j = it % images, v0 = ch * LINE_CV;
		bool seen = false;
		for (int z = 0; z < 2; z++) {
			if (z >= views || seen) break;
			// the strip's quads (2 i, 2 i + 2, 2 i + 1) and (2 i + 1, 2 i + 2, 2 i + 3), then the arrows
			vec3 a = fl_line_px(v0, j, z), b = fl_line_px(v0 + 1, j, z);
			for (int i = 0; i < LINE_STEPS; i++) {
				vec3 c = fl_line_px(v0 + 2 * i + 2, j, z), d = fl_line_px(v0 + 2 * i + 3, j, z);
				seen = seen || fl_line_seen(a, c, b) || fl_line_seen(b, c, d);
				a = c;
				b = d;
			}
			for (int k = 0; k < LINE_ARROWS; k++) {
				int u = v0 + 2 * (LINE_STEPS + 1) + 3 * k;
				seen = seen || fl_line_seen(fl_line_px(u, j, z), fl_line_px(u + 1, j, z), fl_line_px(u + 2, j, z));
			}
		}
		if (seen) {
			uint k = atomicAdd(s_count, 1u);
			imageStore(line_list_img, ivec2(int(k) % images, int(k) / images), vec4(float(ch), float(j), 0.0, 0.0));
		}
	}
	barrier();
	if (tid == 0) line_cmd.v[1] = s_count;
}
#endif
