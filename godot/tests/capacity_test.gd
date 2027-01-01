extends SceneTree
## Fill the scene with one kind at a time and with both. Changing which body
## is last must not change its visibility in either eye.
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/capacity_test.gd

const U := preload("res://tests/util.gd")
const FULL := Renderer.BODY_SLOTS
const X := Vector4(1, 0, 0, 0)
const Y := Vector4(0, 1, 0, 0)
const Z := Vector4(0, 0, 1, 0)
const COLOR := Vector4(0.5, 0.6, 0.7, 0.1)
const SHARED := 4                 # pixels
enum Order { LAST, FIRST, SPLIT }

var main: Main
var hmd
signal uploaded(zone: PackedByteArray, lens: PackedByteArray)
var lens_n := Vector2.ZERO        # the lens list the last frame should give: A's and B's
var sent := [PackedByteArray(), PackedByteArray()]   # what the renderer handed the compute passes last: the zone's bodies, the lens list
var zone_c := [PackedVector4Array(), PackedVector4Array()]   # and the centres in the zone, the balls' and the cubes'


func _initialize() -> void:
	var overfull := OS.get_cmdline_user_args().has("overfull")
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	# Fill the last cull group, leaving the target last on sheet B.
	var count := 0
	for obstacles in main.scene.values():
		if obstacles is Array:
			count += obstacles.size()
	for i in Renderer.LENS_MAX - FULL - count + int(overfull):
		main.scene.spheres_A.append([25.0, i, 1.0, 0.1])
	if overfull:
		root.add_child(main)
		return
	# Run the real startup failure separately. A queued quit still allows
	# _process to run once on a partially initialized scene.
	var output := []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--xr-mode", "off",
			"--path", ProjectSettings.globalize_path("res://"), "--quit-after", "2",
			"-s", get_script().resource_path, "--", "overfull"], output, true)
	var log := "".join(output)
	var rejected := code == 1 and log.contains("LENS_MAX") and not log.contains("SCRIPT ERROR")
	U.check("reject a scene with one extra obstacle before play", rejected, "" if rejected else log)
	hmd = U.headset(0, 0.0, Vector2i(640, 640))
	root.add_child(main)
	_run()


func _fill(balls: int, cubes: int, curved: bool, color: Vector4, order := Order.LAST) -> void:
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	var zone := Vector2i.ZERO
	var centres := [PackedVector4Array(), PackedVector4Array()]
	var lens := main.renderer.lens_static_n
	var indices := range(balls + cubes)
	if order == Order.FIRST:
		indices.push_front(indices.pop_back())
	for i: int in indices:
		var last := i == balls + cubes - 1
		var sheet_b := last or i % 2 == 1
		var p := Vector4(7, 1.6, 0, -main.space.h) if last else Vector4(18, i, 0, -main.space.h if sheet_b else main.space.h)
		var inside := curved and (order != Order.SPLIT or i % 2 == 0)
		if inside:
			# Leave more than a diameter between fillers even at the layout's
			# largest pool. Overlapping cube faces would tie in the depth buffer.
			var l := lerpf(32.0, main.space.Lc, float(i) / FULL)
			p = main.space.embed(-32.0 if last else l, Vector3.RIGHT if last else Vector3.LEFT)
			zone[int(i >= balls)] += 1
		else:
			lens[int(sheet_b)] += 1
		if i < balls:
			pos.append(p)
			col.append(color if last else COLOR)
		else:
			cpos.append(p)
			axes.append_array([Y, Z] if inside else [X, Y])
			ccol.append(color if last else COLOR)
		if inside:
			centres[int(i >= balls)].append(p)
	var r := main.renderer
	var old := r.bodies.duplicate()
	var err := r.try_set_objects(pos, col, cpos, axes, ccol)
	if balls + cubes > FULL:
		U.check("overflow rejects the whole frame", err.contains("BODY_SLOTS") and old == r.bodies
				and r.cubes.multimesh.visible_instance_count == 0 and r.balls.multimesh.visible_instance_count == FULL, err)
		return
	var flat := Vector2i(r.balls.multimesh.visible_instance_count, r.cubes.multimesh.visible_instance_count)
	var n := Vector2i(balls, cubes)
	U.check("all bodies reach the intended pass", err == "" and flat + r.zone_count == n
			and r.zone_count == zone and r.bodies.size() == balls + cubes, str([flat, r.zone_count, err]))
	lens_n = lens
	zone_c = centres
	_sent()


