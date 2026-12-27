class_name VertexWatch
extends CompositorEffect
## Does the light come from where the zone's bodies are drawn? Every vertex the zone's meshes are about to
## draw, each frame, both eyes, on this GPU: taken from all that ZoneSections has just made (the lists and
## their draw commands, the nodes, the ways, the ribbons, the eyes) as the vertex shader takes it
## (body.gdshaderinc, ZONE), then judged without any of that.
##
## A vertex thrown aside draws a huge sharp shape across the view for a frame. That was issue #77: a
## section's steps that did not settle, where the eye's line to the throat's centre passes by a cube's corner
## or edge. The shape has the body's own colour, so PixelWatch can't tell it from a body, and how often it
## happens differs from GPU to GPU. A good node with a bad way to it draws the same shape, so what is judged
## is the place in the view, not only the node:
##   its point lies on the surface of the body the game gave (Bodies), also by the axes it is shaded with, and
##   the light that leaves that point for the eye comes in along the vertex's direction: of the rays launched
##   ANGLE to either side of it one passes the point on one side and one on the other (their turns by the
##   closed forms and the sweep table, geo_between: no search, nothing of ZoneSections'). So the
##   vertex is within ANGLE of its true place;
##   its distance, by which bodies hide one another, is that way's length.
## Not judged: which vertices a triangle joins, the bodies in the flat universes, the tail of the images
## (zone_tail.gdshader), the beams and the field lines.

