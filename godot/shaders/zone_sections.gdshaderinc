// The meshes of the bodies in the curved zone (balls: zone.gdshaderinc, zone_ball_vertex; cubes:
// zone_cube.gdshaderinc), each node once a frame for each eye, for the bodies' vertex shader
// (body.gdshaderinc, ZONE): a compute shader's body, not a Godot shader's; zone_sections.gd puts the
// header (the version, BALL, CUBE_EDGES, CUBE_SPANS, CUBE_COLUMNS, CUBE, IMAGES, SIZES, RIBBONS,
// LISTS, PATHS, LINES or LINE_LISTS) before it and geo.gdshaderinc, zone.gdshaderinc, zone_cube.gdshaderinc and
// zone_tail.gdshaderinc where it says.
//
// A node's place on the body does not depend on which image of it is drawn, only on the eye (whose
// direction from the centre is the axis the mesh is built round) and the body, so each node of a
// body's two meshes (the fine one and the coarse one, whose nodes the thin ones take) is worked out
// here once per eye, not in each vertex of each of its images. BALL and CUBE: a workgroup a column,
// x the column, its lanes the rows of the fine mesh then the coarse one; y: the body, of those in the zone of this kind (slots from
// pc.first.x on); z: the eye. Out: per node two texels of a layer per eye, (l, alpha, t.x, t.y) and
// (t.z, 1 if its steps came out not a number, else 0, 1 if it is no part of the surface (a cube's
// row between two parts of its section: body.gdshaderinc drops it), its column's side of a knot
// (zc_side; a ball's 0)) at x = 2 col and 2 col + 1, y = slot * slot_rows + the mesh's first row +
// row. Past the nodes a pair of rows per slot, from the bottom. Its last row holds
// two texels per column: (-min, max)
// of (l, alpha) and the direction t for SIZES. The preceding row of each pair
// holds IMAGES' ball columns (zone_ball_column and t), read by BALL.
//
// A cube's nodes come after three passes of its own (zone_cube.gdshaderinc), each into plan_img (a
// layer per eye, PLAN_ROWS rows a cube's slot) or col_img, on what the one before wrote:
//   CUBE_EDGES: a workgroup a cube and eye: its edges near the axis (zc_edge_near's stages side by
//     side: an invocation a point of an edge, then one a fold or the point nearest the axis), the axis
//     (zc_axis; round one turned the edges again), then x the edge, its pieces (zc_pieces): row 1,
//     texels 9 e (the count) and 9 e + 1 + 2 k, 9 e + 2 + 2 k (piece k); the axis: texels 108 and
//     109 (the axis the mesh is built round and the knots' origin th0). From the pieces' ends,
//     sort the knots once: row 0, each span's two azimuths and column range (zc_span);
//   CUBE_SPANS: a workgroup a span (ZC_SPANS of them): its columns' (azimuth, span's middle,
//     span) in row 2 (zc_in_span) and its section at its middle (zc_sequence's stages),
//     its items' places and its faces' joins (zc_margin) side by side, row 3, texels 5 s to 5 s + 4;
//   CUBE_COLUMNS: x the column's pair of items (ZC_ITEMS / 2 a column): its two items at its
//     azimuth (zc_item_of, their pieces only read) in its span's order: col_img, a row a column
//     (y = slot * (columns + 1) + column), two items a texel. Row 0 of plan_img is free now:
//     texels 2 c and 2 c + 1 get column c's (t, knot side) and (m, span) for all its nodes;
//   CUBE: the two items for each row (zc_row) and the node between (zc_between).
//
// IMAGES: which images of each body are drawn at all. An image thinner across than a quarter of a
// pixel (ZoneSections.CULL_PX: the stereo test's rays a quarter of a pixel off a pixel's centre
// each way don't all meet it, so it counts for no pixel) is left out: next to the photon sphere and
// round the throat most of a small body's 20 are (a hand's ball's, seen from beside the zone, all
// but the first). How thick: the images of the points the body's reach off its centre in the ray's
// plane, along l and along alpha, and the angle between each pair's directions; a pixel there: its
// angle at the picture's middle times cos^2 of the way off it. For workgroups after the first,
// x - 32 is the image and y the way sought (the centre or one of the four points). In all
// groups, workgroup y selects the body (the zone's balls, then its cubes), z the eye.
// Out: a texel per image, body's slot and eye,
// (the centre's x, y, z the body was taken at, its mesh if drawn: 1 fine, 2 coarse as the index has
// it, then SIZES' as its place in the picture needs, ZS_*, 0 out of it; else 0): the vertex shader
// draws an image only where it says one for the centre its instance has; LISTS puts it in its mesh's
// list. In group zero, lane 0 prepares the tail's view of the body from the eye
// (zone_tail.gdshaderinc: its band off the inward radial,
// tail_band, past the last image, and its two sectors round it, tail_sector), once a frame for the
// tail's sectors (zone_tail.gdshader), not in each of their vertices: five texels after the
// images', (the centre's x, y, z, 1), (the band's least and greatest angle, the sectors' half
// width, 0), (their direction u, 0), (its strips' first copy each side, 1 if it has strips, 1 if
// they are outward: tail_strips), (how many of its strips are drawn each side, 0, 0: PATHS works
// them out from the strips); and lane 1 + k, its strip k (tail_strip, k up to TAIL_STRIPS:
// the last only where the band starts if every strip before it is apart), the texel after those,
// (side 0's least and greatest angle, side 1's).
//
// PATHS: each body's table of the ways from each eye (zone.gdshaderinc, «the paths by a table»),
// after IMAGES and the two grids. Only if the eye or a node needs the general path:
// one search per node, up to the last image drawn.
// Invocation x: the node (along l, then q), y: the body (as IMAGES), z: the eye. Out: a layer per
// eye, a node a texel at (k, slot * ZONE_PL + i), the body's frame at (ZONE_PQ, slot * ZONE_PL). Its
// invocation x = 0 also: how many of the body's tail's strips are drawn (tail_apart), from IMAGES'.

