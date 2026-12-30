extends SceneTree
## The speed check (bench.gd) on the desktop, with short timings: it goes through every place each
## way of VARIANTS (the head there: over the floor as high as standing, or on the axis; the
## cube before the eyes drawn in its own; the long throat's ways at its places only), the toys at their
## start throughout, logs a line per place, and gives back the foveation, the cube, the tail, the
## toys and where the viewer stood. The menu has its row; the file Bench.ASKED starts it, once. Before
## that, one started from the row is stopped from it by the buttons' keys in the middle of the long throat
## (_stopping): all is as it was, and what the menu saved meanwhile is the wearer's own. In a small window: nothing here looks at
## the picture, and what is timed is the speed check's own flow (a frame costs by its pixels).
##   godot --path . --resolution 160x90 --fixed-fps 30 -s res://tests/bench_test.gd

const U := preload("res://tests/util.gd")

const LIFT := 4.6               # m: the throat's height before the check

var main: Main
var frames := 0
var pose_before: Array
var toys_before: Array          # the toys' balls and cubes before (the check puts them at their start)
var started := false


func check(name: String, good: bool, got: Variant = "") -> void:
	U.check(name, good, str(got))


## How far the head is from a place of Bench.PLACES: on the axis, from (l, +x); standing, from
## Bench.HEAD straight up from the floor's chart point.
func _off_place(where: Variant) -> float:
	var sp: WormholeSpace = main.space
	var hp := main.viewer.head(main.camera.transform.origin.y)
	var there := [main.bench._axis_l(where), Vector3(1.0, 0.0, 0.0)] if where is float and not is_inf(where) else []
	if there.is_empty():
		var at: Vector3 = Vector3(main.START_POS.x, main.START_POS.y, 1.0) if where is float else where
		var p := sp.floor_point(at.z, Vector2(at.x, at.y))
		there = sp.geodesic(p[0], p[1], sp.floor_normal(p[0], p[1]), Bench.HEAD, [])
	return (sp.embed(hp[0], hp[1]) - sp.embed(there[0], there[1])).length()


## The cubes the renderer draws (out in a flat universe or in the curved zone).
func _cubes() -> int:
	return main.renderer.bodies.filter(func(x: Array) -> bool: return x[0] == "cube").size()


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	U.store(ProjectSettings.globalize_path(Bench.ASKED), "")
	root.add_child(main)


func _row(key: String) -> String:
	for r in main.menu.rows:
		if r.key == key:
			return main.menu.labels[main.menu.rows.find(r)][1].text + ("" if r.enabled() else " (off)")
	return ""


func _back(when: String) -> void:
	var b := main.bench
	var p := main.get_pose()
	check(when + ": back where it stood, free to move", absf(p[0] - pose_before[0]) < 1e-4 and p[1].is_equal_approx(pose_before[1])
			and p[2][2].is_equal_approx(pose_before[2][2]) and not main.hold and main.held_head.is_empty(), "l %.3f" % p[0])
	check(when + ": no cube before the eyes, nor the hands' balls", not b.near and not b.hand_balls and _cubes() == main.toys.world.cubes.size())
	check(when + ": no bodies in the throat", not b.throat and not b.throat_fixed)
	check(when + ": the throat's length and height back", is_equal_approx(2.0 * main.space.Lc, Main.LENGTH) and main.space.lift == LIFT, main.throat_text())
	check(when + ": the foveation back (off)", main.foveation.level == 0 and not main.foveation.enabled)
	check(when + ": the tail drawn again, with its strips", main.renderer.tail_shown and main.renderer.tail_strips)
	var toys_after: Array = main.toys.world.balls.duplicate() + main.toys.world.cubes.duplicate()
	check(when + ": the full world back as it was", toys_after == toys_before and main.renderer.bodies.size() == toys_before.size(),
			"%d of %d" % [toys_after.size(), toys_before.size()])


