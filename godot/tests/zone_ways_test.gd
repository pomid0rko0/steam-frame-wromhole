extends SceneTree
## What each eye sees of the bodies in the curved zone, as the app has just drawn it on this GPU: where in the foveation's
## texture a texel shows one (foveation.gd), it has the light's way to it. Launched from the eye the headset has, a geodesic of the
## CPU's (WormholeSpace.geodesic: steps in float64, held to the full equations by geodesic_test.gd, nothing of the
## shaders' sweep table) has to come to the surface of a body there. The shaders' search itself is checked by
## ref/test_bodies.py: here it is what the app binds to it, the sweep table and how it is read, the eyes, the bodies.
##   godot --path . --resolution 160x90 -s res://tests/zone_ways_test.gd

const U := preload("res://tests/util.gd")
const Curved := preload("res://tests/curved_check.gd")
const LIMIT := 240000           # ms
const SIZE := 256               # an eye's pixels across
# how far off the surface that may be: the texture's half floats are off by 0.05 % of the way, and the search by a tenth of the
# headset's pixel
const OFF := 1e-3               # m
const OFF_WAY := 1e-3 + 1.0 / 1024.0      # and a share of the way: its own error (ref/test_bodies.py, LENGTH) and a step of the texture's half floats
const HAIR := 1e-5              # rad: a hundredth of its pixel
# heads: flights from 9 m out, level with the throat's centre (Curved.PLACES), and the l they get to: before the
# zone, at its edge, in the fillet, in the throat, in B's fillet; there it looks back
const HEADS := [[-2.6, 7.97], [-4.6, 5.97], [-5.6, 4.94], [-9.0, 1.62], [-16.5, -4.78]]
# bodies: l of their centres over the zone and past its edges, radius or half size, and which are cubes
const BODIES := [[-5.7, 0.25], [-5.4, 0.3], [-4.6, 0.1], [-2.5, 0.25], [0.2, 0.4], [3.1, 0.12], [4.4, 0.3], [5.3, 0.1], [5.8, 0.35]]
const EVERY := 19               # of the texels one in so many: prime to a row's
const DOWNLOAD := """
#version 450
layout(local_size_x = 64) in;
layout(set = 0, binding = 0, rgba16f) uniform readonly image2DArray img;
layout(set = 0, binding = 1, std430) writeonly buffer Out { float v[]; } o;
void main() {
	ivec3 n = imageSize(img);
	int i = int(gl_GlobalInvocationID.x);
	if (i < n.x * n.y * n.z) o.v[i] = imageLoad(img, ivec3(i % n.x, i / n.x % n.y, i / (n.x * n.y))).a;
}
"""

var main: Main
var hmd
var frames := 0
var head := -1
var wait := 8
var _order := []                # BODIES by the renderer's slots: the balls, then the cubes
var _shapes := []               # and what each is: its centre in R^4, a cube's four axes there, its size


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(SIZE, SIZE))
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
			main.foveation.set_level(0)
			U.check("all bodies in the zone", main.renderer.zone_count.x + main.renderer.zone_count.y == BODIES.size(), str(main.renderer.zone_count))
			for k in BODIES.size():
				var n := _direction(k)
				var axes: Array[Vector4] = []
				if k % 2 == 1:
					var e := Curved._normal_to(n)
					var t := n.cross(e)
					for v: Vector4 in [Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, t.x, t.y, t.z), Vector4(1.0, 0.0, 0.0, 0.0)]:
						axes.append(main.space.embed_vector(BODIES[k][0], n, v).normalized())
					axes.append(main.space.normal4(BODIES[k][0], n))
				_shapes.append([main.space.embed(BODIES[k][0], n), axes, BODIES[k][1]])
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
	if HEADS[k][1] < 0.0:
		var f: Array = v.frame
		v.frame = [-f[0], f[1], -f[2]]
	main.hold = true


static func put_bodies(main: Main) -> void:
	var balls := PackedVector4Array()
	var cubes := PackedVector4Array()
	var axes := PackedVector4Array()
	var looks: Array[PackedVector4Array] = [PackedVector4Array(), PackedVector4Array()]
	for k in BODIES.size():
		var l: float = BODIES[k][0]
		var n := _direction(k)
		looks[k % 2].append(Vector4(0.0, 0.5, 0.6, BODIES[k][1]))
		if k % 2 == 0:
			balls.append(main.space.embed(l, n))
			continue
		cubes.append(main.space.embed(l, n))
		var e := Curved._normal_to(n)
		for t: Vector3 in [e, n.cross(e)]:
			axes.append(main.space.embed_vector(l, n, Vector4(0.0, t.x, t.y, t.z)).normalized())
	main.renderer.set_objects(balls, looks[0], cubes, axes, looks[1])


