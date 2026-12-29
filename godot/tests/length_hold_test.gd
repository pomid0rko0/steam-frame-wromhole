extends SceneTree
## The menu's row «длина горла» held in the headset with toys in the throat: no frame may be late for
## its scripts at 144 Hz. The left controller's D-pad right to the longest throat, then left to the
## shortest, through the headset's code path (tests/fake_hmd.gd). Exit status 1 on any failure:
##   godot -d --path . --resolution 64x64 --fixed-fps 144 -s res://tests/length_hold_test.gd
## The time is everything the app's scripts do in a frame: from before main's _process to after the
## last node's, and again once the frame is submitted (Main._drawn), without the drawing in between.
## Nothing paces these frames, so the toys' physics is in the first part.
##
## What matters is how long it takes on the Frame. This machine is another one, and busy with other
## tests: on GitHub's the same frame took from 2 to 8 ms (issue #222). So
##  - time the thread was ready to run but had no processor is taken off: the kernel counts it
##    (schedstat below). Work, sleep and waits for locks stay in;
##  - the rest is given in the Frame's time, by a loop run after every frame (_loop);
##  - the same scene is played several times and each of its frames has the second least time of them
##    all: a machine shared with others stalls for milliseconds that the kernel does not see, and at
##    times runs the loop slower than the scene.
## That hides what comes at another frame in each pass, or once after a start. So no frame may take ONCE
## longer in one pass than in another either, nor SHARE of them all OFTEN longer. A machine's stalls do
## that now and then: only if the scene has such frames in each of STARTS processes are they the app's.
## Nothing here looks at the eyes' pictures, and drawing them took nine tenths of the test: they are not
## drawn. The scripts do the same work without that.
## A disk is fast here and slow on the Frame, where the settings written as the row was let go took 4 ms
## more of that frame: the main thread may write no file at all then (the kernel's count, io below).
## The rest is for the headset: tools/frame.sh run --bench --play.

const U := preload("res://tests/util.gd")
const RATE := 144.0             # --fixed-fps above
const FEW := 3                  # passes, and up to MOST while a frame is still too long: more of the machine's
const MOST := 7                 # stalls go, and nothing of what the scripts do every time
# Of the Frame, ms, from ten passes of this scene in the game there (4a82adf, 144 Hz, issue #222).
# The longest frame of its scripts, the second least of FEW passes, took LONGEST, and in the busiest
# frame of all the main thread had LEFT to spare, scripts and drawing done. So much longer they may get.
const LONGEST := 2.9
const LEFT := 0.8
const BUSY := LONGEST + LEFT
# What _loop counts for: with it the longest frame takes LONGEST on the middle one of eight of GitHub's
# machines too. On the Frame the loop itself took from 0.18 to 0.25.
const LOOP := 0.21
const PAUSE := 1.0              # s let go, before the row is held again
const NEAR := 40                # frames either way: the machine's speed at a frame is their loops' median
# ms by this machine's clock, as a delay is no shorter on a faster one. Of 128 healthy processes on
# GitHub's machines four had a frame ONCE longer, and none more than 0.13% of them OFTEN longer.
const ONCE := 4.5
const OFTEN := 3.0
const SHARE := 0.002
const STARTS := 4
const AGAIN := "LENGTH_HOLD_AGAIN"     # set in a process that plays the scene again, and before what it found

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var before := PackedInt64Array([0, 0])     # when what is measured now began (_start)
var wrote := 0                  # this thread's writes by then (_writes)
var last := {}                  # the last frame (_after)
var frames: Array[Dictionary] = []   # this pass's, since the row was first held
var passes: Array[Array] = []


## A node processed before all the others or after them.
class Stamp:
	extends Node
	var note: Callable

	func _init(priority: int, f: Callable) -> void:
		process_priority = priority
		note = f

	func _process(_delta: float) -> void:
		note.call()


## The same work every time: strings, arrays and dictionaries made and thrown away. Of five kinds tried on
## GitHub's machines and a loaded PC this one slows down most as the scene's longest frame does, to a
## tenth. Arithmetic, the engine's own functions and a walk over many objects stray further (issue #222).
static func _loop() -> void:
	var by := {}
	for i in 100:
		by["part %d" % i] = [i, Vector3(i, 0.0, 0.0), {"l": 0.5 * i}]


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


const MANY := 1 << 30
var mark := []