# Off the body's surface at most, of its radius or half size. Nearly every node is within 0.001. Where a column's
# half-surface runs along a cube's face, just beside it, zc_between puts the node as near as the half-surface
# comes: up to 0.054 seen, over 0.005 in 7 pictures of 68 thousand in the headset. A bump of some pixels, no shape
const SURFACE := 0.1
const ANGLE := 5e-4             # rad: under half a pixel at the middle of the headset's picture (ref/test_gpu.py, DIRECTION)
const PLACE := 0.002            # or as far aside at the body, of its radius or half size: beside a near one the angle is nothing
const LENGTH := 0.01            # of the length
const TABLES := """
#version 450
layout(set = 0, binding = 8, std430) buffer Out { uint id, want, seen, nan, off, doubt, worst, slots[2], held; float first[16]; } o;
// The lists' instances (the draw commands' second number: the general program's lists, the cylinder's),
// LISTS_N first instances of each list among all, and the dispatch
layout(set = 0, binding = 9, std430) buffer Args { uint count[2 * LISTS_N]; uint first[2 * LISTS_N + 1]; uint x, y, z; } a;
// a list's mesh: columns, rows, both in the nodes' steps, and its first row in a slot (Renderer.ZONE_LODS)
const int COLUMNS[] = int[](%s), ROWS[] = int[](%s), COLUMN[] = int[](%s), ROW[] = int[](%s), ROW0[] = int[](%s);
"""
const COUNT := """
layout(local_size_x = 1) in;
void main() {
	uint n = 0u, vertices = 0u;
	for (int k = 0; k < 2 * LISTS_N; k++) {
		a.first[k] = n;
		n += a.count[k];
		vertices += a.count[k] * uint((COLUMNS[k % LISTS_N] + 1) * (ROWS[k % LISTS_N] + 1));
	}
	a.first[2 * LISTS_N] = n;
	a.x = n;
	a.y = 1u;
	a.z = 2u;
	o.want = 2u * vertices;
}
"""
# A workgroup an instance and eye, its lanes the vertices.
const CHECK := """
layout(local_size_x = 64) in;
layout(set = 0, binding = 0) uniform sampler2D g_tab;
// ZoneSections' Params and Bodies (zone_sections.gdshaderinc), as far as this reads them
layout(set = 0, binding = 1, std140) uniform Params {
	vec4 prof, prof2, tabx, head_nl, head_p, head_fr[3], floor_;
	mat4 inv_view;
	vec4 eye_off[2];
} zp;
layout(set = 0, binding = 2, std140) uniform Bodies { vec4 body[4 * BODY_SLOTS]; } zb;
// the vertex shader's, by its names (body.gdshaderinc)
layout(set = 0, binding = 3) uniform sampler2D zone_list;
layout(set = 0, binding = 4) uniform sampler2DArray zone_nodes;
layout(set = 0, binding = 5) uniform sampler2DArray zone_cull;
layout(set = 0, binding = 6) uniform sampler2DArray zone_paths;
layout(set = 0, binding = 7) uniform sampler2DArray zone_ribbons;
layout(push_constant, std430) uniform Push { int slot_rows; float angle, place, length_, surface, pad0, pad1, pad2; } p;
#define g_prof zp.prof
#define g_prof2 zp.prof2
#define g_tabx zp.tabx
#define head_l zp.head_nl.w
#define head_n zp.head_nl.xyz
#define head_f zp.head_fr
#define head_pos zp.head_p.xyz
#define g_lift zp.floor_.x
%s
%s

// ---------------------------------------------------------------- the judge's own: the eye and the point
float side, le, dre, re;            // the eye's side, |l|, r - rho0, r
float lp, alp, drp, rp;             // the point's l as the eye's side counts it, |l|, r - rho0, r
float a_min, A1;                    // the launch off the radial inward that grazes the throat, and the point's sphere
bool outward, across;               // the point is farther out than the eye; every ray to it passes it once (geo_see_to's cross_)
bool doubt;                         // a ray's numbers came out none
vec4 j_turn, j_len;                 // what it went by, for the log: the rays' turns about target, their lengths about len

void judge_point(float l) {
	lp = side * l;
	alp = abs(lp);
	drp = geo_dr(alp);
	rp = g_prof.x + drp;
	outward = lp >= le;
	float dr0 = 2.0 * g_prof.y * g_prof2.y, rmin = g_prof2.z;
	across = lp <= 0.0 || drp <= dr0;
	a_min = geo_atan2(rmin, sqrt(max((dre - dr0) * (re + rmin), 0.0)));
	A1 = across ? a_min : geo_atan2(rp, sqrt(max((dre - drp) * (re + rp), 0.0)));
}

// The rays from the eye to the point's |l|, by their turn round the centre on the way, which grows with q:
// q is the angle off the radial toward that sphere; inward, those that pass it on their way in, then from q = A1 on
// those that turn at the throat and come back to it, launched 2 A1 - q off the radial. The turn, the
// length and the impact at q; false where no ray gets there, the turn being past any bound.
bool judge_ray(float q, out vec3 way) {
	way = vec3(0.0);
	q = max(q, 0.0);
	float ang = q;
	bool turned = false;
	if (outward) {
		if (q >= (dre > 2.0 * g_prof.y * g_prof2.y ? GEO_PI - a_min : 0.5 * GEO_PI)) return false;
		turned = q > 0.5 * GEO_PI;
	} else if (q >= A1) {
		ang = 2.0 * A1 - q;
		if (across || ang <= a_min) return false;
		turned = true;
	}
	vec2 sc = geo_sincos(ang);
	float b = re * sc.x;
	float gap_e = re * sc.y * sc.y / (1.0 + sc.x);      // re - b
	float bmr = dre - gap_e;                            // b - rho0
	float sigma = geo_sigma(bmr);
	if (turned && sigma < g_prof2.y || !turned && !outward && across && sigma >= g_prof2.y) return false;
	float gap_p = max(abs(drp) < abs(dre) ? drp - bmr : (drp - dre) + gap_e, 0.0);
	vec2 s;
	if (turned || !outward && lp < 0.0) {
		float o_ = geo_origin(b, sigma);
		s = geo_between(b, sigma, o_, 0.0, le, gap_e, true) + geo_between(b, sigma, o_, 0.0, alp, gap_p, true);
	} else if (outward) {
		s = geo_between(b, sigma, le, gap_e, alp, gap_p, false);
	} else {
		s = geo_between(b, sigma, alp, gap_p, le, gap_e, false);
	}
	if (!geo_finite(s.x + s.y)) doubt = true;
	way = vec3(s, b);
	return true;
}

// Whether the rays within the tolerance of q pass the point, turned by target, on either side, and the way's
// length is len. By Clairaut a ray's length to a sphere grows by b for each radian its turn does.
bool judge_between(float q, float target, float slack, float len) {
	vec3 lo, hi;
	bool bounded = true, under = false, over_ = false;
	// one of them that grazes the zone's edge by float32's last digit has a turn off by a thousandth: then one nearer
	for (int i = 0; i < 3 && !under; i++) under = judge_ray(q - p.angle / float(1 << i), lo) && lo.x - slack <= target;
	for (int i = 0; i < 3 && !over_; i++) {
		bounded = judge_ray(q + p.angle / float(1 << i), hi);
		over_ = !bounded || hi.x + slack >= target;
	}
	j_turn = vec4(lo.x, target, bounded ? hi.x : -1.0, q);
	j_len = vec4(lo.y, len, hi.y, slack);
	if (!under || !over_) return false;
	float more = max(target - lo.x, 0.0), over = p.length_ * len + slack * rp;
	float b1 = bounded ? hi.z : g_prof2.z;
	float top = outward && abs(q - 0.5 * GEO_PI) < p.angle ? re : max(lo.z, b1);
	return len >= lo.y + more * min(lo.z, b1) - over && len <= lo.y + more * top + over;
}

// D: the vertex's direction at the eye en, a unit tangent vector; P its point, image j of it, len away.
// How far off the surface a point q off the centre is, of the size: a cube's by its axes, the largest slab.
float off_surface(vec4 q, float size, bool cube, vec4 E1, vec4 E2, vec4 E3) {
	vec3 box = abs(vec3(dot(q, E1), dot(q, E2), dot(q, E3)));
	return abs((cube ? max(box.x, max(box.y, box.z)) : length(q)) / size - 1.0);
}

bool judge(vec4 D, vec3 en, vec4 P, vec3 t, int j, float len, float size) {
	vec3 n;
	judge_point(geo_l_of(P, n));
	float c = dot(en, n);
	vec3 off = n - c * en;
	off -= dot(off, en) * en;                           // beside the axis the first difference keeps few digits
	float sd = length(off);
	vec3 u = sd > 1e-6 ? off / sd : t;                  // on the axis every azimuth is the point's
	float alpha = geo_atan2(sd, c);
	float target = alpha + 2.0 * GEO_PI * float(j / 2);
	if ((j & 1) == 1) {
		u = -u;
		target = 2.0 * GEO_PI * float(j / 2 + 1) - alpha;
	}
	vec3 round_ = D.yzw - dot(D.yzw, en) * en;
	float aside = abs(dot(round_, cross(en, u))), along = dot(round_, u);
	float place = p.place * size;
	// out of the plane through the centre: as an angle, or as far as it takes the ray aside where the point is
	j_turn = vec4(aside, along, side * D.x, sd);
	j_len = vec4(rp, len, size, -9.0);
	if (aside > p.angle && aside * rp * sd > place * length(round_)) return false;
	// within that it goes round the centre with all of its part across the radial, whichever way u points
	along = (along < 0.0 ? -1.0 : 1.0) * length(round_);
	float slack = place / rp;
	if (le <= g_prof.z && alp <= g_prof.z) {
		// on the cylinder unrolled the ray is straight
		vec2 to = vec2(lp - le, g_prof.x * target);
		float d = length(to), forth = side * D.x;
		return forth * to.x + along * to.y >= 0.0 && abs(forth * to.y - along * to.x) <= p.angle * d + place
				&& abs(len - d) <= p.length_ * d + place;
	}
	float q = geo_atan2(along, outward ? side * D.x : -side * D.x);
	return judge_between(q, target, slack, len) || !outward && !across && judge_between(2.0 * A1 - q, target, slack, len);
}

// ---------------------------------------------------------------- the vertices
void main() {
	uint i = gl_WorkGroupID.x;
	int z = int(gl_WorkGroupID.z), list = 0;
	while (list < 2 * LISTS_N - 1 && i >= a.first[list + 1]) list++;
	bool cylinder = list >= LISTS_N;                    // ZONE_CYLINDER
	i -= a.first[list];
	list %%= LISTS_N;
	int vertices = (COLUMNS[list] + 1) * (ROWS[list] + 1);
	bool cube = list >= CUBES_FROM;
	int eye_row = textureSize(zone_cull, 0).y - 1, body_row = textureSize(zone_list, 0).y - 1;
	// the eye as the judge has it, and as the vertex shader does
	float el, vel;
	vec3 en, ven;
	vec4 ex, ey, ez, vx, vy, vz;
	geo_eye(zp.inv_view, zp.eye_off[z].xyz, el, en, ex, ey, ez);
	vel = el; ven = en; vx = ex; vy = ey; vz = ez;
	if (cylinder) {
		vec4 e = texelFetch(zone_cull, ivec3(0, eye_row, z), 0);
		vel = e.x;
		ven = e.yzw;
		vx = texelFetch(zone_cull, ivec3(1, eye_row, z), 0);
		vy = texelFetch(zone_cull, ivec3(2, eye_row, z), 0);
		vz = texelFetch(zone_cull, ivec3(3, eye_row, z), 0);
	}
	side = el < 0.0 ? -1.0 : 1.0;
	le = abs(el);
	dre = geo_dr(le);
	re = g_prof.x + dre;
	vec4 li = texelFetch(zone_list, ivec2(int(i), list), 0);
	int slot = int(li.x + 0.5), image = int(li.y + 0.5);
	bool known = slot >= 0 && slot < BODY_SLOTS && image >= 0 && image < ZONE_IMAGES && geo_finite(li.x + li.y + li.z);
	if (!known) slot = image = 0;
	vec4 C = texelFetch(zone_list, ivec2(4 * slot, body_row), 0);
	vec4 cull = texelFetch(zone_cull, ivec3(image, slot, z), 0);
	bool drawn = cull.w > 0.5 && all(equal(cull.xyz, C.xyz));
	// one eye's image may be left out for its size, but not for its body being another's
	bool lost = cull.w > 0.5 && !drawn;
	vec4 centre = zb.body[4 * slot], b1 = zb.body[4 * slot + 1], b2 = zb.body[4 * slot + 2];
	float size = zb.body[4 * slot + 3].x;
	vec4 b3 = cube ? -geo_cross4(b1, b2, geo_normal(centre)) : vec4(0.0);
	// and as the vertex shader has it
	vec4 e1 = texelFetch(zone_list, ivec2(4 * slot + 1, body_row), 0), e2 = texelFetch(zone_list, ivec2(4 * slot + 2, body_row), 0);
	vec4 e3 = texelFetch(zone_cull, ivec3(4 + slot, eye_row, z), 0);
	float vsize = texelFetch(zone_list, ivec2(4 * slot + 3, body_row), 0).x;
	uint seen = 0u, nan = 0u, off = 0u, doubts = 0u;
	float worst = 0.0;
	for (int v = int(gl_LocalInvocationIndex); v < vertices; v += 64) {
		seen++;
		if (!known || lost) { off++; continue; }
		if (!drawn) continue;
		ivec2 node = ivec2(v / (ROWS[list] + 1) * COLUMN[list], v %% (ROWS[list] + 1) * ROW[list]);
		node.x += int(li.z);
		if (list == RIBBON) {
			vec4 rr = texelFetch(zone_ribbons, ivec3(node.x, image + ZONE_IMAGES * slot, z), 0);
			int k = v %% (ROWS[list] + 1);
			node.y = int((k == 2 ? rr.y : (k == 1 ? rr.z : rr.x)) + 0.5);
		}
		int row = slot * p.slot_rows + ROW0[list] + node.y;
		vec4 na = texelFetch(zone_nodes, ivec3(2 * node.x, row, z), 0);
		vec4 nb = texelFetch(zone_nodes, ivec3(2 * node.x + 1, row, z), 0);
		vec3 t = vec3(na.zw, nb.x);
		float alpha = clamp(na.y, 0.0, GEO_PI);
		vec2 sca = geo_sincos(alpha);
		vec3 pn = sca.y * ven + sca.x * t;
		vec4 P = zone_point(na.x, alpha, ven, t);
		float len, fell;
		vec4 arrive;
		vec4 dir;
		if (cylinder) {
			bool far = (image & 1) == 1;
			float turn = far ? 2.0 * GEO_PI * float(image / 2 + 1) - alpha : alpha + 2.0 * GEO_PI * float(image / 2);
			float vs = vel < 0.0 ? -1.0 : 1.0;
			dir = geo_see_unrolled(vs, abs(vel), vs * na.x, g_prof.x, ven, far ? -t : t, turn, geo_sincos(turn), len, arrive);
		} else {
			dir = zone_path_see(zone_paths, slot * ZONE_PL, z, vel, ven, na.x, pn, t, alpha, image, len, arrive, fell);
		}
		vec3 pv = len * vec3(dot(dir, vx), dot(dir, vy), dot(dir, vz));   // from the eye
		float far_ = length(pv);
		float d = max(off_surface(P - centre, size, cube, b1, b2, b3), off_surface(P - C, vsize, cube, e1, e2, e3));
		if (nb.y > 0.5 || !geo_finite(pv.x + pv.y + pv.z + far_ + d + nb.w)) { nan++; continue; }
		worst = max(worst, d);
		pv /= max(far_, GEO_TINY20);
		doubt = false;
		// a knot's side pulls its vertex aside by as many ZONE_KNOT_PX: more than one is no side
		bool good = d <= p.surface && abs(nb.w) <= 1.0
				&& judge(pv.x * ex + pv.y * ey + pv.z * ez, en, P, t, image, far_, size);
		if (doubt) doubts++;
		else if (!good) off++;
		if (!good && atomicCompSwap(o.held, 0u, 1u) == 0u) {
			vec4 w[4] = vec4[](vec4(float(list + (cylinder ? LISTS_N : 0)), float(slot), float(image), float(z)),
					vec4(vec2(node), el, na.x), j_turn, j_len);
			for (int k = 0; k < 16; k++) o.first[k] = w[k / 4][k %% 4];
		}
	}
	atomicAdd(o.seen, seen);
	atomicAdd(o.nan, nan);
	atomicAdd(o.off, off);
	atomicAdd(o.doubt, doubts);
	atomicMax(o.worst, floatBitsToUint(worst));
	if (drawn && gl_LocalInvocationIndex == 0u) atomicOr(o.slots[z], 1u << slot);
}
"""
enum { ID, WANT, SEEN, NAN_, OFF, DOUBT, WORST, SLOTS, FIRST = SLOTS + 3, OUT = FIRST + 16 }