## What the renderer has for the passes' next frame
func _sent() -> void:
	sent = [main.foveation._zone_bytes.duplicate(), main.foveation._lens_bytes.duplicate()]


func _read(zone: RID, lens: RID) -> void:
	var rd := RenderingServer.get_rendering_device()
	emit_signal.call_deferred(&"uploaded", rd.buffer_get_data(zone), rd.buffer_get_data(lens))


## What the compute passes really read, after a shrink too: their buffers to the last byte (sizes, axes, colours, cull
## groups, padding), their counts, and the bodies' centres in the order they take them.
func _buffers() -> void:
	for i in 3:
		await process_frame
	var fov := main.foveation
	RenderingServer.call_on_render_thread(_read.bind(fov._zone, fov._lens))
	var buffers: Array = await uploaded
	U.check("the buffers on GPU are what was sent", sent[0].size() == Foveation.ZONE_BYTES and sent[1].size() == Foveation.LENS_BYTES
			and buffers == sent, "%d and %d bytes" % [sent[0].size(), sent[1].size()])
	var zone: PackedByteArray = buffers[0]
	var rows := zone.to_float32_array()
	var n := zone.slice(-16).to_int32_array()
	var centres := [PackedVector4Array(), PackedVector4Array()]
	var sizes := true
	for i in n[0] + n[1]:
		var at := 4 * int(Foveation.LAYOUT.ZONE_BODY) * i
		centres[int(i >= n[0])].append(Vector4(rows[at], rows[at + 1], rows[at + 2], rows[at + 3]))
		sizes = sizes and (rows[at + 4] > 0.0) == (i < n[0]) and (is_equal_approx(absf(rows[at + 4]), COLOR.w) or is_equal_approx(absf(rows[at + 4]), 0.35))
	U.check("the zone's bodies on GPU", Vector2i(n[0], n[1]) == main.renderer.zone_count and centres == zone_c and sizes, str(n))
	var counts: PackedFloat32Array = buffers[1].slice(-16).to_float32_array()
	U.check("the lens list's sheets on GPU", Vector2(counts[0], counts[1]) == lens_n, "%s, %s" % [counts, lens_n])


func _eyes() -> Array:
	for i in 3:
		await process_frame
	var result := []
	for eye in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), eye)
		img.convert(Image.FORMAT_RGB8)
		result.append(img)
	return result


func _changed(before: Image, after: Image, kind: String) -> int:
	var changed := 0
	for y in before.get_height():
		for x in before.get_width():
			if kind == "direct" and absi(x - before.get_width() / 2) < 0.3 * before.get_width():
				continue
			var a := before.get_pixel(x, y)
			var b := after.get_pixel(x, y)
			if a.r <= b.r or b.g <= a.g:
				continue
			changed += 1
	return changed


## How many pixels are another colour by up to two of a channel's 256 levels, and how many by more. In the curved zone not of those on the line where light
## winds round the cylinder for ever: past half a kilometre a depth buffer of 24 bits has two bodies half a metre apart at one depth, and either may stay.
## (And a pixel on the border of two spans of rays, zone_cell.gdshaderinc's zone_past, is of both, to the last digits: at a cube's edge the two may take another face each.
## One or two are there: SHARED)
func _off(a: Image, b: Image, curved: bool, eye: int) -> Vector2i:
	var size_ := Vector2(a.get_size())
	var e := main.renderer.space_eyes.rows.slice(20 * eye)
	var line := (U.FRUSTUM_0.y - U.FRUSTUM_0.x) / size_.x          # a pixel of it
	var x := a.get_data()
	var y := b.get_data()
	var size := x.size() / (a.get_width() * a.get_height())
	var out := Vector2i.ZERO
	for p in a.get_width() * a.get_height():
		var most := 0
		for c in size:
			most = maxi(most, absi(x[size * p + c] - y[size * p + c]))
		if curved and most > 0:
			var at := (Vector2(p % a.get_width(), p / a.get_width()) + Vector2(0.5, 0.5)) / size_
			var ray := Vector3(lerpf(U.FRUSTUM_0.x, U.FRUSTUM_0.y, at.x), lerpf(U.FRUSTUM_0.w, U.FRUSTUM_0.z, at.y), -1.0).normalized()
			if absf(ray.dot(Vector3(e[4], e[8], e[12]))) < line:
				continue
		out += Vector2i(int(most > 0 and most < 3), int(most > 2))
	return out