## Started and stopped by the menu's row, from its frame f on, with the gravity's floor shown.
func _stopping(f: int) -> void:
	var b := main.bench
	var m := main.menu
	match f:
		0:
			main.set_gravity_view(1)
			m.set_open(true)
			m.select("length")
			m.press()       # chosen, and so kept
			m.select("bench")
			check("the row starts it", _row("bench") == "замерить", _row("bench"))
			U.key(KEY_ENTER, true)
		2:
			U.key(KEY_ENTER, false)
			check("running, the menu closed, the line below says how to stop it", b.running and main.hold and not m.open
					and m.strip_label.text.contains(Menu.BENCH_STOP), m.strip_label.text)
			# the comparison at its dearest: the long throat, everything drawn, the field lines
			var low := b.preparing.filter(func(p: Vector2i) -> bool: return b._lift_of(b.PLACES[p.x]) != Main.LIFT)
			check("each floor's program for the lowered throat runs before the timing", low.map(func(p: Vector2i) -> Array:
					return [b.variants[p.y].foveation > 0, b.variants[p.y].lines]) == [[false, false], [true, false], [true, true]], str(low))
			b.preparing.clear()
			b.phase = "segments"
			for i in b.plan.size():
				if b._long(b.PLACES[b.plan[i].x]) and b.variants[b.plan[i].y].lines:
					b._begin(i)
					break
			m.cursor = 0
			U.key(KEY_M, true)
		4:
			U.key(KEY_M, false)
			check("the long throat, the field lines", is_equal_approx(2.0 * main.space.Lc, Bench.LONG) and main.renderer.gravity_view == 2)
			check("opened in the middle: its row picked, to stop it", m.open and m.picked() == "bench" and _row("bench") == "остановить", _row("bench"))
			# a row that works while it runs
			m.select("strip")
			m.press()
		5:
			m.press()
			check("settings changed meanwhile: the throat's length kept is the wearer's",
					is_equal_approx(U.kept(main, "throat", "length", 0.0), Main.LENGTH), "%.2f m" % U.kept(main, "throat", "length", 0.0))
			m.select("bench")
			U.key(KEY_ENTER, true)
		7:
			U.key(KEY_ENTER, false)
			_back("stopped")
			check("stopped: the gravity's floor again", main.renderer.gravity_view == 1)
			check("stopped: the menu says so, ready for another", not b.running and m.open and m.bench_text == "Замер остановлен"
					and _row("bench") == "замерить", "%s, %s" % [m.bench_text, _row("bench")])
			m.set_open(false)
			main.set_gravity_view(0)


