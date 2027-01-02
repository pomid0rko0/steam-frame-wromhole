extends SceneTree
## What each eye sees of the bodies in the curved zone, as the app has just drawn it on this GPU: for each pixel that shows one its shader
## (zone_bodies.gdshaderinc) has the light's way to it, and shows that here in place of its colour. Launched from the eye the headset has, a geodesic of the
## CPU's (WormholeSpace.geodesic: steps in float64, held to the full equations by geodesic_test.gd, nothing of the
## shaders' sweep table) has to come to the surface of a body there. The shaders' ways themselves are checked by
## ref/test_bodies.py: here it is what the app binds to them, the sweep table and how it is read, the eyes, the bodies, the pixels.
##   godot --path . --resolution 160x90 -s res://tests/zone_ways_test.gd

const U := preload("res://tests/util.gd")
const Curved := preload("res://tests/curved_check.gd")
const LIMIT := 240000           # ms
const SIZE := 256               # an eye's pixels across
const STEP := 1.0 / 16384.0     # m: a way is shown in so many of these, up to a kilometre
# how far off the surface that may be: a third of the headset's pixel (ref/test_bodies.py, APART)
const OFF := 3e-4               # m: and what the pixel takes for the surface (zone_cell.gdshaderinc, ZONE_ON), and float32
const OFF_WAY := 2.5e-4         # a share of the way
const HAIR := 1e-5              # rad: a hundredth of its pixel
const PAST := 2.2 / SIZE * 1.65 / 256.0   # rad: at the border of two spans a pixel may show a ray that far off (zone_cell.gdshaderinc, zone_past)
# heads: flights from 9 m out, level with the throat's centre (Curved.PLACES), and the l they get to: before the
# zone, at its edge, in the fillet, in the throat, in B's fillet; there it looks back
const HEADS := [[-2.6, 7.97], [-4.6, 5.97], [-5.6, 4.94], [-9.0, 1.62], [-16.5, -4.78]]
# bodies: l of their centres over the zone and past its edges, radius or half size, and which are cubes
const BODIES := [[-5.7, 0.25], [-5.4, 0.3], [-4.6, 0.1], [-2.5, 0.25], [0.2, 0.4], [3.1, 0.12], [4.4, 0.3], [5.3, 0.1], [5.8, 0.35]]
const EVERY := 19               # of the pixels one in so many: prime to a row's
# what is shown of them: the lower twelve bits, the higher, and what the lower lack to be all ones, by which a body's pixel is told from others
# (the middles of the faces have it in their vertices alone: what their depth says)
const WAY_BY_DEPTH := "vec4 at_ = INV_PROJECTION_MATRIX * vec4(2.0 * FRAGCOORD.xy / VIEWPORT_SIZE - 1.0, FRAGCOORD.z, 1.0); float way = length(at_.xyz / at_.w - EYE_OFFSET); "
const SHOWN := ["steps", "steps >> 12", "~steps"]

var main: Main
var hmd
var frames := 0
var head := -1
var wait := 8
var _parts: Array[PackedInt32Array] = []       # what the pictures of a head have shown of SHOWN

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
			main.menu.visible = false
			for m in main.renderer.zone_mats:
				# (the shader of each list, with what it shares with others in place of its include)
				var middles: bool = "zone_middles.gdshaderinc" in m.shader.code
				var shared := "zone_middles.gdshaderinc" if middles else "zone_bodies.gdshaderinc"
				var code: String = m.shader.code.replace("#include \"res://shaders/%s\"" % shared, FileAccess.get_file_as_string("res://shaders/" + shared))
				var shown := RegEx.create_from_string("ALBEDO = [^;]*;")
				U.check("the bodies' shader shows a colour", shown.search_all(code).size() == 1)
				var instead := Shader.new()
				var how := "shown == 0 ? %s : (shown == 1 ? %s : %s)" % SHOWN
				instead.code = shown.sub(code.replace("shader_type spatial;", "shader_type spatial;\nuniform int shown;"),
						("" if "#define ZONE_EDGES" in m.shader.code or not middles else WAY_BY_DEPTH) + "int steps = min(int(way * %.1f + 0.5), 0xffffff); steps = %s; ALBEDO = vec3(ivec3(steps, steps >> 4, steps >> 8) & ivec3(15)) / 15.0;" % [1.0 / STEP, how])
				m.shader = instead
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
			_parts.append(_sixteenths())
			for m in main.renderer.zone_mats:
				m.set_shader_parameter("shown", _parts.size() % SHOWN.size())
			if _parts.size() < SHOWN.size():
				wait = 3
				return false
			_judge()
			_parts.clear()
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


