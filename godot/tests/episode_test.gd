extends SceneTree
## An agent saves, opens and replays recordings as long as the whole history while someone may put the
## headset on: no frame waits for it, the picture comes back as without it, and the file is whole or not
## there. Exit status 1 on any failure:
##   godot -d --path . --resolution 64x64 --fixed-fps 60 -s res://tests/episode_test.gd
## How long this machine takes says nothing about the headset. So the test counts what the main thread
## does between two frames, as length_hold_test.gd does: lines of script (hence -d) and bytes read from and
## written to files. The time for a long reply then is none (_take), so each draw takes one frame.

const U := preload("res://tests/util.gd")
const Client := preload("res://tests/mcp_client.gd")
const Server := preload("res://scene/mcp.gd")
const Frame := Server.Frame
const History := Server.History
const Codec := History.Codec
const Episode := Server.Episode
const LIVE := 240               # frames recorded, of which the whole history is made
const SHORT := 10               # frames of a recording that surely delays nobody
const BLOCKS := History.CAPACITY / History.BLOCK - 5    # of a whole history, packed: the newest frames are not
## What a call for the whole history may cost the main thread in one frame beyond one for SHORT. On the
## Frame 1000 lines take 0.2 ms, as much as the game spends on a long reply (Peer.SLICE_US).
const LINES := 1000
const READ := 2500              # and what one frame read from the history may
const BYTES := 10000            # in all. Reading the counters is up to 800 of them
## What the engine does inside a line nothing here counts, so that is timed: the best of PASSES, as a
## machine shared with others stalls.
const PASSES := 3
const WHOLE := 100_000          # ticks of the test (mcp_client.gd): each of its long calls takes a draw a frame
const MANY := 1 << 30           # lines, for the debugger never to stop

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var server: Server
var client := Client.new(self)
var some: Array[Frame] = []     # the frames recorded, of which the whole history is made
var whole := 0                  # its first frame
var live := {}                  # number -> frame, those recorded since, as they were
var last := {}                  # what the main thread did since the frame before (_count)
var most := {}                  # the most of each since _watch
var _ran := 0.0
var _bytes := 0


## Keeps workers for as long as the test wants, or until the main thread is stuck itself, waiting for them.
class Hold:
	static var beat := 0    # when it was last seen
	var holds := false
	var go := false
	var closing: Object     # or once this peer closes and has got as far as to wait for its own worker
	var tasks := []

	## All that may take what has no hurry. What is asked of them now has to wait.
	func everyone() -> void:
		for i in OS.get_processor_count():
			tasks.append(WorkerThreadPool.add_task(run))

	func let_go() -> void:
		go = true
		for task in tasks:
			WorkerThreadPool.wait_for_task_completion(task)

	func run() -> void:
		holds = true
		while not go and not (closing and closing.gone) and Time.get_ticks_msec() - beat < 20_000:
			OS.delay_usec(100)
		if closing:
			OS.delay_msec(50)
		holds = false


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 64))
	left = U.controller(&"left_hand")
	right = U.controller(&"right_hand")
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


## No wait below has a limit of its own. A game that gets nowhere ends the test here. A call for the
## whole history gets somewhere as long as fewer of its frames are left.
func _process(_delta: float) -> bool:
	Hold.beat = Time.get_ticks_msec()
	var left := ""
	for c in server.clients if server else []:
		if c._piece.is_valid() and c._piece.get_method() == &"_save":
			left += ", %d left" % (c._piece.get_bound_arguments()[2].blocks.size() / 4)
	if client.stuck(left, WHOLE):
		U.finish(self)
	return false


## Only once the scene is gone, as in scene_mcp_test.gd.
func _finalize() -> void:
	U.unplug(hmd, [left, right])


## This thread's file of the kernel, from what begins so. (Read whole, such a file is empty: its size is 0.)
static func _kernel(file: String, begins: String) -> String:
	var f := FileAccess.open("/proc/thread-self/" + file, FileAccess.READ)
	while f:
		var line := f.get_line()
		if line.begins_with(begins) or line == "":
			return line.trim_prefix(begins)
	return ""


