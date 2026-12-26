extends "res://tests/curved_check.gd"
## tools/repeats.sh runs one private project per mesh limit. Use the same
## multiview camera, scene dump and body colours as the independent stereo check.
## Time complete draws before reading back either eye. No OpenXR or real headset.

const CASES := ["held", "middle", "rings", "aligned", "far", "fillet", "outside"]
const WARM := 30
var angles := BenchAngles.new()
var steps := []
var out: String
var count: int
var start: int
var samples := []
var label: String
var level: int
var control := ""
var hemispheres: Array[MultiMeshInstance3D] = []


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	out = args[0]
	count = int(args[1])
	hmd = U.headset(1, 0.0, Vector2i.ONE * int(args[2]))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)
	for name: String in CASES:
		for fov in [0, Foveation.LEVELS.size()]:
			steps.append([name, fov])
	if args.has("reverse"):
		steps.reverse()


func _place() -> void:
	# Two hand-sized balls and a nearby cube, a ring at intermediate
	# separation, then the long throat's heavy views and returning rays.
	var p := {"group": label, "l": BenchAngles.POINT, "yaw": 90, "pitch": -15, "gaze": 0,
			"balls": 0, "cube": BenchAngles.FAR, "polar": 0, "tail": true}
	match label:
		"held":
			p.balls = 2
			p.cube = BenchAngles.HELD
		"middle":
			p.along = 8.0
		"rings":
			p.balls = 3
		"aligned":
			p.balls = 5
			p.cube = BenchAngles.HELD
			p.yaw = 78
			p.gaze = 12
		"far":
			# One box in the opposite fillet, over the join with the flat sheet.
			p.along = p.l + main.space.L
			p.polar = 4.5
		"fillet", "outside":
			# Just past the antipode on our own fillet. Centring the box on
			# the axis lets image zero hide almost all returning rays past pi.
			p.l = main.space.Lc + 1.0 if label == "fillet" else main.space.L + 0.6
			p.yaw = 45
			p.along = p.l - (main.space.Lc + 0.95)
			p.polar = 188
	angles._place(main, p)
	hmd.gaze = angles.direction
	main.renderer.tail_shown = true
	var pos := PackedVector4Array()
	var col := PackedVector4Array()
	var cpos := PackedVector4Array()
	var axes := PackedVector4Array()
	var ccol := PackedVector4Array()
	for ball: Array in angles.bodies.balls:
		pos.append(ball[0])
		col.append(Vector4(4, 0, 0, ball[1].w))
	for cube: Array in angles.bodies.cubes:
		cpos.append(cube[0])
		axes.append(cube[1])
		axes.append(cube[2])
		ccol.append(Vector4(0, 4, 0, cube[3].w))
	_objects = [pos, col, cpos, axes, ccol]
	main.renderer.set_objects(pos, col, cpos, axes, ccol)
	U.check(label + ": all bodies in zone", main.renderer.zone_count == Vector2i(p.balls, 1))


func _next() -> bool:
	if steps.is_empty():
		U.finish(self, hmd)
		return true
	var step: Array = steps.pop_front()
	label = step[0]
	level = step[1]
	control = ""
	_place()
	samples.clear()
	start = Engine.get_process_frames()
	return false


## At K=1 a box straddling the eye's l can get a sector from pole to
## pole. Its two vertex rows then project onto just two points. Repeat the
## box's draw with all directions covered, leaving the ray solver and the
## other bodies alone. Two hemispheres give the fan a row at the equator.
func _cover_box() -> void:
	var renderer := main.renderer
	var box: Vector4 = _objects[2][0]
	var slot := renderer.zone_count.x
	var i := Renderer.ZONE_IMAGES
	for side in 2:
		var data := Image.create_empty(i + 4, slot + 1, false, Image.FORMAT_RGBAF)
		data.set_pixel(i, slot, Color(box.x, box.y, box.z, 1))
		data.set_pixel(i + 1, slot, Color(side * PI / 2, (side + 1) * PI / 2, PI, 0))
		data.set_pixel(i + 2, slot, Color(0, 1, 0, 0))
		var cull := Texture2DArray.new()
		U.check("hemisphere texture", cull.create_from_images([data, data]) == OK)
		var mat := renderer.tail_mat.duplicate() as ShaderMaterial
		mat.set_shader_parameter("zone_cull", cull)
		mat.set_shader_parameter("tail_strips_on", false)
		var draw := renderer.tail.duplicate() as MultiMeshInstance3D
		draw.material_override = mat
		renderer.tail.get_parent().add_child(draw)
		hemispheres.append(draw)


func _process(_delta: float) -> bool:
	frames += 1
	if frames < 7:
		return false
	if frames == 7:
		main.hold = true
		main.menu.visible = false
		main.renderer.show_scene(false)
		main.set_length(Bench.LONG)
		return _next()
	var prefix := "%s/%s-%d" % [out, label, level]
	if not control.is_empty():
		if Engine.get_process_frames() >= start + 5:
			U.save_eyes(main, prefix, control)
			for draw in hemispheres:
				draw.queue_free()
			hemispheres.clear()
			return _next()
		return false
	# FakeHMD publishes the new gaze on the next XR update. Recentre only
	# after that, or GAZE_SLACK remembers the previous pose in reverse order.
	if Engine.get_process_frames() == start + 4:
		main.foveation.set_level(level)
	if Engine.get_process_frames() - start > WARM + 3 * count + 30:
		U.check("missing GPU samples for " + prefix, false)
		U.finish(self, hmd)
		return true
	var m := main.rate.measured
	if not m or m.sim < start + WARM:
		return false
	if not m.zone.has("lists") or m.zone.has("tail") != (level > 0) or main.renderer.tail.visible != (level == 0):
		U.check("wrong rendering passes for " + prefix, false)
		U.finish(self, hmd)
		return true
	samples.append([m.sim, m.draw, m.rd, m.gpu_ms, m.parts[3], m.parts[4], m.zone.get("tail", 0.0)])
	if samples.size() < count:
		return false
	var rd := RenderingServer.get_rendering_device()
	var record := {"case": label, "level": level, "images": Renderer.ZONE_IMAGES,
		"textures": rd.get_memory_usage(RenderingDevice.MEMORY_TEXTURES),
		"buffers": rd.get_memory_usage(RenderingDevice.MEMORY_BUFFERS), "samples": samples}
	var f := FileAccess.open(prefix + ".timing", FileAccess.WRITE)
	f.store_string(JSON.stringify(record))
	print("measured ", prefix, " K=", Renderer.ZONE_IMAGES)
	_dump(prefix + ".json")
	if not OS.get_cmdline_user_args().has("reverse"):
		U.save_eyes(main, prefix, "app")
		if label == "rings" and OS.get_cmdline_user_args().has("baseline"):
			main.renderer.tail_shown = false
			control = "no_tail"
		elif Renderer.ZONE_IMAGES == 1 and level == 0:
			_cover_box()
			control = "unbounded"
		if not control.is_empty():
			start = Engine.get_process_frames()
			return false
	return _next()
