// The bodies in the curved zone, over the texture's floor, sky and lens: more of foveation.gdshaderinc's passes, which
// takes this in after its own buffers. docs/geometry.md, «Предметы в кривой зоне».
//
// What a ray meets of a body hangs on two angles (zone_span). ZONE_ANGLES works out for every body and span of the rays'
// angle off the eye's radial direction in what planes they may meet it, and ZONE_NEAR the ways near it in the spans listed
// (zone_near.gdshaderinc). By that ZONE_TILES lists the tiles of 8 x 8 texels that may show a body, blocks of them first.
// ZONE_PROBE has PROBES rays of each block where a body is as large, then of each tile left: ZONE_FILL takes one that a single face fills from
// a parabola through them, one that no body comes near is let go, and in the rest there is a ray for every texel. What rays see
// (zone_look.gdshaderinc) two programs find: ZONE_ASK lists for each the stretches of the ways that may show it a body the
// soonest, ZONE_MEET goes along those. The few that need more, or may meet a body past the
// stretches of its ways ZONE_LEFT looks along by the ways themselves (zone_rays.gdshaderinc). Over the nearest body, if nearer
// than what it shows, a texel takes its colour and, below nought, the way there (behind.gdshaderinc).
//
// That is all for texels as fine as the pixels. Where they are wider, a body's outline would be as coarse as they are, and
// an image thinner than one a row of dots. So ZONE_CELLS lists the squares between four texels' middles where these do
// not all show the same face, or where ZONE_THIN found by a few more rays that a thin image passes between them. ZONE_SQUARES
// lists their pixels, each has a ray by the same two programs, and zone_outline.gdshader draws what those saw.
//
// Why so many small programs, and what the headset's GPU takes its time for, measured on it: past some three thousand instructions a
// core fetches a program over and over, and it takes twice as long; it takes 64 rays through together, so each goes through all that
// any of them needs; and a vector read, from a buffer, a texture or a workgroup's memory alike, costs a ray as much as a hundred
// multiplications.

// the bodies (Renderer.set_objects), per slot: C, E1, E2, (size, a cube's below 0; colour); the nearest first. No uniform
// buffer: the headset's compiler may take another body's row from one (tools/ir3_wrong_index.patch)
layout(set = 0, binding = 9, std430) readonly buffer ZoneBodies {
	vec4 body[4 * BODY_SLOTS];
	ivec4 n;            // balls, cubes
} zb;
bool zone_cube(int i) { return zb.body[4 * i + 3].x < 0.0; }
float zone_size(int i) { return abs(zb.body[4 * i + 3].x); }
// Their other axes E3 and N, and what near_past asks of them (zone_near_body): (C.xyz, zone_reach, a cube's below 0), (a cube's first axis as the
// space at its centre has it, zone_tangent; half its size), (the second; N.w). And the tiles that may show them: x | y << 12 | eye << 24, the bodies (bits), the angle from the
// middle's ray to the farthest (a float's bits). In tiles the tiles' own places come first, then the rest's, then
// ZONE_FILL's, room.x of each, then the blocks' of ZONE_BLOCK x ZONE_BLOCK and those of them to be looked at by tiles, as many.
#define ZONE_BLOCK 4u
layout(set = 0, binding = 10, std430) buffer ZoneTiles {
	vec4 axes[5 * BODY_SLOTS];
	uint blocks[4];     // the list for ZONE_PROBE of blocks,
	uint split_[4];     // ZONE_TILES of tiles,
	uint probe[4];      // ZONE_PROBE of tiles,
	uint rest[4];       // ZONE_CELLS,
	uint fill[4];       // ZONE_FILL
	uint quarters[4];   // and of quarters of the rest, 4 x 4 texels each, for a ray a texel: the tile's place there | which << 24
	uint parabolas[4];  // how many, the first
	uvec4 tiles[];
} zt;
#define ZONE_REST uint(fovp.room.x)
#define ZONE_FILLS (2u * uint(fovp.room.x))
#define ZONE_BLOCKS (3u * uint(fovp.room.x))
#define ZONE_SPLITS (4u * uint(fovp.room.x))
#define ZONE_QUARTERS (5u * uint(fovp.room.x))      // (four of them a row)
#define ZONE_WHOLES (6u * uint(fovp.room.x))        // (and those ZONE_ASK had no room for)
#define ZONE_EYE(v) vec4(EYE(4, v).x * EYE(0, v).yzw, zone_eye_w(EYE(0, v).x, EYE(4, v).y))
#define ZONE_ROW(i, k) ((k) < 4 ? zb.body[4 * (i) + (k)] : zt.axes[5 * (i) + (k) - 4])
// The texels ZONE_LEFT is for: x | y << 12 | eye << 24 | 1 << 25 if of the body too that it shows, the bodies (bits). From room.z on ZONE_THIN's squares, half as many at most:
// x + 1 | y + 1 << 12 of the lowest texel | eye << 24 | the body its corners show + 1 << 25
layout(set = 0, binding = 11, std430) buffer ZoneLeft {
	uint list[4];
	uint brinks[4];
	uvec2 texels[];
} zl;
// What an eye's rays may meet of each body by their angle off its radial direction (zone_span): ZONE_SPANS a row, a row
// a body of eye 0 and then of eye 1 (near_span)
#if defined(ZONE_ANGLES) || (defined(ZONE_NEAR) && ZONE_NEAR == 1)
layout(set = 0, binding = 12, rgba16f) uniform restrict image2D spans_img;
#else
layout(set = 0, binding = 12) uniform sampler2D spans_tab;
#define ZONE_SPAN_AT(v, i, k) texelFetch(spans_tab, ivec2(int(k), BODY_SLOTS * int(v) + int(i)), 0)
#endif
// The spans to work out (bin | body << 16 | eye << 20 | its pieces << 21), and the list of the stretches there are
layout(set = 0, binding = 13, std430) buffer ZoneTodo {
	uint list[4];
	uint fits[4];
	uint spans[];
} td;
// The stretches, NEAR_ROWS vectors each, room.w of them at most (near_at)
#if defined(ZONE_ANGLES) || defined(ZONE_NEAR)
layout(set = 0, binding = 14, std430) restrict buffer ZoneNears { vec4 nears[]; };
#else
layout(set = 0, binding = 14, std430) restrict readonly buffer ZoneNears { vec4 nears[]; };
#define NEAR_ROW(n, row) nears[near_at(n, row)]
#define NEAR_ZERO floatBitsToInt(fovp.frame.w)
#endif
// What each texel shows, 16 bits (0 no body, else its slot + 1 | its face << 5 | how far on << 8, zone_mark_way; ZONE_BRINK, brink_img has an outline
// near it; ZONE_FAR, no body comes near it), of the tiles in the rest's list, 32 words each.
// at: of every tile, 0 if none may show in it, its place there
// + 1, or with the highest bit what all of it shows, without how far on. ZONE_CUT: but where the background is nearer, and the tile is in
// the rest's list for ZONE_CELLS (its last number is 1)
#define ZONE_WHOLE 0x80000000u
#define ZONE_CUT 0x40000000u
#define ZONE_FAR 0x8000u
#define ZONE_BRINK 0x4000u
// The outlines nearest to each texel's ray (zone_brink), of those that are not ZONE_FAR, two of different images. Each: how far on the body is there and how
// many texels off it is, two half floats; the body + 1, 32 if it is rough, 64 if a third is as near as a texel, and which way it grows, 12 bits each
#if defined(ZONE_CELLS) || defined(ZONE_SQUARES) || defined(ZONE_BRINKS)
layout(set = 0, binding = 24, rgba32ui) uniform restrict uimage2DArray brink_img;
vec2 brink_way(uvec2 t) { return vec2(uvec2(t.y >> 7 & 4095u, t.y >> 19 & 4095u)) / 2047.0 - 1.0; }
// How far off the outline that corner j (x, then y) of a square of texels has are the square's least and most
vec2 brink_ends(uvec2 t, int j) {
	vec2 to = brink_way(t) * vec2((j & 1) == 0 ? 1.0 : -1.0, j < 2 ? 1.0 : -1.0);
	return unpackHalf2x16(t.x).yy + vec2(min(to.x, 0.0) + min(to.y, 0.0), max(to.x, 0.0) + max(to.y, 0.0));
}
#endif
// Pixels a texel spans where the squares begin
#define ZONE_COARSE 1.0002
// A square without rays (square_of): by how many texels its corners may be on the other side of an outline than they have it
#define SQUARE_WRONG 0.1
layout(set = 0, binding = 15, std430) buffer ZoneMarks {
	uint marks[];
} zm;
#define ZONE_TILE_AT(tx, ty, eye) ((eye) * (uint(fovp.room.x) / 2u) + (ty) * ((uint(EYE_OF(fovp.warp1, 0u).z) + 7u) / 8u) + (tx))
#define ZONE_MARKS uint(fovp.room.x)
// The parabolas ZONE_FILL takes tiles from, ZONE_FILL_ROWS rows each: the colour's and the way's (four half floats a vector)
#define ZONE_FILL_ROWS 3u
layout(set = 0, binding = 16, std430) buffer ZoneFills {
	uvec4 fills[];
};
#ifdef ZONE_SQUARES
// The squares listed: x + 4096 y of the lowest of its four texels; its eye + 2 the place in outline_img of its first ray, by eights;
// x + 4096 y of that one's pixel, below nought by one more if none of the four shows a body: the floor's quad has the background right there;
// 0, or 1 if a ray is for two pixels each way, + 2 how many rays it is across + 64 the frame's stamp. And the draw command of the mesh that has uint(OUTLINE_QUADS) of them an instance (Renderer.outlines)
layout(set = 0, binding = 17, rgba32f) uniform restrict writeonly image2D cells_img;
layout(set = 0, binding = 18, std430) buffer ZoneCommand {
	uint cmd[];
};
#endif
#if defined(ZONE_SQUARES) || defined(ZONE_ANGLES)
// Where there are more squares or pixels than OUTLINE_ROOM, OUTLINE_PIXELS and outline_img have room for, the outlines furthest from the gaze stay as coarse
// as the texels: whole rings of the picture, by what each asked for a frame ago, or which of them did not get room would be
// another in every frame
const uint OUTLINE_RINGS = 32u;
layout(set = 0, binding = 19, std430) buffer ZoneCellCount {
	uint cells;
	uint eights;        // of pixels of outline_img taken
	uint rings;         // so many from the gaze on are drawn,
	uint ray_rings;     // and so many with rays: further off by what the texels tell, however rough, and as coarse as they are where that is nothing
	uvec4 want[OUTLINE_RINGS];      // squares, pixels, eights
};
#endif
#if defined(ZONE_SQUARES) || (defined(ZONE_OF) && ZONE_OF == 1)
// The squares' rays, each: x | y << 12 of its first pixel | eye << 24 | 1 << 25 if it is for two each way; its place in outline_img; the bodies (bits), 0: no ray
layout(set = 0, binding = 20, std430) buffer ZonePixels {
	uint list[4];
	uvec4 at[];
} zp;
// where in the texture, in texels, eye v's pixel p is (fov_sample.gdshaderinc's fov_place)
vec2 fov_at(vec2 p, uint v) {
	vec4 w0 = EYE_OF(fovp.warp0, v), w1 = EYE_OF(fovp.warp1, v);
	vec2 q = p - w0.xy;
	float r = length(q);
	return w0.zw + (r > w1.x ? (w1.x + asinh(w1.y * (r - w1.x)) / w1.y) / r : 1.0) * q;
}
#endif
#define ZONE_KNOWN 0x8000u
#if defined(ZONE_OF) || defined(ZONE_PROBE) || defined(ZONE_CELLS) || defined(ZONE_SQUARES)
// Rays with a body they may meet, for ZONE_MEET: first by the stretch of the ways that may show one the soonest, second those that have
// another that may be nearer yet; again, the squares' pixels for ZONE_LEFT, and whole, quarters of tiles for ZONE_AGAIN whose rays had no room here.
// Each: x | y << 12 of its texel or pixel | eye << 24 | 1 << 25 if it is for two pixels each way | 1 << 26 if the eye is in the body |
// 1 << 29 if it has a second | ZONE_UNSURE if what is behind may be before a body it meets, by what is in outline_img already; the stretch | body << 14 | the bodies (bits) it is to look for << 18, the last two << 27 in the first number; two half floats, how far what is behind it is and how far at the least, of a first one, another body may be, of a second one, the third; where what it shows
// goes (ZONE_OF 1: the place in outline_img), or of a texel the bodies (bits) it may meet past their stretches | how far on the stretch's may be at the least, a half float's upper bits << 20;
// ZONE_OF 2: the place in zone_probes alone, for at the menu's largest pictures these are over 2^20
#define ZONE_UNSURE (1u << 30)
#define ZONE_ASKS uint(fovp.frame.y)            // so many of the first and of the second,
#define ZONE_AGAINS uint(fovp.frame.z)          // and of those for ZONE_LEFT
layout(set = 0, binding = 22, std430) buffer ZoneAsks {
	uint first[4];
	uint second[4];
	uint again[4];
	uint whole[4];
	uvec4 asks[];       // the first, the second, those for ZONE_LEFT (their x, the bodies (bits), how far what is behind them is, their place in outline_img)
} za;
// What the rays of ZONE_PROBE saw: the colour and a cube's look_box_edge, four half floats; the bodies (bits) that a ray nearer
// to this one than to the others may meet | ZONE_KNOWN and which face of what body on what piece of the way << 16, 0 none; how far on that is
layout(set = 0, binding = 23, std430) buffer ZoneProbes {
	uvec4 zone_probes[];
};
// a half float no more than x, and its upper 12 bits' value
uint half_below(float x) {
	uint h = packHalf2x16(vec2(x, 0.0)) & 0x7fffu;
	return h > 0u && unpackHalf2x16(h).x > x ? h - 1u : h;
}
#endif
#if defined(ZONE_SQUARES) || (defined(ZONE_OF) && ZONE_OF == 1)
// What the squares' pixels show, OUTLINE_ACROSS a row, for zone_outline.gdshader: the colour, and the light's way to a body there, no more than 0 the background
layout(set = 0, binding = 21, rgba16f) uniform restrict image2D outline_img;
#endif

#include_zone

// eye v's ray through pixel p, a tangent vector at the eye
vec4 zone_ray(uint v, vec2 p) {
	vec3 d = normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	return d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
}