## [us, waited us, ran us, voluntary switches, minor faults, major faults]
## end: the times as they are now, before the sleep that brings what the thread ran up to date. Else after it.
static func _mark(end: bool) -> Array:
	var now := _clock()
	OS.delay_usec(1)
	var sw := 0
	var f := FileAccess.open("/proc/thread-self/status", FileAccess.READ)
	while true:
		var line := f.get_line()
		if line.begins_with("voluntary_ctxt_switches:"):
			sw = line.get_slice(":", 1).strip_edges().to_int()
			break
	var st := FileAccess.open("/proc/thread-self/stat", FileAccess.READ).get_line()
	st = st.substr(st.rfind(")") + 2)
	var sc := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ).get_line()
	if not end:
		now = _clock()
	return [now[0], now[1], sc.get_slice(" ", 0).to_int() / 1000, sw, st.get_slice(" ", 7).to_int(), st.get_slice(" ", 9).to_int()]

func _start() -> void:
	wrote = _writes()
	before = _clock()
	mark = _mark(false)
	EngineDebugger.set_depth(-1)
	EngineDebugger.set_lines_left(MANY)


## The time since _start with a processor, ms, and without one.
func _spent() -> Vector2:
	var now := _clock()
	var waited := (now[1] - before[1]) / 1000.0
	return Vector2((now[0] - before[0]) / 1000.0 - waited, waited)


## What the scripts did since _start, to the last frame's.
func _count() -> void:
	var ran := MANY - EngineDebugger.get_lines_left()
	var now := _mark(true)
	last.ran = last.get("ran", 0) + ran
	var d: Array = last.get("m", [0, 0, 0, 0, 0, 0])
	last.m = range(6).map(func(i: int) -> int: return d[i] + now[i] - mark[i])
	var s := _spent()
	last.own += s.x
	last.waited += s.y
	last.writes += _writes() - wrote


func _after() -> void:
	last = {"own": 0.0, "waited": 0.0, "writes": 0, "parts": main.parts_ms.duplicate(),
			"length": 2.0 * main.space.Lc, "building": main.renderer._lines_task >= 0,
			"in_zone": main.renderer.zone_count, "toys": _toys()}
	_count()
	_start()
	_loop()
	last.loop = _spent().x
	frames.append(last)


func _toys() -> int:
	var at := []
	for b: BallWorld.Body in main.toys.world.balls + main.toys.world.cubes:
		at.append([b.l, b.n, b.U])
	return hash(at)


## The field lines are built meanwhile, by a worker, once the length is let go. It takes Godot's lock on
## its objects again and again, and where another test takes the processor from it then, the main thread
## waits: up to 60 ms on GitHub's machines. So it has its time between two frames here.
func _wait(seconds: float) -> void:
	for i in roundi(seconds * RATE):
		await process_frame
		while main.renderer._lines_task >= 0 and not WorkerThreadPool.is_task_completed(main.renderer._lines_task):
			OS.delay_usec(100)


## The D-pad held that way until the length is end and a little on, then let go.
func _hold(button: StringName, end: float) -> void:
	left.set_input(button, true)
	for i in roundi(8.0 * RATE):        # more than it takes from end to end (Menu.LENGTH_RATE)
		await process_frame
		if is_equal_approx(2.0 * main.space.Lc, end):
			break
	U.check("held, the length gets to %.0f m" % end, is_equal_approx(2.0 * main.space.Lc, end), "%.3f m" % (2.0 * main.space.Lc))
	await _wait(0.1)
	var from := frames.size()
	left.set_input(button, false)
	await _wait(PAUSE)
	var writes := 0
	for f in frames.slice(from):
		writes += f.writes
	U.check("let go, the main thread writes to no file", writes == 0, "%d writes" % writes)
	U.check("and the length is kept", is_equal_approx(Menu.saved_length(-1.0), end), "%.3f m" % Menu.saved_length(-1.0))