layout(set = 0, binding = 0) uniform sampler2D g_tab;   // geo.gdshaderinc names it; not read here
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
	vec4 px;            // a pixel's angle at the middle of each eye's picture, rad; what share of one is culled
	mat4 proj[2];       // each eye's PROJECTION_MATRIX
	vec4 view;          // the pictures' size in pixels
} zp;
layout(set = 0, binding = 2, std140) uniform Bodies {
	vec4 body[80];      // per slot: C, E1, E2, (size, colour)
} zb;
layout(push_constant, std430) uniform Kind {
	vec4 grid;          // this kind's meshes: columns, the fine one's rows, the coarse one's, a slot's rows
	ivec4 first;        // its first slot
} pc;
layout(set = 0, binding = 3, rgba32f) uniform restrict image2DArray out_img;   // the nodes (SIZES) and their bounds (PATHS, SIZES)
layout(set = 0, binding = 4, rgba32f) uniform restrict image2DArray cull_img;   // IMAGES' out, PATHS' in
layout(set = 0, binding = 5, rgba32f) uniform restrict writeonly image2DArray path_img;   // PATHS' out
layout(set = 0, binding = 6, rgba32f) uniform restrict image2DArray plan_img;   // the cube passes' (above)
layout(set = 0, binding = 7, rgba32f) uniform restrict image2DArray col_img;
#if defined(SIZES) || defined(RIBBONS)
layout(set = 1, binding = 0) uniform sampler2DArray s_paths;   // PATHS' out, as the vertices take it
#endif
#ifdef RIBBONS
// a cube's thin image's ribbon: per column the rows of its two nodes at the ends of its line in the
// picture and of the nearest (RIBBONS' out, the cubes' vertex shader's in: body.gdshaderinc, zone_ribbons): texel
// (column, image + images * the cube's index), a layer per eye
layout(set = 1, binding = 1, rgba32f) uniform restrict writeonly image2DArray ribbon_img;
#endif
#if defined(LINES) || defined(LINE_LISTS)
const int LINE_STEPS = 5;           // Renderer.LINE_STEPS, LINE_ARROWS, LINE_CV
const int LINE_ARROWS = 2;
const int LINE_CV = 2 * (LINE_STEPS + 1) + 3 * LINE_ARROWS;
// A row per chunk. More metres add rows, not vertices to a row.
ivec2 zs_line_texel(int v, int j, int z) {
	return ivec2((2 * j + z) * LINE_CV + v % LINE_CV, v / LINE_CV);
}
#endif
#ifdef LINES
// the field lines' vertices (Renderer.arrow_arrays: l, n.y, n.z, 1 for an arrow's) and where each is in
// the view of each eye, image by image (LINES' out, the lines' vertex shader's in: body.gdshaderinc,
// ARROWS, line_view)
layout(set = 1, binding = 0, std430) restrict readonly buffer LineIn { vec4 v[]; } line_in;
layout(set = 1, binding = 1, rgba32f) uniform restrict writeonly image2D line_out;
#endif
#ifdef LINE_LISTS
// the field lines' vertices in the view (LINES' out), the chunks' images drawn (texel k: (chunk,
// image); the lines' vertex shader's in: body.gdshaderinc, ARROWS, line_list) and their draw command
layout(set = 1, binding = 0, rgba32f) uniform restrict readonly image2D line_view_img;
layout(set = 1, binding = 1, rgba32f) uniform restrict writeonly image2D line_list_img;
layout(set = 1, binding = 2, std430) buffer LineCmd { uint v[]; } line_cmd;
#endif
#ifdef LISTS
// the lists of what each zone mesh draws (LISTS' out, the bodies' vertex shader's in: body.gdshaderinc,
// zone_list), and the draw commands' instance counts (Renderer's zone meshes', drawn indirect)
layout(set = 1, binding = 0, rgba32f) uniform restrict writeonly image2D list_img;
layout(set = 1, binding = 1, std430) buffer Cmd0 { uint v[]; } cmd0;
layout(set = 1, binding = 2, std430) buffer Cmd1 { uint v[]; } cmd1;
layout(set = 1, binding = 3, std430) buffer Cmd2 { uint v[]; } cmd2;
layout(set = 1, binding = 4, std430) buffer Cmd3 { uint v[]; } cmd3;
layout(set = 1, binding = 5, std430) buffer Cmd4 { uint v[]; } cmd4;
layout(set = 1, binding = 6, std430) buffer Cmd5 { uint v[]; } cmd5;
layout(set = 1, binding = 7, std430) buffer Cmd6 { uint v[]; } cmd6;
layout(set = 1, binding = 8, std430) buffer Cmd7 { uint v[]; } cmd7;
layout(set = 1, binding = 9, std430) buffer Cyl0 { uint v[]; } cyl0;
layout(set = 1, binding = 10, std430) buffer Cyl1 { uint v[]; } cyl1;
layout(set = 1, binding = 11, std430) buffer Cyl2 { uint v[]; } cyl2;
layout(set = 1, binding = 12, std430) buffer Cyl3 { uint v[]; } cyl3;
layout(set = 1, binding = 13, std430) buffer Cyl4 { uint v[]; } cyl4;
layout(set = 1, binding = 14, std430) buffer Cyl5 { uint v[]; } cyl5;
layout(set = 1, binding = 15, std430) buffer Cyl6 { uint v[]; } cyl6;
layout(set = 1, binding = 16, std430) buffer Cyl7 { uint v[]; } cyl7;
#endif

#define g_prof zp.prof
#define g_prof2 zp.prof2
#define g_tabx zp.tabx
#define head_l zp.head_nl.w
#define head_n zp.head_nl.xyz
#define head_f zp.head_fr
#define head_pos zp.head_p.xyz
#define g_lift zp.floor_.x

#include_geo_and_zone

const int PLAN_ROWS = 4;            // plan_img's rows a cube's slot (zone_sections.gd's)
// an image's mesh (SIZES; Renderer.ZONE_LODS) by where its nodes come in the picture, each within a
// quarter of a pixel of the body's outline. A column of a mesh (an azimuth about the eye's axis: a
// half-surface, whose paths to the eye keep to its plane) is a line in the picture, its points round
// the section a segment of it as long as the image is thick there; n of them a polygon off the
// section's curve by a share 1 - cos(pi / n) of its half. Its columns, N uniform in azimuth, are off
// the outline at its tips, where the section shrinks to a point as the root of the way to it, by at
// most 0.354 sqrt(2 / N) of its half thickness, and where it bends, by an eighth of the second
// difference over a column's step. Both chords can cut inside the outline, so their errors add.
// The fine mesh (48 round) for the first ZS_FINE images where the coarse one (12; 64 azimuths)
// exceeds the budget. A ball's thin ones (the coarse one's
// nodes: 64 by 6, every 2nd point; 32 by 6, every 2nd azimuth too; 16 by 4, every 4th and 3rd) where
// they keep to that: codes 1 to 5 in that order (cull_img's .w), each mesh keeping to what the next
// keeps to. A cube's rows are its sections' corners and the points between, on rows of their own
// in each span: its thin image takes the ribbon (code 3), each column's two nodes at
// the ends of its line in the picture and the nearest between (RIBBONS), its outline the coarse
// mesh's, its inside two strips. A turn round the throat's sphere is a ring as long as the body's first image and
// thinner only as 1 / k: those take the thin ones.
const int ZS_FINE = 4;
const float ZS_ERROR = 0.25;    // pixels
// A polygon's sagitta per diameter. The second difference is measured over
// 1/8 of the azimuths, so at N columns the sagitta is D * (8/N)^2 / 8.
const vec3 ZS_ROUND = 0.5 * (1.0 - cos(GEO_PI / vec3(12.0, 6.0, 4.0)));
const vec3 ZS_BEND = 8.0 / (vec3(64.0, 32.0, 16.0) * vec3(64.0, 32.0, 16.0));

// IMAGES publishes one transported frame for the mesh passes and vertex shaders.
vec4 zs_eye(int z) {
	return imageLoad(cull_img, ivec3(0, imageSize(cull_img).y - 1, z));
}
void zs_view(int z, out float el, out vec3 en, out vec4 ex, out vec4 ey, out vec4 ez) {
	int row = imageSize(cull_img).y - 1;
	vec4 eye = zs_eye(z);
	el = eye.x;
	en = eye.yzw;
	ex = imageLoad(cull_img, ivec3(1, row, z));
	ey = imageLoad(cull_img, ivec3(2, row, z));
	ez = imageLoad(cull_img, ivec3(3, row, z));
}

// a cube's slot s as zone_cube.gdshaderinc takes it, round the axis en (the eye's direction from the
// centre, or zc_axis's turned)
ZCube zs_cube_at(int s, vec3 en) {
	vec4 C = zb.body[4 * s], E1 = zb.body[4 * s + 1], E2 = zb.body[4 * s + 2];
	vec4 N = geo_normal(C);
	return zc_cube(C, E1, E2, -geo_cross4(E1, E2, N), N, zb.body[4 * s + 3].x, en);
}

// round cube ci's (slot s) mesh's axis for eye z (CUBE_EDGES' out)
ZCube zs_cube_mesh(int s, int ci, int z) { return zs_cube_at(s, imageLoad(plan_img, ivec3(109, ci * PLAN_ROWS + 1, z)).xyz); }

// One piece's u and azimuths (CUBE_EDGES' out).
void zs_piece(int ci, int z, int it, out vec3 u, out vec3 t) {
	int y = ci * PLAN_ROWS + 1, e = it / ZC_PIECES, k = it % ZC_PIECES;
	vec4 a = imageLoad(plan_img, ivec3(9 * e + 1 + 2 * k, y, z)), b = imageLoad(plan_img, ivec3(9 * e + 2 + 2 * k, y, z));
	u = a.xyz;
	t = vec3(a.w, b.xy);
}

// cube ci's axis (CUBE_EDGES' out)
ZAxis zs_axis(int ci, int z) {
	int y = ci * PLAN_ROWS + 1;
	vec4 a = imageLoad(plan_img, ivec3(108, y, z));
	ZAxis ax;
	ax.rnd = a.x > 0.5;
	ax.l_in = a.y;
	ax.l_out = a.z;
	ax.aax = a.w;
	ax.en = imageLoad(plan_img, ivec3(109, y, z)).xyz;
	return ax;
}

