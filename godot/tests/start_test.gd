extends SceneTree
## The app started with a throat its settings kept, as on the headset, draws what the running app draws once it has
## that throat, pixel for pixel in each eye; exit status 1 on any failure:
##   godot --path . --resolution 160x90 --fixed-fps 60 -s res://tests/start_test.gd
## From both universes, at the edges of the curved zone with one eye out of it and in the throat: the scene's objects as
## light brings them round and through the throat, balls, cubes and a hand's beam the floor cuts; with foveation, and
## without it with the floor's gravity and the field lines. What draws them is told of the throat as the app starts and
## again whenever it changes. Whether it is right too the stereo test says, whose places start with a kept throat
## (tests/curved_check.gd).
## And by then it has compiled all that showing the field lines takes: a pipeline compiled while they are switched on could hold a
## frame up and leave SteamVR at half the rate.

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(256, 256)
# the throats kept: [the cylinder's length, the centre's height], m. The first is the wearer's of issue #350
const KEPT := [[20.19, 1.5], [0.0, 3.4], [Main.LENGTH, -1.5], [50.0, 7.0]]
# where the head is: [what for, l in half cylinders, and that many m more (NAN: as the zone's edge), the way it is turned
# from falling l, degrees right]
const PLACES := [["in A, before the mouth", 1.0, 7.5, 0.0], ["at the zone's edge in A", 1.0, NAN, 45.0], ["in the throat, toward B", 0.5, 0.0, 0.0],
		["in the throat, toward A", -0.5, 0.0, 180.0], ["at the zone's edge in B", -1.0, NAN, 45.0], ["in B, before the mouth", -1.0, -7.5, 180.0]]
const HEIGHT := 1.6                       # m of the head over the floor, or what is nearest to that at its l, half a metre clear
# the bodies: a ball and a cube [so many m ahead of the head, to its right], their centres on the floor, or as far down
# as the throat goes there; the hand's beam from the head's right down through the floor
const AHEAD := [[1.6, -0.5], [2.2, 0.6], [4.5, -0.9], [5.0, 1.2]]
const BODY := 0.3                         # m: their radius, half size
const BEAM := [Vector3(0.25, -0.3, -0.5), Vector3(-0.1, -0.35, -1.0), 24, 0.25]   # from, along (the head's axes), steps, m each
const SETTLE := 3                         # frames from a change to its picture
const SEEN := 1e-3                        # of full brightness, on the mean over an eye's picture: the least they must change it

var main: Main
var hmd


func _initialize() -> void:
	hmd = U.headset(0, 0.0, SIZE)
	_run()


func _run() -> void:
	U.keep_throat(Main.LENGTH, Main.LIFT)
	await _start()
	await _lines_ready()
	var changed := []
	var told := []
	for kept: Array in KEPT:
		main.set_length(kept[0])
		main.set_lift(kept[1])
		main.set_gravity_view(0)
		told.append(_told())
		changed.append(await _look(true))
	for k in KEPT.size():
		main.free()
		U.keep_throat(KEPT[k][0], KEPT[k][1])
		await _start()
		var name := "%.2f m long, its centre at %.2f m" % KEPT[k]
		U.check("started with the throat " + name, is_equal_approx(2.0 * main.space.Lc, KEPT[k][0]) and main.space.lift == KEPT[k][1], main.throat_text())
		var now := _told()
		var other := now.keys().filter(func(who: String) -> bool: return now[who].has(null) or now[who] != told[k][who])
		U.check("%s: every material and pass is told the same of it" % name, now.size() > 0 and other.is_empty(), ", ".join(other))
		var started: Dictionary = await _look(false)
		for what: String in started:
			var off: Dictionary = started[what].compute_image_metrics(changed[k][what], false)
			U.check("%s: %s" % [name, what], off.max == 0.0, "" if off.max == 0.0 else "%.0f of 255 off at most" % off.max)
	U.finish(self, hmd)


func _start() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	main.hold = true
	root.add_child(main)
	await _frames(2 * SETTLE)              # main's first frames try foveation and all it warms up (Main.live_frame)
	main.menu.visible = false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


## The bodies, in the curved zone, and a beam are seen before the field lines are switched on over them for the first time.
func _lines_ready() -> void:
	main.set_length(KEPT[0][0])
	main.set_lift(KEPT[0][1])
	_stand(PLACES[2])
	await _frames(2 * SETTLE)
	var before := FrameRate.compilations()
	var plain := main.renderer.materials().map(func(m: ShaderMaterial) -> Shader: return m.shader)
	main.set_gravity_view(2)
	await _frames(2 * SETTLE)
	var other := main.renderer.materials().filter(func(m: ShaderMaterial) -> bool: return m.shader not in plain)
	U.check("the field lines switched on: all they may hide is drawn by other programs", other.size() == plain.size(), "%d of %d" % [other.size(), plain.size()])
	U.check("... and they were compiled at the start", FrameRate.compilations() == before, "%d new" % (FrameRate.compilations() - before))
	main.set_gravity_view(0)
	var again := main.renderer.materials().map(func(m: ShaderMaterial) -> Shader: return m.shader)
	U.check("... and off: by those that cost no more than if there were none", again == plain)


