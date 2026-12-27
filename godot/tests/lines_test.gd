extends SceneTree
## The gravity view's field lines in each eye's picture (tests/fake_hmd.gd), without foveation and with its
## strongest. Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/lines_test.gd [-- seed]
## What a pixel should show is worked out here: its ray by WormholeSpace's own steps, the places where that crosses
## the lines' surface n.x = 0, and how far those are off lines traced along the force (tests/line_trace.gd). The picture with
## the lines and the one without them have to differ where a ray meets a line, by the line's colour, and nowhere else.
## Pixels near an edge or as wide as a line are left out, and so are the arrows, whose place ref/test_lines.py checks.
## Places: round the throat and in it, half of them with the eyes next to that surface, where a line drawn as a chain
## of polygons spread over the whole throat (#79); then throats and places of any kind by the seed.

const U := preload("res://tests/util.gd")
const LineTrace := preload("res://tests/line_trace.gd")
const SIZE := 1400                         # an eye's pixels across
const FAR := 150.0                         # m: a ray is followed so far, or till it is out as far from the throat
const STEP := 0.05                         # of the distance from the throat's centre, or of a metre: its steps
const RAYS := 90                           # pixels looked at in a picture, and as many of those the lines changed
const SAME := 0.02                         # a channel's difference that is none: half floats, and the texture's filter
const COLOUR := 0.06                       # and how far off its line's colour a pixel in the middle of it may be
# [radius, cylinder, bend, lift], [the head's place (chart A; the throat's centre is at the floor's height + lift)], what it looks at
# "l" instead of a place: [l, degrees round the throat from its top, m off the surface], and there "out" or "round"
const PLACES := [[[3.0, 8.0, 1.0, 5.0], Vector3(0.3, 9.0, 1.6)],
	[[3.0, 8.0, 1.0, 5.0], Vector3(-0.1, 9.0, 1.6)],
	[[3.0, 80.0, 1.0, 5.0], Vector3(0.05, 8.0, 4.0)],
	[[3.0, 0.0, 1.0, 5.0], Vector3(6.0, 7.0, 1.6)],
	[[3.0, 8.0, 1.0, 5.0], [0.0, 90.0, 2.9]],
	[[3.0, 8.0, 1.0, 5.0], [-4.6, 60.0, 0.2]],
	[[3.0, 80.0, 1.0, 5.0], [36.0, 150.0, 1.5]],
	[[1.0, 3.0, 2.0, 1.5], [2.0, 120.0, 0.1]]]
const RANDOM := 8

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var traced := []                           # [side, points [l, angle from the top], the pull at each]
var judged := Vector2i.ZERO                # pixels in the middle of a line, and off all of them


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	rng.seed = int(args[0]) if not args.is_empty() else 1
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	_run()


func _step(n: int) -> void:
	for _k in n:
		await process_frame


func _run() -> void:
	await _step(6)
	main.menu.visible = false
	main.menu.strip_on = false
	main.hold = true
	main.renderer.show_scene(false)
	for p: Array in PLACES:
		await _place(p[0], p[1])
	for k in RANDOM:
		var size := func(lo: float, hi: float) -> float: return exp(rng.randf_range(log(lo), log(hi)))
		var shape := [size.call(0.5, 6.0), size.call(0.5, 30.0), size.call(0.2, 4.0), rng.randf_range(0.0, 6.0)]
		var l: float = rng.randf_range(-1.0, 1.0) * (0.5 * shape[1] + 2.0 * shape[2])
		await _place(shape, [l, rng.randf_range(20.0, 160.0), rng.randf_range(0.02, 1.0) * shape[0]])
	U.check("there were lines to look at, and places without", judged.x > 200 and judged.y > 2000, "%d pixels in a line, %d off all of them" % [judged.x, judged.y])
	U.finish(self, hmd)


