extends SceneTree
## The menu's rows «длина горла» and «высота центра» held in the headset with toys in the throat: no frame may be late for
## its scripts at 144 Hz. The left controller's D-pad, through the headset's code path (tests/fake_hmd.gd). The length to
## the longest throat, then to the shortest, the toys in the air and, the throat lowered, on its floor. The height from 15 m
## down onto all the toys the game keeps, lying under the throat, and on till it is closed (BenchPlay.HIGH, CLOSED). Exit
## status 1 on any failure:
##   godot -d --path . --resolution 64x64 --fixed-fps 144 -s res://tests/length_hold_test.gd
## This machine is not the headset, and it is busy with other tests: on GitHub's the same frame took from
## 2 to 8 ms, and nothing told its time on the Frame from that (issue #222). So the test counts what
## makes a frame late, the same on any machine:
##  - the lines of script the main thread runs, the toys' physics with them. Godot's debugger counts
##    them, for each thread its own, to stop after so many (hence -d). The frame's time follows them;
##  - what the engine does within those lines, in the instructions the processor runs for this thread. It
##    counts them itself, whatever else the machine does (length_hold_test.py). Time does not tell 5 ms of
##    the engine's work, done once, from the 5 ms for which a machine shared with others may stop (issue
##    #355). Hardly any of GitHub's x86 machines counts instructions, all its arm64 ones do, so there the
##    test runs on those (ci.yml). What the kernel does for this thread, to read a file or to give it
##    memory, counts where the system lets it be counted, as in CI;
##  - its sleep, for a lock, a worker or a disk: the kernel tells that from work and from waiting for a
##    processor;
##  - its writes to files. A disk is fast here and slow on the Frame, where the settings written as the
##    row was let go took 4 ms more of that frame;
##  - field lines built for a length that is gone before they are done.
## It does not see the main thread held up by the worker that builds those for the last length (_wait).
## One such frame fails the test. The scene in the air is played PASSES times, for what comes by chance.
## All this from before main's _process to after the last node's, and again once the frame is submitted
## (Main._drawn), without the drawing in between.

const U := preload("res://tests/util.gd")
const RATE := 144.0             # --fixed-fps above
const PAUSE := 1.0              # s held on at either end, and let go after it
const PASSES := 3
# The centre's height, m, with the throat's floor in the room: a hollow under the feet, and the ridge
# between the room's floor and the throat's, too steep there for a cube to rest (issue #336).
const LOW: Array[float] = [1.0, -1.5]
const LONG: Array[float] = [Main.LENGTH, 30.0]      # m: and its lengths as the height closes it on them
const GAP := 0.3                # rad: from one ball there to the next, round the throat; a cube between two
# On the Frame (4a82adf, 144 Hz, ten passes of the scene in the air, issue #222) a usual frame while the row is
# held was 10 700 lines then and took 2.2 ms. With the physics half as dear again, 26 000 lines at most, none of
# 23 060 frames would have been late there, with it twice as dear, 32 000, nine would.
# (A line of the toys' physics has got cheaper since. That it stays so is for tests/physics_cost_test.gd.)
const LINES := 24000
# Millions of the processor's instructions in a frame, beyond LINE for each line of script: what a line of the game's comes to, from
# the lightest frame to the heaviest, on x86 a little less. The sound game has 2, and 2.4 at most in 120 runs on 15 of GitHub's arm64
# machines, busy with other tests. 5 ms of the engine's work there are 8 to 20, reading all over the memory, and up to 78, turning pictures.
# The engine at work as long as the script in every step of the physics makes it some 10 or more. Lines dearer by a quarter reach the limit in
# the heaviest frames by themselves, cheaper ones hide some of the engine's work: with new code for the physics see again what they take.
const ENGINE := 5.0
const LINE := 800.0
const ASLEEP := 3.0             # ms: what so many lines take on the Frame
const MANY := 1 << 30           # lines, for the debugger never to stop

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var counter: FileAccess         # to the process that reads the processor's count of instructions
var gate := Semaphore.new()     # the pool's workers wait at it (_workers)
var held: Array = []            # the tasks that make them
var own := 0.0                  # millions of them that counting takes itself, from _start to _count
var before := {}                # when what is counted now began (_mark)
var last := {}                  # the last frame (_after)
var frames: Array[Dictionary] = []   # this pass's, since the row was first held
var passes: Array[Array] = []
var low: Array[Array] = []      # the same with the throat lowered, a pass for each of LOW
var lowering: Array = []        # and the height's, from above and with the toys along the throat's floor, by its length
var closing: Array[Array] = []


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
	var process := OS.execute_with_pipe("python3", ["-IB", ProjectSettings.globalize_path("res://tests/length_hold_test.py"), str(OS.get_process_id())])
	counter = process.stdio
	var says := counter.get_line()
	U.check("the main thread's instructions are counted", says.begins_with("counting"), says)
	var empty := []
	for i in 99:
		last = _blank()
		_start()
		_count()
		empty.append(last.engine)
	empty.sort()
	own = empty[empty.size() / 2]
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