#if defined(ZONE_FILL) || defined(ZONE_ALONE) || (defined(ZONE_OF) && ZONE_OF == 0)
// What a body hides goes to the texture's layers past the eyes' own: zone_outline.gdshader shows it beside the body. (None
// without foveation: fovp.frame.x is nought.)
void zone_behind(ivec3 id, vec4 back) {
	if (fovp.frame.x != 0.0) imageStore(out_img, id + ivec3(0, 0, 2), back);
}
#endif
#if defined(ZONE_LEFT) || defined(ZONE_ALONE)
// What eye v's ray through pixel p shows of these bodies (bits), by its way itself, nearer than far: which one, -1 none; the way there; its
// colour but for a cube's dark edges, and their measure (look_box_edge). far below nought: nearer than the floor in the zone, by the ray too
int zone_exact(uint v, vec2 p, float far, uint bodies, out float way, out vec3 col, out float edge, out int face) {
	vec4 e = EYE(0, v);
	edge = -1.0;
	face = 0;
	col = vec3(0.0);
	way = far;
	if (bodies == 0u) return -1;
	vec3 eye = EYE(4, v).xyz, t, at, dp;
	float ca, sa, b, gap, sigma, len;
	bool lensed = geo_exit_ray(e.x, eye, e.yzw, zone_ray(v, p), ca, sa, t, b, gap, sigma);
	ZonePath z = zone_path(e.x, eye, lensed, ca, sa, b, gap, sigma, ZONE_ANY);
	int hit = -1;
	ZoneHit h;
#if defined(ZONE_LEFT) && ZONE_OF == 1
	if (far < 0.0) {
		GeoFloor f;
		far = lensed && geo_floor(e.x, eye, e.yzw, t, ca, sa, b, gap, sigma, geo_exit_way(abs(e.x), eye, b, sigma, gap, ca >= 0.0).x, f) == 1 ? f.way : 1e9;
	}
#endif
	h.len = far;
	for (uint near = bodies; near != 0u; near &= near - 1u) {
		int i = findLSB(near);
		vec4 C = ZONE_ROW(i, 0), E1 = ZONE_ROW(i, 1), E2 = ZONE_ROW(i, 2), E3 = ZONE_ROW(i, 4), N = ZONE_ROW(i, 5);
		ZoneBody q = zone_body(zone_cube(i), C, E1, E2, E3, N, zone_size(i), e.yzw, t);
		bool met;
		if (zone_within(vec4(eye.x * e.yzw, z.eye.z) - C, mat4(E1, E2, E3, N), q.cube, q.size)) met = zone_leave(z, q, h);
		else met = zone_meet(z, q, ZONE_ANY, h);
		if (met) hit = i;
	}
	edge = -1.0;
	face = 0;
	way = h.len;
	if (hit < 0) return -1;
	zone_point(z, h.on, h.s, at, dp, len);
	col = zone_shade(hit, vec4(at.x * e.yzw + at.y * t, at.z), normalize(vec4(dp.x * e.yzw + dp.y * t, dp.z)), h.on, edge, face);
	return hit;
}
#endif
#if defined(ZONE_MEET) || defined(ZONE_AGAIN) || defined(ZONE_LEFT) || defined(ZONE_ALONE)
// A cube's dark edges, mixed over as many pixels as what shows them is long; way metres on
float zone_edges(int i, float edge, float way, float pixels, uint v) {
	float px = length(EYE_OF(fovp.ray, v)[0].xyz) * 2.0 / fovp.pic.x;
	return edge < 0.0 ? 1.0 : mix(0.45, 1.0, clamp((edge - 0.04) / max(way * px * pixels / zone_size(i), 1e-5) + 0.5, 0.0, 1.0));
}
#endif
#if (defined(ZONE_LEFT) && ZONE_OF == 0) || defined(ZONE_ALONE) || ((defined(ZONE_MEET) || defined(ZONE_AGAIN)) && ZONE_OF == 0)
// How far on in a mark: by a quarter of what the body's ball is across, the last 6 bits of the number
uint zone_mark_way(int i, float way) { return uint(way / (0.5 * abs(ZONE_ROW(i, 6).w))) & 63u; }
// Texel id, s pixels long, takes the colour of body i, way metres on, if nearer than what it shows
void zone_put(ivec3 id, float s, int i, int face, vec3 col, float way) {
	vec4 back = imageLoad(out_img, id);
	if (way >= abs(back.a)) return;
	// (a square's texels too, a bit nearer the gaze)
	if (back.a >= 0.0) zone_behind(id, back);
	imageStore(out_img, id, fov_pixel(fov_shown(col, s), -way));
	if (fovp.frame.x == 0.0) return;
	uvec2 lq = uvec2(id.xy) & 7u;
	uint to = ZONE_MARKS + 32u * (zm.marks[ZONE_TILE_AT(uint(id.x) >> 3, uint(id.y) >> 3, id.z)] - 1u) + 4u * lq.y + lq.x / 2u, by = 16u * (lq.x & 1u);
	if (back.a < 0.0) atomicAnd(zm.marks[to], ~(0x3fffu << by));
	atomicOr(zm.marks[to], (uint(i + 1) | uint(face) << 5 | zone_mark_way(i, way) << 8) << by);
}
#endif

#if defined(ZONE_ASK) && ZONE_OF == 2
// How far from D, the ray of eye v (e) at place t (texels), those within r texels of it are: in chi and round the eye's direction.
// (Not by a cone: a texel far from the gaze is several times as long as wide)
vec2 zone_spread(uint v, vec2 t, float r, vec4 e, vec4 D) {
	float sa = length(D.yzw), chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x);
	vec3 aside = D.yzw / max(sa, 1e-9);
	vec2 across = vec2(0.0), down = vec2(0.0);
	for (int i = 0; i < 4; i++) {
		vec2 p;
		float rho, s, k, to = (i & 1) == 0 ? -r : r;
		fov_texel(t + (i < 2 ? vec2(to, 0.0) : vec2(0.0, to)), v, p, rho, s, k);
		vec4 d = zone_ray(v, p);
		vec2 off = abs(vec2(geo_atan2(length(d.yzw), e.x < 0.0 ? -d.x : d.x) - chi, geo_atan2(dot(cross(e.yzw, aside), d.yzw), dot(aside, d.yzw))));
		if (i < 2) across = max(across, off);
		else down = max(down, off);
	}
	vec2 most = 1.1 * sqrt(across * across + down * down);
	// (with the direction itself among them the planes are all)
	return vec2(most.x, most.x >= min(chi, GEO_PI - chi) ? GEO_PI : min(most.y, GEO_PI));
}
#endif

