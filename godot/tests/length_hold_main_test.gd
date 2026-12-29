extends SceneTree
## The menu's row «длина горла» held in the headset with toys in the throat: no frame may be late for
## its scripts at 144 Hz. The left controller's D-pad right to the longest throat, then left to the
## shortest, through the headset's code path (tests/fake_hmd.gd). Exit status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 144 -s res://tests/length_hold_main_test.gd
## The time is everything the app's scripts do in a frame: from before main's _process to after the
## last node's, and again once the frame is submitted (Main._drawn), without the drawing in between.
## Nothing paces these frames, so the toys' physics is in the first part. Time the thread was ready
## to run but had no processor is the machine's, not the app's: the kernel counts it (schedstat
## below) and it is taken off. All else stays in, work, sleep and waits for locks, and the test
## first makes sure of that with delays of its own.
## A disk is fast here and slow on the Frame, where the settings written as the row was let go took
## 4 ms more of that frame: the main thread may write no file at all then (the kernel's count, io
## below).
## The times are this machine's, not the headset's: tools/frame.sh measures those.

const U := preload("res://tests/util.gd")
const RATE := 144.0             # --fixed-fps above
const BUSY := 1000.0 / RATE       # ms: a whole frame. Scripts that long are late whatever the drawing takes
const PAUSE := 1.0              # s held on at either end, and let go after it

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var before := PackedInt64Array([0, 0])
var wrote := 0                  # this thread's writes by then (_writes)
var last := {}                  # the last frame (_after)
var frames: Array[Dictionary] = []   # those since the row was first held


## A node processed before all the others or after them.
class Stamp:
	extends Node
	var note: Callable

	func _init(priority: int, f: Callable) -> void:
		process_priority = priority
		note = f

	func _process(_delta: float) -> void:
		note.call()


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(64, 64))
	left = U.controller(&"left_hand")
	right = U.controller(&"right_hand")
	for t: XRControllerTracker in [left, right]:
		for pose: StringName in [&"aim", &"grip"]:
			t.set_pose(pose, Transform3D(Basis.IDENTITY, Vector3(-0.2 if t == left else 0.2, 1.1, -0.3)),
					Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	root.add_child(Stamp.new(-1000, _start))
	RenderingServer.frame_post_draw.connect(_start)     # before main's
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	root.add_child(Stamp.new(1000, _after))
	_run()


## The time and how long this thread has been ready to run without a processor, us.
static func _clock() -> PackedInt64Array:
	var waited := _waited()
	while true:
		var now := Time.get_ticks_usec()
		var again := _waited()
		if again == waited:
			return PackedInt64Array([now, waited])
		waited = again          # it lost the processor in between: the two do not belong together
	return PackedInt64Array()


## The kernel's second number, ns. 0 without its file (no CONFIG_SCHED_INFO): the machine's delays
## count too then.
static func _waited() -> int:
	var f := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ)
	return f.get_line().get_slice(" ", 1).to_int() / 1000 if f else 0


## This thread's calls that write to a file so far.
static func _writes() -> int:
	var f := FileAccess.open("/proc/thread-self/io", FileAccess.READ)
	while f:
		var line := f.get_line()
		if line.begins_with("syscw: ") or line == "":
			return line.to_int()
	return 0


func _start() -> void:
	wrote = _writes()
	before = _clock()


## What the scripts did since _start, to the last frame's.
func _count() -> void:
	var now := _clock()
	var waited := (now[1] - before[1]) / 1000.0
	last.own += (now[0] - before[0]) / 1000.0 - waited
	last.waited += waited
	last.writes += _writes() - wrote


func _after() -> void:
	last = {"own": 0.0, "waited": 0.0, "writes": 0, "parts": main.parts_ms.duplicate(),
			"length": 2.0 * main.space.Lc, "building": main.renderer._lines_task >= 0, "in_zone": main.renderer.zone_count}
	_count()
	frames.append(last)


func _wait(seconds: float) -> void:
	for i in roundi(seconds * RATE):
		await process_frame


## The D-pad held that way until the length is end, and on for PAUSE, then let go.
func _hold(button: StringName, end: float) -> void:
	left.set_input(button, true)
	for i in roundi(8.0 * RATE):        # more than it takes from end to end (Menu.LENGTH_RATE)
		await process_frame
		if is_equal_approx(2.0 * main.space.Lc, end):
			break
	U.check("held, the length gets to %.0f m" % end, is_equal_approx(2.0 * main.space.Lc, end), "%.3f m" % (2.0 * main.space.Lc))
	await _wait(PAUSE)
	var from := frames.size()
	left.set_input(button, false)
	await _wait(PAUSE)
	var writes := 0
	for f in frames.slice(from):
		writes += f.writes
	U.check("let go, the main thread writes to no file", writes == 0, "%d writes" % writes)
	U.check("and the length is kept", is_equal_approx(Menu.saved_length(-1.0), end), "%.3f m" % Menu.saved_length(-1.0))