## How many instructions this thread has run. It sleeps till the answer comes.
func _ran() -> int:
	counter.store_8(0)
	counter.flush()
	return counter.get_64()


## This thread at the end of what is counted (ends) or at its start. asleep: ms so far.
static func _mark(ends: bool) -> Dictionary:
	var now := _now()
	var at := _awake()
	OS.delay_usec(1)        # the kernel brings the time it ran up to date only as it leaves its processor
	var ran := U.kernel("schedstat", "").to_float() / 1e6
	if not ends:
		at = _awake()
		now = _now()
	now.asleep = at - ran
	return now


## left: how many times it left its processor by itself. faults: how many times it had to wait for a
## page of memory. writes: its calls that write to a file.
static func _now() -> Dictionary:
	var stat := U.kernel("stat", "").get_slice(") ", 1).split(" ")
	return {"left": U.kernel("status", "voluntary_ctxt_switches:").to_int(),
			"faults": stat[7].to_int() + stat[9].to_int(), "writes": U.kernel("io", "syscw:").to_int()}


## The time, ms, less how long this thread has been ready to run but had no processor.
static func _awake() -> float:
	var waited := ""
	while true:
		var now := Time.get_ticks_usec() / 1e3
		var again := U.kernel("schedstat", "").get_slice(" ", 1)
		if again == waited:
			return now - waited.to_float() / 1e6
		waited = again          # it may have lost the processor in between: the two do not belong together
	return 0.0


func _start() -> void:
	var ran := _ran()       # outside what tells its sleep
	before = _mark(false)
	before.ran = ran
	EngineDebugger.set_depth(-1)        # in all functions
	EngineDebugger.set_lines_left(MANY)


## What the scripts did since _start, to the last frame's.
func _count() -> void:
	var lines := MANY - EngineDebugger.get_lines_left()
	var now := _mark(true)
	last.lines += lines
	last.engine += (_ran() - before.ran) / 1e6 - lines * LINE / 1e6 - own
	# What it neither ran nor waited without leaving its processor went to interrupts. And a machine short
	# of memory moves its pages about: the thread that needs one meanwhile sleeps, up to 11 ms on a PC.
	# Without that hardly any frame here needs a page it has not got (1 of 4000).
	if now.left > before.left and now.faults == before.faults:
		last.asleep += now.asleep - before.asleep
	last.writes += now.writes - before.writes


static func _blank() -> Dictionary:
	return {"lines": 0, "engine": 0.0, "asleep": 0.0, "writes": 0}


func _after() -> void:
	last = _blank()
	last.merge({"parts": main.parts_ms.duplicate(), "length": 2.0 * main.space.Lc, "lift": main.space.lift,
			"building": main.renderer._lines_task >= 0, "in_zone": main.renderer.zone_count})
	_count()
	frames.append(last)