// A section's part counts, then four entries per texel (id * 8 + face + 1).
ivec3 zs_section(int ci, int z, int span) {
	return ivec3(5 * span, ci * PLAN_ROWS + 3, z);
}

vec2 zs_item(int y, int z, int i) {
	vec4 p = imageLoad(col_img, ivec3(i / 2, y, z));
	return (i & 1) == 0 ? p.xy : p.zw;
}

#if defined(PATHS)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared int s_last;
shared uint s_needs_table;
void main() {
	uvec3 id = gl_GlobalInvocationID;
	int balls = pc.first.x, all = pc.first.x + pc.first.y;
	if (int(id.y) >= all) return;
	bool cube = int(id.y) >= balls;
	int s = cube ? pc.first.z + int(id.y) - balls : int(id.y);
	int i = int(id.x) / ZONE_PQ, k = int(id.x) % ZONE_PQ;
	// Share the last drawn image and the decision to build a table across
	// the group. On the cylinder SIZES, RIBBONS and the vertex shader all use the unrolled path,
	// provided every column of both grids stayed inside the joins.
	int tid = int(gl_LocalInvocationIndex);
	if (tid == 0) {
		s_last = -1;
		s_needs_table = 0u;
	}
	barrier();
	for (int j = tid; j < pc.first.w; j += 64) {
		if (imageLoad(cull_img, ivec3(j, s, id.z)).w > 0.5) atomicMax(s_last, j);
	}
	vec4 eye = zs_eye(int(id.z));
	if (abs(eye.x) < g_prof.z - 1e-4) {
		int row = imageSize(out_img).y - 1 - 2 * s;
		for (int col = tid; col <= int(pc.grid.x); col += 64) {
			vec4 bound = imageLoad(out_img, ivec3(2 * col, row, id.z));
			if (!(max(bound.x, bound.z) < g_prof.z - 1e-4)) atomicOr(s_needs_table, 1u);
		}
	} else if (tid == 0) {
		atomicOr(s_needs_table, 1u);
	}
	barrier();
	if (id.x == 0u) {
		int i0 = pc.first.w;
		float half_w = imageLoad(cull_img, ivec3(i0 + 1, s, int(id.z))).z;
		vec2 sa[TAIL_STRIPS + 1], sb[TAIL_STRIPS + 1];
		for (int j = 0; j <= TAIL_STRIPS; j++) {
			vec4 v = imageLoad(cull_img, ivec3(i0 + 5 + j, s, int(id.z)));
			sa[j] = v.xy;
			sb[j] = v.zw;
		}
		imageStore(cull_img, ivec3(i0 + 4, s, int(id.z)), vec4(float(tail_apart(sa, half_w)), float(tail_apart(sb, half_w)), 0.0, 0.0));
	}
	// the nodes the images IMAGES draws need: image j turns by pi j to pi (j + 1), and a vertex takes
	// the nodes up to the third past its own
	if (s_needs_table == 0u || s_last < 0 || id.x >= uint(ZONE_PL * ZONE_PQ)) return;
	vec4 C = zb.body[4 * s];
	float size = zb.body[4 * s + 3].x;
	vec4 f = zone_path_frame(C, cube ? 1.8 * size : size, GEO_PI * float(pc.first.w));
	if (id.x == 0u) imageStore(path_img, ivec3(ZONE_PQ, s * ZONE_PL, int(id.z)), f);
	float pm = GEO_PI * float(s_last + 1);
	if (float(k) > log(pm + sqrt(pm * pm + 1.0)) / f.z + 3.0) return;
	vec2 at = zone_path_at(f, i, k);
	vec4 node = zone_path_node(eye.x, eye.yzw, at.x, at.y);
	imageStore(path_img, ivec3(k, s * ZONE_PL + i, int(id.z)), node);
}
#elif defined(CUBE_EDGES)
// a workgroup a cube and eye: its edges near the axis (zc_edge_near's stages side by side: the 9
// points of each, then each's folds and point nearest the axis), the axis (zc_axis) and, round an
// axis turned, the edges anew; then each edge's pieces (zc_pieces)
layout(local_size_x = 128, local_size_y = 1, local_size_z = 1) in;
shared vec2 s_gh[12 * 9];
shared float s_rh[12 * 9];
shared float s_fold[12 * 2];
shared vec2 s_low[12];
shared vec3 s_en;
shared bool s_turned, s_rnd;
shared float s_th0;
shared float s_cand[ZC_KNOTS], s_kn[ZC_KNOTS];
shared int s_nk;
const float ZS_NO_KNOT = 10.0;   // above any azimuth reduced to one turn
// edge e's zc_edge_near and its ends' rho from the shared stages
vec4 zs_near(int e, out vec2 ends) {
	ends = vec2(s_rh[e * 9], s_rh[e * 9 + 8]);
	vec2 lw = s_low[e];
	return vec4(lw.x, lw.x > -2.0 ? lw.y : min(ends.x, ends.y), s_fold[2 * e], s_fold[2 * e + 1]);
}
void main() {
	int tid = int(gl_LocalInvocationID.x), z = int(gl_GlobalInvocationID.z);
	int s = pc.first.x + int(gl_GlobalInvocationID.y), ci = int(gl_GlobalInvocationID.y);
	ZCube q = zs_cube_at(s, zs_eye(z).yzw);
	ZAxis ax;
	for (int round = 0; round < 2; round++) {
		if (tid < 12 * 9) s_gh[tid] = zc_edge_sample(q, tid / 9, tid % 9, s_rh[tid]);
		barrier();
		if (tid < 12 * 3) {
			int e = tid / 3, r = tid % 3;
			vec2 gh[9];
			for (int i = 0; i < 9; i++) gh[i] = s_gh[e * 9 + i];
			if (r < 2) s_fold[2 * e + r] = zc_edge_fold(q, e, gh, r);
			else s_low[e] = zc_edge_low(q, e, gh);
		}
		barrier();
		// the axis from the edges round the eye's; round it, if turned, the edges again
		if (round == 0 && tid == 0) {
			vec4 near[12];
			vec2 ends[12];
			for (int e = 0; e < 12; e++) near[e] = zs_near(e, ends[e]);
			ax = zc_axis(q, near, ends);
			s_en = ax.en;
			s_turned = ax.en != q.en;
		}
		barrier();
		if (round == 1 || !s_turned) break;
		q = zs_cube_at(s, s_en);
	}
	int y = ci * PLAN_ROWS + 1;
	if (tid == 0) {
		s_rnd = ax.rnd;
		s_th0 = ax.rnd ? 0.0 : geo_atan2(dot(q.C.xyz, q.a2), dot(q.C.xyz, q.a1));
		imageStore(plan_img, ivec3(108, y, z), vec4(ax.rnd ? 1.0 : 0.0, ax.l_in, ax.l_out, ax.aax));
		imageStore(plan_img, ivec3(109, y, z), vec4(ax.en, s_th0));
	}
	barrier();
	if (tid < 12) {
		int e = tid;
		vec3 pu[ZC_PIECES], pt[ZC_PIECES];
		vec2 ends;
		int n = zc_pieces(q, e, zs_near(e, ends), pu, pt);
		imageStore(plan_img, ivec3(9 * e, y, z), vec4(float(n), 0.0, 0.0, 0.0));
		for (int k = 0; k < ZC_PIECES; k++) {
			vec2 a = vec2(ZS_NO_KNOT);
			if (k < n) {
				imageStore(plan_img, ivec3(9 * e + 1 + 2 * k, y, z), vec4(pu[k], pt[k].x));
				imageStore(plan_img, ivec3(9 * e + 2 + 2 * k, y, z), vec4(pt[k].yz, 0.0, 0.0));
				a = pt[k].xz - s_th0;
				a -= 2.0 * GEO_PI * floor(a / (2.0 * GEO_PI) + (s_rnd ? 0.0 : 0.5));
			}
			int i = 2 * (e * ZC_PIECES + k);
			s_cand[i] = a.x;
			s_cand[i + 1] = a.y;
		}
	}
	if (tid < ZC_KNOTS) s_kn[tid] = ZS_NO_KNOT;
	barrier();
	// zc_knots: rank by azimuth, breaking ties in edge order. One invocation an end.
	if (tid < ZC_KNOTS && s_cand[tid] != ZS_NO_KNOT) {
		float a = s_cand[tid];
		int r = 0;
		for (int o = 0; o < ZC_KNOTS; o++) {
			if (s_cand[o] < a || (s_cand[o] == a && o < tid)) r++;
		}
		s_kn[r] = a;
	}
	barrier();
	// Merge against the last kept knot, as zc_knots does, even in a run of near ties.
	if (tid == 0) {
		int m = 0;
		for (int i = 0; i < ZC_KNOTS; i++) {
			float a = s_kn[i];
			if (a == ZS_NO_KNOT) break;
			if (m == 0 || a - s_kn[m - 1] > 1e-6) s_kn[m++] = a;
		}
		s_nk = m;
	}
	barrier();
	// Assign each span its own columns, leaving unused groups an empty range.
	if (tid < ZC_SPANS) {
		int spans = s_rnd ? s_nk : s_nk - 1;
		vec4 range = vec4(-1.0);
		if (tid < spans) {
			float kl = s_rnd ? s_kn[0] + 2.0 * GEO_PI : s_kn[s_nk - 1];
			float kb = tid + 1 < s_nk ? s_kn[tid + 1] : kl;
			range = zc_span(tid, spans, pc.grid.x, s_kn[0], kl, s_kn[tid], kb);
		} else if (tid == 0) {
			range = vec4(s_kn[0], s_kn[0], 0.0, pc.grid.x);
		}
		imageStore(plan_img, ivec3(tid, ci * PLAN_ROWS, z), range);
	}
}
#elif defined(CUBE_SPANS)
// A workgroup a span: its section's stages (zc_sequence's) side by side, through shared memory.
// Each invocation that finds a cut of a piece works out its place, then the faces join the cuts.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared uint s_cut[2];   // one bit per piece, in edge order
shared int s_ids[ZC_ITEMS], s_fm[ZC_ITEMS];
shared vec2 s_pos[ZC_ITEMS];
shared int s_onf[6 * ZC_ITEMS], s_nof[6];
shared float s_mg[6 * ZC_ITEMS];
shared int s_links[ZC_ITEMS];
void main() {
	int span = int(gl_WorkGroupID.x), tid = int(gl_LocalInvocationID.x), z = int(gl_GlobalInvocationID.z);
	int s = pc.first.x + int(gl_GlobalInvocationID.y), ci = int(gl_GlobalInvocationID.y);
	vec4 range = imageLoad(plan_img, ivec3(span, ci * PLAN_ROWS, z));
	if (range.w < 0.0) return;    // the whole group, before loading any pieces
	float th0 = imageLoad(plan_img, ivec3(109, ci * PLAN_ROWS + 1, z)).w;
	float th = th0 + 0.5 * (range.x + range.y);
	for (int c = int(range.z) + tid; c <= int(range.w); c += 64) {
		vec3 col = zc_in_span(float(c), span, range, th0);
		imageStore(plan_img, ivec3(c, ci * PLAN_ROWS + 2, z), vec4(col, 0.0));
	}
	ZCube q = zs_cube_mesh(s, ci, z);
	ZAxis ax = zs_axis(ci, z);
	// One invocation per piece, then two for the axis. Count the cuts before
	// each piece to put its item straight into zc_seq_items' order.
	if (tid < 2) s_cut[tid] = 0u;
	barrier();
	vec3 pu = vec3(0.0), pt = vec3(0.0);
	bool cut = false;
	uint bit = 1u << (tid & 31);
	if (tid < ZC_IN) {
		int e = tid / ZC_PIECES, k = tid % ZC_PIECES;
		if (k < int(imageLoad(plan_img, ivec3(9 * e, ci * PLAN_ROWS + 1, z)).x)) {
			zs_piece(ci, z, tid, pu, pt);
			cut = zc_has(pt, th);
			if (cut) atomicOr(s_cut[tid / 32], bit);
		}
	}
	barrier();
	int n0 = bitCount(s_cut[0]);
	int first = min(n0 + bitCount(s_cut[1]), ZC_ITEMS - 2);
	int ni = first + (ax.rnd ? 2 : 0);
	int item = ni;
	if (cut) {
		int rank = (tid < 32 ? 0 : n0) + bitCount(s_cut[tid / 32] & (bit - 1u));
		if (rank < first) item = rank;
	} else if (ax.rnd && (tid == ZC_IN || tid == ZC_OUT)) {
		item = first + tid - ZC_IN;
	}
	vec3 m;
	vec3 t = zc_t(q, th, m);
	if (item < ni) {
		int f = cut ? zc_edge_faces(tid / ZC_PIECES) : 0;
		s_ids[item] = tid;
		s_pos[item] = zc_seq_pos(q, ax, tid, pu, pt, th, t, m, f);
		s_fm[item] = f;
	}
	barrier();
	// each face's items in order
	if (tid < 6) {
		int o[ZC_ITEMS];
		s_nof[tid] = zc_seq_face(q, t, tid, s_fm, s_pos, ni, o);
		for (int j = 0; j < ZC_ITEMS; j++) s_onf[tid * ZC_ITEMS + j] = o[j];
	}
	barrier();
	// the margins between each two in turn
	for (int x = tid; x < 6 * ZC_ITEMS; x += 64) {
		int f = x / ZC_ITEMS, j = x % ZC_ITEMS;
		s_mg[x] = j < s_nof[f] - 1 ? zc_margin(q, s_pos[s_onf[x]], s_pos[s_onf[min(x + 1, 6 * ZC_ITEMS - 1)]], f, t) : 0.0;
	}
	if (tid < ZC_ITEMS) s_links[tid] = 0;
	barrier();
	// One invocation per face chooses the alternating joins (zc_sequence). Two
	// faces can meet at an item, each writing only its own bits.
	if (tid < 6) {
		int off = tid * ZC_ITEMS, no = s_nof[tid];
		float score = 0.0;
		for (int j = 0; j < no - 1; j++) {
			score += ((j & 1) == 0 ? 1.0 : -1.0) * s_mg[off + j];
		}
		for (int j = score >= 0.0 ? 0 : 1; j < no - 1; j += 2) {
			int A = s_onf[off + j], B = s_onf[off + j + 1];
			atomicOr(s_links[A], zc_link(tid, B));
			atomicOr(s_links[B], zc_link(tid, A));
		}
	}
	barrier();
	if (tid != 0) return;
	ZSeq sq = zc_seq_walk(s_ids, ni, first, s_links);
	ivec3 at = zs_section(ci, z, span);
	ivec4 counts = ivec4(sq.k, sq.n[0], sq.n[1], sq.n[2]);
	imageStore(plan_img, at, vec4(counts));
	int ne = counts.y + counts.z + counts.w;
	for (int j = 0; j < ZC_ITEMS / 4; j++) {
		vec4 v = vec4(0.0);
		for (int i = 0; i < 4; i++) {
			int k = 4 * j + i;
			if (k < ne) v[i] = float(sq.id[k] * 8 + sq.face[k] + 1);
		}
		imageStore(plan_img, at + ivec3(1 + j, 0, 0), v);
	}
}
#elif defined(CUBE_COLUMNS)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uvec3 id = gl_GlobalInvocationID;
	int c = int(id.x) / (ZC_ITEMS / 2), j = int(id.x) % (ZC_ITEMS / 2), z = int(id.z);
	if (float(c) > pc.grid.x) return;
	int s = pc.first.x + int(id.y), ci = int(id.y);
	ZCube q = zs_cube_mesh(s, ci, z);
	ZAxis ax = zs_axis(ci, z);
	int y2 = ci * PLAN_ROWS + 2;
	vec3 col = imageLoad(plan_img, ivec3(c, y2, z)).xyz;
	ivec3 at = zs_section(ci, z, int(col.z));
	ivec4 counts = ivec4(imageLoad(plan_img, at));
	int ne = counts.y + counts.z + counts.w;
	vec4 code = imageLoad(plan_img, at + ivec3(1 + j / 2, 0, 0));
	ivec2 ids = ivec2((j & 1) == 0 ? code.xy : code.zw) / 8;
	vec3 m;
	vec3 t = zc_t(q, col.x, m);
	if (j == 0) {
		float prev = c > 0 ? imageLoad(plan_img, ivec3(c - 1, y2, z)).x : 0.0;
		float next = float(c) < pc.grid.x ? imageLoad(plan_img, ivec3(c + 1, y2, z)).x : 0.0;
		float side = zc_side(float(c), pc.grid.x, ax.rnd, prev, col.x, next);
		imageStore(plan_img, ivec3(2 * c, ci * PLAN_ROWS, z), vec4(t, side));
		imageStore(plan_img, ivec3(2 * c + 1, ci * PLAN_ROWS, z), vec4(m, col.z));
	}
	int y = ci * (int(pc.grid.x) + 1) + c;
	vec2 ab[2];
	for (int h = 0; h < 2; h++) {
		int it = ids[h];
		vec3 pu = vec3(0.0), pt = vec3(0.0);
		if (2 * j + h < ne && it < ZC_IN) zs_piece(ci, z, it, pu, pt);
		ab[h] = 2 * j + h < ne ? zc_item_of(q, ax, it, pu, pt, col.x, t, m) : vec2(0.0);
	}
	imageStore(col_img, ivec3(j, y, z), vec4(ab[0], ab[1]));
}
#elif defined(SIZES)
// A workgroup an image IMAGES draws (x: the image, y: the zone's body, balls first, z: the eye): the
// coarse mesh's nodes at 9 azimuths an eighth of its columns apart, every 2nd point (9 by 7 nodes),
// where the vertex shader puts them (zone_path_see by the table PATHS made, the eye's projection), in
// pixels from the picture's middle; from them the image's thickness (its columns' segments' longest;
// 6 points round, short of the section's by up to 1 - cos(pi / 6)), its bend (the second
// differences of their middles and lengths) and whether it is out of the picture (every node beyond
// one side of it, a quarter of the image's size across and 2 pixels past, or behind the eye): its
// mesh (ZS_*; 0 out of the picture), into IMAGES' texel. A node not a number, or some behind the eye
// and some not: the mesh as the index has it.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec2 s_p[63];
shared uint s_bad[63];      // 1 behind the eye, 2 not a number