func _process(_d: float) -> bool:
	frames += 1
	var b: Bench = main.bench
	if frames == 3:
		check("the menu has the speed check's row", _row("bench") != "")
		check("the file asking for a check is gone before it starts: a start cut short leaves none to the next",
				b.asked == "" and not b.running and not FileAccess.file_exists(Bench.ASKED))
		main.set_lift(LIFT)
		main.place(Vector3(9.0, 1.0, 0.0), Vector3(-1.0, 0.2, 0.0))
		pose_before = main.get_pose()
		# a ball let go in the throat, as the demo's drop does: the check takes it away while it runs
		main.toys.drop()
		var world := main.toys.world
		for i in BallWorld.MAX_BALLS - world.balls.size():
			main.toys.ball_on_floor(1, Vector2(16, i), 0.2, Color.WHITE)
		for i in BallWorld.MAX_CUBES - world.cubes.size():
			main.toys.cube_on_floor(1, Vector2(18, i), 0.2, 0, Color.WHITE)
		toys_before = main.toys.world.balls.duplicate() + main.toys.world.cubes.duplicate()
		b.warm = 0.1
		b.time = 0.2
	if frames >= 4 and frames < 15:
		_stopping(frames - 4)
	if frames == 15:
		b.start_if_asked()
		started = true
		check("running as the file asked at the start, to quit after it", b.running and b.quit_after)
		b.quit_after = false    # the checks below run after it
		b.start_if_asked()      # a second ask while it runs: none here, and it keeps going
		check("running", b.running)
		print("variants: ", b.variants.map(func(v: Bench.Setup) -> String: return v.label))
		return false
	if started:
		if b.running and b.step >= 0:
			var place: Array = b.PLACES[b.plan[b.step].x]
			var miss := _off_place(place[0])
			if not miss <= 1e-3:      # also NaN
				check("at the place being timed", false, "%s: %.4f m off" % [b._name(b.pose[0]), miss])
				started = false
			# the l the log's lines give the place
			var l: float = main.viewer.head(main.camera.transform.origin.y)[0]
			if place[0] is float and not is_inf(place[0]) and not absf(b.pose[0] - l) <= 1e-3:
				check("the place named as it is", false, "%s: the head at %.2f m" % [b._name(b.pose[0]), l])
				started = false
			if not is_equal_approx(2.0 * main.space.Lc, b._length_of(place)) or main.space.lift != b._lift_of(place):
				check("the place's throat", false, "%.2f m, not %.2f, the centre at %.2f m, not %.2f"
						% [2.0 * main.space.Lc, b._length_of(place), main.space.lift, b._lift_of(place)])
				started = false
			var v := b.variants[b.plan[b.step].y]
			var count := main.toys.world.balls.size() + main.toys.world.cubes.size()
			count += 2 * int(v.hands) + 2 * int(v.throat) + int(v.near)
			if main.renderer.bodies.size() != count:
				check("all benchmark extras and starting bodies drawn", false, [b.step, count, main.renderer.bodies.size()])
				started = false
			# the cube before the eyes, and the throat's (its own check, below) with it in all at once
			if b.near != v.near or (b.near and _cubes() != main.toys.world.cubes.size() + 1 + (1 if b.throat else 0)):
				check("the segment's cube before the eyes", false, b.plan[b.step].y)
				started = false
			if b.throat != v.throat or (b.throat and main.renderer.zone_count.y < 1):
				check("the segment's ball and cube in the throat", false, b.plan[b.step].y)
				started = false
			if main.renderer.tail_shown != v.tail or main.renderer.tail_strips != v.strips:
				check("the segment's tail and its strips", false, b.plan[b.step].y)
				started = false
			if b.hand_balls != v.hands:
				check("the segment's hands' balls", false, b.plan[b.step].y)
				started = false
			if v.long and not b._long(place):
				check("the long throat's ways at its places only", false, b.plan[b.step].y)
				started = false
			if main.toys.world.balls.size() != (b.IN_THROAT[0].size() if place.size() > 5 else main.toys.BALLS_A.size() + 1) or main.toys.drop_in >= 0.0 or main.toys.launch_in >= 0.0:
				check("the toys at their start, without the throw and the drop", false, main.toys.world.balls.size())
				started = false
			if main.foveation.level != v.foveation or main.foveation.enabled != (v.foveation > 0):
				check("the segment's foveation", false, "%d %s" % [main.foveation.level, main.foveation.enabled])
				started = false
		if not b.running:
			check("finished", true, "%d frames" % frames)
			var all_timed := true
			for i in b.results.size():
				for k in b.variants.size():
					var want := 0 if b.variants[k].long and not b._long(b.PLACES[i]) else (2 if b.variants.size() > 1 else 1)
					var times: Array = b.results[i][k]
					all_timed = all_timed and times.size() == want and times.all(func(ms: float) -> bool: return ms > 0.0)
			check("every segment timed", all_timed, "%d variants" % b.variants.size())
			check("each way of VARIANTS", b.variants.size() == b.VARIANTS.size())
			_back("done")
			b.start_if_asked()
			check("asked once, run once", not b.running)
			check("the menu shows the foveation's result and the tail's", main.menu.bench_text.contains("фовеация")
					and main.menu.bench_text.contains("хвост") and main.menu.bench_text.contains("при сильнейшей фовеации")
					and main.menu.bench_text.contains("без полосок") and main.menu.bench_text.contains("мячи рук")
					and main.menu.bench_text.contains("силовые линии") and main.menu.bench_text.contains("всё сразу"), main.menu.bench_text)
			U.finish(self)
			return true
	if Time.get_ticks_msec() > 600_000:
		check("finished in 10 minutes", false)
		U.finish(self)
		return true
	return false