## The field lines are built meanwhile, by a worker, once the length is let go. It takes Godot's locks
## again and again, and where another test takes the processor from it then, the main thread spins till it
## has it back: on busy machines of GitHub's for up to 60 million instructions, in one of 18 frames in which
## a build began. So it has its time between two frames here, and then none does.
func _wait(seconds: float) -> void:
	for i in roundi(seconds * RATE):
		await process_frame
		if main.renderer._lines_task >= 0:
			_workers(true)
			while not WorkerThreadPool.is_task_completed(main.renderer._lines_task):
				OS.delay_usec(100)
			_workers(false)


## run: the pool's workers do what the game gives them. Else they wait at the gate, as many as the pool lets such tasks have (one
## for each processor at most), and the game's task waits its turn behind them. Not by looking again and again, as that takes the locks too.
func _workers(run: bool) -> void:
	for task: int in held:
		gate.post()
	for task: int in held:
		WorkerThreadPool.wait_for_task_completion(task)
	held = [] if run else range(OS.get_processor_count()).map(func(_i: int) -> int: return WorkerThreadPool.add_task(gate.wait))


## On a thread of its own, till the frames end: that one's number. If one before lasts 5 s, the main thread waits in it for a task that
## the gate holds up, and the gate opens for good, or it would wait for ever.
func _watch() -> int:
	var frame := -1
	while frame != Engine.get_process_frames():
		frame = Engine.get_process_frames()
		OS.delay_msec(5000)
	for i in OS.get_processor_count():
		gate.post()
	return frame


## The D-pad held that way until the length is end, and on for PAUSE, then let go.
func _hold(button: StringName, end: float) -> void:
	left.set_input(button, true)
	for i in roundi(8.0 * RATE):        # more than it takes from end to end (Menu.LENGTH_RATE)
		await process_frame
		if is_equal_approx(2.0 * main.space.Lc, end):
			break
	U.check("held, the length gets to %.0f m" % end, is_equal_approx(2.0 * main.space.Lc, end), "%.3f m" % (2.0 * main.space.Lc))
	await _wait(PAUSE)
	left.set_input(button, false)
	await _wait(PAUSE)
	var kept: float = U.kept(main, "throat", "length", -1.0)
	U.check("let go, the length is kept", is_equal_approx(kept, end), "%.3f m" % kept)
	U.check("and the field lines are there for it", main.renderer.arrows_shown and not main.renderer.lines_stale())


## The start of a pass: the room's own toys, asleep as they are in play, then more in the throat, on its
## floor if it has one. The same down to the physics' fraction of a step and the frame rate's line
## once a second.
func _scene(lift: float, length := Main.LENGTH) -> void:
	main.menu.set_open(false)
	main.set_length(length)
	main.set_lift(lift)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.rate.t = 0.0
	main.toys.spawn()
	var world := main.toys.world
	world.pushes = {}
	await _wait(1.3)
	var sp := main.space
	var floored := lift < sp.rho0
	var room: Array = world.balls + world.cubes
	# all but the ball right under the throat's centre, which never does, and where the floor slopes into the
	# throat a cube that slides down it
	U.check("the room's toys are asleep", room.size() == 8 and room.filter(BallWorld.asleep).size() >= (6 if floored else 7), "%d of %d" % [room.filter(BallWorld.asleep).size(), room.size()])
	# in the air three balls and three cubes, on the floor all that the world holds: the room's go
	for i in BallWorld.MAX_BALLS if floored else 3:
		var share := 0.7 - 0.2 * i if floored else 0.6 - 0.5 * i
		var ball := world.add(share * sp.Lc, _low(GAP * i) if floored else Vector3(0.75, 0.1 * i, 0.66).normalized(),
				Vector4.ZERO, 0.3, Color.RED)
		if floored:
			world.settle(ball)
	for i in BallWorld.MAX_CUBES if floored else 3:
		var share := -0.7 + 0.28 * i if floored else -0.6 + 0.5 * i
		var n := _low(GAP * (i + 0.5)) if floored else Vector3(0.6, 0.5 - 0.4 * i, 0.62).normalized()
		var e := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
		var g := n.cross(e)
		var cube := world.add_cube(share * sp.Lc, n, Vector4.ZERO,
				[Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, g.x, g.y, g.z), Vector4(1.0, 0.0, 0.0, 0.0)], Vector3.ZERO, 0.25, Color.GREEN)
		if floored:
			world.settle(cube)
	main.menu.set_open(true)
	U.check("the menu has the throat's length", main.menu.select("length"))
	await _wait(0.2)