#if defined(ZONE_BRINKS) || (defined(ZONE_ASK) && ZONE_OF == 0)
// How chi and the angle round the eye's direction change with each side of the texel whose ray r is, of eye v (e), at pixel p, D; u: which way the texel is
// from the gaze's, s pixels long that way and k across
mat2 zone_turns(uint v, vec2 p, vec2 u, float s, float k, vec4 e, vec4 D, ZoneRay r) {
	float side = e.x < 0.0 ? -1.0 : 1.0, sa = max(length(D.yzw), 1e-6), back = 2.0 / length(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
	vec4 up = vec4(-side * sa, side * D.x * r.t);
	vec3 chi = vec3(dot(EYE(1, v), up), dot(EYE(2, v), up), dot(EYE(3, v), up)), round_ = vec3(dot(EYE(1, v).yzw, r.aside), dot(EYE(2, v).yzw, r.aside), dot(EYE(3, v).yzw, r.aside)) / sa;
	vec3 x = EYE_OF(fovp.ray, v)[0].xyz * back / fovp.pic.x, y = EYE_OF(fovp.ray, v)[1].xyz * back / fovp.pic.y;
	return mat2(dot(chi, x), dot(round_, x), dot(chi, y), dot(round_, y)) * mat2(k + (s - k) * u.x * u.x, (s - k) * u.x * u.y, (s - k) * u.x * u.y, k + (s - k) * u.y * u.y);
}
#endif

#if defined(ZONE_TILES) || defined(ZONE_CELLS)
// Whether of the rays in these bins (zone_bins) whose planes are turned by no more than turn from the one across aside one
// may meet body b in an image thinner than gap (rad). ZONE_CELLS: or in the end of one, narrower there than the square is long: ends, the
// rays' places among the spans
#ifdef ZONE_CELLS
bool zone_may(uint v, int b, vec3 en, vec3 aside, float turn, vec3 bins, uint at, float gap, vec2 ends) {
#else
bool zone_may(uint v, int b, vec3 en, vec3 aside, float turn, vec3 bins, uint at, float gap) {
#endif
	vec4 body = ZONE_ROW(b, 6);
	vec3 off = body.xyz - dot(body.xyz, en) * en;
	float az = geo_acos(clamp(dot(off, aside) / max(length(off), GEO_TINY20), -1.0, 1.0));
	// (how far aside of its middle the furthest of the planes passes it: past 1 it does not meet it)
	float out_ = length(off) * sin(min(min(az, GEO_PI - az) + turn, 0.5 * GEO_PI)) / abs(body.w);
	if (body.w < 0.0) {
		// the plane of theirs nearest its centre, on this side of the radial direction and on the other: past its width on both?
		vec3 to = cross(en, aside) * (dot(off, cross(en, aside)) < 0.0 ? -1.0 : 1.0);
		vec4 E1 = ZONE_ROW(b, 7), E2 = ZONE_ROW(b, 8);
		vec3 E3 = cross(E1.xyz, E2.xyz), c = body.xyz / max(length(body.xyz), GEO_TINY20);
		float side = E2.w > 0.0 ? -1.0 : 1.0, r = sqrt(max((1.0 - E2.w) * (1.0 + E2.w), 0.0));
		bool past = true;
		for (int m = 0; m < 2; m++) {
			vec2 sc = geo_sincos(min(turn, m == 0 ? az : GEO_PI - az));
			vec3 a = cross(en, sc.y * aside + (m == 0 ? sc.x : -sc.x) * to);
			// (its axes are as the space at its centre has them, zone_tangent of (a, 0), and the normal)
			float up = dot(a, c);
			vec3 by = a - (1.0 + side * E2.w) * up * c;
			float across = E1.w * (abs(dot(E1.xyz, by)) + abs(dot(E2.xyz, by)) + abs(dot(E3, by)) + r * abs(up));
			past = past && abs(dot(off, a)) >= 1.02 * across;
			// (a cube is not as wide as its ball, and in the furthest plane as in the nearest)
			if ((m == 0) == (az < 0.5 * GEO_PI)) out_ *= abs(body.w) / across;
		}
		if (past) return false;
	}
	for (float k = bins.x; k <= bins.y; k++) {
		vec4 u = ZONE_SPAN_AT(v, b, at + uint(k));
		uint code = near_span_code(u);
		bool any_ = (at == 0u ? near_any(code) : (code & NEAR_THICK) != 0u) && (max(az - turn, 0.0) <= u.x || min(az + turn, GEO_PI) >= u.y);
		if (any_ && near_least(code) < gap) return true;
#ifdef ZONE_CELLS
		// An image is a ball's chords: at out_ of its half length sqrt(1 - out_^2) of its width. Its end is where the ray that meets it passes its
		// centre nearest, in a plane so far aside of it. (A stretch has how near by the plane of the centre itself: in that one the centre is
		// nearer the eye's direction.) If the square is q of its width long, the last q^2 / 2 is narrower than that: no matter if it is short.
		// (Before 0.8 an image as narrow is thinner than gap)
		if (any_ && out_ > 0.8 && at == 0u && (code & NEAR_IN) == 0u) {
			float reach = abs(body.w), side = length(off), loose = 0.1 * reach + side - sqrt(max((side - reach) * (side + reach), 0.0));
			vec2 f = clamp(2.0 * (ends - k) - 1.0, -1.0, 1.0);
			for (uint n = near_first(code), to = n + near_many(code); n < to; n++) {
				vec4 a = NEAR_ROW(n, NEAR_ROWS - 2);
				int kind = int(a.w / NEAR_KIND + 0.5);
				vec2 d = a.x + f * (a.y + f * a.z);
				float q = (ends.y - ends.x) * abs(a.y) / reach;
				if (kind != int(NEAR_BAD) && ((kind & 3) == 3 || kind > 7 || ((kind & 3) == 1) == (az < 0.5 * GEO_PI)) && q * q > (1.0 - out_) * (1.0 + out_) && q * q * reach > side * turn
						&& (d.x * d.y <= 0.0 || min(abs(d.x), abs(d.y)) < loose)) return true;
			}
		}
#endif
	}
	return false;
}
#endif

#ifdef ZONE_SQUARES
// How many pixels a ray of a square is for, each way: two where a texel is so long, if they are as fine as the headset's (1.3e-3 of
// the distance across, at the picture's middle). An outline is then off by one of them at most, there where the eye tells apart three
int cell_step(float s, uint v) { return s >= 2.5 && length(EYE_OF(fovp.ray, v)[0].xyz) * 2.0 / fovp.pic.x < 1.5e-3 ? 2 : 1; }
// A square between four texels as they alone tell it, without a ray for its pixels: one image of a body or two, by the outlines the texels have of them, and
// what is beside those.
struct SquareImage {
	int body;           // -1 none
	float on;
	vec4 off;           // each corner's line: how far it is off at the place t is off + t.x x + t.y y (1e3, none of it has one)
	vec4 x;
	vec4 y;
	mat4 alike;         // and which corners have the same side of it, to be mixed: the outline bends
	vec4 seen;          // 1 for the corners that show it
};
struct Square {
	SquareImage a;      // the nearer
	SquareImage b;
	mat4 shown;         // what the corners show, and beside the images
	mat4 beside;
	vec4 rest;          // 1 for those that show neither
	bool body;          // but another body
};
const float SQUARE_NONE = 1e3;
// How far off image i's outline the place with these shares of the corners is, texels; below nought it is in it
float square_off(SquareImage i, vec4 w, vec2 t) {
	vec4 l = i.off + t.x * i.x + t.y * i.y, on = vec4(lessThan(i.off, vec4(0.5 * SQUARE_NONE))), share = w * on + 1e-4 * on;
	vec4 by = i.alike * (share * l) / max(i.alike * share, vec4(1e-9));
	by = mix(vec4(-SQUARE_NONE), by, greaterThan(on, vec4(0.5)));
	return max(max(by.x, by.y), max(by.z, by.w));
}
void square_image(out SquareImage i, uint body, float on, mat4 recs, vec4 bodies, mat4 recs2, vec4 bodies2, vec4 ways, uvec4 marks) {
	i.body = int(body) - 1;
	i.on = on;
	float reach = 1.5 * abs(ZONE_ROW(i.body, 6).w);
	bvec4 of1 = greaterThan(vec4(equal(bodies, vec4(float(body)))) * vec4(lessThan(abs(vec4(recs[0].x, recs[1].x, recs[2].x, recs[3].x) - on), vec4(reach))), vec4(0.5));
	bvec4 of2 = greaterThan(vec4(equal(bodies2, vec4(float(body)))) * vec4(lessThan(abs(vec4(recs2[0].x, recs2[1].x, recs2[2].x, recs2[3].x) - on), vec4(reach))), vec4(0.5));
	vec4 of = max(vec4(of1), vec4(of2));
	i.x = mix(vec4(recs2[0].z, recs2[1].z, recs2[2].z, recs2[3].z), vec4(recs[0].z, recs[1].z, recs[2].z, recs[3].z), of1);
	i.y = mix(vec4(recs2[0].w, recs2[1].w, recs2[2].w, recs2[3].w), vec4(recs[0].w, recs[1].w, recs[2].w, recs[3].w), of1);
	i.off = mix(vec4(recs2[0].y, recs2[1].y, recs2[2].y, recs2[3].y), vec4(recs[0].y, recs[1].y, recs[2].y, recs[3].y), of1) - i.x * vec4(0.0, 1.0, 0.0, 1.0) - i.y * vec4(0.0, 0.0, 1.0, 1.0);
	i.off = mix(vec4(SQUARE_NONE), i.off, greaterThan(of, vec4(0.5)));
	i.alike = mat4(vec4(greaterThan(i.x.x * i.x + i.y.x * i.y, vec4(0.9))) * of, vec4(greaterThan(i.x.y * i.x + i.y.y * i.y, vec4(0.9))) * of,
			vec4(greaterThan(i.x.z * i.x + i.y.z * i.y, vec4(0.9))) * of, vec4(greaterThan(i.x.w * i.x + i.y.w * i.y, vec4(0.9))) * of);
	i.seen = vec4(equal(marks & 31u, uvec4(body))) * vec4(lessThan(abs(ways - on), vec4(reach)));
}
// Whether the corners show an image where its outline has it: the ones that do not may show something nearer
bool square_agrees(SquareImage i, vec4 ways) {
	vec4 off = vec4(square_off(i, vec4(1.0, 0.0, 0.0, 0.0), vec2(0.0)), square_off(i, vec4(0.0, 1.0, 0.0, 0.0), vec2(1.0, 0.0)),
			square_off(i, vec4(0.0, 0.0, 1.0, 0.0), vec2(0.0, 1.0)), square_off(i, vec4(0.0, 0.0, 0.0, 1.0), vec2(1.0)));
	vec4 wrong = mix(vec4(lessThan(off, vec4(-SQUARE_WRONG))) * vec4(greaterThan(ways, vec4(i.on))), vec4(greaterThan(off, vec4(SQUARE_WRONG))), greaterThan(i.seen, vec4(0.5)));
	return dot(wrong, vec4(1.0)) == 0.0 && dot(i.seen, vec4(1.0)) > 0.0;
}
// marks: the corners', 8 bits each; none: which of them have no outline (bits). 0: they do not tell; 1: roughly, the pixels need rays; 2: they do
uint square_of(ivec2 q, uint v, uint marks, uint none, out Square z) {
	uvec4 m = uvec4(marks, marks >> 8, marks >> 16, marks >> 24) & 255u;
	z.shown = z.beside = mat4(0.0);
	z.body = false;
	z.rest = vec4(0.0);
	mat4 recs = mat4(0.0), recs2 = mat4(0.0);
	vec4 bodies = vec4(0.0), bodies2 = vec4(0.0), near = vec4(1e9), near2 = vec4(1e9);      // (how far on those are that come through the square)
	bool rough = false;
	for (int j = 0; j < 4; j++) {
		uvec4 t = (none >> j & 1u) != 0u ? uvec4(0u) : imageLoad(brink_img, ivec3(q + ivec2(j & 1, j >> 1), v));
		vec4 one = vec4(equal(ivec4(j), ivec4(0, 1, 2, 3)));
		if ((t.y & 31u) != 0u) {
			vec4 r = vec4(unpackHalf2x16(t.x), brink_way(t.xy));
			vec2 ends = brink_ends(t.xy, j);
			recs = mat4(recs[0] + r * one.x, recs[1] + r * one.y, recs[2] + r * one.z, recs[3] + r * one.w);
			bodies += float(t.y & 31u) * one;
			if (ends.x < 0.0 && ends.y > 0.0) {
				near = mix(near, r.xxxx, greaterThan(one, vec4(0.5)));
				rough = rough || (t.y & 32u) != 0u;
			}
			rough = rough || (t.y & 64u) != 0u;
		}
		if ((t.w & 31u) != 0u) {
			vec4 r = vec4(unpackHalf2x16(t.z), brink_way(t.zw));
			vec2 ends = brink_ends(t.zw, j);
			recs2 = mat4(recs2[0] + r * one.x, recs2[1] + r * one.y, recs2[2] + r * one.z, recs2[3] + r * one.w);
			bodies2 += float(t.w & 31u) * one;
			if (ends.x < 0.0 && ends.y > 0.0) {
				near2 = mix(near2, r.xxxx, greaterThan(one, vec4(0.5)));
				rough = rough || (t.w & 32u) != 0u;
			}
		}
	}
	vec4 nearer = min(near, near2);
	float first = min(min(nearer.x, nearer.y), min(nearer.z, nearer.w));
	if (first >= 1e9) return 0u;
	z.shown = mat4(imageLoad(out_img, ivec3(q, v)), imageLoad(out_img, ivec3(q + ivec2(1, 0), v)), imageLoad(out_img, ivec3(q + ivec2(0, 1), v)), imageLoad(out_img, ivec3(q + 1, v)));
	vec4 ways = abs(vec4(z.shown[0].a, z.shown[1].a, z.shown[2].a, z.shown[3].a));
	vec4 who = mix(bodies2, bodies, lessThanEqual(near, near2));
	square_image(z.a, uint(dot(who, vec4(equal(nearer, vec4(first)))) / dot(vec4(equal(nearer, vec4(first))), vec4(1.0)) + 0.5), first, recs, bodies, recs2, bodies2, ways, m);
	// the next image, and no third
	float reach = 1.5 * abs(ZONE_ROW(z.a.body, 6).w);
	near = mix(near, vec4(1e9), greaterThan(vec4(equal(bodies, vec4(float(z.a.body + 1)))) * vec4(lessThan(abs(near - first), vec4(reach))), vec4(0.5)));
	near2 = mix(near2, vec4(1e9), greaterThan(vec4(equal(bodies2, vec4(float(z.a.body + 1)))) * vec4(lessThan(abs(near2 - first), vec4(reach))), vec4(0.5)));
	nearer = min(near, near2);
	first = min(min(nearer.x, nearer.y), min(nearer.z, nearer.w));
	z.b.body = -1;
	z.b.seen = vec4(0.0);
	if (first < 1e9) {
		who = mix(bodies2, bodies, lessThanEqual(near, near2));
		square_image(z.b, uint(dot(who, vec4(equal(nearer, vec4(first)))) / dot(vec4(equal(nearer, vec4(first))), vec4(1.0)) + 0.5), first, recs, bodies, recs2, bodies2, ways, m);
		reach = 1.5 * abs(ZONE_ROW(z.b.body, 6).w);
		near = mix(near, vec4(1e9), greaterThan(vec4(equal(bodies, vec4(float(z.b.body + 1)))) * vec4(lessThan(abs(near - first), vec4(reach))), vec4(0.5)));
		near2 = mix(near2, vec4(1e9), greaterThan(vec4(equal(bodies2, vec4(float(z.b.body + 1)))) * vec4(lessThan(abs(near2 - first), vec4(reach))), vec4(0.5)));
		nearer = min(near, near2);
		if (min(min(nearer.x, nearer.y), min(nearer.z, nearer.w)) < 1e9 || !square_agrees(z.b, ways)) return 0u;
	}
	if (!square_agrees(z.a, ways)) return 0u;
	z.rest = vec4(1.0) - max(z.a.seen, z.b.seen);
	// beside them all is one thing: another body, or what is behind all bodies
	uvec4 others = mix(uvec4(0u), m, greaterThan(z.rest, vec4(0.5)));
	uint other = max(max(others.x, others.y), max(others.z, others.w));
	z.body = other != 0u;
	if (z.body && any(notEqual(mix(uvec4(other), m, greaterThan(z.rest, vec4(0.5))) & 31u, uvec4(other & 31u)))) return 0u;
	z.beside = z.shown;
	if (!z.body) {
		if (z.shown[0].a < 0.0) z.beside[0] = imageLoad(out_img, ivec3(q, v + 2u));
		if (z.shown[1].a < 0.0) z.beside[1] = imageLoad(out_img, ivec3(q + ivec2(1, 0), v + 2u));
		if (z.shown[2].a < 0.0) z.beside[2] = imageLoad(out_img, ivec3(q + ivec2(0, 1), v + 2u));
		if (z.shown[3].a < 0.0) z.beside[3] = imageLoad(out_img, ivec3(q + 1, v + 2u));
	}
	return rough ? 1u : 2u;
}
// The colour of those corners, mixed, and by the inverse how far on they are
vec4 square_mix(mat4 of, vec4 w) {
	w /= dot(w, vec4(1.0));
	return vec4((of * w).rgb, 1.0 / dot(w, 1.0 / max(abs(vec4(of[0].a, of[1].a, of[2].a, of[3].a)), vec4(1e-3))));
}
// What it shows at the place t (0..1 each way) between its corners, as outline_img has it
vec4 square_shown(Square z, vec2 t) {
	vec4 w = vec4((1.0 - t.x) * (1.0 - t.y), t.x * (1.0 - t.y), (1.0 - t.x) * t.y, t.x * t.y);
	if (square_off(z.a, w, t) < 0.0) return square_mix(z.shown, (w + 1e-3) * z.a.seen);
	if (z.b.body >= 0 && square_off(z.b, w, t) < 0.0) return square_mix(z.shown, (w + 1e-3) * z.b.seen);
	if (z.body) return square_mix(z.shown, (w + 1e-3) * z.rest);
	return vec4((z.beside * w).rgb, 0.0);
}
// Lists the square whose lowest texel is q, and its pixels, which may show these bodies (bits); marks, none: square_of's
void square_add(ivec2 q, uint v, uint bodies, uint marks, uint none) {
	bool clear = marks == 0u;
	vec2 p;
	float rho, s, k;
	fov_texel(vec2(q) + 0.5, v, p, rho, s, k);
	int by = cell_step(s, v);
	// a hair past its sides, and as far as a ray is from the pixels it is for: half a pixel each way, in texels, one of which is s
	// pixels long away from the gaze and k across that
	vec2 u = vec2(q) + 1.0 - EYE_OF(fovp.warp0, v).zw;
	u /= max(length(u), 1e-3);
	float cross_ = abs(u.x * u.y * (1.0 / s - 1.0 / k));
	vec2 side = 0.55 + (by == 2 ? 0.5 * (vec2(cross_) + u * u / s + u.yx * u.yx / k) : vec2(0.0));
	uint ring = min(uint(rho * 1.4 * float(OUTLINE_RINGS) / EYE_OF(fovp.warp1, v).z), OUTLINE_RINGS - 1u);
	// its pixels, and a hair past its sides: these are a hair straighter on the screen
	vec2 mid = p, low = vec2(1e9), high = vec2(0.0), corner[4];
	for (int i = 0; i < 4; i++) {
		fov_texel(vec2(q + ivec2(i & 1, i >> 1)), v, p, rho, s, k);
		corner[i] = p;
		low = min(low, p);
		high = max(high, p);
	}
	// (over a square the warp is even, to a hundredth: how many texels a pixel across and one down are)
	mat2 to_texels = inverse(mat2(0.5 * (corner[1] - corner[0] + corner[3] - corner[2]), 0.5 * (corner[2] - corner[0] + corner[3] - corner[1])));
	ivec2 from = ivec2(max(floor(low - 0.5), vec2(0.0))), to = min(ivec2(min(ceil(high), fovp.pic.xy)), from + 31), many = (to - from + by - 1) / by;
	if (min(many.x, many.y) <= 0) return;
	// (a texel is some 17 pixels long in the picture's corners)
	uint take = uint(many.x * many.y + 7) / 8u, place = 0u, mine = 0u, m = 0u;
	Square known;
	uint told = square_of(q, v, marks, none, known);
	bool alone = told == 2u || told == 1u && ring >= ray_rings;
	for (int turn = 0; turn < 2; turn++) {
		uint i = 0u;
		for (int y = 0; y < many.y; y++) for (int x = 0; x < many.x; x++) {
			ivec2 at = from + by * ivec2(x, y);
			vec2 off = abs(to_texels * (vec2(at) + 0.5 * float(by) - mid));
			if (any(greaterThan(off, side))) continue;
			if (turn == 1 && alone) {
				uint to_ = 8u * place + uint(y * many.x + x);
				imageStore(outline_img, ivec2(to_ % uint(OUTLINE_ACROSS), to_ / uint(OUTLINE_ACROSS)), square_shown(known, clamp(to_texels * (vec2(at) + 0.5 * float(by) - mid) + 0.5, 0.0, 1.0)));
			} else if (turn == 1) {
				zp.at[m + i] = uvec4(uint(at.x) | uint(at.y) << 12 | v << 24 | uint(by - 1) << 25, 8u * place + uint(y * many.x + x), bodies, 0u);
			}
			i++;
		}
		if (turn == 1) break;
		if (i == 0u) return;
		atomicAdd(want[ring].x, 1u);
		if (told < 2u) atomicAdd(want[ring].y, i);
		atomicAdd(want[ring].z, take);
		if (ring >= rings || !alone && ring >= ray_rings) return;
		// room for all of them, or the square stays as coarse as its texels
		mine = i;
		place = atomicAdd(eights, take);
		if (8u * (place + take) > uint(OUTLINE_ACROSS * OUTLINE_ACROSS)) return;
		if (alone) continue;
		m = atomicAdd(zp.list[3], mine);
		if (m + mine > uint(OUTLINE_PIXELS)) {
			for (; m < uint(OUTLINE_PIXELS); m++) zp.at[m] = uvec4(0u);
			return;
		}
		const uint row = 64u * LIST_ROW;
		uint rows = (m + mine + row - 1u) / row - (m + row - 1u) / row;
		if (rows > 0u) atomicAdd(zp.list[1], rows);
	}
	uint n = atomicAdd(cells, 1u);
	if (n >= uint(OUTLINE_ROOM)) return;
	if (n % uint(OUTLINE_QUADS) == 0u) atomicAdd(cmd[1], 1u);
	imageStore(cells_img, ivec2(n % 256u, n / 256u), vec4(float(q.x + 4096 * q.y), float(v + 2u * place), float(from.x + 4096 * from.y) * (clear ? -1.0 : 1.0) - (clear ? 1.0 : 0.0), 64.0 * fovp.frame.x + float(2 * many.x + by - 1)));
}
#endif

#if defined(ZONE_ANGLES)
// A workgroup for ZONE_BINS / 8 bins of body y's and eye z's, and what they make of the wider ones
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared ZoneSpan s_u[64];
// Whether the picture has rays between from and to that may meet the body at C in planes az apart (ZoneSpan's): by a cone round
// its middle's ray with its corners' in it and, of the coarsest texels, a tile more
bool zone_shown(uint v, vec4 C, vec2 az, float from, float to) {
	vec4 e = EYE(0, v), D = zone_ray(v, 0.5 * fovp.pic.xy);
	float c = 1.0;
	for (int i = 0; i < 4; i++) c = min(c, dot(D, zone_ray(v, vec2(i & 1, i >> 1) * fovp.pic.xy)));
	vec3 T = D.yzw, off = C.xyz - dot(C.xyz, e.yzw) * e.yzw;
	float turned = geo_acos(clamp(dot(T, off) / max(length(T) * length(off), GEO_TINY20), -1.0, 1.0));
	// the nearest of the span's rays to the middle's: in the plane nearest its
	float by = min(max(turned - az.x, 0.0), max(az.y - turned, 0.0));
	if (length(T) < 1e-3 || length(off) < 1e-3) by = 0.0;
	vec2 m = vec2(e.x < 0.0 ? -D.x : D.x, length(T) * cos(by));
	float chi = clamp(m.y < 0.0 ? (m.x < 0.0 ? GEO_PI : 0.0) : geo_atan2(m.y, m.x), from, to);
	return max(dot(m, vec2(cos(chi), sin(chi))), max(dot(m, vec2(cos(from), sin(from))), dot(m, vec2(cos(to), sin(to))))) >= cos(min(geo_acos(clamp(c, -1.0, 1.0)) + 0.12, GEO_PI));
}
void main() {
	uint k = gl_LocalInvocationIndex, v = gl_WorkGroupID.z, i = gl_WorkGroupID.y;
	if (int(i) >= zb.n.x + zb.n.y) return;
	if (gl_GlobalInvocationID.x == 0u && v == 0u && i == 0u) {
		uvec3 all = uvec3(0u);
		rings = ray_rings = OUTLINE_RINGS;
		for (uint r = 0u; r < OUTLINE_RINGS; r++) {
			all += want[r].xyz;
			if (rings == OUTLINE_RINGS && any(greaterThan(all.xz, uvec2(OUTLINE_ROOM, OUTLINE_ACROSS * OUTLINE_ACROSS / 8)))) rings = r;
			if (ray_rings == OUTLINE_RINGS && all.y > uint(OUTLINE_PIXELS)) ray_rings = r;
			want[r] = uvec4(0u);
		}
	}
	if (gl_GlobalInvocationID.x == 0u && v == 0u) {
		vec4 N = geo_normal(zb.body[4u * i]);
		vec4 E3 = -geo_cross4(zb.body[4u * i + 1u], zb.body[4u * i + 2u], N);
		vec4 C = zb.body[4u * i], first = zone_tangent(C, N, zb.body[4u * i + 1u]), second = zone_tangent(C, N, zb.body[4u * i + 2u]);
		float size = zone_size(int(i));
		bool cube = zone_cube(int(i));
		zt.axes[5u * i] = E3;
		zt.axes[5u * i + 1u] = N;
		zt.axes[5u * i + 2u] = vec4(C.xyz, (cube ? -1.0 : 1.0) * zone_reach(cube, size));
		zt.axes[5u * i + 3u] = vec4(first.xyz, size);
		zt.axes[5u * i + 4u] = vec4(second.xyz, N.w);
	}
	uint n = ZONE_BINS, bin = gl_GlobalInvocationID.x;
	vec4 e = EYE(0, v), places = EYE(6, v);
	vec2 parts = EYE(5, v).zw;
	float from = zone_chi(float(bin), bin, parts, places), to = zone_chi(float(bin + 1u), bin, parts, places);
	ZoneSpan u = zone_span(e.x, EYE(4, v).xyz, e.yzw, from, to, zb.body[4u * i], zone_reach(zone_cube(int(i)), zone_size(int(i))));
	if (from >= to || (u.az.x < 0.0 && u.az.y > GEO_PI) || !zone_shown(v, zb.body[4u * i], u.az, from, to)) u = ZoneSpan(0u, vec2(-1.0, 4.0), 1e9);
	if (u.on != 0u) {
		LIST_ADD(td.list, 16u, listed);      // (NEAR_SPANS)
		td.spans[listed] = bin | i << 16 | v << 20 | u.on << 21;
	}
	for (uint m = 64u; m > 0u; m /= 2u) {
		if (k < m) {
			s_u[k] = u;
			// a hair more than the half floats lose
			imageStore(spans_img, ivec2(2u * (ZONE_BINS - n) + gl_WorkGroupID.x * m + k, uint(BODY_SLOTS) * v + i),
					near_span(u.az + vec2(3e-3, -3e-3), u.on | near_thick(u.thick)));
		}
		barrier();
		if (2u * k + 1u < m) {
			ZoneSpan a = s_u[2u * k], b = s_u[2u * k + 1u];
			u = ZoneSpan(a.on | b.on, vec2(max(a.az.x, b.az.x), min(a.az.y, b.az.y)), min(a.thick, b.thick));
		}
		barrier();
		n /= 2u;
	}
}
#elif defined(ZONE_NEAR)
// Four rays of each listed span, a hair within its ends (one may be next to the rays that wind for ever), and the first stretches of the
// body there. ZONE_NEAR 1, a workgroup NEAR_SPANS spans: which parts of the ways they are. ZONE_NEAR 2, a workgroup sixteen stretches:
// their rows. (Two programs, for one is several times what a core of the headset's keeps of a program)
const int NEAR_SPANS = 16;
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// What the first leaves the second of each stretch, NEAR_ITEM vectors after all rows: its span's place in the list, and what it is:
// its piece | sides << 3 | open << 6 | both << 8 | which part of the piece's << 9 | of how many << 12 | near_smooth << 15; the turns at its copy's
// bounds, if there is one a copy, and where they are when the way passes the body's centre; of each ray where it comes to the piece and
// leaves it, and its bounds of the reach; the turns at the stretch's ends, on the cylinder at its start and per metre of it
const uint NEAR_ITEM = 10u;
#define NEAR_LEFT(n, k) nears[30u * NEAR_ROOM + NEAR_ITEM * (n) + uint(k)]
#if ZONE_NEAR == 1
shared vec4 s_piece[20 * NEAR_SPANS];   // each piece's, of each ray, as NEAR_LEFT has them
shared vec2 s_all[8 * NEAR_SPANS];
shared vec2 s_turn[20 * NEAR_SPANS];
shared float s_bend[16 * NEAR_SPANS];   // each curved piece's, of each ray: how far its part in reach bends, rad
shared uint s_kind[4 * NEAR_SPANS];
shared uint s_found[NEAR_SPANS];        // each span's: how many stretches | 16 if it goes on past them | 32 if the eye is in the body
shared uint s_first[NEAR_SPANS];        // the first one's place in their table
shared vec3 s_copy[NEAR_MANY * NEAR_SPANS];
shared uint s_what[NEAR_MANY * NEAR_SPANS];
#else
shared vec2 s_cut[64];      // each ray's: where it comes to the copy's bounds
shared vec4 s_p[384];       // the points along it
shared vec4 s_mid[64];      // and one more between them
shared vec2 s_head[64];
shared float s_angle[64];
shared vec2 s_off[64];      // how far off the body's centre it passes, that on this side of the eye's direction and on the other (near_past),
shared vec4 s_there[64];    // and how many metres on; at what angle
shared uint s_ends[16];     // whether nearest at the stretch's own end | 4 if no polynomial will do for it | 8 if it is by two copies of the body
#endif

// The span in hand and ray j of it
int span_, j;
uint v, i0, bin, on;
vec4 e, C;
vec3 eye;
ZonePath z;
bool cube, one;     // round the eye's direction itself
float size, reach, c, along, theta, round_;
vec2 copy;
void near_ray(uint listed) {
	uint todo = td.spans[listed];
	v = todo >> 20 & 1u;
	i0 = todo >> 16 & 15u;
	bin = todo & 0xffffu;
	on = todo >> 21;
	e = EYE(0, v);
	C = zb.body[4u * i0];
	eye = EYE(4, v).xyz;
	z = zone_way(e.x, eye, e.yzw, zone_chi(float(bin) + 0.5 + 0.4999 * near_f(j), bin, EYE(5, v).zw, EYE(6, v)));
	cube = zone_cube(int(i0));
	size = zone_size(int(i0));
	reach = 1.02 * zone_reach(cube, size);
	c = length(C.xyz);
	along = dot(C.xyz, e.yzw);
	theta = geo_atan2(length(C.xyz - along * e.yzw), along);
	// how far off the body reaches round the centre, where the throat is narrowest
	round_ = 2.0 * geo_asin(min(0.5 * reach / sqrt(max(g_prof2.z * c, GEO_TINY20)), 1.0));
	// Where the rays wind round there is a stretch for each copy: where the ways have turned by the body's angle off the eye's
	// direction, or by a whole turn less that. Round the direction itself the two are one
	one = min(theta, GEO_PI - theta) < round_;
	copy = one ? (theta < round_ ? vec2(0.0, theta + round_) : vec2(GEO_PI, GEO_PI - theta + round_)) : vec2(theta, round_);
}
#if ZONE_NEAR == 1
uvec4 near_kinds() { return uvec4(s_kind[4 * span_], s_kind[4 * span_ + 1], s_kind[4 * span_ + 2], s_kind[4 * span_ + 3]); }
// Where the way goes over from one piece to the next a copy is before that for one ray and past it for the next. So there its
// stretch goes on past the end of the piece (open): from one fillet right over into the other, one for both, the first one's
// (up to so far a turn), if the body is in reach there; at the cylinder's mouths as if there were none (near_real). At a crease
// a way goes on nowhere. x: over a mouth or a fillet's end the ways are smooth; y: and the two fillets are one
bvec2 near_smooth() {
	bool passes = any(greaterThan(near_kinds(), uvec4(7u))), smooth_ = !passes || g_prof2.w == 0.0;
	return bvec2(smooth_, !passes || (g_prof.z == 0.0 && smooth_));
}

bvec3 near_whole(int k) {
	uvec2 any_ = uvec2(0u);
	bool none = true;
	for (int i = 0; i < 4; i++) {
		vec4 b = s_piece[20 * span_ + 4 * k + i];
		bvec4 one = near_whole(b.xy, b.zw);
		any_ |= uvec2(one.xy);
		none = none && one.z;
	}
	return bvec3(any_.x != 0u, any_.y != 0u, none);
}
// the stretch of piece k for ray j
vec2 near_part(int k, int j, bvec2 whole) {
	vec4 b = s_piece[20 * span_ + 4 * k + j];
	return mix(b.zw, b.xy, whole);
}

void main() {
	uint idx = gl_LocalInvocationIndex, listed = uint(NEAR_SPANS) * LIST_GROUP;
	j = int(idx & 3u);
	span_ = int(idx >> 2);
	bool here = listed + uint(span_) < td.list[3];
	if (here) {
		near_ray(listed + uint(span_));
		// each piece's part in reach, turned round the eye's direction by any angle: by the profile alone
		s_kind[4 * span_ + j] = uint(z.first) | (z.passes && z.first < 3 ? 8u : 0u);
		for (int k = z.first; k <= 4; k++) {
			vec4 b = vec4(0.0, 1.0, -2.0, -1.0);        // none
			if (k == 0 || k == 4) {
				float q0 = k == z.first ? z.eye.x * z.dir.x : sqrt(max((g_prof2.x - z.g.b) * (g_prof2.x + z.g.b), 0.0));
				float b0 = z.eye.x * z.dir.y, Q = sqrt(max((c + reach - b0) * (c + reach + b0), 0.0));
				if (abs((k == 0 ? z.side : z.away) * zone_h() - C.w) < reach) b = vec4(0.0, k == 0 ? z.to1 : 1e9, vec2(-Q, Q) - q0);
			} else if (k == 2) {
				float h2 = reach * reach - (g_prof.x - c) * (g_prof.x - c);
				if (z.passes && z.m2 > 0.0 && h2 > 0.0) b = vec4(0.0, z.m2, (C.w - z.l2) * z.dl2 + vec2(-1.0, 1.0) * sqrt(h2));
				s_turn[20 * span_ + 4 * k + j] = vec2(z.at2.x, z.cyl.x);
			} else if (z.g.span > 0.0) {
				vec2 th = zone_slab_theta(c, (k == 1 ? z.side : z.away) * C.w, reach * reach);
				vec2 x = vec2(zone_leg_theta(z.g, th.x), zone_leg_theta(z.g, th.y));
				if (th.x <= th.y) b = k == 1 ? vec4(z.eye.y, 0.0, x.yx) : vec4(z.first == 3 ? z.eye.y : 0.0, z.g.xL, x);
			}
			s_piece[20 * span_ + 4 * k + j] = b;
		}
	}
	barrier();
	if (here) for (int k = 0; k <= 4; k += 4) {
		// the straight ones by the same metres for all four
		vec2 a = s_piece[20 * span_ + 4 * k].zw, b = s_piece[20 * span_ + 4 * k + 1].zw, c1 = s_piece[20 * span_ + 4 * k + 2].zw, d = s_piece[20 * span_ + 4 * k + 3].zw;
		if (k >= z.first) s_all[8 * span_ + 4 * (k >> 2) + j] = vec2(min(min(a.x, b.x), min(c1.x, d.x)), max(max(a.y, b.y), max(c1.y, d.y)));
	}
	barrier();
	if (here) for (int k = 0; k <= 4; k += 4) if (k >= z.first) s_piece[20 * span_ + 4 * k + j].zw = s_all[8 * span_ + 4 * (k >> 2) + j];
	barrier();
	// Not of rays from pieces apart. Rays that part on the way there have it in common up to where they do.
	uvec4 kind = near_kinds();
	bool bad = any(notEqual(kind & 7u, kind.yzwx & 7u)), part = any(notEqual(kind, kind.yzwx));
	if (here && !bad) for (int k = 1; k <= 3; k += 2) {
		if (k < z.first) continue;
		bvec3 whole = near_whole(k);
		vec2 s = near_part(k, j, whole.xy), pl0, pl1, se;
		geo_leg_at(z.g, s.x, pl0, se);
		geo_leg_at(z.g, s.y, pl1, se);
		s_turn[20 * span_ + 4 * k + j] = k == 1 ? z.at2.x - vec2(pl0.x, pl1.x) : zone_at3(z).x + vec2(pl0.x, pl1.x);
		float sn = z.g.b / g_prof2.x;
		s_bend[16 * span_ + 4 * k + j] = max(abs(pl1.y - pl0.y) * (1.0 - sn * sn) / g_prof.y, abs(pl1.x - pl0.x));
	}
	if (here) s_turn[20 * span_ + 16 + j] = vec2(4 == z.first ? 0.0 : z.at4.x);
	barrier();
	// The stretches in turn, by one invocation a span
	if (here && j == 0) {
		int found = 0;
		bool more = bad;
		bvec2 smooth_ = near_smooth();
		uint smooth2 = uint(smooth_.x) << 15 | uint(smooth_.y) << 16;
		float over = -1e9;
		for (int k = z.first; k <= 4 && !more; k++) {
			bvec3 whole = near_whole(k);
			// (past where they part each ray has pieces of its own)
			if (part && (k > z.first || whole.y)) {
				more = true;
				break;
			}
			if ((on >> k & 1u) == 0u || whole.z) continue;
			int parts = 1;
			uint on_ = 0u;
			float centre_ = 0.0;
			if (k != 0 && k != 4) {
				vec2 turns = vec2(1e9, -1e9);
				float own = 0.0;
				for (int i = 0; i < 4; i++) {
					vec2 t = s_turn[20 * span_ + 4 * k + i], at = k == 2 ? t.x + t.y * near_part(k, i, whole.xy) : t;
					turns = vec2(min(turns.x, at.x), max(turns.y, at.y));
					own = max(own, at.y - at.x);
				}
				// (nor any that is not a number)
				more = !(abs(turns.x) < 1e6 && turns.y - turns.x < 1e6);
				// what hardly turns, or by no more than round a copy, is one stretch, else there is one a copy
				bool each = own > max(NEAR_TURN, 2.0 * copy.y), any_ = false;
				float from = ZONE_PI2 * (floor(turns.x / ZONE_PI2) - 1.0);
				for (int m = 0; m < 64 && !more; m++) {
					float round_m = from + ZONE_PI2 * float(one ? m : m >> 1);
					vec2 a = vec2(round_m + (one || (m & 1) == 0 ? copy.x : ZONE_PI2 - copy.x), copy.y);
					if (a.x - a.y >= turns.y) break;
					if (a.x + a.y <= turns.x || (k == 3 && each && a.x - a.y < over)) continue;
					any_ = true;
					if (!each) {
						// (of two copies in one stretch neither side is known)
						on_ = on_ != 0u ? 4u : (one ? 3u : 1u << uint(m & 1));
						centre_ = a.x;
						continue;
					}
					if (found == NEAR_MANY) {
						more = true;
						break;
					}
					bvec2 open = bvec2(k != z.first && (k == 2 || smooth_.x), k == 2 || (k == 1 && smooth_.x));
					bool both = smooth_.y && ((k == 3 && open.x && whole.x) || (k == 1 && whole.y));
					s_copy[NEAR_MANY * span_ + found] = vec3(a.x - a.y, a.x + a.y, a.x);
					s_what[NEAR_MANY * span_ + found] = uint(k) | (one ? 3u : 1u << uint(m & 1)) << 3 | uint(open.x) << 6 | uint(open.y) << 7 | uint(both) << 8 | 1u << 12 | smooth2;
					found++;
				}
				if (each && smooth_.y && k == 1 && whole.y) over = turns.y;
				if (each || !any_) continue;
				parts = clamp(int(ceil((k == 2 ? own : max(max(s_bend[16 * span_ + 4 * k], s_bend[16 * span_ + 4 * k + 1]), max(s_bend[16 * span_ + 4 * k + 2], s_bend[16 * span_ + 4 * k + 3]))) / NEAR_BEND)), 1, NEAR_MANY);
			}
			more = more || found + parts > NEAR_MANY;
			for (int i = 0; i < parts && found < NEAR_MANY; i++) {
				s_copy[NEAR_MANY * span_ + found] = vec3(0.0, 0.0, centre_);
				s_what[NEAR_MANY * span_ + found] = uint(k) | on_ << 3 | uint(i) << 9 | uint(parts) << 12 | smooth2;
				found++;
			}
		}
		const uint row = 16u * LIST_ROW;
		uint first = found > 0 ? atomicAdd(td.fits[3], uint(found)) : 0u, rows = (first + uint(found) + row - 1u) / row - (first + row - 1u) / row;
		if (rows > 0u) atomicAdd(td.fits[1], rows);
		// (no room, no stretches: and no place, which a span's code has 14 bits for)
		if (first + uint(found) > uint(fovp.room.w)) {
			for (uint n = first; n < uint(fovp.room.w); n++) NEAR_LEFT(n, 0) = vec4(0.0);
			found = 0;
			first = 0u;
			more = true;
		}
		bool in_ = zone_within(vec4(eye.x * e.yzw, zone_eye_w(e.x, eye.y)) - C, mat4(zb.body[4u * i0 + 1u], zb.body[4u * i0 + 2u], zt.axes[5u * i0], zt.axes[5u * i0 + 1u]), cube, size);
		s_found[span_] = uint(found);
		s_first[span_] = first;
		ivec2 slot = ivec2(bin, uint(BODY_SLOTS) * v + i0);
		vec4 span = imageLoad(spans_img, slot);
		imageStore(spans_img, slot, near_span(span.xy, near_code(in_, uint(found), more, first) | near_span_code(span) & ~NEAR_THICK));
	}
	barrier();
	if (here) for (uint w = 0u; w < s_found[span_]; w++) {
		uint n = s_first[span_] + w, what = s_what[NEAR_MANY * span_ + int(w)];
		int k = 20 * span_ + 4 * int(what & 7u) + j;
		if (j == 0) NEAR_LEFT(n, 0) = vec4(uintBitsToFloat(listed + uint(span_) + 1u), uintBitsToFloat(what), 0.0, 0.0);
		if (j == 1) NEAR_LEFT(n, 1) = vec4(s_copy[NEAR_MANY * span_ + int(w)], 0.0);
		NEAR_LEFT(n, 2 + j) = s_piece[k];
		NEAR_LEFT(n, 6 + j) = vec4(s_turn[k], 0.0, 0.0);
	}
}
#else
float near_check(int j) { return j == 0 ? -0.58 : (j == 1 ? 0.0 : (j == 2 ? 0.58 : 0.93)); }
void main() {
	uint idx = gl_LocalInvocationIndex, n = 16u * LIST_GROUP + (idx >> 2);
	j = int(idx & 3u);
	int q = int(idx >> 2);
	int mine = -1;              // the piece it is on, -1 none
	vec2 by = vec2(0.0), share = vec2(-1.0, 1.0), own = vec2(0.0);      // its copy's bounds; its part of the piece's in reach (near_place); its turns
	vec4 pieces[4];
	float centre = 0.0;
	uint sides = 0u;            // on which side of the eye's direction it may meet the body: bits, 1 the body's, 2 the other
	bvec2 open = bvec2(false), smooth_ = open;
	bool both = false, past = false;    // one stretch for both fillets; some of it is past a mouth
	if (j == 0) s_ends[q] = 0u;
	vec2 left = n < min(td.fits[3], uint(fovp.room.w)) ? NEAR_LEFT(n, 0).xy : vec2(0.0);
	uint listed = floatBitsToUint(left.x), what = floatBitsToUint(left.y);
	if (listed != 0u) {
		near_ray(listed - 1u);
		smooth_ = bvec2((what >> 15 & 1u) != 0u, (what >> 16 & 1u) != 0u);
		vec3 copy_ = NEAR_LEFT(n, 1).xyz;
		by = copy_.xy;
		centre = copy_.z;
		for (int i = 0; i < 4; i++) pieces[i] = NEAR_LEFT(n, 2 + i);
		own = NEAR_LEFT(n, 6 + j).xy;
		mine = int(what & 7u);
		sides = what >> 3 & 7u;
		open = bvec2((what >> 6 & 1u) != 0u, (what >> 7 & 1u) != 0u);
		both = (what >> 8 & 1u) != 0u;
		share = vec2(what >> 9 & 7u, (what >> 9 & 7u) + 1u) * 2.0 / float(what >> 12 & 7u) - 1.0;
		if (mine == 2) s_cut[4 * q + j] = (by - own.x) / own.y;
		else if (by.x < by.y) {
			// (past the one the eye is on no further than the eye)
			float least = !smooth_.x ? 0.0 : (smooth_.y && mine == 3 && z.first == 1 ? -z.eye.y : -z.g.xL);
			s_cut[4 * q + j] = vec2(near_turned(z, mine, by.x, least), near_turned(z, mine, by.y, least));
		}
	}
	barrier();
	vec2 s = vec2(0.0);
	if (mine >= 0) {
		vec4 b = pieces[j];
		if (by.x < by.y) {
			// between the copy's bounds, but none goes on past the zone's edge: there all that is in reach
			bool turned = both;
			if (!both) {
				turned = true;
				for (int i = 0; i < 4; i++) turned = turned && !(mine == 3 ? s_cut[4 * q + i].y >= z.g.xL : (mine == 1 && z.first == 0 && s_cut[4 * q + i].x >= z.g.xL));
			}
			if (!turned) {
				open = bvec2(false);
				by = vec2(0.0);
			}
			float go = b.y < b.x ? -1.0 : 1.0;
			uvec2 ends = uvec2(0u);
			for (int i = 0; i < 4; i++) {
				vec4 c = pieces[i];
				vec2 r = go * (turned ? s_cut[4 * q + i] : c.zw), e_ = go * c.xy;
				past = past || (open.x && r.x < e_.x) || (open.y && r.y > e_.y);
				ends |= uvec2(!open.x && (r.x <= e_.x || (!open.y && r.x >= e_.y)), !open.y && (r.y >= e_.y || (!open.x && r.y <= e_.x)));
			}
			s = mix(turned ? s_cut[4 * q + j] : b.zw, b.xy, bvec2(ends));
		} else {
			uvec2 any_ = uvec2(0u);
			for (int i = 0; i < 4; i++) any_ |= uvec2(near_whole(pieces[i].xy, pieces[i].zw).xy);
			s = mix(b.zw, b.xy, notEqual(any_, uvec2(0u)));
		}
	}
	float start = s.x;
	if (share != vec2(-1.0, 1.0)) s = vec2(near_place(z, mine, s, share.x), near_place(z, mine, s, share.y));
	// how far the way has turned where the stretch starts: its points are turned back by that (near_turn). Those of a copy
	// are where it is already
	float angle = mine <= 0 || by.x < by.y ? 0.0 : (mine == 2 ? own.x + own.y * start : own.x);
	vec2 turn = geo_sincos(angle);
	mat4 back = mat4(vec4(turn.y, -turn.x, 0.0, 0.0), vec4(turn.x, turn.y, 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0));
	if (mine >= 0) {
		s_angle[4 * q + j] = angle;
		// (the points, and one more between them, another for each ray, to hold the polynomial against)
		NEAR_LOOP for (int i = 0; i <= NEAR_S; i++) {
			vec4 p = back * near_point(z, mine, s, i < NEAR_S ? near_t(i) : near_check(j));
			if (i < NEAR_S) s_p[24 * q + 6 * j + i] = p;
			else s_mid[4 * q + j] = p;
		}
		float sn = z.g.b / g_prof2.x, sc = z.g.b / g_prof.x;
		s_head[4 * q + j].xy = vec2(mine == 2 ? sc * sc / g_prof.x : ((mine & 1) == 1 ? max((1.0 - sn * sn) / g_prof.y, 1.0 / g_prof2.z) : 0.0),
				0.5 * (s_p[24 * q + 6 * j + 5].w - s_p[24 * q + 6 * j].w));
	}
	barrier();
	vec4 angles = vec4(0.0);
	if (mine >= 0) {
		// the turns, less whole ones, by the powers of the place across
		vec4 a = vec4(s_angle[4 * q], s_angle[4 * q + 1], s_angle[4 * q + 2], s_angle[4 * q + 3]);
		a -= ZONE_PI2 * floor(a.x / ZONE_PI2);
		angles = vec4(dot(a, near_across(0)), dot(a, near_across(1)), dot(a, near_across(2)), dot(a, near_across(3)));
		// The polynomial against the way between its points, at another place for each ray; and across, by what its last power
		// is: the next is less by about as much again
		float t = near_check(j);
		vec4 at = vec4(0.0), third = vec4(0.0);
		for (int i = 0; i < NEAR_S; i++) {
			vec3 even, odd;
			near_powers(i, even, odd);
			float t2 = t * t;
			at += (even.x + t2 * (even.y + t2 * even.z) + t * (odd.x + t2 * (odd.y + t2 * odd.z))) * s_p[24 * q + 6 * j + i];
		}
		vec4 cube_ = near_across(3);
		third = mat4(s_p[24 * q + j + 1], s_p[24 * q + j + 7], s_p[24 * q + j + 13], s_p[24 * q + j + 19]) * cube_;
		vec3 off = at.xyz - s_mid[4 * q + j].xyz;
		// (a wide throat's points have fewer digits after the point: 2e-6 of its size)
		float fit = 2e-5 + 2e-5 * at.w + 2e-6 * g_prof2.x;
		if (!(length(off) <= fit && length(third.xyz) <= 1e2 * fit
				&& (c + reach) * angles.w * angles.w <= fit * max(abs(angles.z), 1e-3))) atomicOr(s_ends[q], 4u);
		// How far off the body's centre it passes, in the plane through that: across the way in the surface the way is in, so by no
		// more than the distance
		vec3 p_[6];
		for (int i = 0; i < 6; i++) p_[i] = vec3(0.0);
		for (int i = 0; i < NEAR_S; i++) {
			vec3 even, odd, q = s_p[24 * q + 6 * j + i].xyz;
			near_powers(i, even, odd);
			p_[0] += even.x * q;
			p_[1] += odd.x * q;
			p_[2] += even.y * q;
			p_[3] += odd.y * q;
			p_[4] += even.z * q;
			p_[5] += odd.z * q;
		}
		vec2 past_ = vec2(0.0);
		vec4 there = vec4(0.0), Nc = geo_normal(C);
		vec2 metres = 0.5 * vec2(s_p[24 * q + 6 * j + 5].w + s_p[24 * q + 6 * j].w, s_p[24 * q + 6 * j + 5].w - s_p[24 * q + 6 * j].w);
		NEAR_LOOP for (int o = 0; o < 2; o++) {
			vec3 to = (back * vec4(along, one ? 0.0 : (o == 0 ? 1.0 : -1.0) * length(C.xyz - along * e.yzw), C.w, 0.0)).xyz, p, d;
			float u = 0.0;
			for (int i = 0; i < 6; i++) {
				p = p_[0] + u * (p_[1] + u * (p_[2] + u * (p_[3] + u * (p_[4] + u * p_[5]))));
				d = p_[1] + u * (2.0 * p_[2] + u * (3.0 * p_[3] + u * (4.0 * p_[4] + u * 5.0 * p_[5])));
				if (i < 5) u = clamp(u + dot(to - p, d) / max(dot(d, d), GEO_TINY20), -1.0, 1.0);
			}
			vec4 N = geo_normal(vec4(p.xy, 0.0, p.z));
			float off_ = dot(to - p, normalize(cross(N.xyw, d)));
			// (past the stretch's end on straight ahead; the angle from the meridian at the body)
			vec3 ahead = normalize(d);
			vec2 out_ = to.xy / max(length(to.xy), GEO_TINY20);
			float on_ = metres.x + u * metres.y + dot(to - p, ahead);
			float angle_ = geo_atan2(dot(ahead.xy, vec2(-out_.y, out_.x)), dot(ahead, vec3(-Nc.w * out_, dot(Nc.xyz, C.xyz) / max(c, GEO_TINY20))));
			if (o == 0) there.xz = vec2(on_, angle_);
			else there.yw = vec2(on_, angle_);
			if (mine == 2) {
				// The cylinder unrolls: there the way is a straight line, wherever its stretch ends. An arc's chord is that much
				// shorter than it, for one no longer than twice the reach (near_past asks no more)
				float r = g_prof.x, k = r * own.y, x = geo_asin(min(reach / r, 1.0));
				off_ = (dot(N.xy, p.xy) > 0.0 ? -1.0 : 1.0) * ((r * (centre - own.x)) * z.dl2 - (C.w - z.l2) * k) / sqrt(1.0 + k * k) * geo_sin(x) / max(x, 1e-6);
				if (sides == 4u) atomicOr(s_ends[q], 8u);
			} else if ((mine & 1) == 1 && !(abs(u) < 1.0)) atomicOr(s_ends[q], 1u << o);
			if (o == 0) past_.x = off_;
			else past_.y = off_;
		}
		s_off[4 * q + j] = past_;
		s_there[4 * q + j] = there;
	}
	barrier();
	if (mine >= 0) {
		uint to = n;
		if (j == 0) {
			vec2 most = max(max(s_head[4 * q], s_head[4 * q + 1]), max(s_head[4 * q + 2], s_head[4 * q + 3]));
			float side = mine == 1 ? z.side : (mine == 3 ? z.away : 1.0);
			nears[near_at(to, 0)] = vec4(most, past && !smooth_.y ? side * float(mine) : 8.0 + float(mine), 0.0);
			vec4 o0 = vec4(s_off[4 * q].x, s_off[4 * q + 1].x, s_off[4 * q + 2].x, s_off[4 * q + 3].x);
			vec4 o1 = vec4(s_off[4 * q].y, s_off[4 * q + 1].y, s_off[4 * q + 2].y, s_off[4 * q + 3].y);
			bool other = sides == 2u || (sides != 1u && !one && dot(abs(o1), vec4(1.0)) < dot(abs(o0), vec4(1.0)));
			if (other) o0 = o1;
			// a cube's axes are the space's at its centre: how far the way bends from them within its reach
			float near_ = g_prof2.w > 0.0 ? 0.0 : min(g_prof.y, g_prof2.z), bend = 0.5 * most.x * reach * reach * min(reach / max(near_, GEO_TINY20), 1.0);
			float kind = one ? 3.0 : (other ? 2.0 : 1.0) + (sides == 1u || sides == 2u ? 4.0 : 0.0);
			float rest = abs(dot(o0, near_across(3))) + 0.02 * reach + 1e-5 * g_prof2.x + (one ? c - abs(along) : 0.0) + (cube ? bend : 0.0);
			// A stretch that ends before its nearest place comes no nearer than the line that goes on from its end, but for how far it
			// bends off that within reach
			if ((s_ends[q] >> (other ? 1u : 0u) & 1u) != 0u) rest += 0.5 * most.x * reach * reach;
			if ((s_ends[q] & 8u) != 0u) kind = mod(kind, 4.0) + 8.0;
			if (!(dot(abs(o0), vec4(1.0)) + rest < 0.4 * NEAR_KIND)) kind = rest = 0.0;
			if ((s_ends[q] & 4u) != 0u) kind = NEAR_BAD;
			nears[near_at(to, NEAR_ROWS - 2)] = vec4(dot(o0, near_across(0)), dot(o0, near_across(1)), dot(o0, near_across(2)), NEAR_KIND * kind + rest);
			// The metres to that place by a line across the span, and the stretch's ends from there, further out by all that is off:
			// what the line leaves, a tenth of their own change across the span, and where the way does not come by that
			// place itself how far it may bend till there
			vec4 a0 = s_there[4 * q], a1 = s_there[4 * q + 1], a2 = s_there[4 * q + 2], a3 = s_there[4 * q + 3];
			if (other) {
				a0 = a0.yxwz;
				a1 = a1.yxwz;
				a2 = a2.yxwz;
				a3 = a3.yxwz;
			}
			vec4 fs = vec4(near_f(0), near_f(1), near_f(2), near_f(3)), on0 = vec4(a0.x, a1.x, a2.x, a3.x), angle0 = vec4(a0.z, a1.z, a2.z, a3.z);
			angle0 -= ZONE_PI2 * floor((angle0 - a0.z) / ZONE_PI2 + 0.5);
			vec2 on1 = vec2(dot(on0, near_across(0)), dot(on0, near_across(1))), angle1 = vec2(dot(angle0, near_across(0)), dot(angle0, near_across(1)));
			vec4 left_ = on0 - on1.x - on1.y * fs, start_ = vec4(s_p[24 * q].w, s_p[24 * q + 6].w, s_p[24 * q + 12].w, s_p[24 * q + 18].w) - on0;
			vec4 end_ = vec4(s_p[24 * q + 5].w, s_p[24 * q + 11].w, s_p[24 * q + 17].w, s_p[24 * q + 23].w) - on0;
			vec2 ends = vec2(near_min(start_), near_max(end_));
			float slack = 2.0 * near_max(abs(left_)) + 0.02 * reach + 0.5 * most.x * reach * reach;
			ends += vec2(-1.0, 1.0) * (vec2(slack) + 0.1 * vec2(near_max(start_) - ends.x, ends.y - near_min(end_)));
			// (beyond an end on straight ahead: off by that much of the bend)
			vec2 out_ = max(vec2(near_max(start_), -near_min(end_)), vec2(0.0));
			ends += vec2(-1.0, 1.0) * most.x * out_ * out_;
			ends = clamp(ends, vec2(-6e4), vec2(6e4));
			vec4 bent = abs(angle0 - angle1.x - angle1.y * fs);
			bool straight = near_ > 0.0 && near_max(bent) < 0.02 && abs(angle1.y) < 50.0;
			on1.x -= slack;
			nears[near_at(to, NEAR_ROWS - 1)] = vec4(on1, uintBitsToFloat(packHalf2x16(straight ? angle1 : vec2(NEAR_ASKEW, 0.0))), uintBitsToFloat(packHalf2x16(ends)));
		}
		vec4 e0 = vec4(0.0), e1 = vec4(0.0), e2 = vec4(0.0), o0 = vec4(0.0), o1 = vec4(0.0), o2 = vec4(0.0), across = near_across(j);
		for (int i = 0; i < NEAR_S; i++) {
			vec3 even, odd;
			near_powers(i, even, odd);
			vec4 p = mat4(s_p[24 * q + i], s_p[24 * q + 6 + i], s_p[24 * q + 12 + i], s_p[24 * q + 18 + i]) * across;
			e0 += even.x * p;
			o0 += odd.x * p;
			e1 += even.y * p;
			o1 += odd.y * p;
			e2 += even.z * p;
			o2 += odd.z * p;
		}
		if (j == 1) nears[near_at(to, NEAR_ROWS - 3)] = angles;
		nears[near_at(to, 1 + j)] = e0;
		nears[near_at(to, 5 + j)] = o0;
		nears[near_at(to, 9 + j)] = e1;
		nears[near_at(to, 13 + j)] = o1;
		nears[near_at(to, 17 + j)] = e2;
		nears[near_at(to, 21 + j)] = o2;
	}
}
#endif
#elif defined(ZONE_TILES)
// An invocation a block of eye z's (ZONE_TILES its side in tiles), or a tile of the blocks to be looked at so
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
// the ray at t (texels, between them too: a tile's corners)
vec3 fov_tile_ray(vec2 t, uint v, inout bool any_used) {
	vec4 w0 = EYE_OF(fovp.warp0, v), w1 = EYE_OF(fovp.warp1, v);
	vec2 q = t - w0.zw;
	float rho = length(q);
	float tt = w1.y * max(rho - w1.x, 0.0);
	float k = rho > w1.x ? (w1.x + sinh(tt) / w1.y) / rho : 1.0;
	float s = cosh(tt);
	vec2 p = w0.xy + k * q;
	any_used = any_used || all(greaterThan(p, vec2(-2.0 * s))) && all(lessThan(p, fovp.pic.xy + 2.0 * s));
	return normalize(fov_ray(p / fovp.pic.xy * 2.0 - 1.0, v));
}
void main() {
	uint known = 0xffffu;
#if ZONE_TILES == 1
	const uint many = ZONE_BLOCK * ZONE_BLOCK;
	uint i = gl_LocalInvocationIndex, listed = 64u / many * LIST_GROUP + i / many;
	if (listed >= zt.split_[3]) return;
	uvec4 block = zt.tiles[ZONE_SPLITS + listed];
	uint v = block.x >> 24 & 1u;
	known = block.y;
	uvec2 xy = uvec2(block.x & 0xfffu, block.x >> 12 & 0xfffu) + uvec2(i % ZONE_BLOCK, i / ZONE_BLOCK % ZONE_BLOCK);
	if (any(greaterThanEqual(8.0 * vec2(xy), EYE_OF(fovp.warp1, v).zw))) return;
#else
	uint v = gl_GlobalInvocationID.z, t = gl_GlobalInvocationID.x;
	uvec2 nt = (uvec2(EYE_OF(fovp.warp1, v).zw) + 8u * ZONE_BLOCK - 1u) / (8u * ZONE_BLOCK);
	if (t >= nt.x * nt.y) return;
	uvec2 xy = ZONE_BLOCK * uvec2(t % nt.x, t / nt.x);
#endif
	const float side = 8.0 * float(ZONE_TILES);
	vec2 o = vec2(8u * xy);
	// a cone round the tile's middle's ray with its corners' in it, a quarter wider against the warp's
	// curving of its edges between them
	bool any_used = false;
	vec3 dc = fov_tile_ray(o + 0.5 * side, v, any_used);
	float c = min(min(dot(dc, fov_tile_ray(o, v, any_used)), dot(dc, fov_tile_ray(o + vec2(side, 0.0), v, any_used))),
			min(dot(dc, fov_tile_ray(o + vec2(0.0, side), v, any_used)), dot(dc, fov_tile_ray(o + side, v, any_used))));
	if (!any_used) return;
	float rad = 1.25 * geo_acos(clamp(c, -1.0, 1.0)) + 1e-4, cone = rad;
	vec4 e = EYE(0, v);
	vec4 D = dc.x * EYE(1, v) + dc.y * EYE(2, v) + dc.z * EYE(3, v);
	vec3 T = D.yzw - dot(D.yzw, e.yzw) * e.yzw;
	float sa = length(T), sr = sin(rad);
	vec3 aside = sa > 1e-6 ? T / sa : vec3(0.0);
	// how far each way round the radial direction from the middle one's plane theirs are
	float turn = sr < sa ? asin(sr / sa) : GEO_PI;
	float chi = geo_atan2(sa, e.x < 0.0 ? -D.x : D.x);
	// The tile's corners and the middles of its sides, by their own two angles: a tile is a square, and round it a cone has half as
	// much again to look at. (Not round the radial direction itself, where the planes come together.) Between them the sides
	// bend by less than a sixteenth of the tile
	if (sr < 0.7 * sa) {
		vec2 low = vec2(chi, 0.0), high = low;
		for (int k = 0; k < 8; k++) {
			vec2 to = vec2(k == 0 || k == 3 || k == 5 ? 0.0 : (k == 1 || k == 6 ? 0.5 : 1.0), k < 3 ? 0.0 : (k < 5 ? 0.5 : 1.0));
			vec3 d = fov_tile_ray(o + side * to, v, any_used);
			vec4 Dk = d.x * EYE(1, v) + d.y * EYE(2, v) + d.z * EYE(3, v);
			vec3 Tk = Dk.yzw - dot(Dk.yzw, e.yzw) * e.yzw;
			vec2 q = vec2(geo_atan2(length(Tk), e.x < 0.0 ? -Dk.x : Dk.x), geo_atan2(dot(cross(e.yzw, aside), Tk), dot(aside, Tk)));
			low = min(low, q);
			high = max(high, q);
		}
		vec2 half_ = 0.5625 * (high - low) + 1e-4;
		chi = 0.5 * (low.x + high.x);
		rad = half_.x;
		turn = half_.y;
		float mid = 0.5 * (low.y + high.y);
		aside = cos(mid) * aside + sin(mid) * cross(e.yzw, aside);
	}
	uint at;
	vec3 bins = zone_bins(chi, rad, EYE(5, v).zw, EYE(6, v), at);
	uvec4 tile = uvec4(xy.x | (xy.y << 12) | (v << 24), 0u, floatBitsToUint(cone), 0u);
	for (uint left = known & (1u << (zb.n.x + zb.n.y)) - 1u; left != 0u; left &= left - 1u) {
		int b = findLSB(left);
		if (fovp.pic.w < 0.0 || zone_may(v, b, e.yzw, aside, turn, bins, at, 1e9)) tile.y |= 1u << b;
	}
	if (tile.y == 0u) return;
#if ZONE_TILES == 1
	LIST_ADD(zt.probe, PROBE_TILES, n);
	zt.tiles[n] = tile;
#else
	// One face may fill the block if a body is as large there. Else its rays would only be the dearer
	bool large = false;
	vec4 E = ZONE_EYE(v);
	for (uint left = tile.y; left != 0u && !large; left &= left - 1u) {
		int b = findLSB(left);
		large = zone_size(b) >= cone * distance(E, zb.body[4 * b]);
	}
	if (large) {
		LIST_ADD(zt.blocks, PROBE_TILES, n);
		zt.tiles[ZONE_BLOCKS + n] = tile;
	} else {
		LIST_ADD(zt.split_, 64u / (ZONE_BLOCK * ZONE_BLOCK), n);
		zt.tiles[ZONE_SPLITS + n] = tile;
	}
#endif
}
#elif defined(ZONE_PROBE) && !defined(ZONE_OF)
// What is next for each listed tile, or block (ZONE_PROBE its side in tiles), by what its rays saw (ZONE_OF 2): ZONE_FILL, a look at
// each of its tiles or texels, or nothing if no body comes near any of them
#if ZONE_PROBE == 1
#define ZONE_LIST zt.probe
#define ZONE_FROM 0u
#else
#define ZONE_LIST zt.blocks
#define ZONE_FROM ZONE_BLOCKS
#endif
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
shared vec4 s_c[64];        // the colour each ray met and the way there; then the tile's parabola (probe_share)
shared float s_e[64];       // a cube's look_box_edge there
shared uint s_key[64];      // ZONE_KNOWN and which face of what body on what piece of the way; 0 none, 1 one may be near
shared bool s_on[64];       // the parabola is so there
shared uint s_near[64];     // the bodies (bits) that a ray nearer to this one than to the others may meet

void main() {
	uint i = gl_LocalInvocationIndex, k = i % PROBES, listed = PROBE_TILES * LIST_GROUP + i / PROBES;
	bool on = listed < ZONE_LIST[3];
	uvec4 tile = on ? zt.tiles[ZONE_FROM + listed] : uvec4(0u), saw = on ? zone_probes[PROBES * listed + k] : uvec4(0u);
	uint v = tile.x >> 24 & 1u, near = saw.z & 0xffffu, key = saw.z >> 16;
	bool known = key != 0u;
	vec2 last_ = unpackHalf2x16(saw.y);
	vec4 mine = known ? vec4(unpackHalf2x16(saw.x), last_.x, uintBitsToFloat(saw.w)) : vec4(0.0, 0.0, 0.0, 1e9);
	float edge = known ? last_.y : -1.0;
	if (!known) key = uint(near != 0u);
	s_c[i] = mine;
	s_e[i] = edge;
	s_key[i] = key;
	s_near[i] = near;
	barrier();
	vec4 fit = vec4(0.0);
	for (uint j = 0u; j < PROBES; j++) fit += probe_share(k, 2.0 * probe_at(j) - 1.0) * s_c[i - k + j];
	barrier();
	s_c[i] = fit;
	barrier();
	vec4 q[6];
	for (uint j = 0u; j < 6u; j++) q[j] = s_c[i - k + j];
	vec4 off = abs(probe_value(q, 2.0 * probe_at(k) - 1.0) - mine);
	s_on[i] = mine.w < 1e8 && all(lessThanEqual(off, vec4(3e-4 + 4e-3 * mine.rgb, 2e-3 * mine.w)));
	barrier();
	if (k != 0u || !on) return;
	// One body fills it: all are on one face, on one piece of the way, no dark edge there, the parabola goes through them, and
	// no other body may be before it
	float least = 1e9, wide = 0.0;
	bool one = fovp.pic.w == 0.0 && (key & ZONE_KNOWN) != 0u;
	near = 0u;
	for (uint j = 0u; j < PROBES; j++) {
		one = one && s_on[i + j] && s_key[i + j] == key;
		near |= s_near[i + j];
		least = min(least, s_e[i + j]);
		wide = max(wide, abs(s_e[i + j] - s_e[i]));
	}
	// of the bodies the bounds left, those that are near
	if (fovp.pic.w == 0.0) tile.y = near;
	if (tile.y == 0u) return;
	// the furthest of a parabola is at most so far
	float last = s_c[i].w;
	for (uint j = 1u; j < 6u; j++) last += abs(s_c[i + j].w);
	one = one && (s_e[i] < 0.0 || least >= 0.05 + wide / (8.0 * float(ZONE_PROBE) - 1.0));
	int body = int(key & 31u) - 1;
	vec4 E = ZONE_EYE(v);
	for (uint others = tile.y & ~(1u << uint(max(body, 0))); others != 0u && one; others &= others - 1u) {
		int b = findLSB(others);
		one = distance(E, zb.body[4 * b]) - zone_reach(zone_cube(b), zone_size(b)) >= last;
	}
	if (one) {
		uint n = atomicAdd(zt.parabolas[0], 1u);
		if (n < uint(fovp.room.y)) {
			for (uint j = 0u; j < 3u; j++) {
				vec4 a = s_c[i + 2u * j], b = s_c[i + 2u * j + 1u];
				fills[ZONE_FILL_ROWS * n + j] = uvec4(packHalf2x16(a.xy), packHalf2x16(a.zw), packHalf2x16(b.xy), packHalf2x16(b.zw));
			}
			const uint side = uint(ZONE_PROBE);
			for (uint j = 0u; j < side * side; j++) {
				uvec2 at = uvec2(tile.x & 0xfffu, tile.x >> 12 & 0xfffu) + uvec2(j % side, j / side);
				if (any(greaterThanEqual(8.0 * vec2(at), EYE_OF(fovp.warp1, v).zw))) continue;
				LIST_ADD(zt.fill, 1u, m);
				zt.tiles[ZONE_FILLS + m] = uvec4(at.x | at.y << 12 | v << 24, ZONE_FILL_ROWS * n, tile.x & 0xffffffu | side << 24, tile.y);
				zm.marks[ZONE_TILE_AT(at.x, at.y, v)] = ZONE_WHOLE | (key & 0xffu);
			}
			return;
		}
	}
#if ZONE_PROBE == 1
	LIST_ADD(zt.rest, 1u, n);
	zt.tiles[ZONE_REST + n] = tile;
	zm.marks[ZONE_TILE_AT(tile.x & 0xfffu, tile.x >> 12 & 0xfffu, v)] = n + 1u;
	// Every texel of a quarter is within 2.5 of one of three of these rays: the corner's and the two next to it (probe_at)
	for (uint j = 0u; j < 4u; j++) {
		if (s_key[i + j] == 0u && s_key[i + 4u + (j & 1u)] == 0u && s_key[i + 6u + (j >> 1)] == 0u) {
			if (fovp.frame.x != 0.0) for (uint t = 0u; t < 8u; t++) zm.marks[ZONE_MARKS + 32u * n + 16u * (j >> 1) + 2u * (j & 1u) + 4u * (t >> 1) + (t & 1u)] = ZONE_FAR | ZONE_FAR << 16;
			continue;
		}
		LIST_ADD(zt.quarters, 4u, m);
		zt.tiles[ZONE_QUARTERS + m / 4u][m % 4u] = n | j << 24;
	}
#else
	LIST_ADD(zt.split_, 64u / (ZONE_BLOCK * ZONE_BLOCK), n);
	zt.tiles[ZONE_SPLITS + n] = tile;
#endif
}
#elif defined(ZONE_FILL)
// The tiles one face fills, by ZONE_PROBE's rays. Between those the floor may cut the body: such a tile goes to ZONE_CELLS too
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint n = LIST_GROUP;
	if (n >= zt.fill[3]) return;
	// the tile, its parabola, and the tile or block that is for: x | y << 12 of its first tile, its side from the 24th bit
	uvec4 at = zt.tiles[ZONE_FILLS + n];
	uvec4 e0 = fills[at.y], e1 = fills[at.y + 1u], e2 = fills[at.y + 2u];
	vec4 q[6] = vec4[6](vec4(unpackHalf2x16(e0.x), unpackHalf2x16(e0.y)), vec4(unpackHalf2x16(e0.z), unpackHalf2x16(e0.w)),
			vec4(unpackHalf2x16(e1.x), unpackHalf2x16(e1.y)), vec4(unpackHalf2x16(e1.z), unpackHalf2x16(e1.w)),
			vec4(unpackHalf2x16(e2.x), unpackHalf2x16(e2.y)), vec4(unpackHalf2x16(e2.z), unpackHalf2x16(e2.w)));
	uvec2 lq = gl_LocalInvocationID.xy;
	ivec3 id = ivec3(8u * uvec2(at.x & 0xfffu, at.x >> 12 & 0xfffu) + lq, at.x >> 24 & 1u);
	vec2 u = vec2(id.xy) - 8.0 * vec2(at.z & 0xfffu, at.z >> 12 & 0xfffu), p;
	vec4 c = probe_value(q, 2.0 * u / (8.0 * float(at.z >> 24) - 1.0) - 1.0);
	float rho, s, k;
	if (!fov_texel(vec2(id.xy), uint(id.z), p, rho, s, k)) return;
	vec4 back = imageLoad(out_img, id);
	if (c.w >= back.a) {
		if (fovp.frame.x != 0.0 && (atomicOr(zm.marks[ZONE_TILE_AT(at.x & 0xfffu, at.x >> 12 & 0xfffu, uint(id.z))], ZONE_CUT) & ZONE_CUT) == 0u) {
			LIST_ADD(zt.rest, 1u, m);
			zt.tiles[ZONE_REST + m] = uvec4(at.x, at.w, 0u, 1u);
		}
		return;
	}
	imageStore(out_img, id, fov_pixel(fov_shown(c.rgb, s), -c.w));
	// (a square of ZONE_CELLS' may reach into the tile; and where the floor cuts the body it is just behind)
	if (any(equal(lq, uvec2(0u))) || any(equal(lq, uvec2(7u))) || c.w > 0.8 * back.a) zone_behind(id, back);
}
#elif defined(ZONE_LEFT)
// A ray by its own way: ZONE_OF 0 a texel's, 1 a pixel's of the squares
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint listed = 64u * LIST_GROUP + gl_LocalInvocationIndex;
#if ZONE_OF == 1
	if (listed >= min(za.again[3], ZONE_AGAINS)) return;
	uvec4 a = za.asks[2u * ZONE_ASKS + listed];
	bool by = (a.x >> 25 & 1u) != 0u;
	uint v = a.x >> 24 & 1u;
	vec3 col;
	float way, edge;
	int face, hit = zone_exact(v, vec2(a.x & 0xfffu, a.x >> 12 & 0xfffu) + (by ? 1.0 : 0.5), (a.x & ZONE_UNSURE) != 0u ? -1.0 : uintBitsToFloat(a.z), a.y, way, col, edge, face);
	if (hit >= 0) imageStore(outline_img, ivec2(a.w % uint(OUTLINE_ACROSS), a.w / uint(OUTLINE_ACROSS)),
			vec4(min(col * zone_edges(hit, edge, way, by ? 2.0 : 1.0, v), vec3(1.0)), way));
#else
	if (listed >= min(zl.list[3], uint(fovp.room.z))) return;
	uvec2 at = zl.texels[listed];
	ivec3 id = ivec3(at.x & 0xfffu, at.x >> 12 & 0xfffu, at.x >> 24 & 1u);
	vec3 col;
	vec2 p;
	float rho, s, k;
	fov_texel(vec2(id.xy), uint(id.z), p, rho, s, k);
	float way, edge;
	// (nor one that it shows by an earlier stretch: they are in turn along the way)
	uint here = fovp.frame.x == 0.0 ? 0u : zm.marks[ZONE_MARKS + 32u * (zm.marks[ZONE_TILE_AT(uint(id.x) >> 3, uint(id.y) >> 3, id.z)] - 1u) + 4u * uint(id.y & 7) + uint(id.x & 7) / 2u] >> (16 * (id.x & 1)) & 31u;
	if (here != 0u && (at.x >> 25 & 1u) == 0u) at.y &= ~(1u << (here - 1u));
	int face, hit = zone_exact(uint(id.z), p, abs(imageLoad(out_img, id).a), at.y, way, col, edge, face);
	if (hit >= 0) zone_put(id, s, hit, face, col * zone_edges(hit, edge, way, s, uint(id.z)), way);
#endif
}
#elif defined(ZONE_ALONE)
// Tests: every texel's ray by its own way to every body
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
void main() {
	uint listed = LIST_GROUP;
	if (listed >= zt.rest[3]) return;
	uvec4 tile = zt.tiles[ZONE_REST + listed];
	ivec3 id = ivec3(8u * uvec2(tile.x & 0xfffu, tile.x >> 12 & 0xfffu) + gl_LocalInvocationID.xy, tile.x >> 24 & 1u);
	vec2 p;
	float rho, s, k;
	float way, edge;
	int face;
	vec3 col;
	if (!fov_texel(vec2(id.xy), uint(id.z), p, rho, s, k)) return;
	int hit = zone_exact(uint(id.z), p, abs(imageLoad(out_img, id).a), tile.y, way, col, edge, face);
	if (hit >= 0) zone_put(id, s, hit, face, col * zone_edges(hit, edge, way, s, uint(id.z)), way);
}
#elif defined(ZONE_CELLS)
// A workgroup a tile of the rest, an invocation a square by its lowest texel: the tile's own, and those of the texels to its
// left and below that no such tile has
layout(local_size_x = 81, local_size_y = 1, local_size_z = 1) in;
uint cell_mark(ivec2 q, uint v, out bool own, inout bool whole, inout uint none, uint bit) {
	own = false;
	none |= bit;
	ivec2 n = ivec2(EYE_OF(fovp.warp1, v).zw);
	if (any(lessThan(q, ivec2(0))) || any(greaterThanEqual(q, n))) return ZONE_FAR;
	uint at = zm.marks[ZONE_TILE_AT(uint(q.x) >> 3, uint(q.y) >> 3, v)];
	if (at == 0u) return ZONE_FAR;
	if ((at & ZONE_WHOLE) != 0u) {
		whole = true;
		own = (at & ZONE_CUT) != 0u;
		return own && imageLoad(out_img, ivec3(q, v)).a >= 0.0 ? 0u : at & 0xffu;
	}
	own = true;
	none ^= bit;
	uint k = uint(q.y & 7) * 8u + uint(q.x & 7);
	return zm.marks[ZONE_MARKS + 32u * (at - 1u) + k / 2u] >> (16u * (k & 1u)) & 0xffffu;
}
void main() {
	uint listed = LIST_GROUP;
	if (listed >= zt.rest[3]) return;
	uvec4 tile = zt.tiles[ZONE_REST + listed];
	uint v = tile.x >> 24 & 1u;
	ivec2 lq = ivec2(gl_LocalInvocationIndex % 9u, gl_LocalInvocationIndex / 9u) - 1, q = 8 * ivec2(tile.x & 0xfffu, tile.x >> 12 & 0xfffu) + lq;
	// where the texels are as fine as the pixels, they are the pixels
	vec2 p;
	float rho, s, k;
	if (!fov_texel(vec2(q) + 0.5, v, p, rho, s, k) || s < ZONE_COARSE) return;
	bool own, any_, whole = false;
	uint none = 0u, a = cell_mark(q, v, own, whole, none, 1u), b, c, d;
	if (min(lq.x, lq.y) < 0 && own) return;
	b = cell_mark(q + ivec2(1, 0), v, any_, whole, none, 2u);
	c = cell_mark(q + ivec2(0, 1), v, any_, whole, none, 4u);
	d = cell_mark(q + ivec2(1), v, any_, whole, none, 8u);
	if ((a & b & c & d & ZONE_FAR) != 0u) return;
	none |= ~(a >> 14 & 1u | (b >> 14 & 1u) << 1 | (c >> 14 & 1u) << 2 | (d >> 14 & 1u) << 3) & 15u;
	a &= 0x3fffu;
	b &= 0x3fffu;
	c &= 0x3fffu;
	d &= 0x3fffu;
	// two images of one body, one a turn further on, have a gap between them, and in it whatever is behind both
	uvec3 on = (uvec3(b, c, d) >> 8) - (a >> 8) + 4u & 63u;
	uvec4 m = uvec4(a, b, c, d) & 0xffu;
	bool edge = any(notEqual(m.yzw, m.xxx)) || !whole && any(greaterThan(on, uvec3(8u)));
	if (!edge && m.x != 0u && whole) {
		vec4 ways = abs(vec4(imageLoad(out_img, ivec3(q, v)).a, imageLoad(out_img, ivec3(q + ivec2(1, 0), v)).a, imageLoad(out_img, ivec3(q + ivec2(0, 1), v)).a, imageLoad(out_img, ivec3(q + 1, v)).a));
		edge = max(max(ways.x, ways.y), max(ways.z, ways.w)) - min(min(ways.x, ways.y), min(ways.z, ways.w)) > 2.0 * abs(ZONE_ROW((m.x & 31u) - 1u, 6).w);
	}
	// or an outline passes between them by what they have of it: into the square from one, and out of it
	uint near = 0u;
	float first = 1e9;          // how far on the first such is, less its reach
	for (int j = 0; j < 4; j++) {
		if ((none >> j & 1u) != 0u) continue;
		uvec4 t = imageLoad(brink_img, ivec3(q + ivec2(j & 1, j >> 1), v));
		vec4 ends = vec4(brink_ends(t.xy, j), brink_ends(t.zw, j));
		if ((t.y & 31u) != 0u && ends.x < 0.0 && ends.y > 0.0) first = min(first, unpackHalf2x16(t.x).x - 2.0 * abs(ZONE_ROW((t.y & 31u) - 1u, 6).w));
		if ((t.w & 31u) != 0u && ends.z < 0.0 && ends.w > 0.0) first = min(first, unpackHalf2x16(t.z).x - 2.0 * abs(ZONE_ROW((t.w & 31u) - 1u, 6).w));
	}
	// (unless all that the corners show hides it)
	if (first < 1e9) {
		vec4 ways = abs(vec4(imageLoad(out_img, ivec3(q, v)).a, imageLoad(out_img, ivec3(q + ivec2(1, 0), v)).a, imageLoad(out_img, ivec3(q + ivec2(0, 1), v)).a, imageLoad(out_img, ivec3(q + 1, v)).a));
		near = uint(first < max(max(ways.x, ways.y), max(ways.z, ways.w)));
	}
	if (near == 0u && !edge) return;
	// Two faces of a cube and no outline: the texels mix them, unless it is near
	if (near == 0u && all(equal(m & 31u, uvec4(m.x & 31u))) && all(lessThanEqual(on, uvec3(8u)))
			&& abs(ZONE_ROW((m.x & 31u) - 1u, 6).w) < 0.06 * abs(imageLoad(out_img, ivec3(q, v)).a)) return;
	LIST_ADD(za.first, 64u, n);
	if (n < ZONE_ASKS) za.asks[n] = uvec4(uint(q.x + 1) | uint(q.y + 1) << 12 | v << 24 | none << 25, tile.y, m.x | m.y << 8 | m.z << 16 | m.w << 24, 0u);
}
#elif defined(ZONE_BRINKS)
uvec2 brink_code(ZoneBrink b, float next) {
	if (b.body < 0) return uvec2(0u);
	return uvec2(packHalf2x16(vec2(b.on, b.off)), uint(b.body + 1) | uint(b.rough) << 5 | uint(next < 1.0) << 6 | uint(2047.5 + 2047.0 * b.to.x) << 7 | uint(2047.5 + 2047.0 * b.to.y) << 19);
}
// The outlines next to the texels ZONE_ASK has some near
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint listed = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (listed >= min(zl.brinks[3], uint(fovp.room.z) / 2u)) return;
	uvec2 at = zl.texels[uint(fovp.room.z) + listed];
	uvec2 id = uvec2(at.x & 0xfffu, at.x >> 12 & 0xfffu);
	uint v = at.x >> 24 & 1u;
	vec2 p, parts = EYE(5, v).zw;
	float rho, s, k;
	fov_texel(vec2(id), v, p, rho, s, k);
	vec4 e = EYE(0, v), places = EYE(6, v), D = zone_ray(v, p);
	ZoneRay r = zone_ray_of(e, parts, places, D);
	ZoneBrinks near;
	// (no outline behind a body it shows. The floor may be cut there, and an image be seen past its edge)
	float shown = imageLoad(out_img, ivec3(id, v)).a;
	zone_brinks(int(v), e, parts, places, r, at.y, shown < 0.0 ? -shown : 1e9, zone_turns(v, p, (vec2(id) + 0.5 - EYE_OF(fovp.warp0, v).zw) / max(rho, 1e-3), s, k, e, D, r), s, near);
	if (near.a.body < 0) return;
	imageStore(brink_img, ivec3(id, v), uvec4(brink_code(near.a, near.next), brink_code(near.b, near.next)));
	atomicOr(zm.marks[ZONE_MARKS + 32u * (zm.marks[ZONE_TILE_AT(id.x >> 3, id.y >> 3, v)] - 1u) + 4u * (id.y & 7u) + (id.x & 7u) / 2u], ZONE_BRINK << (16u * (id.x & 1u)));
}
#elif defined(ZONE_SQUARES)
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;
void main() {
	uint listed = 64u * LIST_GROUP + gl_LocalInvocationIndex;
	if (listed >= min(za.first[3], ZONE_ASKS)) return;
	uvec3 at = za.asks[listed].xyz;
	square_add(ivec2(at.x & 0xfffu, at.x >> 12 & 0xfffu) - 1, at.x >> 24 & 1u, at.y, at.z, at.x >> 25 & 15u);
}
#elif defined(ZONE_ASK) || defined(ZONE_MEET) || defined(ZONE_AGAIN)
// What rays see of the bodies, in small programs: one that asks the last rows of the stretches which may show one, one that goes along
// the first of them, or along the second. ZONE_OF, what rays: 0 the texels of the quarters listed, 1 the pixels of the squares, 2 a
// tile's (ZONE_PROBE its side in tiles) or block's first ones, 3 those of ZONE_THIN. ZONE_AGAIN goes along all the stretches at once: of
// the quarters that had no room in the lists.
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