// In the cylinder geo_see_unrolled gives len * dir = (l - el, +/- r * turn * t).
// At a fixed column t is constant and turn is affine in alpha, hence each clip
// half-space is affine in (l, alpha). Bound it on the rectangle of the actual
// nodes, including both meshes. Outside the cylinder, or in doubt, keep it.
shared uint s_planes[65];
shared uint s_keep[ZS_PIECES];
vec4 zs_planes(vec4 clip) {
	return vec4(clip.x, -clip.x, clip.y, -clip.y) - clip.w;
}
uint zs_outside(int col, int s, int j, int z, float el, vec4 ex, vec4 ey, vec4 ez) {
	int last = imageSize(out_img).y - 1 - 2 * s;
	vec4 bound = imageLoad(out_img, ivec3(2 * col, last, z));
	// Bit 4 asks for the general geodesic. Keep this column in that case.
	if (!(max(abs(el), max(bound.x, bound.z)) < g_prof.z - 1e-4)) return 16u;
	vec2 centre = 0.5 * (bound.zw - bound.xy), half_size = 0.5 * (bound.zw + bound.xy);
	vec3 t = imageLoad(out_img, ivec3(2 * col + 1, last, z)).xyz;
	vec3 axis = vec3(ex.x, ey.x, ez.x), along = vec3(dot(t, ex.yzw), dot(t, ey.yzw), dot(t, ez.yzw));
	float sweep = centre.y + ((j & 1) == 0 ? 2.0 * GEO_PI * float(j / 2) : -2.0 * GEO_PI * float(j / 2 + 1));
	vec3 pv = zp.eye_off[z].xyz + (centre.x - el) * axis + g_prof.x * sweep * along;
	vec4 p = zp.proj[z] * vec4(pv, 1.0);
	vec4 a = zp.proj[z] * vec4(half_size.x * axis, 0.0);
	vec4 b = zp.proj[z] * vec4(g_prof.x * half_size.y * along, 0.0);
	// Leave two pixels for a knot's shift (ZONE_KNOT_PX), and a margin for rounding.
	float margin = 4.0 * (abs(p.w) + abs(a.w) + abs(b.w)) / min(zp.view.x, zp.view.y)
			+ 1e-4 * (1.0 + abs(centre.x - el) + g_prof.x * abs(sweep));
	vec4 outside = zs_planes(p) - abs(zs_planes(a)) - abs(zs_planes(b));
	return (outside.x > margin ? 1u : 0u) | (outside.y > margin ? 2u : 0u)
			| (outside.z > margin ? 4u : 0u) | (outside.w > margin ? 8u : 0u);
}