## Only the last body's colour changes. The view on B puts its direct image
## outside the lens (x/z = 0.8, the mouth ends at about 0.5). From A the
## same body can only be seen through the lens. In the long cylinder it is in the zone.
func _visible(balls: int, curved: bool) -> void:
	var label := "%d balls, %d cubes, foveation %d" % [balls, FULL - balls, main.foveation.level]
	if curved:
		main.place_head(27.4, Vector3.RIGHT, Main.ON_AXIS, 78, -15)
	var shots := []
	# Move it to the first slot of its kind, keeping the geometry and all depths fixed, to catch
	# partially missing images too.
	for shot in 3:
		var color := Vector4(1, 0, 0, 0.35) if shot == 0 else Vector4(0, 1, 0, 0.35)
		_fill(balls, FULL - balls, curved, color, Order.FIRST if shot == 2 else Order.LAST)
		var pair := []
		for second in ([false] if curved else [false, true]):
			if not curved:
				var l := main.space.L + 5.0
				main.place_on_axis(l if second else -l, 0 if second else 180)
			pair.append(await _eyes())
		shots.append(pair)
	var kinds := ["zone"] if curved else ["direct", "lens"]
	for k in kinds.size():
		for eye in 2:
			var changed := _changed(shots[0][k][eye], shots[1][k][eye], kinds[k])
			U.check("%s: last body in %s, eye %d" % [label, kinds[k], eye], changed > 0, "%d pixels" % changed)
			var off := _off(shots[1][k][eye], shots[2][k][eye], curved, eye)
			U.check("%s: same %s after reordering, eye %d" % [label, kinds[k], eye], (curved or off.x == 0) and off.y <= (SHARED if curved else 0), "%d pixels by a level or two, %d by more" % [off.x, off.y])


func _run() -> void:
	for i in 12:
		await process_frame
	main.menu.visible = false
	main.hold = true
	var r := main.renderer
	U.check("startup reserves a slot for each actual grip and every toy", main.hands.list.size() == 2
			and Main.PLAY_BODIES == BallWorld.MAX_BALLS + BallWorld.MAX_CUBES + main.hands.list.size()
			and r.capacity_error(Main.PLAY_BODIES) == "")
	U.check("no room for an extra moving body", r.capacity_error(FULL + 1).contains("BODY_SLOTS"))
	_fill(FULL - 1, 0, false, COLOR)
	_fill(FULL, 0, false, COLOR)
	_fill(FULL, 1, false, COLOR)
	_fill(0, FULL, false, COLOR)
	var empty := PackedVector4Array()
	var error := r.try_set_objects(empty, empty, PackedVector4Array([X]), PackedVector4Array([Y]), PackedVector4Array([COLOR]))
	U.check("incomplete axes reject the whole frame", error.contains("axes") and r.bodies.size() == FULL)
	for curved in [false, true]:
		if curved:
			main.set_length(Bench.LONG)
		for level in [0, 5]:
			main.foveation.set_level(level)
			for balls in [FULL, FULL - BallWorld.MAX_CUBES, 0]:
				await _visible(balls, curved)
		await _buffers()
	# Switch half of each kind back to flat. The cube offset and both lists change.
	_fill(FULL - BallWorld.MAX_CUBES, BallWorld.MAX_CUBES, true, COLOR, Order.SPLIT)
	await _buffers()
	# without the static bodies, and with them again
	for shown in [false, true]:
		r.show_scene(shown)
		lens_n += r.lens_static_n * (1.0 if shown else -1.0)
		sent[1] = main.foveation._lens_bytes.duplicate()
		await _buffers()
	U.finish(self, hmd)
