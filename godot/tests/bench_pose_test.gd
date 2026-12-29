extends SceneTree
## The speed check times the same picture whichever way the headset lies: both eyes' pictures of its
## places and of a tilted view of its tour, the line below included, from a level headset and from ones
## turned, tilted, lower and looking aside, and from one that moves in every frame, as on a head. The picture's cost depends on where the view points: 12 degrees
## moved the headset's numbers by 5% (#303).
##   godot --path . --fixed-fps 60 -s res://tests/bench_pose_test.gd [-- shots_prefix]

const U := preload("res://tests/util.gd")
# [the head's pitch up, yaw left, roll in degrees, place, the gaze]
const HEADS := [[0.0, 0.0, 0.0, Vector3(0.0, 1.6, 0.0), Vector3.ZERO],
	[-12.0, 0.0, 0.0, Vector3(0.0, 1.16, 0.0), Vector3.ZERO],
	[35.0, 130.0, -25.0, Vector3(0.7, 0.4, -1.2), Vector3(0.4, -0.2, -1.0)]]
# Rounding moves a pixel right at an edge, up to 0.2% of them where the view along the throat is all edges.
# A tilt of 0.1 degree already changes 1.1% there and 5 to 20% elsewhere.
const MOVED := 0.005            # of the picture
const NOTICED := 8              # of 255

var main: Main
var hmd


func _initialize() -> void:
	hmd = U.headset(1, 0.0, Vector2i(480, 528))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


func _eyes() -> Array[Image]:
	var out: Array[Image] = []
	for i in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), i)
		img.convert(Image.FORMAT_RGB8)
		out.append(img)
	return out


## The share of the picture's pixels that differ, and the most.
func _differ(a: Image, b: Image) -> float:
	var x := a.get_data()
	var y := b.get_data()
	var n := 0
	for i in range(0, x.size(), 3):
		if maxi(absi(x[i] - y[i]), maxi(absi(x[i + 1] - y[i + 1]), absi(x[i + 2] - y[i + 2]))) > NOTICED:
			n += 1
	return 3.0 * n / x.size()


func _run() -> void:
	await main.ready
	var b := main.bench
	main.hold = true
	for i in ceili(60.0 * Main.GAZE_HOLD) + 3:      # the bench's seconds before the first timing are longer
		await process_frame
	b.running = true
	b.saved_length = 2.0 * main.space.Lc
	main.menu.bench_status("замер: место 3 из 19, глаза закрыты")
	var poses := []
	for place: Array in Bench.PLACES:
		poses.append(["", b._put_place.bind(place)])
	for tilted: Array in [["the tour, tilted, ", 6.2, 45.0, 30.0, 20.0], ["the tour, tilted, ", Bench.UNDER_B, 100.0, -30.0, -20.0]]:
		poses.append([tilted[0], func() -> void:
			b._put_place(Bench.PLACES[0])       # the throat as at the start
			b._put(tilted[1], tilted[2], tilted[3], tilted[4])])
	var shots := OS.get_cmdline_user_args()
	for level in [0, 5]:
		main.foveation.set_level(level)
		for i in poses.size():
			var first: Array[Image] = []
			var name := ""
			for k in HEADS.size():
				var h: Array = HEADS[k]
				hmd.head = Transform3D(Basis.from_euler(Vector3(deg_to_rad(h[0]), deg_to_rad(h[1]), deg_to_rad(h[2]))), h[3])
				hmd.gaze = h[4]
				await process_frame     # the headset's pose is known from here on
				await process_frame
				poses[i][1].call()
				name = poses[i][0] + b._name(b.pose[0])
				await process_frame
				await process_frame
				var now := _eyes()
				if shots.size() > 0:
					for e in 2:
						now[e].save_png("%s_%d_%d_%d_%d.png" % [shots[0], level, i, k, e])
				if k == 0:
					first = now
					U.check("%s, foveation %d: something to see" % [name, level], _differ(now[0], _flat(now[0])) > 0.05)
				else:
					var share := maxf(_differ(first[0], now[0]), _differ(first[1], now[1]))
					U.check("%s, foveation %d, head %d: the same picture" % [name, level, k], share <= MOVED, "%.4f%% of the pixels" % (100.0 * share))
			# The pose is put once, as for a segment of the comparison.
			for s in range(1, 5):
				await RenderingServer.frame_post_draw       # the headset's pose is the next frame's
				hmd.head = Transform3D(Basis.from_euler(Vector3(0.05, 0.03, -0.02) * s), Vector3(0.02, 1.6 - 0.01 * s, 0.03 * s))
			await RenderingServer.frame_post_draw
			var now := _eyes()
			var share := maxf(_differ(first[0], now[0]), _differ(first[1], now[1]))
			U.check("%s, foveation %d, a head that moves: the same picture" % [name, level], share <= MOVED, "%.4f%% of the pixels" % (100.0 * share))
	# The tour recovers at the start, over a throat of another height: the floor has moved against it.
	for lift: float in [Bench.FLOOR_ABOVE, Bench.FLOOR_FILLET]:
		var st := b._st(Bench.START, Bench.START, 0.0, 0.0, 0.0, 1.0, "the start", true)
		st.lift = lift
		b.tour.assign([st])
		b.report = BenchReport.new(144)
		b._tour_step(0)
		await process_frame
		await process_frame
		var hp: Array = main.viewer.head(main.camera.transform.origin.y)
		U.check("the tour's start, the centre %.1f m over the floor: the head %.1f m over it" % [lift, Bench.HEAD],
				main.space.lift == lift and absf(main.space.height(hp[0], hp[1]) - Bench.HEAD) < 1e-3, "%.3f m" % main.space.height(hp[0], hp[1]))
	# Opened, the menu is for a wearer who looks: the world stays in the room, and the head turns in it.
	poses[0][1].call()
	main.menu.set_open(true)
	await process_frame
	await process_frame
	var room: Array = main.viewer.frame.duplicate()
	hmd.head = Transform3D(Basis.from_euler(Vector3(0.0, 0.5, 0.0)), Vector3(0.0, 1.6, 0.0))
	await process_frame
	await process_frame
	U.check("with the menu open the world does not turn with the head", main.viewer.frame == room)
	main.menu.set_open(false)
	await process_frame
	await process_frame
	U.check("closed, the pose is back", main.viewer.frame != room)
	b.running = false
	main.hold = false
	U.finish(self, hmd)


## The picture's first pixel all over.
func _flat(img: Image) -> Image:
	var out := Image.create_empty(img.get_width(), img.get_height(), false, Image.FORMAT_RGB8)
	out.fill(img.get_pixel(0, 0))
	return out