## What each material and compute pass has of the throat. One the change leaves out may spoil none of the pictures here:
## the tail's height, where the floor hides the images it would cut.
func _told() -> Dictionary:
	var out := {}
	var materials := main.renderer.materials()
	for i in materials.size():
		var has := ["g_space", "g_tabx"].map(materials[i].get_shader_parameter)
		out["%s %d" % [materials[i].shader.resource_path.get_file(), i]] = has
	for pass_: CompositorEffect in [main.foveation, main.renderer.zone_sections]:
		out[pass_.get_script().resource_path.get_file()] = [pass_._space, pass_._tabx]
	return out


## Each eye's picture at every place, by what it is of. parts: check that the scene's objects, the bodies and the beam
## are in it.
func _look(parts: bool) -> Dictionary:
	var out := {}
	for gravity in [false, true]:
		main.set_gravity_view(2 if gravity else 0)
		main.foveation.set_level(0 if gravity else Menu.DEFAULT_FOVEATION)
		for place: Array in PLACES:
			_stand(place)
			var eyes: Array[Image] = await _eyes()
			var without := {}
			if parts:
				main.renderer.show_scene(false)
				without["the scene's objects are"] = await _eyes()
				main.renderer.show_scene(true)
				main.renderer.set_objects(PackedVector4Array(), PackedVector4Array())
				without["the bodies are"] = await _eyes()
				_stand(place)
				main.renderer.set_beam(1, PackedVector4Array(), PackedFloat32Array(), Color.BLACK)
				without["the beam is"] = await _eyes()
			for i in 2:
				var what := "%s, %s, the %s eye" % [place[0], "gravity shown" if gravity else "foveation", "left" if i == 0 else "right"]
				out[what] = eyes[i]
				for part: String in without:
					var by: float = eyes[i].compute_image_metrics(without[part][i], false).mean / 255.0
					U.check("%s: %s seen %s" % [main.throat_text(), part, what], by > SEEN, "%.4f" % by)
	return out


## The head at a place, the bodies and the beam before it.
func _stand(place: Array) -> void:
	var sp := main.space
	var l: float = place[1] * sp.Lc + (signf(place[1]) * (sp.L - sp.Lc) if is_nan(place[2]) else place[2])
	var up := clampf(HEIGHT - sp.lift, 0.5 - sp.r(l), sp.r(l) - 0.5) / sp.r(l)
	var n := Vector3(sqrt(1.0 - up * up), 0.0, up)
	var axes := [Vector4(0.0, 0.0, 1.0, 0.0), Vector4(0.0, -n.z, 0.0, n.x), Vector4(1.0, 0.0, 0.0, 0.0)]
	main.place_head(l, n, axes, place[3])
	var turned := Main._turned(axes, Basis(Vector3.UP, -deg_to_rad(place[3])))
	var bodies: Array[PackedVector4Array] = [PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array(), PackedVector4Array()]
	for i in AHEAD.size():
		var g := _walk(l, n, turned, Vector3(AHEAD[i][1], 0.0, -AHEAD[i][0]))
		# down the sphere there to the floor
		var r := sp.r(g[0])
		var low := clampf(-sp.lift / r, -0.98, 0.98)
		var flat := Vector2(g[1].x, g[1].y).normalized() * sqrt(1.0 - low * low)
		var at := Vector3(flat.x, flat.y, low)
		if i % 2 == 0:
			bodies[0].append(sp.embed(g[0], at))
			bodies[1].append(Vector4(4.0, 0.0, 0.0, BODY))
		else:
			var e1 := at.cross(Vector3(0.0, 0.0, 1.0)).normalized()
			var e2 := at.cross(e1)
			bodies[2].append(sp.embed(g[0], at))
			for e: Vector3 in [e1, e2]:
				bodies[3].append(sp.embed_vector(g[0], at, Vector4(0.0, e.x, e.y, e.z)).normalized())
			bodies[4].append(Vector4(0.0, 4.0, 0.0, BODY))
	main.renderer.set_objects(bodies[0], bodies[1], bodies[2], bodies[3], bodies[4])
	var from := _walk(l, n, turned, BEAM[0])
	var points := PackedVector4Array()
	var radii := PackedFloat32Array()
	for i in BEAM[2] + 1:
		var g := _walk(from[0], from[1], from[2], BEAM[1].normalized() * BEAM[3] * i)
		points.append(sp.embed(g[0], g[1]))
		radii.append(0.02)
	main.renderer.set_beam(1, points, radii, Color(1.0, 0.0, 1.0))


func _walk(l: float, n: Vector3, axes: Array, d: Vector3) -> Array:
	var T := WormholeSpace.combine(axes, d)
	return [l, n, axes] if T.length() == 0.0 else main.space.geodesic(l, n, T.normalized(), T.length(), axes)


func _eyes() -> Array[Image]:
	await _frames(SETTLE)
	var out: Array[Image] = []
	for i in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
		img.convert(Image.FORMAT_RGB8)
		out.append(img)
	return out