## The start of a pass: the room's own toys, asleep as they are in play, then six more in the throat.
## The same down to what would come at another frame than in the last pass: the physics' fraction of a
## step and the frame rate's line once a second.
func _scene() -> void:
	main.menu.set_open(false)
	main.set_length(Main.LENGTH)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.rate.t = 0.0
	main.toys.spawn()
	var world := main.toys.world
	world._acc = 0.0
	world.pushes = {}
	await _wait(1.3)
	var room: Array = world.balls + world.cubes
	# all but the ball right under the throat's centre, which never does
	U.check("the room's toys are asleep", room.size() == 8 and room.filter(BallWorld.asleep).size() >= 7, "%d of %d" % [room.filter(BallWorld.asleep).size(), room.size()])
	var sp := main.space
	for i in 3:
		world.add((0.6 - 0.5 * i) * sp.Lc, Vector3(0.75, 0.1 * i, 0.66).normalized(), Vector4.ZERO, 0.3, Color.RED)
		var n := Vector3(0.6, 0.5 - 0.4 * i, 0.62).normalized()
		var e := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
		var g := n.cross(e)
		world.add_cube((-0.6 + 0.5 * i) * sp.Lc, n, Vector4.ZERO,
				[Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, g.x, g.y, g.z), Vector4(1.0, 0.0, 0.0, 0.0)], Vector3.ZERO, 0.25, Color.GREEN)
	main.menu.set_open(true)
	U.check("the menu has the throat's length", main.menu.select("length"))
	await _wait(0.2)


func _run() -> void:
	await _wait(0.2)
	main.xr_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	RenderingServer.frame_post_draw.connect(_count)     # after main's, connected as it got ready
	await _wait(0.2)
	await _delays()
	main.set_gravity_view(2)
	while _more():
		await _scene()
		frames.clear()
		await _hold(&"dpad_right", WormholeSpace.LENGTH_MAX)
		await _hold(&"dpad_left", 0.0)
		passes.append(frames)
		frames = []
		U.check("let go, the field lines are there for the new length", main.renderer.arrows_shown and not main.renderer.lines_stale())
	_report()
	U.finish(self, hmd, [left, right])


## Whether the scene has to be played once more.
func _more() -> bool:
	return passes.size() < FEW


## The measurement notices BUSY more in the scripts, whether they sleep or work.
func _delays() -> void:
	var sleep := func() -> void: OS.delay_usec(int(BUSY / _speed(frames)[-1] * 1000.0))
	# three times BUSY: one after another the loops go faster than the first after a frame
	var work := func() -> void:
		for i in ceili(3.0 * BUSY / LOOP):
			_loop()
	for d: Array in [["asleep", sleep], ["at work", work]]:
		main.drive = func(delta: float) -> void:
			main.live_frame(delta)
			d[1].call()
		await process_frame
		main.drive = main.live_frame
		_notices(d[0])
	main.submitted.connect(sleep, CONNECT_ONE_SHOT)
	await process_frame
	_notices("asleep once the frame is submitted")
	main.drive = func(delta: float) -> void:
		main.live_frame(delta)
		FileAccess.open("user://length_hold", FileAccess.WRITE).store_string("written")
	await process_frame
	main.drive = main.live_frame
	U.check("the measurement notices a file written", last.writes > 0, "%d writes" % last.writes)


func _notices(what: String) -> void:
	var took := last.own * _speed(frames)[-1] as float
	U.check("the measurement notices %.1f ms %s" % [BUSY, what], took >= BUSY, _text([took, last]))


## How many times as long the Frame takes for the same work, for every frame of a pass.
static func _speed(of: Array) -> Array[float]:
	var loops := of.map(func(f: Dictionary) -> float: return f.loop)
	var out: Array[float] = []
	for i in loops.size():
		var near := loops.slice(maxi(i - NEAR, 0), i + NEAR + 1)
		near.sort()
		out.append(LOOP / near[near.size() / 2])
	return out


## one: [the Frame's ms, the frame here]
func _text(one: Array) -> String:
	var f: Dictionary = one[1]
	var parts := PackedStringArray()
	for i in Main.PARTS.size():
		parts.append("%s %.1f" % [Main.PARTS[i], f.parts[i]])
	return "%.1f ms, here %.1f and %.1f without a processor, at %.1f m, main's parts by the clock: %s" \
			% [one[0], f.own, f.waited, f.length, ", ".join(parts)]


## The scene's frames, the longest first, each [the Frame's ms, the frame] of the pass where it took the
## second least. more: ms of the Frame's added to the middle one in every pass.
func _usual(more := 0.0) -> Array:
	var speeds := passes.map(_speed)
	var by_time := func(a: Array, b: Array) -> bool: return a[0] < b[0]
	var all := []
	for i in _length():
		var took := []
		for k in passes.size():
			took.append([passes[k][i].own * speeds[k][i] + (more if i == _length() / 2 else 0.0), passes[k][i]])
		took.sort_custom(by_time)
		all.append(took[1])
	all.sort_custom(by_time)
	all.reverse()
	return all