## The place on the throat's floor at that angle round it.
func _low(angle: float) -> Vector3:
	var z := -main.space.lift / main.space.rho0 - 0.02      # settle brings it up from there
	return Vector3(sqrt(1.0 - z * z) * cos(angle), sqrt(1.0 - z * z) * sin(angle), z)


## The scene, then the row held to the longest throat and to the shortest: its frames.
func _pass(lift: float) -> Array:
	await _scene(lift)
	frames.clear()
	await _hold(&"dpad_right", WormholeSpace.LENGTH_MAX)
	await _hold(&"dpad_left", 0.0)
	return frames.duplicate()


## The height held down till the throat is closed: its frames.
func _down() -> Array:
	U.check("the menu has the throat's height", main.menu.select("lift"))
	await _wait(0.2)
	frames.clear()
	left.set_input(&"dpad_left", true)
	for i in roundi((main.space.lift - BenchPlay.CLOSED + 1.0) * RATE):       # a metre a second (Menu.LiftRow)
		await process_frame
		if main.space.lift < BenchPlay.CLOSED + 0.01:
			break
	left.set_input(&"dpad_left", false)
	U.check("held, the height gets to %.1f m" % BenchPlay.CLOSED, main.space.lift < BenchPlay.CLOSED + 0.01, "%.2f m" % main.space.lift)
	await _wait(PAUSE)
	return frames.duplicate()


## From BenchPlay.HIGH onto the toys, all that the game keeps, under the throat.
func _lower() -> Array:
	main.menu.set_open(false)
	main.set_length(Main.LENGTH)
	main.set_lift(BenchPlay.HIGH)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.rate.t = 0.0
	BenchPlay.new(main).full_set()
	var world := main.toys.world
	world.pushes = {}
	await _wait(1.3)
	U.check("all the game's toys lie under the throat, the cubes asleep", world.balls.size() == BallWorld.MAX_BALLS and world.cubes.size() == BallWorld.MAX_CUBES
			and world.cubes.all(BallWorld.asleep), "%d balls, %d cubes" % [world.balls.size(), world.cubes.size()])
	main.menu.set_open(true)
	return await _down()


func _run() -> void:
	await _wait(0.2)
	# nothing here looks at the eyes' pictures, and drawing them would take nine tenths of the test
	main.xr_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	RenderingServer.frame_post_draw.connect(_count)     # after main's, connected as it got ready
	_workers(false)
	var watch := Thread.new()
	watch.start(_watch)
	await _wait(0.2)
	await _notices()
	main.set_gravity_view(2)
	for k in PASSES:
		passes.append(await _pass(Main.LIFT))
	for lift in LOW:
		low.append(await _pass(lift))
	lowering = await _lower()
	for length: float in LONG:
		await _scene(LOW[-1], length)
		closing.append(await _down())
	_workers(true)
	_report()
	U.check("no frame's main thread waits for what the gate holds up", watch.wait_to_finish() == Engine.get_process_frames())
	U.finish(self, hmd, [left, right])


