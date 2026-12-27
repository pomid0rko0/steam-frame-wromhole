extends SceneTree
## The ways by which each eye sees the bodies in the curved zone, as the app has just worked them out on this GPU
## (ZoneSections' PATHS: the tables that place every vertex of theirs in the picture). A node of a body's table is a point
## near the body and the direction and length of the light that comes from it. Launched so from the eye the headset has,
## a geodesic of the CPU's (WormholeSpace.geodesic: steps in float64, held to the full equations by
## geodesic_test.gd, nothing of the shaders' sweep table) has to end at that point, within DIRECTION and
## LENGTH. The shaders' own search for a way is checked by ref/test_gpu.py: here it is what
## the app binds to it, the sweep table and how it is read, the eyes, the bodies.
##   godot --path . --resolution 160x90 -s res://tests/zone_ways_test.gd

const U := preload("res://tests/util.gd")
const Curved := preload("res://tests/curved_check.gd")
const LIMIT := 240000           # ms
# the limits of ref/test_gpu.py (PATH_DIRECTION, LENGTH_REL): a tenth of the headset's pixel, and the length, by which
# bodies hide one another, a millimetre and a share of it
const DIRECTION := 1e-4         # rad
const LENGTH := 1e-2
# heads: flights from 9 m out, level with the throat's centre (Curved.PLACES), and the l they get to: before the
# zone, at its edge, in the fillet, in the throat, in B's fillet
const HEADS := [[-2.6, 7.97], [-4.6, 5.97], [-5.6, 4.94], [-9.0, 1.62], [-16.5, -4.78]]
# bodies: l of their centres over the zone and past its edges, radius or half size, and which are cubes
const BODIES := [[-5.7, 0.25], [-5.4, 0.3], [-4.6, 0.1], [-2.5, 0.25], [0.2, 0.4], [3.1, 0.12], [4.4, 0.3], [5.3, 0.1], [5.8, 0.35]]
const EVERY := 7                # of the nodes one in so many: prime to a table's rows and columns
const DOWNLOAD := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, rgba32f) uniform readonly image2DArray img;
layout(set = 0, binding = 1, std430) writeonly buffer Out { vec4 v[]; } o;
void main() {
	ivec3 n = imageSize(img);
	int i = int(gl_GlobalInvocationID.x);
	if (i < n.x * n.y * n.z) o.v[i] = imageLoad(img, ivec3(i % n.x, i / n.x % n.y, i / (n.x * n.y)));
}
"""

var main: Main
var hmd
var frames := 0
var head := -1
var wait := 8
var _order := []                # BODIES by the renderer's slots: the balls, then the cubes


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	wait -= 1
	if wait == 0:
		if head < 0:
			put_bodies(main)
			U.check("all bodies in the zone", main.renderer.zone_count.x + main.renderer.zone_count.y == BODIES.size(), str(main.renderer.zone_count))
			_order = range(0, BODIES.size(), 2).map(func(k: int) -> Array: return BODIES[k])
			_order += range(1, BODIES.size(), 2).map(func(k: int) -> Array: return BODIES[k])
		else:
			_judge()
		head += 1
		if head == HEADS.size():
			U.finish(self, hmd)
			return true
		put_head(main, head)
		wait = 4
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false


## The head at HEADS' k (zone_black_test.gd takes these heads and bodies too).
static func put_head(main: Main, k: int) -> void:
	main.hold = false
	main.place(Vector3(9.0, 0.0, 0.0), Vector3(-1.0, 0.0, 0.0))
	var v: Viewer = main.viewer
	var fwd := main._head_forward_xz()
	for d: Vector3 in [Vector3(0.0, 3.4, 0.0), Vector3(0.0, 0.0, HEADS[k][0])]:
		v.take_off()
		v.move(WormholeSpace.combine(v.frame, Vector3(-d.x * fwd.y - d.z * fwd.x, d.y, d.x * fwd.x - d.z * fwd.y)))
	main.hold = true


static func put_bodies(main: Main) -> void:
	var balls := PackedVector4Array()
	var cubes := PackedVector4Array()
	var axes := PackedVector4Array()
	var looks: Array[PackedVector4Array] = [PackedVector4Array(), PackedVector4Array()]
	for k in BODIES.size():
		var l: float = BODIES[k][0]
		var n := Vector3(cos(2.4 * k), sin(2.4 * k), 0.3 * cos(5.0 * k)).normalized()
		looks[k % 2].append(Vector4(0.0, 0.5, 0.6, BODIES[k][1]))
		if k % 2 == 0:
			balls.append(main.space.embed(l, n))
			continue
		cubes.append(main.space.embed(l, n))
		var e := Curved._normal_to(n)
		for t: Vector3 in [e, n.cross(e)]:
			axes.append(main.space.embed_vector(l, n, Vector4(0.0, t.x, t.y, t.z)).normalized())
	main.renderer.set_objects(balls, looks[0], cubes, axes, looks[1])


func _judge() -> void:
	var sp := main.space
	var hp: Array = main._head_pose
	U.check("the head at its place", absf(hp[0] - HEADS[head][1]) < 0.05, "l %.3f" % hp[0])
	var s := main.renderer.zone_sections
	var ways := _download(s._path)
	var images := _download(s._cull)
	var nl := ZoneSections.PATH_N.x
	var nq := ZoneSections.PATH_N.y
	for e in 2:
		var eye := Curved._walk(sp, hp, hmd.head.basis * (hmd.eyes[e] as Transform3D).origin)
		var el: float = eye[0]
		var en: Vector3 = eye[1]
		var side := signf(el)
		var t := Curved._normal_to(en)
		var worst_dir := 0.0
		var worst_len := 0.0
		var nodes := 0
		var bodies := 0
		var where := ""
		for slot in BODIES.size():
			# on the cylinder light goes straight, and with the eye there too no table is made
			if absf(el) < sp.Lc and absf(_order[slot][0]) + sqrt(3.0) * _order[slot][1] < sp.Lc:
				continue
			var last := -1
			for j in Renderer.ZONE_IMAGES:
				if images.call(Vector3i(j, slot, e)).w > 0.5:
					last = j
			if last < 0:
				continue
			var f: Vector4 = ways.call(Vector3i(nq, slot * nl, e))      # zone_path_frame
			bodies += 1
			# the turns the drawn images take (PATHS): the columns past them are an older frame's
			var columns := mini(nq, int(asinh(PI * (last + 1)) / f.z + 3.0) + 1)
			for at in range(slot % EVERY, nl * nq, EVERY):
				var i := at / nq
				var k := at % nq
				if k >= columns or k <= 1:      # one: straight along the radius, checked by its neighbours
					continue
				# zone_path_at
				var u := i - f.w
				var l := f.x + (i - 1) * f.y if f.w < 0.0 else f.x + signf(u) * u * u * f.y * f.y
				var turn := sinh((k - 1) * f.z)
				var way: Vector4 = ways.call(Vector3i(k, slot * nl + i, e))
				nodes += 1
				var off := _miss(sp, el, en, side, t, Vector2(way.x, way.y), sp.embed(l, cos(turn) * en + sin(turn) * t))
				if not (off.x <= worst_dir):
					where = "body %d, node (%d, %d), l %.3f, turned %.3f" % [slot, i, k, l, turn]
				worst_dir = U.worst(worst_dir, off.x)
				worst_len = U.worst(worst_len, off.y)
		U.check("head at l %.1f, %s eye: the light comes from where the table says" % [hp[0], ["left", "right"][e]],
				nodes > 0 and worst_dir <= DIRECTION and worst_len <= 1.0,
				"%d bodies, %d nodes: the direction off by %s rad at most (%s), the length by %.3f of its limit" % [bodies, nodes,
				String.num_scientific(worst_dir), where, worst_len])


## How far the way `way` (its length times the cosine and the sine of its angle from the radius outward, toward t) is from
## the one to the point P: as an angle at the eye, and in length, of its limit.
func _miss(sp: WormholeSpace, el: float, en: Vector3, side: float, t: Vector3, way: Vector2, P: Vector4) -> Vector2:
	var len := way.length()
	if not (is_finite(len) and len > 0.0):
		return Vector2(NAN, NAN)
	var step := 1e-3
	var ends := []
	for a in [way.angle(), way.angle() + step]:
		var end := sp.geodesic(el, en, Vector4(side * cos(a), sin(a) * t.x, sin(a) * t.y, sin(a) * t.z), len, [])
		ends.append(sp.embed(end[0], end[1]))
	# an angle more at the eye moves the end straight across the way
	var across: Vector4 = ends[1] - ends[0]
	var off: Vector4 = P - ends[0]
	var angle := off.dot(across) / across.dot(across)
	return Vector2(absf(angle) * step, (off - angle * across).length() / (1e-3 + LENGTH * len))


## A texture of ZoneSections': its texels by (x, y, layer).
func _download(tex: RID) -> Callable:
	var rd := RenderingServer.get_rendering_device()
	var f := rd.texture_get_format(tex)
	var src := RDShaderSource.new()
	src.source_compute = DOWNLOAD
	var shader := rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
	var pipe := rd.compute_pipeline_create(shader)
	var texels := f.width * f.height * f.array_layers
	var buffer := rd.storage_buffer_create(16 * texels)
	var us: Array[RDUniform] = []
	for k in 2:
		var u := RDUniform.new()
		u.binding = k
		u.uniform_type = [RenderingDevice.UNIFORM_TYPE_IMAGE, RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER][k]
		u.add_id([tex, buffer][k])
		us.append(u)
	var uniforms := rd.uniform_set_create(us, shader, 0)
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipe)
	rd.compute_list_bind_uniform_set(cl, uniforms, 0)
	rd.compute_list_dispatch(cl, ceili(texels / 64.0), 1, 1)
	rd.compute_list_end()
	var out := rd.buffer_get_data(buffer).to_vector4_array()
	for r: RID in [uniforms, buffer, pipe, shader]:
		rd.free_rid(r)
	return func(at: Vector3i) -> Vector4: return out[at.x + f.width * (at.y + f.height * at.z)]
