extends SceneTree
## The toys' physics runs after a frame is submitted (Main._drawn), off the time the GPU has to
## draw it. What is drawn must stay what it was with the physics inside the frame, and a late
## frame must neither slow the toys down nor throw them ahead. Nor may they go in jerks, or one frame
## have more of their physics to do than the next.
##   godot --headless --xr-mode off --path . -s res://tests/ahead_test.gd

const U := preload("res://tests/util.gd")
const HZ := 144.0
const FRAMES := 400
var main: Main


func _initialize() -> void:
	main = load("res://main.tscn").instantiate()
	main.xr_name = "none"
	root.add_child(main)


func _process(_delta: float) -> bool:
	if main.renderer == null or not main.is_node_ready():
		return false
	RenderingServer.frame_post_draw.disconnect(main._sched_wrap)      # the frames below are ours
	main.await_pose = false
	_same()
	_lowered()
	_uneven()
	_evenly()
	U.finish(self)
	return true


## One frame as Main runs it. Returns the toys as drawn.
func _frame(delta: float, live: bool) -> Array:
	main.live = live
	main.started_us = Time.get_ticks_usec()
	main.advance(delta, Controls.new())
	var out := []
	for b: BallWorld.Body in main.toys.world.balls + main.toys.world.cubes:
		out.append([b.l, b.n, b.U])
	return out


## Seconds before frame i as OpenXR paces them: a stretch at half rate, then another refresh rate.
func _pace(i: int) -> float:
	return (2.0 if i > 120 and i < 160 else 1.0) / (90.0 if i > 300 else HZ)


func _same() -> void:
	var runs := []
	for live in [false, true]:
		main.toys.spawn()
		main.ahead = -1.0
		main.lead = 0.0
		var drawn := []
		for i in FRAMES:
			drawn.append(_frame(1.0 / HZ, live))
			if live:
				main.step_ahead(1.0 / HZ)
		runs.append(drawn)
	U.check("the throw is drawn the same, frame by frame", runs[0] == runs[1] and runs[0][-1].size() == 10, "%d toys" % runs[0][-1].size())


## The menu's height held with all the game's toys on the throat's floor, then A, which takes it back at a stroke. The headset's
## frames have their physics before the menu is asked, a desktop's after it, and in both the toys are drawn on the floor they
## are over by then, not as it left them when it moved.
func _lowered() -> void:
	var ns := roundi(1e9 / HZ)
	var runs := []
	var deep := 0.0
	var where := ""
	for paced: bool in [false, true]:
		main.set_lift(2.5)
		BenchPlay.new(main).full_set()
		var world := main.toys.world
		var bodies: Array = world.balls + world.cubes
		main.ahead = -1.0
		main.lead = 0.0
		main.rate.trace.begin(0, 0, 0.0, [], 0, 0, 0, 0)
		main.rate.trace.current.paced_ns = ns if paced else 0
		var drawn := []
		for i in FRAMES + 20:
			if i == FRAMES:
				main.lift_to(Main.LIFT)
			elif i < FRAMES and i % 3 == 0:
				main.lift_to(main.chosen_lift() - 0.02)
			drawn.append(_frame(ns / 1e9, true))
			for b: BallWorld.Body in bodies:
				var d := -world._gap([b.l, b.n, BallWorld._carried(b)], b)
				if d > deep:
					deep = d
					where = "%s, the centre at %.2f m" % ["a headset" if paced else "a desktop", main.space.lift]
			main._drawn()
		runs.append(drawn)
	U.check("the throat's height changes: the toys are drawn the same with the physics after the frame", runs[0] == runs[1])
	U.check("... and none in the floor by more than the physics leaves", deep <= 2.0 * BallWorld.SLOP, "%.2f mm on %s" % [1e3 * deep, where])
	main.set_lift(Main.LIFT)