## The count notices what it is there for, in a frame's scripts and once the frame is submitted.
func _notices() -> void:
	var lines := func() -> void:
		for i in LINES:
			pass
	var sleep := func() -> void: OS.delay_usec(int(1.1 * ASLEEP * 1000.0))
	var write := func() -> void: FileAccess.open("user://length_hold", FileAccess.WRITE).store_string("written")
	var image := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	var engine := func() -> void:
		for i in 4:
			image.rotate_90(CLOCKWISE)
	for fault: Array in [["%d lines of script" % LINES, lines, "lines", LINES], ["%.0f ms asleep" % ASLEEP, sleep, "asleep", ASLEEP],
			["a file written", write, "writes", 1], ["%.0f million instructions beyond the lines'" % ENGINE, engine, "engine", ENGINE]]:
		for submitted: bool in [false, true]:
			for i in 5:         # no sleep counts in a frame that waits for memory (_count)
				if submitted:
					main.submitted.connect(fault[1], CONNECT_ONE_SHOT)
				else:
					main.drive = func(delta: float) -> void:
						main.live_frame(delta)
						fault[1].call()
				await process_frame
				main.drive = main.live_frame
				if last[fault[2]] >= fault[3]:
					break
			U.check("the count notices %s%s" % [fault[0], " once the frame is submitted" if submitted else ""], last[fault[2]] >= fault[3], _text(last))


func _text(f: Dictionary) -> String:
	var parts := PackedStringArray()
	for i in Main.PARTS.size():
		parts.append("%s %.1f" % [Main.PARTS[i], f.parts[i]])
	return "%d lines, %.1f million instructions beyond theirs, %.1f ms asleep, %d writes, %.1f m long, its centre at %.2f m; this machine's ms by the clock: %s" \
			% [f.lines, f.engine, f.asleep, f.writes, f.length, f.lift, ", ".join(parts)]


func _report() -> void:
	U.check("the instructions were counted all along", _ran() > 0)
	_counted("", passes, 3)
	for i in LOW.size():
		_counted("the throat's centre at %.1f m: " % LOW[i], [low[i]], 0)      # the balls roll out down its floor
	# (between the floor's first touch and its closing the throat has them all, then they are at its mouth)
	var on := lowering.filter(func(f: Dictionary) -> bool: return f.lift < 2.5 and f.lift > -2.0)
	U.check("lowered: the cubes are all in the throat", on.size() > 4.0 * RATE and on.all(func(f: Dictionary) -> bool:
			return f.in_zone.y == BallWorld.MAX_CUBES), "%d frames" % on.size())
	_late("lowered: ", lowering, "lift")
	for i in LONG.size():
		_late("%.0f m of throat closed on the toys along its floor: " % LONG[i], closing[i], "lift")


## No frame of these passes does what makes one late. balls: how many of the
## three stay in the throat. The cubes all do.
func _counted(scene: String, of: Array, balls: int) -> void:
	var slid := 0
	var emptied := 0
	var all := []
	for p: Array in of:
		all.append_array(p)
		for i in range(1, p.size()):
			if p[i].length != p[i - 1].length:
				slid += 1
				# the shortest throats let them out
				emptied += int(p[i].length > Main.LENGTH and (p[i].in_zone.x < balls or p[i].in_zone.y < 3))
	U.check(scene + "the toys are in the throat while its length changes", slid > 0 and emptied == 0, "%d of %d frames without them" % [emptied, slid])
	_late(scene, all, "length")


## No frame of these does what makes one late. row: what the menu's row held changes.
func _late(scene: String, all: Array, row: String) -> void:
	var slid := 0
	var built := 0
	for i in range(1, all.size()):
		if all[i][row] != all[i - 1][row]:
			slid += 1
			built += int(all[i].building)
	# a build started then is of no use, its throat gone before it is done, and it can hold up the
	# main thread (Renderer._lines_ready)
	U.check(scene + "no field lines are built while the %s changes" % row, slid > 0 and built == 0, "in %d of %d frames" % [built, slid])
	for rule: Array in [["runs %d lines of script" % LINES, "lines", LINES],
			["runs %.0f million instructions beyond %.0f a line" % [ENGINE, LINE], "engine", ENGINE], ["sleeps %.0f ms" % ASLEEP, "asleep", ASLEEP],
			["writes to a file", "writes", 1]]:
		all.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a[rule[1]] > b[rule[1]])
		U.check(scene + "no frame's main thread " + rule[0], all[0][rule[1]] < rule[2], "of %d frames the most %s" % [all.size(), _text(all[0])])