## What a frame's check found.
class Seen:
	var id: int
	var whole := false              # every vertex drawn was checked
	var vertices := 0
	var bodies := 0                 # with a vertex drawn, by eye
	var no_number := 0              # vertices whose place is not a number: their triangles are missing
	var off := 0                    # vertices off their body, or off where the light from it comes in
	var doubt := 0                  # vertices the judge's own numbers failed for
	var farthest := 0.0             # a node from its body's surface, of the body's radius or half size
	var first := PackedFloat32Array()   # one not good: list (8 on: the cylinder's program), slot, image, eye; node x, y, the
	                                # eye's l, the node's; the turns: a ray beside it, the point's, a ray on the other side (-1: none gets
	                                # there), its angle; the lengths likewise, and the slack in turn

	func bad() -> bool:
		return no_number + off > 0


var id := 0                     # the frame's, by whoever drives the scene
var angle := ANGLE
var report: Callable            # (Seen), on the main thread, each frame

var _camera: Camera3D
var _sections: ZoneSections
var _rd: RenderingDevice
var _shaders := {}
var _pipes := {}
var _nearest: RID
var _linear: RID
var _out: RID
var _args: RID


## Each frame from now on, right after ZoneSections (and what spoils its textures: ZoneSpoil).
func watch(camera: Camera3D, sections: ZoneSections) -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE
	_camera = camera
	_sections = sections
	var effects := camera.compositor.compositor_effects
	effects.insert(effects.find(sections) + 1, self)
	camera.compositor.compositor_effects = effects