## Once a frame, always at the same place. EngineDebugger counts the lines of each thread apart.
func _count() -> void:
	if server and server.current and server.current.number == server.history.last and not live.has(server.history.last):
		live[server.history.last] = server.current
	var lines := MANY - EngineDebugger.get_lines_left()
	var ran := _kernel("schedstat", "").to_float() / 1e6
	var bytes := _kernel("io", "rchar:").to_int() + _kernel("io", "wchar:").to_int()
	last = {"lines": lines, "ms": ran - _ran, "bytes": bytes - _bytes}
	for key in last:
		most[key] = maxf(most.get(key, 0.0), last[key])
	_ran = ran
	_bytes = bytes
	EngineDebugger.set_depth(-1)        # in all functions
	EngineDebugger.set_lines_left(MANY)


func _watch() -> void:
	await process_frame
	await process_frame
	most = {}


func _call(tool: String, args := {}) -> Dictionary:
	client.begin("tools/call", {"name": tool, "arguments": args})
	return await _reply(tool)


func _reply(tool: String) -> Dictionary:
	var reply: Dictionary = await client.reply("tools/call")
	var ok: bool = reply.has("result") and not reply.result.get("isError", false)
	if not U.check(tool, ok, "" if ok else str(reply).left(200)):
		return {}
	return reply.result.data


func _no(what: String, reason: String) -> void:
	var reply: Dictionary = await client.reply("tools/call")
	U.check(what, reply.result.get("isError", false) and reason in reply.result.content[0].text, reply.result.content[0].text.left(160))


func _take() -> void:
	hmd.sensor = false
	for i in 3:
		await process_frame
	main.wear._moved = Time.get_ticks_msec() - Main.Wear.STILL_MS
	main.wear._rested = main.wear._moved
	await process_frame
	await _call("take_control")
	Engine.max_fps = 0
	server.set("control_us", 0)    # by name: the test also says what a game without it does


## Someone puts the headset on. Returns how many frames listened to it until control had ended.
func _put_on() -> int:
	hmd.sensor = true
	var heard := 0
	var at := server.views._listened
	while server.control:
		await process_frame
		if server.views._listened != at:
			at = server.views._listened
			heard += 1
	return heard


## The picture is back in time, and the game goes on recording.
func _worn(what: String) -> void:
	var heard := await _put_on()
	U.check("%s, the headset is put on: its picture is back" % what, server.control == null and heard <= 2
			and XRServer.primary_interface == hmd, "after listening %d times" % heard)


func _until(ready: Callable) -> void:
	while not ready.call():
		await process_frame