## Frames that every pass has.
func _length() -> int:
	return passes.map(func(p: Array) -> int: return p.size()).min()


## The frames that took OFTEN longer than in another pass, as [pass, frame, ms longer], the longest
## first, if one took ONCE longer or they are SHARE of all.
func _strays() -> Array:
	var out := []
	for i in _length():
		var own := passes.map(func(p: Array) -> float: return p[i].own)
		for k in own.size():
			if own[k] - own.min() >= OFTEN:
				out.append([k, i, snappedf(own[k] - own.min(), 0.1)])
	out.sort_custom(func(a: Array, b: Array) -> bool: return a[2] > b[2])
	return out if out and (out[0][2] >= ONCE or out.size() >= SHARE * _length() * passes.size()) else []


## This process's command. OS.get_cmdline_args leaves out what Godot has taken itself, as --fixed-fps.
static func _command() -> PackedStringArray:
	var words := PackedStringArray([""])
	for b in FileAccess.open("/proc/self/cmdline", FileAccess.READ).get_buffer(1 << 16):     # its length reads 0
		if b:
			words[-1] += char(b)
		else:
			words.append("")
	return words.slice(0, -1)


## Those that the scene has, played from the start in a process of its own.
func _again() -> Array:
	Menu._written()
	DirAccess.remove_absolute(Menu.SETTINGS)
	OS.set_environment(AGAIN, "1")
	var args := _command()
	var out := []
	var code := OS.execute(args[0], args.slice(1), out, true)
	for line: String in out[0].split("\n"):
		if line.begins_with(AGAIN):
			return JSON.parse_string(line.trim_prefix(AGAIN))
	U.check("the scene is played again", false, "exit status %d, %s" % [code, out[0].right(1000)])
	return []


func _report() -> void:
	var f := FileAccess.open(OS.get_environment("HOLD_DUMP"), FileAccess.WRITE)
	for k in passes.size():
		for i in passes[k].size():
			var one: Dictionary = passes[k][i]
			f.store_line("%d %d %d %s %d %.2f" % [k, i, one.ran, " ".join(one.m.map(str)), one.writes, one.length])
	f.close()
	return
	var strays := _strays()
	if OS.has_environment(AGAIN):
		print(AGAIN, JSON.stringify(strays))
		return
	var n: int = passes[0].size()
	U.check("every pass is the same scene", passes.all(func(p: Array) -> bool: return p.size() == n and range(n).all(
			func(i: int) -> bool: return p[i].length == passes[0][i].length and p[i].toys == passes[0][i].toys)), "%d frames" % n)
	var slid := 0
	var built := 0
	var emptied := 0
	for p in passes:
		for i in range(1, p.size()):
			if p[i].length != p[i - 1].length:
				slid += 1
				built += int(p[i].building)
				# the shortest throats let them out
				emptied += int(p[i].length > Main.LENGTH and (p[i].in_zone.x < 3 or p[i].in_zone.y < 3))
	U.check("the toys are in the throat while its length changes", slid > 0 and emptied == 0, "%d of %d frames without all six" % [emptied, slid])
	# a build started then is of no use, its length gone before it is done, and it can hold up the
	# main thread (Renderer._lines_ready)
	U.check("no field lines are built while the length changes", slid > 0 and built == 0, "in %d of %d frames" % [built, slid])
	U.check("3 ms more in the same frame of every pass would be noticed", _usual(3.0)[0][0] >= BUSY)
	var all := _usual()
	var fits: bool = all[0][0] < BUSY
	U.check("no frame's scripts take %.1f ms on the Frame" % BUSY, fits,
			"in %d passes, of %d frames half take %.1f ms, the longest %s" % [passes.size(), n, all[all.size() / 2][0], _text(all[0])])
	if not fits:
		return      # it fails already, and playing on takes minutes
	var starts := [strays]
	while starts[-1] and starts.size() < STARTS:
		starts.append(_again())
	U.check("not every time the scene is played frames' scripts take longer than in another pass, one %.1f ms or %.1f%% of them %.1f" % [ONCE, 100.0 * SHARE, OFTEN],
			starts[-1].is_empty(), "by process, [pass, frame, ms longer]: %s" % [starts.map(func(of: Array) -> String: return "%d, %s" % [of.size(), of.slice(0, 5)])])
