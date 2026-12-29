extends SceneTree
## tools/frame.sh run --bench --pixels, on a simulated headset: the watch proves itself, the flight goes
## through the throat with bodies coming into the curved zone and leaving it, every picture of both eyes is
## watched, and no pixel of them is one the scene can't have. Every body of the zone is drawn, each vertex where
## its light comes from, also where an eye's line to the throat's centre passes by a cube's corner or edge (issue
## #77: such a vertex threw a sharp shape across the view).
##   godot --path . --resolution 160x90 -s res://tests/bench_pixels_test.gd

const U := preload("res://tests/util.gd")
const LIMIT := 450000      # ms
# Of the flight's pictures one in so many: some 270 each way, over the whole lap. The bodies are judged alike both ways, so
# each way draws pictures of its own
const STRIDES := [139, 137]
var main: Main
var hmd
var frames := 0
var flight: BenchPixels
var zone := {}
var least := INF
var most := -INF
var effects := []               # the camera's, before the first flight
var shaders := []               # and the zone's bodies'
var stopping := 0               # frames of the second


func _initialize() -> void:
	var request := FileAccess.open(Bench.ASKED, FileAccess.WRITE)
	request.store_string("--pixels=1")
	request.close()
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	hmd.sensor = false
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	var b := main.bench
	if stopping > 0:
		return _stop(b)
	if frames == 3:
		# what the lenses hide: the top of either eye's picture, black over everything
		var mask := MeshInstance3D.new()
		mask.mesh = QuadMesh.new()
		mask.mesh.size = Vector2(8.0, 1.0)
		var black := StandardMaterial3D.new()
		black.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		black.albedo_color = Color.BLACK
		black.no_depth_test = true
		black.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		black.render_priority = 127
		mask.material_override = black
		mask.position = Vector3(0.0, 0.6 * main.renderer.frustum(0).w + 0.5, -1.0)
		main.camera.add_child(mask)
		main.vis_mask = mask
	if frames == 4:
		effects = main.camera.compositor.compositor_effects.duplicate()
		shaders = main.renderer.zone_mats.map(func(m: ShaderMaterial) -> Shader: return m.shader)
		b.start_if_asked()
		b.quit_after = false
		flight = b.pixels
		flight.settle = 6
		flight.proof_frames = 6         # a picture of each group, the last ones judged too late
		U.check("asked for", flight != null and flight.laps == 1)
	elif frames > 4 and b.running:
		var f: BenchPixels.Flight = flight.flights.back() if not flight.flights.is_empty() else null
		if f:
			flight.stride = STRIDES[f.way]
			if f.drawn >= 60 and f.drawn < 90:
				# someone moves the headset aside, by 17 degrees and 4 cm: the pictures go on as they were to be
				hmd.head *= Transform3D(Basis(Vector3.UP, 0.01), Vector3(0.0007, 0.0, 0.0012))
			if f.drawn > 0:
				zone[main.renderer.zone_count] = true
				least = minf(least, main._head_pose[0])
				most = maxf(most, main._head_pose[0])
	elif frames > 4:
		U.check("the watch is to be trusted", flight.failed == "", flight.failed)
		U.check("both ways", flight.flights.size() == 2)
		_little()
		for f in flight.flights:
			var way: String = BenchPixels.WAYS[f.way]
			flight.stride = STRIDES[f.way]
			for part in [BenchPixels.NAN_PATCH, BenchPixels.UNDRAWN]:
				var pair: Array = f.proof_pictures.get(part, [])
				var there := pair.size() == 2
				for img: Image in pair:
					there = there and _has(img, Color.BLACK if part == BenchPixels.NAN_PATCH else PixelWatch.NOTHING)
				U.check(way + ": the bad picture is kept: " + BenchPixels.PROOF[part], there, str(pair))
			U.check(way + ": every picture of the lap drawn and judged", flight.lacks(f) == "", "%d drawn, %d watched, %d checked, %d vertices, images %s; %s" % [
					f.drawn, f.watched, f.checked, f.vertices, f.images, flight.lacks(f)])
			U.check(way + ": every body where its light comes from", f.off_frames == 0, "wrong in %d pictures, %d images gone, the farthest nodes %s of the size off the surface" % [f.off_frames, f.gone, f.farthest])
			U.check(way + ": no black pixel", f.black_px == 0, str(f.black_px))
			U.check(way + ": no undrawn pixel", f.undrawn_px == 0, str(f.undrawn_px))
			U.check(way + ": both eyes see the red body, near and far", f.unseen_frames == 0, "%s points looked at, %s without it" % [f.marks, f.unseen])
			U.check(way + ": no hole in a body", f.hole_frames == 0, "%d pixels dropped, %d in a picture at most" % [f.dropped_px, f.dropped_most])
		U.check("through the throat", least < -main.space.L and most > main.space.L, "l %.2f to %.2f" % [least, most])
		U.check("bodies come and go", zone.size() > 8, str(zone.size()))
		U.check("the headset gets its pictures back", XRServer.primary_interface == hmd)
		stopping = 1
		main.wear = Main.Wear.new(hmd)
		b.asked = "--pixels"
		b.start_if_asked()
		b.quit_after = false
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false


## Someone puts the headset on in the middle of a second flight: it stops by itself, as by the menu's row, and all is as
## before it.
func _stop(b: Bench) -> bool:
	stopping += 1
	if stopping < 40:
		return false
	if stopping == 40:
		U.check("flying again, the headset moved aside", b.running and b.pixels != null and not b.pixels.done)
	hmd.sensor = true
	if stopping < 44:
		return false
	U.check("stopped: nothing of the flight stays", not b.running and b.pixels == null and not main.hold and main.menu.visible
			and main.camera.compositor.compositor_effects == effects and XRServer.primary_interface == hmd
			and main.renderer.zone_mats.map(func(m: ShaderMaterial) -> Shader: return m.shader) == shaders)
	U.finish(self, hmd)
	return true


## A flight that did not draw every picture, or judge it, or had no bodies of some kind in a round, is not clean.
func _little() -> void:
	var said := []
	flight.stride = STRIDES[0]
	for missing in ["", "drawn", "watched", "checked", "images", "marks"]:
		var f := BenchPixels.Flight.new()
		f.drawn = flight.pictures()
		f.watched = f.drawn
		f.checked = f.drawn
		for i in BenchPixels.ROUNDS.size():
			f.images.append([1, 1, 1, 1])
		f.marks = [1, 1, 0 if missing == "marks" else 1, 1]
		if missing == "marks":
			pass
		elif missing == "images":
			f.images[7][2] = 0
		elif missing != "":
			f.set(missing, f.drawn - 1)
		said.append(flight.lacks(f))
	U.check("a flight of nothing is no clean one", said[0] == "" and said.slice(1).all(func(why: String) -> bool: return why != ""), str(said))


static func _has(img: Image, c: Color) -> bool:
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).is_equal_approx(c):
				return true
	return false