## The history as after a long play: all its places taken by one recording, with every toy there may be
## on the move.
func _fill() -> void:
	for h in [left, right]:
		h.set_pose(&"grip", Transform3D(Basis.IDENTITY, Vector3(0.1, 1.2, -0.4)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in 40:
		right.set_input(&"by_button", i % 2 == 0)
		left.set_input(&"ax_button", i % 2 == 0)
		await process_frame
	var from := server.history.last
	while server.history.last < from + LIVE:
		var t := server.history.last * 0.05
		hmd.head = Transform3D(Basis(Vector3.UP, 0.3 * sin(t)), Vector3(0.02 * sin(2.0 * t), 1.64, 0.0))
		for h in [left, right]:
			h.set_pose(&"grip", Transform3D(Basis(Vector3.UP, 0.1 * sin(t)), Vector3(0.1, 1.2 + 0.05 * sin(t), -0.4)),
					Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		if server.history.last % 60 == 1:
			for b in main.toys.world.balls + main.toys.world.cubes:
				b.U += Vector4(0.0, 0.5, 0.5, 0.0)
				b.still = 0.0
		await process_frame
		if server.current.number > from:
			some.append(server.current)
	await _take()
	whole = server.history.last + 1
	var history := server.history
	for i in History.CAPACITY:
		history.add(_recorded(whole + i))
		# These come faster than they are packed.
		while history._times.size() > 2 * History.BLOCK:
			OS.delay_usec(50)
			history._hand_over()
	server.current = history.frame(history.last)
	server.control.original = server.current     # the game goes on from there
	U.check("a whole history, every toy there may be", server.history.first() == whole and history.frame(whole).number == whole
			and history._blocks.size() > BLOCKS and some.all(func(f: Frame) -> bool:
				return f.bodies.size() == BallWorld.MAX_BALLS + BallWorld.MAX_CUBES), "%d toys, %d blocks" % [some[0].bodies.size(), history._blocks.size()])


## Frame n as it went into the history.
func _recorded(n: int) -> Frame:
	if n >= whole + History.CAPACITY:
		return live[n]
	var f := some[(n - whole) % some.size()]
	f.number = n
	f.parent = n - 1
	f.updates = n
	return f


## An episode of these frames, with as much time in a draw as it likes.
func _saved(range_: Dictionary) -> Dictionary:
	server.set("control_us", 1 << 40)
	var clip := await _call("save_episode", range_)
	server.set("control_us", 0)
	return clip


## The most the main thread does in a frame of such a call for the last count frames, or of an episode of them.
func _cost(tool: String, count: int) -> Dictionary:
	var args := {"first": server.history.last - count + 1, "last": server.history.last}
	if tool == "replay":
		args.changes = {"color": {"object": server.current.bodies[0].id, "rgb": [1, 0, 0]}}
	elif tool == "play_episode":
		var clip := await _saved(args)
		args = {"episode": clip.episode, "mode": "state", "until": clip.first}
	await _watch()
	var start := Time.get_ticks_usec()
	if tool != "replay":
		await _call(tool, args)
	else:
		# until its third frame, or it would go on through all the history
		client.begin("tools/call", {"name": tool, "arguments": args})
		await _until(func() -> bool: return not server.job.is_empty() and server.job.index > args.first + 2)
	var cost := most.duplicate()
	cost.all = (Time.get_ticks_usec() - start) / 1000.0
	if tool == "replay":
		client.close()
		await _until(func() -> bool: return server.control == null)
		await client.open(server.server.get_local_port())
		await _take()
	return cost


## Whoever wears the headset must not notice that an agent reads the history: a worker unpacks it, the
## game goes on until it has the time, and then no draw has to wait for more than one frame to be made of it.
func _read() -> void:
	var from := {"history": {"first": server.history.first(), "last": server.history.last, "samples": 120}, "state": {"frame": server.history.first() + 50},
			"logs": {"frame": server.history.first() + 50, "limit": 1}}
	for tool: String in from:
		var hold := Hold.new()
		hold.everyone()
		await _until(func() -> bool: return hold.holds)     # a busy machine may take a while to start one
		var peer = server.clients[-1]
		await _watch()
		client.begin("tools/call", {"name": tool, "arguments": from[tool]})
		await _until(func() -> bool: return peer._task >= 0)
		for i in 5:
			await process_frame
		U.check("%s of old frames waits for a worker, the main thread does not" % tool, hold.holds and peer._then.is_valid())
		hold.let_go()
		await _reply(tool)
		for i in 5:
			await process_frame
		U.check("... and in no frame runs much script for it", most.lines < READ, "%d lines" % most.lines)


## A recording as long as the whole history costs the main thread no more in any frame than a short one.
func _light() -> void:
	U.check("the kernel tells what this thread does", _ran > 0.0 and _bytes > 0)
	var clip := await _saved({"first": server.history.first(), "last": server.history.last})
	var ran := _kernel("schedstat", "").to_float()
	FileAccess.get_sha256(Episode._path(clip.get("episode", "")))
	# the quickest of all that is the worker's to do
	var hash := (_kernel("schedstat", "").to_float() - ran) / 1e6
	for tool: String in ["save_episode", "play_episode", "replay"]:
		var costs := {}
		for count: int in [SHORT, History.CAPACITY]:
			costs[count] = {"lines": 0.0, "bytes": 0.0, "ms": INF}
			for i in PASSES:
				var cost := await _cost(tool, count)
				costs[count].lines = maxf(costs[count].lines, cost.lines)
				costs[count].bytes = maxf(costs[count].bytes, cost.bytes)
				costs[count].ms = minf(costs[count].ms, cost.ms)
		var whole: Dictionary = costs[History.CAPACITY]
		var short: Dictionary = costs[SHORT]
		U.check("%s for the whole history: the main thread runs no more script in a frame than for %d" % [tool, SHORT],
				whole.lines < short.lines + LINES, "%d lines, %d" % [whole.lines, short.lines])
		U.check("... reads and writes no file", whole.bytes < BYTES, "%d bytes" % whole.bytes)
		U.check("... and leaves nothing long to the engine", whole.ms < short.ms + 0.5 * hash,
				"%.1f ms in a frame, %.1f, and the hash of the file takes %.0f" % [whole.ms, short.ms, hash])


## What Godot itself would write of these frames, uncompressed.
func _expected(first: int, end: int) -> PackedByteArray:
	var clip := Episode.new(main.scene)
	var out := StreamPeerBuffer.new()
	out.put_var([Codec.schema, clip._scene, {"build": "test", "marker": main.build_info,
			"engine": Engine.get_version_info().string, "first": first, "last": end}])
	for n in range(first, end + 1):
		var f := _recorded(n)
		var row := Codec.encode(f)
		row[6] = Frame.measured(f.timing)
		out.put_var(row)
	return out.data_array


func _same(id: String, expected: PackedByteArray) -> bool:
	var file := FileAccess.open_compressed(Episode._path(id), FileAccess.READ)
	if not file or file.get_length() != expected.size():
		return false
	while file.get_position() < file.get_length():
		var at := file.get_position()
		if file.get_buffer(1 << 20) != expected.slice(at, at + (1 << 20)):
			return false
	return true


func _files() -> PackedStringArray:
	return DirAccess.get_files_at(Episode.DIRECTORY) if DirAccess.dir_exists_absolute(Episode.DIRECTORY) else PackedStringArray()


## A save of the whole history of which some blocks are taken. Returns those left, the next one first.
func _begin_save(taken := 3) -> Array:
	client.begin("tools/call", {"name": "save_episode", "arguments": {"first": server.history.first(), "last": server.history.last}})
	var peer = server.clients[-1]
	await _until(func() -> bool: return peer._piece.is_valid())
	var left: Array = peer._piece.get_bound_arguments()[2].blocks
	await _until(func() -> bool: return left.size() <= server.history._blocks.size() - taken)
	U.check("a save is under way", peer._piece.is_valid() and left.size() > BLOCKS - 20, "%d blocks left" % left.size())
	return left


## The game records again and its ring drops the first frames of the episode before they are taken.
func _worn_while_saving() -> void:
	var first := server.history.first()
	var end := server.history.last
	var expected := _expected(first, end)
	var hold := Hold.new()
	hold.everyone()
	var left := await _begin_save(1)
	var all := left.size()
	await _worn("in the middle of a save")
	var dropped: WeakRef = weakref(server.history._blocks[2])
	await _until(func() -> bool: return server.history._blocks[0].first > first + 3 * History.BLOCK)
	U.check("the game records and drops frames before they are taken", not server.history._blocks.has(dropped.get_ref())
			and left.has(dropped.get_ref()))
	U.check("... while the save waits for the worker, whose part the main thread does not do", hold.holds and left.size() == all,
			"%d blocks left" % left.size())
	hold.let_go()
	await _until(func() -> bool: return left.size() < all - 5)
	U.check("the save keeps no frame longer than it needs it", dropped.get_ref() == null)
	# And someone else's agent takes control of the free headset.
	var other := Client.new(self)
	await other.open(server.server.get_local_port())
	hmd.sensor = false
	await _until(func() -> bool: return main.wear.busy == "")
	await other.call_tool("take_control")
	var peer = server.clients[0]
	U.check("another client controls the scene", server.control != null and server.controller != peer)
	# The rest without regard to the wearer. That it goes slowly otherwise is up to scene_mcp_test.gd (_long_replies).
	while peer._piece.is_valid():
		if peer._task < 0:
			peer._advance(1 << 40)
		await process_frame
	var clip := await _reply("save_episode")
	U.check("the save goes on to its end", clip.get("first") == first and clip.get("last") == end)
	U.check("... and leaves control to whom it belongs", server.control != null and server.controller != peer)
	await other.call_tool("release")
	other.close()
	var path := Episode._path(clip.get("episode", ""))
	U.check("the file has what Godot itself would write of the frames as they were", _same(clip.get("episode", ""), expected),
			"%.1f MB of %.1f" % [FileAccess.get_size(path) / 1048576.0, expected.size() / 1048576.0])
	U.check("nothing else is left of it", not Array(_files()).any(func(f: String) -> bool: return f.ends_with(".tmp")))
	client.begin("tools/call", {"name": "replay", "arguments": {"first": server.history.last}})
	await _no("the next command says why control is over", "worn")
	await _take()
	var shown := await _call("play_episode", {"episode": clip.get("episode", ""), "mode": "state", "until": first + 40})
	U.check("the episode plays", shown.get("frame") == first + 40 and shown.get("difference", {1: 1}).is_empty())


## The answer of the worker comes after control has ended.
func _worn_while_opening() -> void:
	var clip := await _call("save_episode", {"first": server.history.last - 5, "last": server.history.last})
	var hold := Hold.new()
	hold.everyone()
	client.begin("tools/call", {"name": "play_episode", "arguments": {"episode": clip.get("episode", ""), "mode": "state"}})
	var peer = server.clients[-1]
	await _until(func() -> bool: return peer._then.is_valid())
	await _worn("before play_episode has begun")
	hold.let_go()
	await _no("... which then does not begin", "worn")
	U.check("... and leaves the scene to the wearer", server.job.is_empty() and main.drive == main.live_frame)
	await _take()


func _worn_while_replaying() -> void:
	var clip := await _saved({"first": server.history.first(), "last": server.history.last})
	for mode in ["state", "simulate", ""]:
		if mode == "":
			client.begin("tools/call", {"name": "replay", "arguments": {"first": server.history.first(), "last": server.history.last}})
		else:
			client.begin("tools/call", {"name": "play_episode", "arguments": {"episode": clip.get("episode", ""), "mode": mode}})
		await _until(func() -> bool: return not server.job.is_empty() and server.job.index > server.job.first + 5)
		await _worn("in the middle of a long episode (%s)" % mode if mode != "" else "in the middle of a long replay")
		await _no("... which ends there", "worn")
		await _take()


## What is not one recording is neither saved nor replayed.
func _broken_ranges() -> void:
	RenderingServer.frame_pre_draw.connect(_pace)
	for i in 5:
		await process_frame
	var toy: String = main.toys.world.balls[0].id
	main.toys.world.reset()
	await process_frame
	var gone := server.history.last         # the first frame without it
	var unseen := main.toys.ball_on_floor(1.0, Vector2(3.0, 3.0), 0.2, Color.WHITE).id
	for i in 3:
		await process_frame
	# While the speed check holds the scene, its frames are not in the history, nor what becomes of the toys.
	main.hold = true
	for i in 5:
		await process_frame
		if i == 2:
			main.toys.world.reset()
	main.hold = false
	var shown := server.history.last + 1    # the first after them
	await _until(func() -> bool: return server.history.last > shown + 5)
	await _take()
	var before := _files()
	client.begin("tools/call", {"name": "save_episode", "arguments": {"first": gone - 3, "last": server.history.last}})
	await _no("a frame the simulation took without recording", "Missing simulation step before frame %d" % shown)
	U.check("... can still be shown", (await _call("replay", {"first": gone - 3, "last": server.history.last})).get("frame") == server.history.last)
	for tool in ["save_episode", "replay"]:
		U.check("%s up to there" % tool, not (await _call(tool, {"first": gone - 3, "last": shown - 1})).is_empty())
	before = _files()
	client.begin("tools/call", {"name": "replay", "arguments": {"first": gone - 3, "last": shown - 1, "changes": {"color": {"object": toy, "rgb": [1, 0, 0]}}}})
	await _no("a toy that is not there any more", "Object absent at frame %d" % gone)
	client.begin("tools/call", {"name": "replay", "arguments": {"first": shown - 2, "last": server.history.last, "changes": {"color": {"object": unseen, "rgb": [1, 0, 0]}}}})
	await _no("a toy that went while nothing was recorded", "Object absent at frame %d" % shown)
	U.check("... and one that is there", (await _call("replay", {"first": shown - 2, "last": shown - 1, "changes": {"color": {"object": unseen, "rgb": [1, 0, 0]}}})).get("frame") == shown - 1)
	client.begin("tools/call", {"name": "replay", "arguments": {"first": gone - 3, "changes": {"color": {"object": "no such toy", "rgb": [1, 0, 0]}}}})
	await _no("a toy that was never there", "Object absent at frame %d" % (gone - 3))
	# Of the second branch only the frame it comes from tells: it takes the next step after the first one's last.
	for steps in [3, 1]:
		await _call("replay", {"first": shown + (1 if steps == 3 else 4)})
		var branch := server.history.last + 1
		await _call("step", {"frames": steps})
		for tool in ["save_episode", "replay"]:
			client.begin("tools/call", {"name": tool, "arguments": {"first": branch - 1, "last": server.history.last}})
			await _no("another branch, %s" % tool, "branch at frame %d" % branch)
	U.check("... whose steps would fit", not server.history._breaks.is_empty() and server.history.frame(server.history.last).updates
			== server.history.frame(server.history.last - 1).updates + 1)
	U.check("no file is left of them", _files() == before)
	RenderingServer.frame_pre_draw.disconnect(_pace)
	await _call("release")
	client.close()
	server.free()


## As OpenXR does: what happens to the toys after a frame is recorded belongs to the next one (Main._drawn).
func _pace() -> void:
	if main.rate.trace.current:
		main.rate.trace.current.paced_ns = roundi(1e9 / 60.0)


## Nobody will learn the episode's name. Control ends with the client as always.
func _gone_while_saving() -> void:
	var before := _files()
	for says_so in [false, true]:
		var left := await _begin_save()
		if says_so:
			client.send({"method": "notifications/cancelled", "params": {"requestId": client.serial}})
		client.close()
		await _until(func() -> bool: return server.control == null and server.clients.is_empty())
		U.check("the client goes in the middle of a save%s: control ends at once, and no file is left" % (" and says so" if says_so else ""), left.size() > BLOCKS - 20 and _files() == before, "%d blocks left" % left.size())
		await client.open(server.server.get_local_port())
		await _take()
	var clip := Episode.new(main.scene, server.clients[-1])
	var frames := server.history.read(range(server.history.last - 499, server.history.last + 1))
	clip.begin(server.history.last - 499, server.history.last, "test", {}, [])
	clip.rest = frames
	for block in frames.blocks:
		clip.add(block, frames.numbers)
	clip.client.gone = true
	var rest := frames.rest.duplicate(true)
	var said := clip.write()
	U.check("a worker leaves the rows to the main thread", rest.size() > 10 and rest.any(func(r: Array) -> bool: return r[0] is Array) and frames.rest == rest)
	clip.client.gone = false
	U.check("it goes while the file is being written: no file is left", said != "" and _files() == before, said)


## The game goes while a worker still opens an episode or has not even begun: the pool is busy.
func _exit_while_opening(id: String) -> void:
	var hold := Hold.new()
	hold.everyone()
	client.begin("tools/call", {"name": "play_episode", "arguments": {"episode": id, "mode": "state"}})
	var peer = server.clients[-1]
	await _until(func() -> bool: return peer._then.is_valid())
	await _put_on()
	hold.closing = peer
	server.free()
	hold.let_go()
	U.check("the server goes before an episode is open", peer._task < 0)


## A server with what the history of the last one had, or with none.
func _serve(was := []) -> void:
	server = Server.new(main, "test", 0)
	main.add_child(server)
	if was:
		for key: StringName in [&"last", &"_events", &"_toys", &"_bodies", &"_breaks", &"_updates", &"_rows", &"_bytes", &"_times", &"_timed", &"_blocks"]:
			server.history.set(key, was[0].get(key))
		server.current = was[1]
	for i in 12:
		await process_frame
	await client.open(server.server.get_local_port())


func _run() -> void:
	await main.ready
	main.wear = Main.Wear.new(hmd)
	main.submitted.connect(_count)
	await _serve()
	await _broken_ranges()
	await _serve()
	await _fill()
	await _read()
	await _light()
	await _worn_while_saving()
	await _worn_while_opening()
	await _worn_while_replaying()
	await _gone_while_saving()
	var clip := await _call("save_episode", {"first": server.history.last - 5, "last": server.history.last})
	var was := [server.history, server.current]
	await _exit_while_opening(clip.get("episode", ""))
	await _serve(was)
	await _take()
	var before := _files()
	var frames := await _begin_save()
	await _put_on()
	U.check("the server goes in the middle of a save", frames.size() > 0)
	was = [server.history, server.current]
	server.free()
	U.check("... and no file is left", _files() == before, str(_files()))
	# and once more with all of the game
	await _serve(was)
	await _take()
	await _begin_save()
	await _put_on()
	U.finish(self)
