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
enum Order { LAST, FIRST, SPLIT }

var main: Main
var hmd
signal uploaded(zone: PackedByteArray, lens: PackedByteArray)
var lens_n := Vector2.ZERO        # the lens list the last frame should give: A's and B's
var sent := [PackedByteArray(), PackedByteArray()]   # what the renderer handed the compute passes last: the zone's bodies, the lens list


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
	_sent()


## What the renderer has for the passes' next frame
func _sent() -> void:
	sent = [main.renderer.zone_sections._bodies_bytes.duplicate(), main.foveation._lens_bytes.duplicate()]


func _read(zone: RID, lens: RID) -> void:
	var rd := RenderingServer.get_rendering_device()
	emit_signal.call_deferred(&"uploaded", rd.buffer_get_data(zone), rd.buffer_get_data(lens))


## What the compute passes really read, after a shrink too: their buffers to the last byte (sizes, axes, colours, cull
## groups, padding), and how many of each sheet's bodies the lens list has.
func _buffers() -> void:
	for i in 3:
		await process_frame
	var r := main.renderer
	RenderingServer.call_on_render_thread(_read.bind(r.zone_sections._bodies, main.foveation._lens))
	var buffers: Array = await uploaded
	if r.zone_count != Vector2i.ZERO:
		U.check("the zone's bodies on GPU are those sent", sent[0].size() == 16 * 4 * FULL and buffers[0] == sent[0])
	U.check("the lens list on GPU is the one sent", sent[1].size() == Foveation.LENS_BYTES and buffers[1] == sent[1])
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


func _changed(before: Image, after: Image, kind: String, mesh_red: Image, mesh_green: Image) -> int:
	var changed := 0
	for y in before.get_height():
		for x in before.get_width():
			if kind == "direct" and absi(x - before.get_width() / 2) < 0.3 * before.get_width():
				continue
			var a := before.get_pixel(x, y)
			var b := after.get_pixel(x, y)
			if a.r <= b.r or b.g <= a.g:
				continue
			if kind == "tail" and mesh_red.get_pixel(x, y) != mesh_green.get_pixel(x, y):
				continue
			changed += 1
	return changed


## By how much of 255 two pictures differ at most, and how many of their pixels by over 2
func _other(a: Image, b: Image) -> Vector2i:
	var p := a.get_data()
	var q := b.get_data()
	var out := Vector2i.ZERO
	if p == q:
		return out
	for i in range(0, p.size(), 3):
		var off := maxi(maxi(absi(p[i] - q[i]), absi(p[i + 1] - q[i + 1])), absi(p[i + 2] - q[i + 2]))
		out = Vector2i(maxi(out.x, off), out.y + int(off > 2))
	return out


## Only the last body's colour changes. The view on B puts its direct image
## outside the lens (x/z = 0.8, the mouth ends at about 0.5). From A the
## same body can only be seen through the lens. In the long cylinder hide the
## tail to distinguish the first images from the distant repetitions.
func _visible(balls: int, curved: bool) -> void:
	var label := "%d balls, %d cubes, foveation %d" % [balls, FULL - balls, main.foveation.level]
	if curved:
		main.place_head(27.4, Vector3.RIGHT, Main.ON_AXIS, 78, -15)
	var shots := []
	# A truncated tile list can still find the last body through the fallback
	# search on a few rays. Move it to the first slot of its kind, keeping the
	# geometry and all depths fixed, to catch partially missing images too.
	for shot in 3:
		var color := Vector4(1, 0, 0, 0.35) if shot == 0 else Vector4(0, 1, 0, 0.35)
		_fill(balls, FULL - balls, curved, color, Order.FIRST if shot == 2 else Order.LAST)
		var pair := []
		for second in [false, true]:
			if curved:
				main.renderer.tail_shown = second
			else:
				var l := main.space.L + 5.0
				main.place_on_axis(l if second else -l, 0 if second else 180)
			pair.append(await _eyes())
		shots.append(pair)
	var kinds := ["mesh", "tail"] if curved else ["direct", "lens"]
	for k in 2:
		for eye in 2:
			var changed := _changed(shots[0][k][eye], shots[1][k][eye], kinds[k], shots[0][0][eye], shots[1][0][eye])
			U.check("%s: last body in %s, eye %d" % [label, kinds[k], eye], changed > 0, "%d pixels" % changed)
			var other := _other(shots[1][k][eye], shots[2][k][eye])
			# (past the zone a texel adds up what bodies cover of it, one after another: the last digit goes by their order, and
			# of three that share a place at once how much is whose. A body left out is off by a hundred there.)
			U.check("%s: same %s after reordering, eye %d" % [label, kinds[k], eye],
					other.x <= 20 and other.y <= 8 if kinds[k] == "lens" else other == Vector2i.ZERO,
					"off by %d of 255 at most, %d pixels by over 2" % [other.x, other.y])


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