func _place(shape: Array, at: Variant) -> void:
	main.set_shape.callv(shape)
	var sp := main.space
	var l: float
	var n: Vector3
	if at is Vector3:
		var p := sp.point_from_chart(1.0, at)
		l = p[0]
		n = p[1]
	else:
		l = at[0]
		var a := deg_to_rad(at[1])
		var x := clampf(at[2] / sp.r(l), 0.0, 0.99)
		n = Vector3(x, sqrt(1.0 - x * x) * sin(a), sqrt(1.0 - x * x) * cos(a))
	# towards the throat's middle from outside it; round it, and a little along it, from inside
	var up := (Vector3(0.0, 0.0, 1.0) - n.z * n).normalized()
	var side := up.cross(n)
	var in_ := signf(l) if l != 0.0 else 1.0
	var back := Vector4(in_, 0.0, 0.0, 0.0)
	if absf(l) < sp.L:
		var turn := side if absf(n.x) < 0.5 else Vector3(1.0, 0.0, 0.0) - n.x * n
		turn = (turn - turn.dot(n) * n).normalized()
		back = Vector4(0.35 * in_, turn.x, turn.y, turn.z).normalized()
	main.viewer.fly_at(l, n, WormholeSpace.orthonormalize([_across(back, up, n), Vector4(0.0, up.x, up.y, up.z), back]), main.camera.transform.origin.y)
	main._face_head()
	_trace()
	for level in [0, Foveation.LEVELS.size()]:
		main.foveation.set_level(level)
		main.set_gravity_view(1)
		await _step(4)
		var without := _eyes()
		main.set_gravity_view(2)
		await _step(3)
		var with := _eyes()
		for v in 2:
			_judge("%s, the head at l %.2f, %.2f m off the lines' surface, foveation %d, the %s eye" % [sp.sizes(), l, sp.r(l) * n.x, level, ["left", "right"][v]],
					v, without[v], with[v])


## The third axis of a frame at n whose others are back and up.
static func _across(back: Vector4, up: Vector3, n: Vector3) -> Vector4:
	var r := up.cross(n)
	var d := Vector4(-back.dot(Vector4(0.0, r.x, r.y, r.z)), 0.0, 0.0, 0.0)
	var t := back.x * r
	return Vector4(d.x, t.x, t.y, t.z).normalized()


func _trace() -> void:
	traced = []
	var sp := main.space
	var k := FieldLines.count(sp)
	for side: float in [1.0, -1.0]:
		for i in range(-k, k + 1):
			var pts := LineTrace.line(sp, side, i * FieldLines.STEP * FieldLines.unit(sp))
			if pts.size() < 2:
				continue
			var at := PackedVector2Array()
			var pull := PackedFloat32Array()
			for p: Array in pts:
				at.append(Vector2(p[0], p[1]))
				pull.append(p[2])
			traced.append([side, at, pull])


func _eyes() -> Array:
	var out := []
	for v in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
		img.convert(Image.FORMAT_RGBF)
		out.append(img)
	return out


## [l, n, the head's axes there] of an eye.
func _eye(v: int) -> Array:
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var off := head.basis * Vector3((v - 0.5) * U.IPD, 0.0, 0.0)
	var D := WormholeSpace.combine(hp[2], off)
	return main.space.geodesic(hp[0], hp[1], D / D.length(), D.length(), hp[2])


## Where the ray of the eye's picture's point p crosses the lines' surface, [[l, n]...], up to the floor. Null if it is
## not known to its end.
func _crossings(eye: Array, v: int, p: Vector2) -> Variant:
	var sp := main.space
	var f: Vector4 = hmd.frusta[v]
	var d := Vector3(lerpf(f.x, f.y, p.x / SIZE), lerpf(f.w, f.z, p.y / SIZE), -1.0)
	var D := WormholeSpace.combine(eye[2], main.camera.transform.basis * d.normalized())
	var l: float = eye[0]
	var n: Vector3 = eye[1]
	var out := []
	var gone := 0.0
	while gone < 4.0 * FAR and out.size() < 12:
		var ds := STEP * maxf(sp.r(l), 1.0)
		var g := sp.geodesic(l, n, D, ds, [D])
		if n.x * (g[1] as Vector3).x < 0.0:
			var lo := 0.0
			var hi := ds
			for _it in 18:
				var m := 0.5 * (lo + hi)
				if (sp.geodesic(l, n, D, m, [])[1] as Vector3).x * n.x > 0.0:
					lo = m
				else:
					hi = m
			var c := sp.geodesic(l, n, D, hi, [])
			if sp.height(c[0], c[1]) < 0.0:
				return out
			out.append(c.slice(0, 2))
		if sp.height(g[0], g[1]) < 0.0 or absf(g[0]) > sp.L + FAR:
			return out
		l = g[0]
		n = g[1]
		D = g[2][0]
		gone += ds
	return null


## [how far the point (l, n) of the surface is off the nearest line, the pull there]
func _nearest(l: float, n: Vector3) -> Array:
	var sp := main.space
	var p := Vector2(l, atan2(n.y, n.z))
	var scale := Vector2(1.0, sp.r(l))
	var best := INF
	var pull := 0.0
	for t: Array in traced:
		if t[0] * l < 0.0:
			continue
		var at: PackedVector2Array = t[1]
		for i in at.size() - 1:
			var a := (at[i] - p) * scale
			var b := (at[i + 1] - p) * scale
			var c := Geometry2D.get_closest_point_to_segment(Vector2.ZERO, a, b)
			if c.length() < best:
				best = c.length()
				pull = lerpf(t[2][i], t[2][i + 1], clampf((c - a).length() / maxf((b - a).length(), 1e-9), 0.0, 1.0))
	return [best, pull]


