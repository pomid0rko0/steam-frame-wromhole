extends SceneTree
## The menu's row «длина горла» held in the headset with toys in the throat: no frame may be late for
## its scripts at 144 Hz. The left controller's D-pad right to the longest throat, then left to the
## shortest, through the headset's code path (tests/fake_hmd.gd). Exit status 1 on any failure:
##   godot --path . --resolution 64x64 --fixed-fps 144 -s res://tests/length_hold_test.gd
## The time is everything the app's scripts do in a frame: from before main's _process to after the
## last node's, and again once the frame is submitted (Main._drawn), without the drawing in between.
## Nothing paces these frames, so the toys' physics is in the first part.
##
## What matters is how long it takes on the Frame. This machine is another one, and busy with other
## tests: on GitHub's the same frame took from 2 to 8 ms (issue #222). So
##  - time the thread was ready to run but had no processor is taken off: the kernel counts it
##    (schedstat below). Work, sleep and waits for locks stay in;
##  - the rest is given in the Frame's time, by a loop that always does the same (_loop) and runs
##    after every frame;
##  - a processor shared with others stalls for milliseconds that the kernel does not see. The same
##    scene is played FEW times, and each of its frames has the least time of them all. So has each
##    frame's loop. While a frame is still too long the scene is played again, up to MOST times: that
##    takes off more of the machine's stalls and nothing of what the scripts do every time.
## The least would hide a delay that comes at another frame in each pass, or once. So every single pass
## has two limits of its own: no more than SHARE of its frames may be longer than a frame may ever be,
## and none longer than ONCE. A stall breaks them too, so then the scene is played again in a process of
## its own, and only what is there again counts: another pass as full of long frames, or the very same
## frame. A stall does not come back to its frame, what the app does once after a start does. On a
## loaded machine two may meet by chance, so what is there again has to be there a third time.
## What is left unseen is a delay in a few single frames, never the same ones. The new field lines come
## so, as a worker builds them: the frames that take them in are compared with each other too. A disk is
## fast here and slow on the Frame, where the settings written as the row was let go took 4 ms more of
## that frame: the main thread may write no file at all then (the kernel's count, io below). The rest is
## for the headset: tools/frame.sh run --bench --play.

const U := preload("res://tests/util.gd")
const RATE := 144.0             # --fixed-fps above
const FEW := 2
const MOST := 7
# Of the Frame, ms, from ten passes of this scene in the game there (4819585, 144 Hz, issue #222).
# The longest frame of its scripts, the least of FEW passes, took LONGEST, and in the busiest frame of
# all the main thread had LEFT to spare, scripts and drawing done. So much longer they may get.
const LONGEST := 3.1
const LEFT := 1.1
const BUSY := LONGEST + LEFT
const DRAWING := 2.5            # the drawing at most: what it leaves of a frame is too long in any one pass
const EVER := 1000.0 / RATE - DRAWING
# What _loop counts for: with it the longest frame, the least of FEW passes, takes LONGEST on the
# middle one of eight of GitHub's machines too. The loop itself took 0.27 on the Frame. That is no
# measure for the app: next to the loop its scripts are half as dear again there as on those machines.
const LOOP := 0.37
const PAUSE := 1.0              # s let go, so that the field lines are there before the row is held again
const NEAR := 40                # frames either way: the machine's speed at a frame is their loops' median
const SHARE := 0.015            # GitHub's machines stalled in 0.003 of a pass's frames at most (80 passes), a loaded PC in 0.006
const ONCE := 5.5               # ms: they stalled longer in one pass of 15 (164 passes)
const AGAIN := "LENGTH_HOLD_AGAIN"     # set in the process that plays the scene again, and before what it found

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var before := PackedInt64Array([0, 0])     # when what is measured now began (_start)
var wrote := 0                  # this thread's writes by then (_writes)
static var things: Array[Thing] = []    # _loop's
static var thing := 0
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


## What _loop works on, much like a toy.
class Thing:
	var id: String
	var l := 1.0
	var n := Vector3.RIGHT
	var U := Vector4(0.1, 0.2, 0.3, 0.4)
	var F: Array = [Vector4.ZERO, Vector4.ONE, Vector4.ZERO]

	func go(dt: float) -> float:
		l += U.x * dt
		n = (n + n.cross(Vector3(0.0, 0.0, 1.0)).normalized() * (U.y * dt)).normalized()
		var f := sqrt(1.0 + l * l)
		F[0] = Vector4(f, n.x, n.y, n.z)
		return f * U.dot(F[1])


## The same work every time and of the same kinds as the app's, or it would not slow down with it:
## methods and fields of objects gone from the processor's caches since the last frames, then
## strings, arrays and dictionaries made and thrown away.
static func _loop() -> void:
	if things.is_empty():
		for i in 4000:
			things.append(Thing.new())
			things[i].id = "#%d" % i
	var by := {}
	for i in 50:
		thing = (thing + 1237) % things.size()
		var t := things[thing]
		by[t.id] = [t.go(0.01), t.l, t.n]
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


func _start() -> void:
	wrote = _writes()
	before = _clock()


## The time since _start with a processor, ms, and without one.
func _spent() -> Vector2:
	var now := _clock()
	var waited := (now[1] - before[1]) / 1000.0
	return Vector2((now[0] - before[0]) / 1000.0 - waited, waited)


## What the scripts did since _start, to the last frame's.
func _count() -> void:
	var s := _spent()
	last.own += s.x
	last.waited += s.y
	last.writes += _writes() - wrote