// ray at (ZoneAsks' x) of eye v through pixel p, s pixels long
void zone_through(uvec4 a, uint v, out vec2 p, out float s) {
	vec2 at = vec2(a.x & 0xfffu, a.x >> 12 & 0xfffu);
	bool by = (a.x >> 25 & 1u) != 0u;
#if ZONE_OF == 1
	p = at + (by ? 1.0 : 0.5);
	s = by ? 2.0 : 1.0;
#else
	float rho, k;
#if ZONE_OF == 2
	at += (by ? 8.0 * float(ZONE_BLOCK) - 1.0 : 7.0) * probe_at(a.w % PROBES);
#endif
	fov_texel(at, v, p, rho, s, k);
#endif
}
#if ZONE_OF == 1
// Leaves pixel a of the squares (ZonePixels' numbers) to ZONE_LEFT, or, if there is no room, to its stretches. It looks for these bodies (bits),
// nearer than far, or, ZONE_UNSURE, than the floor the ray meets
bool zone_pixel_left(uint pixel, uint place, uint bodies, float far) {
	LIST_ADD(za.again, 64u, m);
	if (m >= ZONE_AGAINS) return false;
	za.asks[2u * ZONE_ASKS + m] = uvec4(pixel & (ZONE_UNSURE | 0x3ffffffu), bodies, floatBitsToUint(far), place);
	return true;
}
#endif
#if ZONE_OF == 1 && defined(ZONE_ASK)
// Beside a body the background the texture has there, not mixed with the body's own texels: what they hide is in its layers past the eyes'.
// And how far on that is: by the inverse, which over a flat floor is a line across the picture. sure: up to there it hides no body for certain
vec4 zone_backdrop(vec2 p, uint v, ZoneRay r, out float sure) {
	vec2 at = fov_at(p, v), share = fract(at - 0.5);
	ivec2 low = ivec2(floor(at - 0.5));
	vec3 back = vec3(0.0);
	float near = 0.0, nearest = 0.0, farthest = 1.0;
	for (int k = 0; k < 4; k++) {
		ivec2 o = ivec2(k & 1, k >> 1);
		vec2 w = mix(1.0 - share, share, vec2(o));
		vec4 t = imageLoad(out_img, ivec3(low + o, v));
		if (t.a < 0.0) t = imageLoad(out_img, ivec3(low + o, v + 2u));
		back += w.x * w.y * t.rgb;
		if (t.a > 0.0) {
			near += w.x * w.y / t.a;
			nearest = max(nearest, 1.0 / t.a);
			farthest = min(farthest, 1.0 / t.a);
		}
	}
	// Near the ray that winds for ever the ways of four texels are of different turns, and the pixel's may be of another: a body further
	// on than the least of them is ZONE_LEFT's, which asks the ray itself where it meets the floor
	sure = 1e9;
	if (nearest > 1.5 * farthest) {
		near = farthest;
		sure = 1.0 / nearest;
	}
	return vec4(back, 1.0 / max(near, 1e-9));
}
#endif