shared vec3 s_col[9];       // a column's segment: its middle, its length
void main() {
	int j = int(gl_WorkGroupID.x), b = int(gl_WorkGroupID.y), z = int(gl_WorkGroupID.z);
	int tid = int(gl_LocalInvocationID.x);
	int balls = pc.first.x;
	bool cube = b >= balls;
	int s = cube ? pc.first.z + b - balls : b;
	vec4 cull = imageLoad(cull_img, ivec3(j, s, z));
	if (cull.w < 0.5) return;
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	zs_view(z, el, en, ex, ey, ez);
	for (int c = tid; c <= int(pc.grid.x); c += 64) s_planes[c] = zs_outside(c, s, j, z, el, ex, ey, ez);
	if (tid < 63) {
		int y = s * int(pc.grid.w) + int(pc.grid.y) + 1 + 2 * (tid % 7);
		int col = (tid / 7) * (int(pc.grid.x) / 8);
		vec4 na = imageLoad(out_img, ivec3(2 * col, y, z));
		vec4 nb = imageLoad(out_img, ivec3(2 * col + 1, y, z));
		vec3 t = vec3(na.zw, nb.x);
		float alpha = clamp(na.y, 0.0, GEO_PI);
		vec2 sca = geo_sincos(alpha);
		vec3 pn = sca.y * en + sca.x * t;
		float len, fell;
		vec4 arrive;
		vec4 dir = zone_path_see(s_paths, s * ZONE_PL, z, el, en, na.x, pn, t, alpha, j, len, arrive, fell);
		vec3 pv = zp.eye_off[z].xyz + len * vec3(dot(dir, ex), dot(dir, ey), dot(dir, ez));
		vec4 cp = zp.proj[z] * vec4(pv, 1.0);
		bool nan = nb.y > 0.5 || !geo_finite(cp.x + cp.y + cp.w);
		s_bad[tid] = nan ? 2u : (cp.w > 0.0 ? 0u : 1u);
		s_p[tid] = s_bad[tid] == 0u ? 0.5 * zp.view.xy * cp.xy / cp.w : vec2(0.0);
	}
	barrier();
	// A triangle's vertices must all be beyond the same plane to exclude it.
	// Include both boundary columns, which also belong to the neighbouring pieces.
	if (tid < ZS_PIECES) {
		int width = int(pc.grid.x) / ZS_PIECES;
		uint outside_all = 15u, any_plane = 0u;
		for (int c = 0; c <= width; c++) {
			uint planes = s_planes[tid * width + c];
			outside_all &= planes;
			any_plane |= planes;
		}
		s_keep[tid] = outside_all == 0u ? 1u << tid : 0u;
		if ((any_plane & 16u) != 0u) s_keep[tid] |= 1u << ZS_PIECES;
	}
	if (tid < 9) {
		// the column's farthest two points
		float far2 = 0.0;
		vec2 mid = s_p[7 * tid];
		for (int a = 0; a < 7; a++) {
			for (int c = a + 1; c < 7; c++) {
				vec2 d = s_p[7 * tid + c] - s_p[7 * tid + a];
				if (dot(d, d) > far2) {
					far2 = dot(d, d);
					mid = 0.5 * (s_p[7 * tid + c] + s_p[7 * tid + a]);
				}
			}
		}
		s_col[tid] = vec3(mid, sqrt(far2));
	}
	barrier();
	if (tid != 0) return;
	uint bad = 0u, behind = 0u;
	vec2 lo = vec2(1e30), hi = vec2(-1e30);
	for (int i = 0; i < 63; i++) {
		bad |= s_bad[i];
		behind += s_bad[i] & 1u;
		lo = min(lo, s_p[i]);
		hi = max(hi, s_p[i]);
	}
	float thick = 0.0, bend = 0.0;
	for (int c = 0; c < 9; c++) thick = max(thick, s_col[c].z);
	for (int c = 1; c < 8; c++) {
		vec3 d2 = s_col[c - 1] - 2.0 * s_col[c] + s_col[c + 1];
		bend = max(bend, length(d2.xy) + 0.5 * abs(d2.z));
	}
	thick /= 0.866;
	vec2 across = hi - lo;
	vec2 edge = 0.5 * zp.view.xy + 0.25 * max(across.x, across.y) + 2.0;
	bool out_ = behind == 63u || any(greaterThan(lo, edge)) || any(lessThan(hi, -edge));
	vec3 section = ZS_ROUND * thick, arc = ZS_BEND * bend;
	float mesh = cull.w;
	if (bad == 0u) {
		if (out_) mesh = 0.0;
		else if (j < ZS_FINE && section.x + arc.x > ZS_ERROR) mesh = 1.0;
		else if (cube) mesh = section.y + arc.x <= ZS_ERROR ? 3.0 : 2.0;
		else if (section.z + arc.z <= ZS_ERROR) mesh = 5.0;
		else if (section.y + arc.y <= ZS_ERROR) mesh = 4.0;
		else if (section.y + arc.x <= ZS_ERROR) mesh = 3.0;
		else mesh = 2.0;
	} else if (behind == 63u) {
		mesh = 0.0;
	}
	uint mask = 0u;
	for (int k = 0; k < ZS_PIECES; k++) mask |= s_keep[k];
	imageStore(cull_img, ivec3(imageSize(cull_img).x - pc.first.w + j, s, z), vec4(float(mask)));
	imageStore(cull_img, ivec3(j, s, z), vec4(cull.xyz, mesh));
}
#elif defined(RIBBONS)
// A workgroup a cube's image SIZES gave the ribbon (x: the image, y: the cube, z: the eye): an
// invocation a column of the coarse mesh, its nodes' ways to the eye (zone_path_see), and of them the
// two whose angles off the eye's outward radial are the least and the greatest: the ends of the
// column's line in the picture, so the ribbon's outline is the coarse mesh's; and the nearest along
// its way, on the side of the section the eye sees (the corner between the faces seen, whose edge is
// drawn dark). Into ribbon_img: (the row of the least, of the greatest, of the nearest). A column
// with a node that is no part of the surface (between
// two parts of the section, where a strip would join them) or not a number: the image back to the
// coarse mesh. pc.first: (balls, cubes, the cubes' first slot, images).
layout(local_size_x = 128, local_size_y = 1, local_size_z = 1) in;
shared bool s_bad;
void main() {
	int j = int(gl_WorkGroupID.x), ci = int(gl_WorkGroupID.y), z = int(gl_WorkGroupID.z);
	int tid = int(gl_LocalInvocationID.x);
	int s = pc.first.z + ci;
	vec4 cull = imageLoad(cull_img, ivec3(j, s, z));
	if (int(cull.w + 0.5) != 3) return;
	if (tid == 0) s_bad = false;
	barrier();
	if (tid <= int(pc.grid.x)) {
		float el;
		vec3 en;
		vec4 ex, ey, ez;
		zs_view(z, el, en, ex, ey, ez);
		float side = el < 0.0 ? -1.0 : 1.0;
		float amin = 1e30, amax = -1e30, lmin = 1e30;
		int rmin = 0, rmax = 0, rnear = 0;
		bool bad = false;
		int rows = int(pc.grid.z + 0.5);
		for (int r = 0; r <= rows; r++) {
			int y = s * int(pc.grid.w) + int(pc.grid.y) + 1 + r;
			vec4 na = imageLoad(out_img, ivec3(2 * tid, y, z));
			vec4 nb = imageLoad(out_img, ivec3(2 * tid + 1, y, z));
			vec3 t = vec3(na.zw, nb.x);
			float alpha = clamp(na.y, 0.0, GEO_PI);
			vec2 sca = geo_sincos(alpha);
			vec3 pn = sca.y * en + sca.x * t;
			float len, fell;
			vec4 arrive;
			vec4 dir = zone_path_see(s_paths, s * ZONE_PL, z, el, en, na.x, pn, t, alpha, j, len, arrive, fell);
			float a = atan(length(dir.yzw), side * dir.x);
			bad = bad || nb.y > 0.5 || nb.z > 0.5 || !geo_finite(a);
			if (a < amin) {
				amin = a;
				rmin = r;
			}
			if (a > amax) {
				amax = a;
				rmax = r;
			}
			if (len < lmin) {
				lmin = len;
				rnear = r;
			}
		}
		if (bad) s_bad = true;
		imageStore(ribbon_img, ivec3(tid, j + pc.first.w * ci, z), vec4(float(rmin), float(rmax), float(rnear), 0.0));
	}
	barrier();
	if (tid == 0 && s_bad) imageStore(cull_img, ivec3(j, s, z), vec4(cull.xyz, 2.0));
}
#elif defined(LISTS)
// One workgroup: each body's image drawn in either eye (IMAGES' cull_img, its mesh there, the finer of
// the two: each mesh of a kind keeps to what the next keeps to), into its mesh's list (rows: balls
// fine, coarse, 64 by 6, 32 by 6, 16 by 4, cubes fine, coarse, ribbon; texel k: (slot, image, first column)), the lists'
// lengths into the draw commands (their second number: the instance count), and the bodies' rows
// (zb.body) into row ZS_LIST_BODIES for the vertices. pc.first: (balls, cubes, the cubes' first slot,
// images), pc.grid.xy: the views and columns. Emit each piece seen in either eye once.
const int ZS_LIST_BODIES = 8;
layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;
shared uint s_n[8];
// Route every list to the same program for both eyes. Any visible mesh
// outside the cylinder restores the general path for the whole draw.
shared uint s_general;
void main() {
	int tid = int(gl_LocalInvocationID.x);
	if (tid < 8) s_n[tid] = 0u;
	if (tid == 0) s_general = 0u;
	barrier();
	int balls = pc.first.x, all = (pc.first.x + pc.first.y) * pc.first.w;
	int views = int(pc.grid.x + 0.5);
	for (int it = tid; it < all; it += 256) {
		int b = it / pc.first.w, j = it % pc.first.w;
		bool cube = b >= balls;
		int s = cube ? pc.first.z + b - balls : b;
		int mesh = 0;
		uint mask = 0u;
		for (int z = 0; z < 2; z++) {
			if (z >= views) break;
			int m = int(imageLoad(cull_img, ivec3(j, s, z)).w + 0.5);
			if (m > 0) {
				mesh = mesh == 0 ? m : min(mesh, m);
				mask |= uint(imageLoad(cull_img, ivec3(imageSize(cull_img).x - pc.first.w + j, s, z)).x);
			}
		}
		if (mesh == 0) continue;
		if ((mask >> ZS_PIECES) != 0u) atomicOr(s_general, 1u);
		mask &= (1u << ZS_PIECES) - 1u;
		int list = cube ? 4 + min(mesh, 3) : mesh - 1;
		// A mesh sampling every Nth column has N times as wide a piece. Keep it when
		// any of those parts is visible. Its first column stays on the full grid.
		int group = ZS_GROUPS[list];
		if (group > 1) {
			uint wide = 0u;
			for (int i = 0; i < ZS_PIECES; i += group) {
				if (((mask >> i) & ((1u << group) - 1u)) != 0u) wide |= 1u << i;
			}
			mask = wide;
		}
		uint k = atomicAdd(s_n[list], uint(bitCount(mask)));
		while (mask != 0u) {
			int first = findLSB(mask) * (int(pc.grid.y) / ZS_PIECES);
			mask &= mask - 1u;
			imageStore(list_img, ivec2(int(k++), list), vec4(float(s), float(j), float(first), 0.0));
		}
	}
	for (int r = tid; r < 80; r += 256) imageStore(list_img, ivec2(r, ZS_LIST_BODIES), zb.body[r]);
	barrier();
	if (tid == 0) {
		cmd0.v[1] = s_general != 0u ? s_n[0] : 0u;
		cyl0.v[1] = s_general == 0u ? s_n[0] : 0u;
		cmd1.v[1] = s_general != 0u ? s_n[1] : 0u;
		cyl1.v[1] = s_general == 0u ? s_n[1] : 0u;
		cmd2.v[1] = s_general != 0u ? s_n[2] : 0u;
		cyl2.v[1] = s_general == 0u ? s_n[2] : 0u;
		cmd3.v[1] = s_general != 0u ? s_n[3] : 0u;
		cyl3.v[1] = s_general == 0u ? s_n[3] : 0u;
		cmd4.v[1] = s_general != 0u ? s_n[4] : 0u;
		cyl4.v[1] = s_general == 0u ? s_n[4] : 0u;
		cmd5.v[1] = s_general != 0u ? s_n[5] : 0u;
		cyl5.v[1] = s_general == 0u ? s_n[5] : 0u;
		cmd6.v[1] = s_general != 0u ? s_n[6] : 0u;
		cyl6.v[1] = s_general == 0u ? s_n[6] : 0u;
		cmd7.v[1] = s_general != 0u ? s_n[7] : 0u;
		cyl7.v[1] = s_general == 0u ? s_n[7] : 0u;
	}
}
#elif defined(LINE_LISTS)
// One workgroup: each chunk of the field lines (Renderer.line_chunks: pc.first.x of them) in each of
// its pc.first.y images, into the list of those drawn (line_list_img) and their count into the draw
// command (its second number), if in either eye (pc.grid.x views) a triangle of it (Renderer.
// line_mesh's) is in the picture (its corners' box, 2 pixels past the edges) and at least
// ZoneSections.CULL_PX of a pixel across (its shortest height), or has a corner behind the eye and
// another before it (its rest may show); one with a corner not a number is not drawn at all.
layout(local_size_x = 256, local_size_y = 1, local_size_z = 1) in;
shared uint s_count;
// vertex v of image j in eye z: its place in pixels from the picture's middle, and its clip w
vec3 zs_line_px(int v, int j, int z) {
	vec4 p = imageLoad(line_view_img, zs_line_texel(v, j, z));
	vec4 c = zp.proj[z] * vec4(p.xyz, 1.0);
	return vec3(0.5 * zp.view.xy * c.xy / c.w, c.w);
}
// the triangle of corners a, b, c drawn
bool zs_line_seen(vec3 a, vec3 b, vec3 c) {
	if (!geo_finite(a.x + a.y + a.z + b.x + b.y + b.z + c.x + c.y + c.z)) return false;
	int front = int(a.z > 0.0) + int(b.z > 0.0) + int(c.z > 0.0);
	if (front == 0) return false;
	if (front < 3) return true;
	vec2 lo = min(min(a.xy, b.xy), c.xy), hi = max(max(a.xy, b.xy), c.xy);
	vec2 edge = 0.5 * zp.view.xy + 2.0;
	if (any(greaterThan(lo, edge)) || any(lessThan(hi, -edge))) return false;
	float e = max(length(b.xy - a.xy), max(length(c.xy - b.xy), length(a.xy - c.xy)));
	float twice = abs((b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x));
	return e > 0.0 && twice / e >= zp.px.z;
}
void main() {
	int tid = int(gl_LocalInvocationID.x);
	if (tid == 0) s_count = 0u;
	barrier();
	int n = pc.first.x, images = pc.first.y, views = int(pc.grid.x + 0.5);
	for (int it = tid; it < n * images; it += 256) {
		int ch = it / images, j = it % images, v0 = ch * LINE_CV;
		bool seen = false;
		for (int z = 0; z < 2; z++) {
			if (z >= views || seen) break;
			// the strip's quads (2 i, 2 i + 2, 2 i + 1) and (2 i + 1, 2 i + 2, 2 i + 3), then the arrows
			vec3 a = zs_line_px(v0, j, z), b = zs_line_px(v0 + 1, j, z);
			for (int i = 0; i < LINE_STEPS; i++) {
				vec3 c = zs_line_px(v0 + 2 * i + 2, j, z), d = zs_line_px(v0 + 2 * i + 3, j, z);
				seen = seen || zs_line_seen(a, c, b) || zs_line_seen(b, c, d);
				a = c;
				b = d;
			}
			for (int k = 0; k < LINE_ARROWS; k++) {
				int u = v0 + 2 * (LINE_STEPS + 1) + 3 * k;
				seen = seen || zs_line_seen(zs_line_px(u, j, z), zs_line_px(u + 1, j, z), zs_line_px(u + 2, j, z));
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
#elif defined(LINES)
// The gravity view's field lines: each vertex's place in the view of each eye, image by image (an
// invocation each: x the vertex, y the image, z the eye; pc.first.x the vertices), as the vertex
// shader would put it (geo_see_image, the point at EYE_OFFSET + len dir; an arrow's a hair nearer,
// over its line): a search a vertex, image and eye once a frame here, not in each vertex shader the
// GPU runs on it. Out at zs_line_texel: that point, and fell (body.gdshaderinc's colours).
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uvec3 id = gl_GlobalInvocationID;
	if (int(id.x) >= pc.first.x) return;
	vec4 q = line_in.v[id.x];
	vec3 pn = vec3(0.0, q.y, q.z);
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(zp.inv_view, zp.eye_off[id.z].xyz, el, en, ex, ey, ez);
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
	imageStore(line_out, zs_line_texel(int(id.x), int(id.y), int(id.z)), vec4(pv, fell));
}
#elif defined(IMAGES)
// image j's direction (a tangent vector at the eye) of the point at l, alpha off the eye's axis
// toward t (alpha past 0 or pi: on the far side, toward -t)
vec4 zs_see(float el, vec3 en, float pl, vec3 t, float a, int j) {
	if (a < 0.0) {
		a = -a;
		t = -t;
	}
	if (a > GEO_PI) {
		a = 2.0 * GEO_PI - a;
		t = -t;
	}
	vec2 sc = geo_sincos(a);
	float len, fell;
	vec4 arrive;
	return geo_see_image(el, en, pl, sc.y * en + sc.x * t, t, a, j, len, arrive, fell);
}

// the angle between two directions, small: their unit vectors' distance
float zs_apart(vec4 a, vec4 b) { return length(a / length(a) - b / length(b)); }

// A separate workgroup prepares the columns and strips. No lane doing a
// geodesic search waits for either before the five directions are compared.
layout(local_size_x = 32, local_size_y = 5, local_size_z = 1) in;
shared vec4 s_see[5 * 32];
void main() {
	uvec3 id = gl_GlobalInvocationID;
	int b = int(gl_WorkGroupID.y), balls = pc.first.x;
	bool cube = b >= balls;
	int s = cube ? pc.first.z + b - balls : b;
	vec4 C = zb.body[4 * s];
	float size = zb.body[4 * s + 3].x;
	float el;
	vec3 en;
	vec4 ex, ey, ez;
	geo_eye(zp.inv_view, zp.eye_off[id.z].xyz, el, en, ex, ey, ez);
	if (gl_WorkGroupID.x == 0u) {
		// Separate waves for the strips and columns on Adreno.
		int lane = int(gl_LocalInvocationIndex), col = lane - 64;
		bool column = !cube && col >= 0 && col <= int(pc.grid.x);
		// The same eye and transported frame put every vertex of this view in place.
		// Publish them once, in the last row of this eye's layer. The cubes'
		// third axes follow at x = 4 + slot (from tail_body below).
		if (b == 0 && lane == 0) {
			int row = imageSize(cull_img).y - 1;
			imageStore(cull_img, ivec3(0, row, id.z), vec4(el, en));
			imageStore(cull_img, ivec3(1, row, id.z), ex);
			imageStore(cull_img, ivec3(2, row, id.z), ey);
			imageStore(cull_img, ivec3(3, row, id.z), ez);
		}
		if (column) {
			int y = imageSize(out_img).y - 2 - 2 * s;
			vec3 across;
			vec4 data = zone_ball_column(float(col) / pc.grid.x, en, C, size, across);
			imageStore(out_img, ivec3(2 * col, y, id.z), data);
			imageStore(out_img, ivec3(2 * col + 1, y, id.z), vec4(across, 0.0));
		}
		if (lane <= TAIL_STRIPS + 1) {
			// the tail's view of the body, from the meshes' last image on (Renderer's tail_psi_min)
			TailBody q = tail_body(cube, C, zb.body[4 * s + 1], zb.body[4 * s + 2], size);
			vec3 eye = vec3(geo_r(abs(el)), sqrt(geo_u(abs(el))), geo_dr(abs(el)));
			float psi_min = float(pc.first.w - 1) * GEO_PI;
			vec3 u;
			float half_w = tail_sector(en, q, u);
			TailStrips ts = tail_strips(el, eye, en, q, half_w, psi_min);
			int i0 = pc.first.w;
			if (lane == 0) {
				if (cube) imageStore(cull_img, ivec3(4 + s, imageSize(cull_img).y - 1, id.z), q.E[2]);
				vec2 band = tail_band(el, eye, q, psi_min);
				imageStore(cull_img, ivec3(i0, s, int(id.z)), vec4(C.xyz, 1.0));
				imageStore(cull_img, ivec3(i0 + 1, s, int(id.z)), vec4(band, half_w, 0.0));
				imageStore(cull_img, ivec3(i0 + 2, s, int(id.z)), vec4(u, 0.0));
				imageStore(cull_img, ivec3(i0 + 3, s, int(id.z)), vec4(ts.n0, ts.on ? 1.0 : 0.0, ts.outward ? 1.0 : 0.0));
			} else {
				float k = float(lane - 1);
				vec4 st = vec4(0.0);
				if (ts.on) st = vec4(tail_strip(ts, eye, 0, k), half_w < GEO_PI ? tail_strip(ts, eye, 1, k) : vec2(0.0));
				imageStore(cull_img, ivec3(i0 + 5 + int(k), s, int(id.z)), st);
			}
		}
		return;
	}
	int j = int(id.x) - 32, lx = int(gl_LocalInvocationID.x), w = int(gl_LocalInvocationID.y);
	bool image = j < pc.first.w;
	if (image) {
		float reach = cube ? size * 1.7320508 : size;
		vec3 n;
		float pl = geo_l_of(C, n);
		float ca = dot(n, en);
		vec3 across = n - ca * en;
		float sa = length(across);
		vec3 t = sa > 1e-7 ? across / sa : normalize(cross(en, abs(en.z) < 0.9 ? vec3(0.0, 0.0, 1.0) : vec3(1.0, 0.0, 0.0)));
		float alpha = geo_atan2(sa, ca);
		float da = min(reach / geo_r(abs(pl)), 0.5 * GEO_PI);
		// way w: 0 the centre, 1 and 2 the size across each way, 3 and 4 along l each way
		float a = alpha + (w == 1 ? da : (w == 2 ? -da : 0.0));
		float l = pl + (w == 3 ? reach : (w == 4 ? -reach : 0.0));
		s_see[32 * w + lx] = zs_see(el, en, l, t, a, j);
	}
	barrier();
	if (!image || w != 0) return;
	vec4 d0 = s_see[lx];
	float thick = max(zs_apart(s_see[32 + lx], s_see[64 + lx]), zs_apart(s_see[96 + lx], s_see[128 + lx]));
	float c = -dot(d0, ez) / length(d0);
	float px = (id.z == 0u ? zp.px.x : zp.px.y) * max(c * c, 0.0);
	// not a number anywhere: drawn
	bool drawn = !geo_finite(thick + c) || thick >= zp.px.z * px;
	// and its mesh as the index has it (SIZES makes it the one its place in the picture needs)
	imageStore(cull_img, ivec3(j, s, int(id.z)), vec4(C.xyz, drawn ? (j < ZS_FINE ? 1.0 : 2.0) : 0.0));
}
#else
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_span[64];
void main() {
	uvec3 id = gl_WorkGroupID;
	float columns = pc.grid.x;
	uint col = id.x, m = gl_LocalInvocationIndex;
	bool valid = m < uint(pc.grid.w);
	uint r = valid ? m : 0u;
	bool coarse = r > uint(pc.grid.y);
	float rows = coarse ? pc.grid.z : pc.grid.y;
	uint row = coarse ? r - uint(pc.grid.y) - 1u : r;
	int s = pc.first.x + int(id.y);
	vec3 t;
	bool none, kill = false;
	float side = 0.0;
#ifdef BALL
	int cy = imageSize(out_img).y - 2 - 2 * s;
	vec3 en = zs_eye(int(id.z)).yzw;
	vec4 data = imageLoad(out_img, ivec3(2 * col, cy, id.z));
	t = imageLoad(out_img, ivec3(2 * col + 1, cy, id.z)).xyz;
	vec2 pe = zone_ball_vertex(float(row) / rows, data, en, t, zb.body[4 * s], zb.body[4 * s + 3].x);
	none = false;
#else
	int ci = int(id.y), z = int(id.z);
	ZCube q = zs_cube_mesh(s, ci, z);
	vec4 ts = imageLoad(plan_img, ivec3(2 * int(col), ci * PLAN_ROWS, z));
	vec4 ms = imageLoad(plan_img, ivec3(2 * int(col) + 1, ci * PLAN_ROWS, z));
	t = ts.xyz;
	side = ts.w;
	ivec3 at = zs_section(ci, z, int(ms.w));
	float f;
	int i = zc_row(int(row), int(rows), ivec4(imageLoad(plan_img, at)), f, kill);
	vec4 code = imageLoad(plan_img, at + ivec3(1 + i / 4, 0, 0));
	int face = int(code[i % 4]) % 8 - 1;
	int yc = ci * (int(columns) + 1) + int(col);
	vec2 pe = zc_between(q, zs_item(yc, z, i), zs_item(yc, z, i + 1), f, face, t, ms.xyz);
	none = !geo_finite(pe.x + pe.y);
#endif
	// Both grids have the same t at a column, whatever the row. Bound every vertex SIZES
	// may select, including those not sampled when it chooses the level of detail.
	vec2 point = vec2(pe.x, clamp(pe.y, 0.0, GEO_PI));
	s_span[m] = !valid ? vec4(-1e20) : (none || !geo_finite(pe.x + pe.y) ? vec4(1e20) : vec4(-point, point));
	barrier();
	if (m < 8u) {
		vec4 bound = s_span[m];
		for (uint k = 1u; k < 8u; k++) bound = max(bound, s_span[m + 8u * k]);
		s_span[m] = bound;
	}
	barrier();
	if (m == 0u) {
		vec4 bound = s_span[0];
		for (int i = 1; i < 8; i++) bound = max(bound, s_span[i]);
		int last = imageSize(out_img).y - 1 - 2 * s;
		imageStore(out_img, ivec3(2 * int(col), last, id.z), bound);
		imageStore(out_img, ivec3(2 * int(col) + 1, last, id.z), vec4(t, 0.0));
	}
	if (!valid) return;
	int y = s * int(pc.grid.w) + int(m);
	imageStore(out_img, ivec3(2 * int(col), y, int(id.z)), vec4(pe, t.xy));
	imageStore(out_img, ivec3(2 * int(col) + 1, y, int(id.z)), vec4(t.z, none ? 1.0 : 0.0, kill ? 1.0 : 0.0, side));
}
#endif
