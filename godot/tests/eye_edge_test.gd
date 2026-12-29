extends SceneTree
## Who draws a body out in a flat universe hangs on the eye: its mesh for an eye out of the curved zone, the floor's pass for
## one in it. An eye on the zone's very edge, to float32's last digits, has to see everything all the same: where one leaves
## a body to the other and the other to the one, that eye loses it for a frame while the other eye sees it (issue #353).
## So, for throats of every length and height, in both universes, for either eye, with foveation and without:
## 1. on the edge an eye sees what it sees a HAIR farther out or a HAIR farther in;
## 2. each kind of thing in those pictures is seen there: taken away, it changes a picture far more than 1 allows;
## 3. every pass takes the eye from SpaceEyes: given another head's eyes there, they all draw that head's picture;
## 4. a body that the edge of the zone's ball crosses, seen from there, has no line through it, neither its mesh's nor the
##    floor's pass's. Magnified: in the headset such a line would be thinner than a pixel, a broken one.
##   godot --path . --resolution 160x90 -s res://tests/eye_edge_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(192, 192)
const LENGTHS := [0.0, 8.0, 20.19, 80.0]    # the cylinder's (m): the longer, the coarser l's last digit
const LIFTS := [5.0, 1.5, -1.5]             # the centre's height (m): the zone over the floor, the floor through it, most of it under
const HALVES := 4                           # of l's last digit, off the edge each way
const HAIR := 8.0                           # and so many whole ones
const WAYS := [180.0, 100.0]                # degrees right of the way to the throat: out, and along the edge
# of 255, the mean over a picture. The least of KINDS makes three times that, taken away. What moves in a picture by a HAIR
# (the texels of foveation at the bodies' edges, the thinnest rings in the throat) stays under it
const LOST := 0.4
# and between a hair in and a hair out, where foveation changes how sharp the bodies are too: its texels draw them, then meshes
const LOST_BLURRED := 1.1
# for 3: where the head is (l in shares of the way to the edge), where the eyes given it were, the centre's height, m
const HEADS := [[1.4, 1.6, 5.0], [1.001, 1.1, 1.5], [0.9, 0.8, 1.5], [0.4, 0.3, 5.0]]
const NARROW := Vector4(-0.02, 0.02, -0.02, 0.02)   # for 4: the eyes' frusta, a pixel a fifth of the headset's
const KINDS := ["the ball", "the cube", "the ball at the zone", "the cube at the zone", "the scene", "the beam", "the field lines"]

var main: Main
var hmd
var rng := RandomNumberGenerator.new()
var side := 1.0
var out := Vector3.RIGHT                    # from the throat's centre to the eye
var seen := {}                              # how far each kind's absence shows, at most
var most := 0.0


func _initialize() -> void:
	hmd = U.headset(1, -12.0, SIZE)
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)
	rng.seed = 353
	_run()


func _run() -> void:
	for i in 8:
		await process_frame
	main.menu.visible = false
	main.hold = true
	var mode := 0
	for length: float in LENGTHS:
		main.set_length(length)
		for lift: float in LIFTS:
			main.set_lift(lift)
			var bad := []
			mode += 1
			for fov: int in [0, Menu.DEFAULT_FOVEATION]:
				await _view(fov, (mode + int(fov > 0)) % 2 == 0)
				for s: float in [1.0, -1.0]:
					side = s
					for v in 2:
						for yaw: float in WAYS:
							bad.append_array(await _edge(fov, v, yaw, v == mode % 2))
			U.check("cylinder %.2f m, its centre at %.1f m: an eye on the zone's edge loses nothing" % [length, lift], bad.is_empty(), "; ".join(bad))
	for what: String in seen:
		U.check("%s would be missed" % what, seen[what] > 2.5 * LOST, "%.2f of 255 without it" % seen[what])
	print("the most a picture on the edge was off: %.2f of 255" % most)
	await _one_eye()
	await _whole_ball()
	U.finish(self, hmd)


func _view(fov: int, lines: bool) -> void:
	main.set_gravity_view(2 if lines else 0)
	main.foveation.set_level(fov)
	while main.renderer.lines_stale():
		await process_frame