func stop() -> void:
	if _camera == null:
		return
	_camera.compositor.compositor_effects = _camera.compositor.compositor_effects.filter(
			func(e: CompositorEffect) -> bool: return e != self)
	_camera = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd:
		for r: RID in _shaders.values() + [_nearest, _linear, _out, _args]:
			if r.is_valid():
				_rd.free_rid(r)


func _build() -> bool:
	_rd = RenderingServer.get_rendering_device()
	var text := func(name: String) -> String: return (load("res://shaders/%s.gdshaderinc" % name) as ShaderInclude).code
	var lods := Renderer.ZONE_LODS
	var ints := func(f: Callable) -> String: return ", ".join(lods.map(func(l: Array) -> String: return str(int(f.call(l)))))
	var kinds := lods.map(func(l: Array) -> int: return l[0])
	var fine := func(l: Array) -> bool: return l[2] == Renderer.ZONE_ROUND
	var tables := TABLES % [
			ints.call(func(l: Array) -> int: return l[1] / ZoneSections.pieces(lods.find(l))),
			ints.call(func(l: Array) -> int: return l[2]),
			ints.call(func(l: Array) -> int: return Renderer.ZONE_AZIMUTHS[l[0]] / l[1]),
			ints.call(func(l: Array) -> int: return 1 if fine.call(l) else Renderer.ZONE_ROUND_COARSE / l[2]),
			ints.call(func(l: Array) -> int: return 0 if fine.call(l) else Renderer.ZONE_ROUND + 1)]
	var defs := "#version 450\n#define LISTS_N %d\n#define CUBES_FROM %d\n#define RIBBON %d\n" % [
			lods.size(), kinds.find(1), Renderer.ZONE_RIBBON]
	for kind in ["count", "check"]:
		var src := RDShaderSource.new()
		src.source_compute = tables.replace("#version 450\n", defs + text.call("layout")) + "\n" \
				+ (COUNT if kind == "count" else CHECK % [text.call("geo"), text.call("zone")])
		var spirv := _rd.shader_compile_spirv_from_source(src)
		if spirv.compile_error_compute != "":
			push_error("vertex watch (%s): %s" % [kind, spirv.compile_error_compute])
			enabled = false
			return false
		_shaders[kind] = _rd.shader_create_from_spirv(spirv)
		_pipes[kind] = _rd.compute_pipeline_create(_shaders[kind])
	_nearest = _rd.sampler_create(RDSamplerState.new())
	var s := RDSamplerState.new()
	s.min_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.mag_filter = RenderingDevice.SAMPLER_FILTER_LINEAR
	s.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	s.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_linear = _rd.sampler_create(s)
	_out = _rd.storage_buffer_create(4 * OUT)
	var args := PackedByteArray()
	args.resize(4 * (4 * lods.size() + 4))
	_args = _rd.storage_buffer_create(args.size(), args, RenderingDevice.STORAGE_BUFFER_USAGE_DISPATCH_INDIRECT)
	return true