func _judge(name: String, v: int, without: Image, with: Image) -> void:
	var eye := _eye(v)
	var c := FieldLines.unit(main.space)
	var pixels: Array[Vector2i] = []
	for _k in RAYS:
		pixels.append(Vector2i(rng.randi_range(2, SIZE - 3), rng.randi_range(2, SIZE - 3)))
	var changed: Array[Vector2i] = []
	for y in range(2, SIZE - 2, 7):
		for x in range(2, SIZE - 2, 7):
			if _off(with.get_pixel(x, y), without.get_pixel(x, y)) > SAME:
				changed.append(Vector2i(x, y))
	for _k in mini(RAYS, changed.size()):
		pixels.append(changed[rng.randi_range(0, changed.size() - 1)])
	var bad := []
	var seen := Vector2i.ZERO
	for q in pixels:
		# what a texel spans there, and its neighbours the filter mixes in
		var wide := 1.0
		if main.foveation.level > 0:
			var g := Vector2(main.foveation.fovea[4 * v], SIZE - main.foveation.fovea[4 * v + 1])
			var rho := maxf((Vector2(q) - g).length() - main.foveation.fovea[4 * v + 2], 0.0)
			wide = 2.0 * sqrt(1.0 + (main.foveation.fovea[4 * v + 3] * rho) ** 2)
		var p := Vector2(q) + Vector2(0.5, 0.5)
		var at: Variant = _crossings(eye, v, p)
		var next := [_crossings(eye, v, p + Vector2(wide, 0.0)), _crossings(eye, v, p + Vector2(0.0, wide))]
		if at == null or next.has(null):
			continue
		var line := false              # in the middle of one, nothing of another before it
		var clear := true              # off all of them
		var colour := Color.BLACK
		if next[0].size() != at.size() or next[1].size() != at.size():
			continue                   # next to the floor's edge or a crossing's end
		for k in at.size():
			var o := _nearest(at[k][0], at[k][1])
			var span := 0.0
			for w: Array in next:
				span += Vector2(w[k][0] - at[k][0], main.space.r(at[k][0]) * (w[k][1] as Vector3).angle_to(at[k][1])).length()
			if clear and o[0] + span < 0.028 * c:
				line = true
				colour = _pull_colour(o[1])
				break
			if o[0] - span < 0.15 * c:
				clear = false
				break
		var got := with.get_pixel(q.x, q.y)
		if line:
			seen.x += 1
			if _off(got, colour) > COLOUR:
				bad.append("%s should be in a line, %s, is %s" % [q, colour, got])
		elif clear:
			seen.y += 1
			if _off(got, without.get_pixel(q.x, q.y)) > SAME:
				bad.append("%s should be off every line, is %s instead of %s" % [q, got, without.get_pixel(q.x, q.y)])
	judged += seen
	if not bad.is_empty() and OS.get_environment("OUT") != "":
		with.convert(Image.FORMAT_RGB8)
		U.save(with, "%s/lines_%s.png" % [OS.get_environment("OUT"), name.md5_text().left(8)])
	U.check(name, bad.is_empty(), "%d pixels in a line, %d off all, of %d the lines changed; %d wrong%s" % [seen.x, seen.y, 49 * changed.size(), bad.size(),
			"" if bad.is_empty() else ": " + "; ".join(bad.slice(0, 4))])


static func _off(a: Color, b: Color) -> float:
	return maxf(absf(a.r - b.r), maxf(absf(a.g - b.g), absf(a.b - b.b)))


## The colour of a line where the pull is g (docs/gravity.md, «Показ»), as the picture has it.
static func _pull_colour(g: float) -> Color:
	var t := 10.0 * g if g < 1.0 else 10.0 + 4.342944819 * log(g)
	var u := clampf(t / 10.0, 0.0, 1.0)
	var c := Color(0.03, 0.03, 0.10).lerp(Color(0.45, 0.08, 0.50), u * 2.0) if u < 0.5 \
			else Color(0.45, 0.08, 0.50).lerp(Color(0.95, 0.40, 0.12), u * 2.0 - 1.0)
	c = c.lerp(Color(0.95, 0.80, 0.18), smoothstep(0.85, 1.0, u))
	if t > 10.0:
		var v := clampf((t - 10.0) / 10.0, 0.0, 1.0)
		c = Color(0.95, 0.80, 0.18).lerp(Color(0.95, 0.12, 0.05), v * 2.0) if v < 0.5 \
				else Color(0.95, 0.12, 0.05).lerp(Color.WHITE, v * 2.0 - 1.0)
	return Color(minf(1.15 * c.r, 1.0), minf(1.15 * c.g, 1.0), minf(1.15 * c.b, 1.0)).linear_to_srgb()