func _after() -> void:
	last = {"own": 0.0, "waited": 0.0, "writes": 0, "parts": main.parts_ms.duplicate(),
			"length": 2.0 * main.space.Lc, "building": main.renderer._lines_task >= 0, "stale": main.renderer.lines_stale(),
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


func _wait(seconds: float) -> void:
	for i in roundi(seconds * RATE):
		await process_frame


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
	RenderingServer.frame_post_draw.connect(_count)     # after main's, connected as it got ready
	await _wait(0.2)
	await _delays()
	main.set_gravity_view(2)
	var most := FEW if OS.has_environment(AGAIN) else MOST
	while passes.size() < FEW or (passes.size() < most and _least()[0][0] >= BUSY):
		await _scene()
		frames.clear()
		await _hold(&"dpad_right", WormholeSpace.LENGTH_MAX)
		await _hold(&"dpad_left", 0.0)
		passes.append(frames)
		frames = []
		var until := Time.get_ticks_msec() + 10000
		while main.renderer.lines_stale() and Time.get_ticks_msec() < until:
			await process_frame
		U.check("let go, the field lines are there for the new length", main.renderer.arrows_shown and not main.renderer.lines_stale())
	_report()
	U.finish(self, hmd, [left, right])


## The measurement notices BUSY more in the scripts, whether they sleep or work.
func _delays() -> void:
	var sleep := func() -> void: OS.delay_usec(int(BUSY / _speed([frames])[-1] * 1000.0))
	# twice BUSY: one after another the loops find their objects still in the processor's caches
	var work := func() -> void:
		for i in ceili(2.0 * BUSY / LOOP):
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
	var took := last.own * _speed([frames])[-1] as float
	U.check("the measurement notices %.1f ms %s" % [BUSY, what], took >= BUSY, _text([took, last]))


## How many times as long the Frame takes for the same work, for every frame of the passes.
static func _speed(of: Array) -> Array[float]:
	var loops := of[0].map(func(f: Dictionary) -> float: return f.loop) as Array
	for p in of:
		for i in mini(p.size(), loops.size()):
			loops[i] = minf(loops[i], p[i].loop)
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


## The scene's frames, the longest first, each [the Frame's ms, the frame] of the pass where it took
## least. more: ms of the Frame's added to the middle one in every pass.
func _least(more := 0.0) -> Array:
	var speed := _speed(passes)
	var alike := {}            # by the frame's place in its pass, then the frames that take in new field lines
	for p in passes:
		var taken := speed.size()
		for i in mini(p.size(), speed.size()):
			var one := [p[i].own * speed[i] + (more if i == speed.size() / 2 else 0.0), p[i]]
			var places := [i]
			if i > 0 and p[i - 1].stale and not p[i].stale:
				places.append(taken)
				taken += 1
			for k: int in places:
				if not alike.has(k) or one[0] < alike[k][0]:
					alike[k] = one
	var all := alike.values()
	all.sort_custom(func(a: Array, b: Array) -> bool: return a[0] > b[0])
	return all


## What is too long in single passes: those with too many long frames, as [pass, how many], and single
## frames, as [pass, frame, its ms].
func _singly() -> Dictionary:
	var found := {"full": [], "single": []}
	for k in passes.size():
		var speed := _speed([passes[k]])
		var long := 0
		for i in speed.size():
			var took: float = passes[k][i].own * speed[i]
			long += int(took >= EVER)
			if took >= ONCE:
				found.single.append([k, i, snappedf(took, 0.1)])
		if long >= SHARE * speed.size():
			found.full.append([k, long])
	return found


## This process's command. OS.get_cmdline_args leaves out what Godot has taken itself, as --fixed-fps.
static func _command() -> PackedStringArray:
	var words := PackedStringArray([""])
	for b in FileAccess.open("/proc/self/cmdline", FileAccess.READ).get_buffer(1 << 16):     # its length reads 0
		if b:
			words[-1] += char(b)
		else:
			words.append("")
	return words.slice(0, -1)


## What of found the scene shows again, played from the start in a process of its own.
func _again(found: Dictionary) -> Dictionary:
	Menu._written()
	DirAccess.remove_absolute(Menu.SETTINGS)
	OS.set_environment(AGAIN, "1")
	var args := _command()
	var out := []
	var code := OS.execute(args[0], args.slice(1), out, true)
	for line: String in out[0].split("\n"):
		if line.begins_with(AGAIN):
			var there: Dictionary = JSON.parse_string(line.trim_prefix(AGAIN))
			print("played again, passes too full: %s, frames too long: %s" % [there.full, there.single])
			return {"full": found.full if there.full else [], "single": found.single.filter(func(a: Array) -> bool:
					return there.single.any(func(b: Array) -> bool: return a[0] == b[0] and absi(a[1] - b[1]) <= 1))}
	U.check("the scene is played again", false, "exit status %d, %s" % [code, out[0].right(1000)])
	return found


func _report() -> void:
	var found := _singly()
	if OS.has_environment(AGAIN):
		print(AGAIN, JSON.stringify(found))
		return
	print("passes too full: %s, frames too long: %s" % [found.full, found.single])
	for k in 2:
		if found.full or found.single:
			found = _again(found)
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
	U.check("no pass has %.1f%% of its frames' scripts take %.1f ms, whenever it is played" % [100.0 * SHARE, EVER],
			found.full.is_empty(), "[pass, frames of %d]: %s" % [n, found.full])
	U.check("no single frame's scripts take %.1f ms, whenever it is played" % ONCE, found.single.is_empty(),
			"[pass, frame, ms]: %s" % [found.single.slice(0, 9)])
	U.check("3 ms more in the same frame of every pass would be noticed", _least(3.0)[0][0] >= BUSY)
	var all := _least()
	U.check("no frame's scripts take %.1f ms on the Frame" % BUSY, all[0][0] < BUSY,
			"in %d passes, of %d frames half take %.1f ms, the longest %s" % [passes.size(), n, all[all.size() / 2][0], _text(all[0])])