func _render_callback(_type: int, _data: RenderData) -> void:
	var seen := Seen.new()
	seen.id = id
	var counts := _sections._counts
	if counts == Vector2i.ZERO:
		seen.whole = true
		report.call_deferred(seen)
		return
	var cmds := _sections._cmds
	if _shaders.is_empty() and not _build() or cmds.is_empty():
		report.call_deferred(seen)
		return
	var out := PackedInt32Array([id])
	out.resize(OUT)
	_rd.buffer_update(_out, 0, 4 * OUT, out.to_byte_array())
	for k in cmds.size():
		_rd.buffer_copy(cmds[k], _args, 4, 4 * k, 4)
	var push := PackedInt32Array([int(_sections._grid.w)]).to_byte_array()
	push.append_array(PackedFloat32Array([angle, PLACE, LENGTH, SURFACE, 0.0, 0.0, 0.0]).to_byte_array())
	_pass("count", PackedByteArray(), [_out, _args])
	_pass("check", push, [_out, _args])
	_rd.buffer_get_data_async(_out, _read)


func _pass(kind: String, push: PackedByteArray, buffers: Array[RID]) -> void:
	var us: Array[RDUniform] = []
	var add := func(binding: int, type: RenderingDevice.UniformType, ids: Array) -> void:
		var u := RDUniform.new()
		u.binding = binding
		u.uniform_type = type
		for x: RID in ids:
			u.add_id(x)
		us.append(u)
	if kind == "check":
		var s := _sections
		add.call(0, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_linear, s._tab])
		add.call(1, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, [s._ubo])
		add.call(2, RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, [s._bodies])
		var textures: Array[RID] = [s._list, s._tex, s._cull, s._path, s._ribbon]
		for k in textures.size():
			add.call(3 + k, RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, [_nearest, textures[k]])
	for k in buffers.size():
		add.call(8 + k, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, [buffers[k]])
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipes[kind])
	_rd.compute_list_bind_uniform_set(cl, UniformSetCacheRD.get_cache(_shaders[kind], 0, us), 0)
	if kind == "count":
		_rd.compute_list_dispatch(cl, 1, 1, 1)
	else:
		_rd.compute_list_set_push_constant(cl, push, push.size())
		_rd.compute_list_dispatch_indirect(cl, _args, 4 * (4 * Renderer.ZONE_LODS.size() + 1))
	_rd.compute_list_end()


func _read(bytes: PackedByteArray) -> void:
	var n := bytes.to_int32_array()
	var seen := Seen.new()
	seen.id = n[ID]
	seen.whole = n[SEEN] == n[WANT]
	seen.vertices = n[SEEN]
	seen.no_number = n[NAN_]
	seen.off = n[OFF]
	seen.doubt = n[DOUBT]
	seen.farthest = bytes.decode_float(4 * WORST)
	seen.first = bytes.slice(4 * FIRST).to_float32_array()
	for e in 2:
		for k in Renderer.BODY_SLOTS:
			seen.bodies += (n[SLOTS + e] >> k) & 1
	report.call_deferred(seen)