static func _direction(k: int) -> Vector3:
	return Vector3(cos(2.4 * k), sin(2.4 * k), 0.3 * cos(5.0 * k)).normalized()


func _judge() -> void:
	var sp := main.space
	var hp: Array = main._head_pose
	U.check("the head at its place", absf(hp[0] - HEADS[head][1]) < 0.05, "l %.3f" % hp[0])
	var f := main.foveation
	var ways := _download(f._tex)
	for e in 2:
		var pose: Transform3D = hmd.eyes[e]
		var eye := Curved._walk(sp, hp, hmd.head.basis * pose.origin)
		var turn: Basis = hmd.head.basis * pose.basis
		var lrbt: Vector4 = hmd.frusta[e]
		var seen := {}
		var texels := 0
		var wild := 0
		var worst := 0.0
		var where := ""
		for i in range(0, f._n.x * f._n.y, EVERY):
			var at := Vector2i(i % f._n.x, i / f._n.x)
			var way := -ways[i + e * f._n.x * f._n.y]
			# without foveation a texel is a pixel, Foveation.MARGIN past the picture's corner
			var p := (Vector2(at) + Vector2(0.5, 0.5) - Vector2.ONE * Foveation.MARGIN) / SIZE
			if way <= 0.0 or p.clamp(Vector2.ZERO, Vector2.ONE) != p:
				continue
			var ray := turn * Vector3(lerpf(lrbt.x, lrbt.y, p.x), lerpf(lrbt.w, lrbt.z, p.y), -1.0)
			var limit := OFF + OFF_WAY * way
			var ends: Array[Vector4] = []
			for d: Vector3 in [Vector3.ZERO, Vector3(HAIR, HAIR, 0.0)]:
				var D: Vector4 = (ray.x + d.x) * eye[2][0] + (ray.y + d.y) * eye[2][1] + ray.z * eye[2][2]
				var end := sp.geodesic(eye[0], eye[1], D.normalized(), way, [])
				ends.append(sp.embed(end[0], end[1]))
			var P := ends[0]
			# next to a ray that winds round the throat for ever float32 does not say where it goes
			if P.distance_to(ends[1]) > 0.3 * limit:
				wild += 1
				continue
			var off := INF
			var body := -1
			for k in _shapes.size():
				var g := absf(_outside(_shapes[k], P))
				if g < off:
					off = g
					body = k
			seen[body] = true
			texels += 1
			off /= limit
			if not off <= worst:
				where = "texel %s, %.3f m on, body %d" % [at, way, body]
				worst = U.worst(worst, off)
		U.check("head at l %.1f, %s eye: the light comes from where the picture has a body" % [hp[0], ["left", "right"][e]],
				texels > 25 and wild < 0.1 * texels and seen.size() > 1 and worst <= 1.0,
				"%d bodies, %d texels and %d next to the winding rays: off the surface by %.2f of the limit at most (%s)" % [seen.size(), texels, wild, worst, where])


## How far a point of R^4 is out of a body of _shapes (below nought in it).
static func _outside(shape: Array, P: Vector4) -> float:
	var o: Vector4 = P - shape[0]
	if shape[1].is_empty():
		return o.length() - shape[2]
	var most := 0.0
	for a: Vector4 in shape[1]:
		most = maxf(most, absf(o.dot(a)))
	return most - shape[2]


## The texels' alpha, a layer after another.
func _download(tex: RID) -> PackedFloat32Array:
	var rd := RenderingServer.get_rendering_device()
	var f := rd.texture_get_format(tex)
	var src := RDShaderSource.new()
	src.source_compute = DOWNLOAD
	var shader := rd.shader_create_from_spirv(rd.shader_compile_spirv_from_source(src))
	var pipe := rd.compute_pipeline_create(shader)
	var texels := f.width * f.height * f.array_layers
	var buffer := rd.storage_buffer_create(4 * texels)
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
	var out := rd.buffer_get_data(buffer).to_float32_array()
	for r: RID in [uniforms, buffer, pipe, shader]:
		rd.free_rid(r)
	return out