func _run() -> void:
	await _wait(0.2)
	RenderingServer.frame_post_draw.connect(_count)     # after main's, connected as it got ready
	await _delays()
	var sp := main.space
	for i in 3:
		main.toys.world.add((0.6 - 0.5 * i) * sp.Lc, Vector3(0.75, 0.1 * i, 0.66).normalized(), Vector4.ZERO, 0.3, Color.RED)
		var n := Vector3(0.6, 0.5 - 0.4 * i, 0.62).normalized()
		var e := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
		var g := n.cross(e)
		main.toys.world.add_cube((-0.6 + 0.5 * i) * sp.Lc, n, Vector4.ZERO,
				[Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, g.x, g.y, g.z), Vector4(1.0, 0.0, 0.0, 0.0)], Vector3.ZERO, 0.25, Color.GREEN)
	main.set_gravity_view(2)
	main.menu.set_open(true)
	U.check("the menu has the throat's length", main.menu.select("length"))
	await _wait(0.2)
	frames.clear()
	await _hold(&"dpad_right", WormholeSpace.LENGTH_MAX)
	await _hold(&"dpad_left", 0.0)
	var until := Time.get_ticks_msec() + 10000
	while main.renderer.lines_stale() and Time.get_ticks_msec() < until:
		await process_frame
	_report()
	U.finish(self, hmd, [left, right])


## The measurement notices a delay of BUSY in the scripts, whether they sleep or work.
func _delays() -> void:
	var sleep := func() -> void: OS.delay_usec(int(BUSY * 1000.0))
	var work := func() -> void:
		var from := _clock()
		var now := from
		while now[0] - from[0] - (now[1] - from[1]) < BUSY * 1000.0:
			now = _clock()
	for d: Array in [["asleep", sleep], ["at work", work]]:
		main.drive = func(delta: float) -> void:
			main.live_frame(delta)
			d[1].call()
		await process_frame
		main.drive = main.live_frame
		U.check("the measurement notices %.1f ms %s" % [BUSY, d[0]], last.own >= BUSY, _text(last))
	main.submitted.connect(sleep, CONNECT_ONE_SHOT)
	await process_frame
	U.check("the measurement notices %.1f ms asleep once the frame is submitted" % BUSY, last.own >= BUSY, _text(last))
	main.drive = func(delta: float) -> void:
		main.live_frame(delta)
		FileAccess.open("user://length_hold", FileAccess.WRITE).store_string("written")
	await process_frame
	main.drive = main.live_frame
	U.check("the measurement notices a file written", last.writes > 0, "%d writes" % last.writes)


func _text(f: Dictionary) -> String:
	var parts := PackedStringArray()
	for i in Main.PARTS.size():
		parts.append("%s %.1f" % [Main.PARTS[i], f.parts[i]])
	return "%.1f ms and %.1f without a processor, at %.1f m, main's parts by the clock: %s" % [f.own, f.waited, f.length, ", ".join(parts)]


func _report() -> void:
	var slid := 0
	var built := 0
	var emptied := 0
	for i in range(1, frames.size()):
		if frames[i].length != frames[i - 1].length:
			slid += 1
			built += int(frames[i].building)
			# the shortest throats let them out
			emptied += int(frames[i].length > Main.LENGTH and (frames[i].in_zone.x < 3 or frames[i].in_zone.y < 3))
	U.check("the toys are in the throat while its length changes", slid > 0 and emptied == 0, "%d of %d frames without all six" % [emptied, slid])
	# a build started then is of no use, its length gone before it is done, and it can hold up the
	# main thread (Renderer._lines_ready)
	U.check("no field lines are built while the length changes", slid > 0 and built == 0, "in %d of %d frames" % [built, slid])
	U.check("let go, they are there for the new length", main.renderer.arrows_shown and not main.renderer.lines_stale())
	var by_own := frames.duplicate()
	by_own.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.own > b.own)
	U.check("no frame's scripts take %.1f ms" % BUSY, by_own[0].own < BUSY,
			"of %d frames half take %.1f ms, the longest %s" % [frames.size(), by_own[frames.size() / 2].own, _text(by_own[0])])