#ifdef ZONE_ASK
// A workgroup's places in the lists are taken at once: one by one each ray would wait for all the others' on the GPU
shared uvec2 s_many;        // of the first and the second
shared uvec2 s_from;
shared bool s_full;
#if ZONE_OF == 2
shared int s_far[64];       // how far the tile's background is at most, or a body it hides would leave the tile to its texels:
							// a float's bits, for the texels past the picture's edge are never written, and may be no numbers
#endif
// so many rows of groups more for the list
uint zone_rows(uint from, uint many) {
	const uint row = 64u * LIST_ROW;
	return (from + many + row - 1u) / row - (from + row - 1u) / row;
}
void main() {
	uint i = gl_LocalInvocationIndex, bodies = 0u, near = 0u, v = 0u;
	uvec4 a = uvec4(0u);
	bool on = false;
#if ZONE_OF == 0
	float long_ = 1.0, wide_ = 1.0;
	vec2 texel = vec2(0.0);
#endif
	float far = 1e9;
	vec2 wide = vec2(0.0), p;
	float s;
	if (i == 0u) s_many = uvec2(0u);
#if ZONE_OF == 0
	uint listed = 4u * LIST_GROUP + i / 16u;
	on = listed < zt.quarters[3];
	uint of = on ? zt.tiles[ZONE_QUARTERS + listed / 4u][listed % 4u] : 0u, n = of & 0xffffffu;
	if (on) {
		uvec4 tile = zt.tiles[ZONE_REST + n];
		uvec2 lq = uvec2(i & 3u, i >> 2 & 3u) + 4u * uvec2(of >> 24 & 1u, of >> 25);
		uvec3 id = uvec3(8u * uvec2(tile.x & 0xfffu, tile.x >> 12 & 0xfffu) + lq, tile.x >> 24 & 1u);
		v = id.z;
		a.x = id.x | id.y << 12 | id.z << 24;
		bodies = tile.y;
		zone_through(a, v, p, s);
		float rho, k;
		on = fov_texel(vec2(id.xy), v, p, rho, s, k);
		long_ = s;
		wide_ = k;
		texel = (vec2(id.xy) + 0.5 - EYE_OF(fovp.warp0, v).zw) / max(rho, 1e-3);
		far = imageLoad(out_img, ivec3(id)).a;
		if (fovp.frame.x != 0.0 && (i & 1u) == 0u) zm.marks[ZONE_MARKS + 32u * n + 4u * lq.y + lq.x / 2u] = 0u;
	}
#elif ZONE_OF == 1
	uint listed = 64u * LIST_GROUP + i;
	uvec4 of = listed < min(zp.list[3], uint(OUTLINE_PIXELS)) ? zp.at[listed] : uvec4(0u);
	on = of.z != 0u;
	if (on) {
		a.x = of.x;
		a.w = of.y;
		bodies = of.z;
		v = a.x >> 24 & 1u;
		zone_through(a, v, p, s);
	}
#else
	uint listed = PROBE_TILES * LIST_GROUP + i / PROBES, k_ = i % PROBES;
#if ZONE_PROBE == 1
	on = listed < zt.probe[3];
	uvec4 tile = on ? zt.tiles[listed] : uvec4(0u);
#else
	on = listed < zt.blocks[3];
	uvec4 tile = on ? zt.tiles[ZONE_BLOCKS + listed] : uvec4(0u);
#endif
	v = tile.x >> 24 & 1u;
	a.x = 8u * (tile.x & 0xfffu) | 8u * (tile.x >> 12 & 0xfffu) << 12 | v << 24 | uint(ZONE_PROBE != 1) << 25;
	a.w = PROBES * listed + k_;
	bodies = tile.y;
	if (on) {
		// (a place past the picture's edge has a ray too)
		zone_through(a, v, p, s);
		// No texel of a tile is further than 2.5 from one of these, none of a block than 11, whose texels grow besides. And an image may pass between
		// the tile's last texels and the next tile's
		wide = zone_spread(v, vec2(a.x & 0xfffu, a.x >> 12 & 0xfffu) + (8.0 * float(ZONE_PROBE) - 1.0) * probe_at(k_), ZONE_PROBE == 1 ? 3.3 : 12.3, EYE(0, v), zone_ray(v, p));
	}
#if ZONE_PROBE == 1
	int most = 0;
	for (uint j = 0u; j < 8u && on; j++) most = max(most, floatBitsToInt(imageLoad(out_img, ivec3(8u * uvec2(tile.x & 0xfffu, tile.x >> 12 & 0xfffu) + uvec2(j, k_), v)).a));
	s_far[i] = most;
	barrier();
	for (uint j = 0u; j < PROBES; j++) most = max(most, s_far[i - k_ + j]);
	far = 1.01 * intBitsToFloat(min(most, floatBitsToInt(1e9)));
#endif
#endif
	vec4 e = EYE(0, v), places = EYE(6, v);
	vec2 parts = EYE(5, v).zw;
	ZoneAsk ask = ZoneAsk(ZONE_NONE, ZONE_NONE, vec3(1e9), 1e9, 0u, 1e9);
	if (on) {
		vec4 D = zone_ray(v, p);
		ZoneRay r = zone_ray_of(e, parts, places, D);
#if ZONE_OF == 1
		float sure;
		vec4 back = zone_backdrop(p, v, r, sure);
		far = back.a;
#endif
#if ZONE_OF == 0
		mat2 turns = zone_turns(v, p, texel, long_, wide_, e, D, r);
		bool brink;
		ask = zone_ask(int(v), e, parts, places, r, bodies, far, BRINK_FAR * vec2(length(vec2(turns[0].x, turns[1].x)), length(vec2(turns[0].y, turns[1].y))), brink);
		if (brink && fovp.frame.x != 0.0 && long_ > 1.0) {
			LIST_ADD(zl.brinks, 64u, m);
			if (m < uint(fovp.room.z) / 2u) zl.texels[uint(fovp.room.z) + m] = uvec2(a.x, bodies);
		}
#else
		ask = zone_ask(int(v), e, parts, places, r, bodies, far, wide, near);
#endif
#if ZONE_OF == 1
		imageStore(outline_img, ivec2(a.w % uint(OUTLINE_ACROSS), a.w / uint(OUTLINE_ACROSS)), vec4(back.rgb, sure < 1e9 ? -sure : 0.0));
		if (sure < 1e9) a.x |= ZONE_UNSURE;
#endif
	}
	bvec2 send = notEqual(uvec2(ask.first, ask.second), uvec2(ZONE_NONE));
#if ZONE_OF == 0
	if (ask.more != 0u) ask.more = zone_left(int(v), ask.more, far);
	a.w = ask.more;
#elif ZONE_OF == 1
	// (one that may meet a body past the stretches too: not if it meets one before)
	if (!send.x && ask.past < far) zone_pixel_left(a.x, a.w, bodies, far);
	ask.other = ask.past;
	ask.soon.z = min(ask.soon.z, ask.past);
#elif ZONE_OF == 2
	if (on) zone_probes[a.w] = uvec4(0u, 0u, near, 0u);
	send = bvec2(send.x && ask.more == 0u, false);
#endif
	barrier();
	uvec2 mine = uvec2(0u);
	if (send.x) mine.x = atomicAdd(s_many.x, 1u);
	if (send.y) mine.y = atomicAdd(s_many.y, 1u);
	barrier();
	uvec2 room = uvec2(ZONE_ASKS);
	if (i == 0u) {
		s_from = uvec2(s_many.x > 0u ? atomicAdd(za.first[3], s_many.x) : 0u, s_many.y > 0u ? atomicAdd(za.second[3], s_many.y) : 0u);
		if (s_many.x > 0u) atomicAdd(za.first[1], zone_rows(s_from.x, s_many.x));
		if (s_many.y > 0u) atomicAdd(za.second[1], zone_rows(s_from.y, s_many.y));
		s_full = any(greaterThan(s_from + s_many, room));
	}
	barrier();
	mine += s_from;
	uvec4 none = uvec4(0u, 0u, ZONE_NONE, 0u);
	a.x |= (bodies >> 14) << 27 | uint(send.y) << 29;
	uint far_ = packHalf2x16(vec2(far, 0.0));
	if (send.x && mine.x < room.x) za.asks[mine.x] = s_full ? none : uvec4(a.x | (ask.first >> 18) << 26, ask.first & 0x3ffffu | bodies << 18,
			far_ | half_below(ask.other) << 16, ZONE_OF == 2 ? a.w : a.w | half_below(ask.soon.x) >> 3 << 20);
	if (send.y && mine.y < room.y) za.asks[room.x + mine.y] = s_full ? none : uvec4(a.x | (ask.second >> 18) << 26, ask.second & 0x3ffffu | bodies << 18,
			far_ | half_below(ask.soon.z) << 16, a.w | half_below(ask.soon.y) >> 3 << 20);
#if ZONE_OF == 0
	// (what comes by no stretch that is known here: ZONE_MEET has the others for ZONE_LEFT)
	if (ask.more != 0u && !send.x && !s_full) {
		LIST_ADD(zl.list, 64u, m);
		if (m < uint(fovp.room.z)) zl.texels[m] = uvec2(a.x & 0x1ffffffu, ask.more);
	}
	// no room for all of them: ZONE_AGAIN looks along every one of the quarters'
	if (s_full && listed < zt.quarters[3] && i % 16u == 0u) {
		LIST_ADD(za.whole, 4u, m);
		zt.tiles[ZONE_WHOLES + m / 4u][m % 4u] = of;
	}
#endif
}
#elif defined(ZONE_MEET)
void main() {
	uint listed = 64u * LIST_GROUP + gl_LocalInvocationIndex;
#if ZONE_MEET == 1
	if (listed >= min(za.first[3], ZONE_ASKS)) return;
	uvec4 a = za.asks[listed];
#else
	if (listed >= min(za.second[3], ZONE_ASKS)) return;
	uvec4 a = za.asks[ZONE_ASKS + listed];
#endif
	if (a.z == ZONE_NONE) return;
	uint v = a.x >> 24 & 1u, place = ZONE_OF == 2 ? a.w : a.w & 0xfffffu;
	int i = int(a.y >> 14 & 15u);
	vec2 p, by = unpackHalf2x16(a.z);
	float s, way = by.x;
#if ZONE_OF == 0
	ivec3 id = ivec3(a.x & 0xfffu, a.x >> 12 & 0xfffu, v);
	way = abs(imageLoad(out_img, id).a);
#elif ZONE_OF == 1
	ivec2 to = ivec2(place % uint(OUTLINE_ACROSS), place / uint(OUTLINE_ACROSS));
	bool unsure = (a.x & ZONE_UNSURE) != 0u;
	float shown = ZONE_MEET == 2 || unsure ? imageLoad(outline_img, to).a : 0.0;
	if (shown > 0.0) way = shown;
#endif
	NearHit h;
	h.len = way;
	bool met = ZONE_MEET == 1 || unpackHalf2x16(a.w >> 20 << 3).x < way;
	if (met) {
		zone_through(a, v, p, s);
		vec4 e = EYE(0, v);
		ZoneRay r = zone_ray_of(e, EYE(5, v).zw, EYE(6, v), zone_ray(v, p));
		met = near_meet(a.y & 0x3fffu, zone_across(r), i, e.yzw, r.t, (a.x >> 26 & 1u) != 0u, way, h);
	}
#if ZONE_OF == 1
	// (what is behind it may be before that body)
	if (met && unsure && shown < 0.0 && h.len > -shown && zone_pixel_left(a.x, place, a.y >> 18 | (a.x >> 27 & 3u) << 14, by.x)) return;
#endif
	if (met) {
		float edge;
		int face;
		vec3 col = zone_shade(i, h.at, h.dp, h.on, edge, face);
#if ZONE_OF == 2
		// (nearer than any other body may be)
		if (h.len <= by.y) {
			zone_probes[place].xyw = uvec3(packHalf2x16(min(col.rg, vec2(1.0))), packHalf2x16(vec2(min(col.b, 1.0), edge)), floatBitsToUint(h.len));
			atomicOr(zone_probes[place].z, (ZONE_KNOWN | uint(i + 1) | uint(face) << 5 | uint(h.on) << 8) << 16);
		}
#elif ZONE_OF == 1
		imageStore(outline_img, to, vec4(min(col * zone_edges(i, edge, h.len, s, v), vec3(1.0)), h.len));
#else
		zone_put(id, s, i, face, col * zone_edges(i, edge, h.len, s, v), h.len);
#endif
	}
#if ZONE_OF == 0
	uint all_ = 0u;
	// what it may meet past the stretches: not of a body it meets by one, for they are in turn along the way
	if (met) place &= ~(1u << uint(i));
	if (place != 0u && (ZONE_MEET == 2 || (a.x >> 29 & 1u) == 0u)) place = zone_left(int(v), place, h.len);
	else place = 0u;
#endif
	// A third may be nearer yet. A pass of their own for these few would wait for the longest of them: so ZONE_LEFT looks for every body,
	// the one it shows too
#if ZONE_MEET == 2 && ZONE_OF == 0
	if (by.y < h.len) {
		place = a.y >> 18 | (a.x >> 27 & 3u) << 14;
		all_ = 1u << 25;
	}
#elif ZONE_OF == 1
	if ((ZONE_MEET == 2 || (a.x >> 29 & 1u) == 0u) && by.y < h.len) zone_pixel_left(a.x, place, a.y >> 18 | (a.x >> 27 & 3u) << 14, by.x);
#endif
#if ZONE_OF == 0
	if (place == 0u) return;
	LIST_ADD(zl.list, 64u, l);
	if (l < uint(fovp.room.z)) zl.texels[l] = uvec2(a.x & 0x1ffffffu | all_, place);
#endif
}
#else
void main() {
	uint i = gl_LocalInvocationIndex;
	uint listed = 4u * LIST_GROUP + i / 16u;
	if (listed >= za.whole[3]) return;
	uint of = zt.tiles[ZONE_WHOLES + listed / 4u][listed % 4u];
	uvec4 tile = zt.tiles[ZONE_REST + (of & 0xffffffu)];
	uvec2 at_ = 8u * uvec2(tile.x & 0xfffu, tile.x >> 12 & 0xfffu) + uvec2(i & 3u, i >> 2 & 3u) + 4u * uvec2(of >> 24 & 1u, of >> 25);
	uint v = tile.x >> 24 & 1u;
	ivec3 id = ivec3(at_, v);
	vec2 p;
	float rho, s, k;
	if (!fov_texel(vec2(at_), v, p, rho, s, k)) return;
	vec4 e = EYE(0, v);
	ZoneSeen seen = zone_seen(int(v), e, zone_ray_of(e, EYE(5, v).zw, EYE(6, v), zone_ray(v, p)), tile.y, abs(imageLoad(out_img, id).a));
	if (seen.body >= 0) {
		float edge;
		int face;
		vec3 col = zone_shade(seen.body, seen.h.at, seen.h.dp, seen.h.on, edge, face) * zone_edges(seen.body, edge, seen.h.len, s, v);
		zone_put(id, s, seen.body, face, col, seen.h.len);
	}
	if (seen.left == 0u) return;
	LIST_ADD(zl.list, 64u, m);
	if (m < uint(fovp.room.z)) zl.texels[m] = uvec2(at_.x | at_.y << 12 | v << 24, seen.left);
}
#endif
#endif