# 1 and 2
func _edge(fov: int, v: int, yaw: float, look: bool) -> Array:
	var sp := main.space
	var digit := _digit()
	_somewhere()
	_objects(KINDS)
	var hair := []
	for by: float in [-HAIR, HAIR]:
		_put(v, sp.L + by * digit, yaw)
		await process_frame
		hair.append(_shot(v))
	var where := "%s, foveation %d, the %s eye" % ["A" if side > 0.0 else "B", fov, ["left", "right"][v]]
	var bad := []
	if _off(hair[0], hair[1]) > (LOST_BLURRED if fov > 0 else LOST):
		bad.append("%s, %.0f deg: %.2f of 255 between a hair in and a hair out" % [where, yaw, _off(hair[0], hair[1])])
	if look:
		for kind: String in KINDS:
			_objects(KINDS.filter(func(x: String) -> bool: return x != kind))
			await process_frame
			var what := "%s in %s, foveation %d," % [kind, "A" if side > 0.0 else "B", fov]
			seen[what] = maxf(seen.get(what, 0.0), _off(_shot(v), hair[1]))
		_objects(KINDS)
	for k in range(-HALVES, HALVES + 1):
		_put(v, sp.L + 0.5 * k * digit, yaw)
		await process_frame
		var got := _shot(v)
		var off := minf(_off(got, hair[0]), _off(got, hair[1]))
		most = maxf(most, off)
		if off > LOST:
			bad.append("%s %.1f digits out, %.0f deg: %.2f of 255 off" % [where, 0.5 * k, yaw, off])
	return bad


## The last digit of l at the edge, m.
func _digit() -> float:
	return pow(2.0, floorf(log(main.space.L) / log(2.0)) - 23.0)


## Another way from the centre, where the floor leaves the eye room.
func _somewhere() -> void:
	while true:
		out = Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		if main.space.Rout * out.z + main.space.lift > 0.3:
			return


# 3
func _one_eye() -> void:
	main.set_length(20.19)
	var sp := main.space
	var given := Given.new()
	given.eyes = main.renderer.space_eyes
	var effects := main.camera.compositor.compositor_effects
	effects.insert(1, given)
	main.camera.compositor.compositor_effects = effects
	for view: Array in [[0, false], [0, true], [Menu.DEFAULT_FOVEATION, false], [Menu.DEFAULT_FOVEATION, true]]:
		for head: Array in HEADS:
			main.set_lift(head[2])
			await _view(view[0], view[1])
			side = -side
			_somewhere()
			_objects(KINDS)
			if head[0] < 0.5:
				# in the throat's cylinder, whose bodies and tail have programs of their own
				var at := [0.1, 0.15].map(func(l: float) -> Vector4: return sp.embed(side * sp.L * l, (out + 0.2 * _across()[0]).normalized()))
				var axes := [_across()[1], Vector3.ZERO].map(func(u: Vector3) -> Vector4: return Vector4(u.x, u.y, u.z, 1.0 - u.length()))
				main.renderer.set_objects([at[0]], [Vector4(1, 0, 0, 0.2)], [at[1]], axes, [Vector4(0, 0, 1, 0.15)])
			var pictures := []
			for step in 3:
				# the head those eyes are of; the other, its own eyes; the other, the first's
				given.keep = step == 0
				given.on = step == 2
				_put(0, sp.L * head[1 if step == 0 else 0], 20.0 if step == 0 else 100.0)
				await process_frame
				pictures.append([0, 1].map(func(v: int) -> PackedByteArray: return _whole(v).get_data()))
			U.check("the head at %.2f of the zone, foveation %d%s: every pass draws from the eyes it is given" % [head[0], view[0], ", the field lines" if view[1] else ""],
					pictures[2] == pictures[0] and pictures[1] != pictures[0])
	effects.erase(given)
	main.camera.compositor.compositor_effects = effects


# 4
func _whole_ball() -> void:
	hmd.setup(Transform3D(Basis.IDENTITY, U.HEAD_0), U.IPD, 0.0, NARROW)
	main.renderer.show_scene(false)
	main.renderer.set_beam(0, PackedVector4Array(), PackedFloat32Array(), Color.BLACK)
	main.set_lift(5.0)
	main.set_length(8.0)
	await process_frame             # the camera takes the headset's new pose
	for fov: int in [0, Menu.DEFAULT_FOVEATION]:
		await _view(fov, false)
		var lines := []
		for try in 6:
			side = -side
			_somewhere()
			var p: Vector3 = main.space.Rout * out + 4.0 * _across()[0]
			main.renderer.set_objects([Vector4(p.x, p.y, p.z, side * main.space.h)], [Vector4(1, 0, 0, 0.9)])
			for k in range(-2, 5):
				_put(try % 2, main.space.L + 0.5 * k * _digit(), 90.0)
				await process_frame
				await process_frame
				var px := _whole(try % 2).get_data()
				var gone := 0
				for i in range(0, px.size(), 3):
					gone += int(px[i + 1] + px[i + 2] > 0.2 * px[i])
				if gone > 0:
					lines.append("%d pixels %.1f digits out" % [gone, 0.5 * k])
		U.check("foveation %d: no line through a ball over the edge of the zone's" % fov, lines.is_empty(), "; ".join(lines))