## At each rate of the headset, the clock's jitter too: as many substeps in every frame, and a toy goes as far as the frame lasts.
func _evenly() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 336
	var sp := main.space
	var w := BallWorld.new(sp, {"spheres_A": [], "spheres_B": [], "pillars_A": [], "boxes_B": []})
	w.air = false
	var off := 0.0
	var uneven := []
	for hz: float in FrameRate.FRAME_RATES:
		w.balls.clear()
		var p := sp.point_from_chart(1.0, Vector3(10.0, 6.0, 12.0))
		var b := w.add(p[0], p[1], WormholeSpace.vector_from_chart(1.0, p[1], Vector3(4.0, 0.0, 0.0)), 0.2, Color.WHITE)
		var counts := {}
		for i in roundi(hz):
			var delta := 1.0 / hz + rng.randf_range(-4e-4, 4e-4)
			var x := sp.chart_position(b.l, b.n)
			var v := WormholeSpace.vector_to_chart(1.0, b.n, b.U)
			w.step(delta, [])
			counts[roundi(delta / w.dt)] = true
			off = maxf(off, absf((sp.chart_position(b.l, b.n) - x).x - v.x * delta))
		if counts.size() != 1:
			uneven.append("%.0f Hz: %s" % [hz, counts.keys()])
	U.check("each frame has as many substeps as the next, at any rate", uneven.is_empty(), ", ".join(uneven))
	U.check("a toy goes as far in a frame as the frame lasts", off < 1e-3, "%.2f mm off at most" % (1000.0 * off))


## drop_in counts the seconds the toys have been stepped.
func _uneven() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 160
	main.toys.spawn()
	main.toys.launch_in = -1.0
	main.toys.drop_in = 1e6
	main.ahead = -1.0
	main.lead = 0.0
	main.rate.trace.begin(0, 0, 0.0, [], 0, 0, 0, 0)
	var asked := 0.0
	var worst := 0.0
	var jumps := 0.0
	var before: float = main.toys.drop_in
	var inside := []         # frames that had to step the toys before they were drawn
	for i in FRAMES:
		# with a jitter of the clock and single late frames nobody foresaw
		var delta := (2.0 if i % 37 == 0 else 1.0) * _pace(i) + rng.randf_range(-5e-4, 5e-4)
		var ready: float = main.toys.drop_in
		_frame(delta, true)
		if main.toys.drop_in != ready:
			inside.append(i)
		asked += delta
		worst = maxf(worst, absf(1e6 - main.toys.drop_in - asked))
		jumps = maxf(jumps, absf(before - main.toys.drop_in - delta))
		before = main.toys.drop_in
		main.rate.trace.current.paced_ns = roundi(1e9 * _pace(i + 1))     # the time to the next frame
		main._drawn()
	U.check("the toys keep the frames' time", worst < BallWorld.DT, "%.2f ms apart at most" % (1000.0 * worst))
	U.check("in every single frame too", jumps < BallWorld.DT, "%.2f ms apart at most" % (1000.0 * jumps))
	U.check("only a late frame steps them itself, the rest find them ready", inside.size() > 0
			and inside.all(func(i: int) -> bool: return i % 37 == 0), str(inside))
	main.hold = true
	_frame(1.0 / HZ, true)
	main._drawn()
	U.check("a scene the speed check holds is not stepped", main.ahead < 0.0)
	main.hold = false
	main._drawn()
	U.check("a paced one is", main.ahead > 0.0)
	main.rate.trace.current.paced_ns = 0
	main.ahead = -1.0
	main._drawn()
	U.check("without a pace, as on a desktop, each frame steps itself", main.ahead < 0.0)
	# the menu shows a second's figures once the history has the frame as it was drawn
	main.rate.set_process(true)
	main.rate.t = 1.0
	var seen := []
	main.submitted.connect(func() -> void: seen.append(main.rate.t))
	main._drawn()
	U.check("the history comes before the second's figures", seen == [1.0] and main.rate.t == 0.0, "%s %s" % [seen, main.rate.t])