## The bodies, and before the eyes those of near: [l, direction, size] each, every other one a cube as the rest are.
static func put_bodies(main: Main, near := []) -> void:
	var balls := PackedVector4Array()
	var cubes := PackedVector4Array()
	var axes := PackedVector4Array()
	var looks: Array[PackedVector4Array] = [PackedVector4Array(), PackedVector4Array()]
	for k in BODIES.size() + near.size():
		var of: Array = BODIES[k] if k < BODIES.size() else near[k - BODIES.size()]
		var l: float = of[0]
		var n: Vector3 = _direction(k) if k < BODIES.size() else of[1]
		looks[k % 2].append(Vector4(0.0, 0.5, 0.6, of[-1]))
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


## Twelve bits of each pixel, by its three colours' sixteenths, eye after eye.
func _sixteenths() -> PackedInt32Array:
	var out := PackedInt32Array()
	for e in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), e)
		img.convert(Image.FORMAT_RGBF)
		var v := img.get_data().to_float32_array()
		for i in range(0, v.size(), 3):
			var bits := 0
			for c in 3:
				var x := v[i + c]
				bits |= roundi(15.0 * (x / 12.92 if x <= 0.04045 else pow((x + 0.055) / 1.055, 2.4))) << 4 * c
			out.append(bits)
	return out


func _judge() -> void:
	var sp := main.space
	var hp: Array = main._head_pose
	U.check("the head at its place", absf(hp[0] - HEADS[head][1]) < 0.05, "l %.3f" % hp[0])
	for e in 2:
		var pose: Transform3D = hmd.eyes[e]
		var eye := Curved._walk(sp, hp, hmd.head.basis * pose.origin)
		var turn: Basis = hmd.head.basis * pose.basis
		var lrbt: Vector4 = hmd.frusta[e]
		var seen := {}
		var pixels := 0
		var wild := 0
		var worst := 0.0
		var where := ""
		for i in range(0, SIZE * SIZE, EVERY):
			var n := i + e * SIZE * SIZE
			if _parts[0][n] + _parts[2][n] != 0xfff:
				continue
			var at := Vector2i(i % SIZE, i / SIZE)
			var way := STEP * (_parts[0][n] | _parts[1][n] << 12)
			if way > 1e3:           # (what is shown ends there)
				wild += 1
				continue
			var p := (Vector2(at) + Vector2(0.5, 0.5)) / SIZE
			var ray := turn * Vector3(lerpf(lrbt.x, lrbt.y, p.x), lerpf(lrbt.w, lrbt.z, p.y), -1.0)
			var limit := OFF + OFF_WAY * way
			var ends: Array[Vector4] = []
			for d: Vector3 in [Vector3.ZERO, Vector3(HAIR, HAIR, 0.0)]:
				ends.append(_end(eye, ray + d, way))
			var P := ends[0]
			# next to a ray that winds round the throat for ever float32 does not say where it goes
			if P.distance_to(ends[1]) > 0.3 * limit:
				wild += 1
				continue
			var near := _nearest(P)
			var off: float = near[0]
			if off > limit:
				# (or it is on a border, and shows a ray that near)
				for k in 260:
					var d := Vector2.from_angle(0.25 * PI * (k & 3)) * PAST * ray.length_squared() * ((k >> 2) - 32) / 32.0
					off = minf(off, _nearest(_end(eye, ray + Vector3(d.x, d.y, 0.0), way))[0])
			seen[near[1]] = true
			pixels += 1
			off /= limit
			if not off <= worst:
				where = "pixel %s, %.3f m on, body %d" % [at, way, near[1]]
				worst = U.worst(worst, off)
		U.check("head at l %.1f, %s eye: the light comes from where the picture has a body" % [hp[0], ["left", "right"][e]],
				pixels > 25 and wild < 0.1 * pixels and seen.size() > 1 and worst <= 1.0,
				"%d bodies, %d pixels and %d next to the winding rays: off the surface by %.2f of the limit at most (%s)" % [seen.size(), pixels, wild, worst, where])


## Where the light from an eye (l, n, axes) along a ray by those is after so many metres.
func _end(eye: Array, ray: Vector3, way: float) -> Vector4:
	var D: Vector4 = ray.x * eye[2][0] + ray.y * eye[2][1] + ray.z * eye[2][2]
	var end := main.space.geodesic(eye[0], eye[1], D.normalized(), way, [])
	return main.space.embed(end[0], end[1])


## How far a point is off the nearest surface of a body, and which that is.
func _nearest(P: Vector4) -> Array:
	var out := [INF, -1]
	for k in _shapes.size():
		var g := absf(_outside(_shapes[k], P))
		if g < out[0]:
			out = [g, k]
	return out


## How far a point of R^4 is out of a body of _shapes (below nought in it).
static func _outside(shape: Array, P: Vector4) -> float:
	var o: Vector4 = P - shape[0]
	if shape[1].is_empty():
		return o.length() - shape[2]
	var most := 0.0
	for a: Vector4 in shape[1]:
		most = maxf(most, absf(o.dot(a)))
	return most - shape[2]