## Runs after SpaceEyes: keeps the eyes it worked out, or while on gives everything those it kept.
class Given extends CompositorEffect:
	var eyes: SpaceEyes
	var kept := PackedFloat32Array()
	var keep := true
	var on := false

	func _init() -> void:
		effect_callback_type = EFFECT_CALLBACK_TYPE_PRE_OPAQUE

	func _render_callback(_type: int, _data: RenderData) -> void:
		if on:
			eyes.rows = kept.duplicate()
			eyes._rd.texture_update(eyes._tex, 0, kept.to_byte_array())
		elif keep:
			kept = eyes.rows.duplicate()


## Across out: right and up for one who looks along it toward the throat.
func _across() -> Array:
	var up := (Vector3(0.0, 0.0, 1.0) - out.z * out).normalized()
	return [up.cross(out), up]


## Eye v at |l| al in the universe side, that way (out) from the throat's centre, the head turned yaw.
func _put(v: int, al: float, yaw: float) -> void:
	var a := _across()
	var axes := [Vector4(0.0, a[0].x, a[0].y, a[0].z), Vector4(0.0, a[1].x, a[1].y, a[1].z), Vector4(1.0, 0.0, 0.0, 0.0)]
	var l := side * al
	for _i in 5:
		main.place_head(l, out, axes, yaw if side > 0.0 else 180.0 - yaw)
		var head := main.camera.transform
		var hp := main.viewer.head(head.origin.y)
		var way := WormholeSpace.combine(hp[2], (hmd.head * hmd.eyes[v]).origin - head.origin)
		l += side * al - main.space.geodesic(hp[0], hp[1], way.normalized(), way.length(), [])[0]


## Those of KINDS, before an eye on the edge that looks out and one that looks along it.
func _objects(kinds: Array) -> void:
	var sp := main.space
	var a: Vector3 = _across()[0]
	var b: Vector3 = _across()[1]
	var at := func(far: float, x: float, y: float) -> Vector4:
		var p := (sp.Rout + far) * out + x * a + y * b
		return Vector4(p.x, p.y, p.z, side * sp.h)
	var axes := [Vector4(a.x, a.y, a.z, 0.0), Vector4(b.x, b.y, b.z, 0.0)]
	var balls := PackedVector4Array()
	var ball_cols := PackedVector4Array()
	var cubes := PackedVector4Array()
	var cube_axes := PackedVector4Array()
	var cube_cols := PackedVector4Array()
	for spot: Array in [[KINDS[0], 1.5, -0.35, 0.0, Vector4(1, 0, 0, 0.2)], [KINDS[2], 0.05, 1.5, 0.45, Vector4(1, 1, 0, 0.25)]]:
		if spot[0] in kinds:
			balls.append(at.call(spot[1], spot[2], spot[3]))
			ball_cols.append(spot[4])
	for spot: Array in [[KINDS[1], 1.5, 0.35, 0.0, Vector4(0, 0, 1, 0.15)], [KINDS[3], 0.05, 1.5, -0.45, Vector4(1, 0, 1, 0.2)]]:
		if spot[0] in kinds:
			cubes.append(at.call(spot[1], spot[2], spot[3]))
			cube_axes.append_array(axes)
			cube_cols.append(spot[4])
	main.renderer.set_objects(balls, ball_cols, cubes, cube_axes, cube_cols)
	main.renderer.show_scene(KINDS[4] in kinds)
	var points := PackedVector4Array()
	var radii := PackedFloat32Array()
	for i in 20 if KINDS[5] in kinds else 0:
		points.append(at.call(0.5 + 0.1 * i, -0.2 + 0.02 * i, 0.4))
		radii.append(0.03)
	main.renderer.set_beam(0, points, radii, Color(0, 1, 0))
	main.renderer._arrows_shown(main.renderer.gravity_view == 2 and KINDS[6] in kinds)


func _whole(v: int) -> Image:
	var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
	img.convert(Image.FORMAT_RGB8)
	return img


## The picture of eye v in means over 8 x 8 pixels: a thing gone shows there, a jagged edge hardly.
func _shot(v: int) -> Image:
	var img := _whole(v)
	for i in 3:
		img.shrink_x2()
	return img


static func _off(a: Image, b: Image) -> float:
	return a.compute_image_metrics(b, false).mean
