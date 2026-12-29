extends SceneTree
## An agent saves, opens and replays recordings as long as the whole history while someone may put the
## headset on: no frame waits for it, the picture comes back as without it, and the file is whole or not
## there. Exit status 1 on any failure:
##   godot -d --path . --resolution 64x64 --fixed-fps 60 -s res://tests/episode_test.gd
## How long this machine takes says nothing about the headset. So the test counts what the main thread
## does between two frames, as length_hold_test.gd does: lines of script (hence -d) and bytes read from and
## written to files. For the order of things it stops the worker in the middle of its work (Stuck).

const U := preload("res://tests/util.gd")
const Client := preload("res://tests/mcp_client.gd")
const Server := preload("res://scene/mcp.gd")
const Frame := Server.Frame
const Episode := Server.Episode
const LIVE := 240               # frames recorded, of which the whole history is made
const SHORT := 10               # frames of a recording that surely delays nobody
## What a call for the whole history may cost the main thread in one frame beyond one for SHORT. On the
## Frame 1000 lines take 0.2 ms, as much as the game spends on a long reply (Peer.SLICE_US).
const LINES := 1000
const BYTES := 10000            # in all. Reading the counters is up to 800 of them
## What the engine does inside a line nothing here counts. It has to be timed: less than so much of what
## saving the whole history takes here, in the best of PASSES, as a machine shared with others stalls.
const SHARE := 0.03
const PASSES := 3
const MANY := 1 << 30           # lines, for the debugger never to stop

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var server: Server
var client := Client.new(self)
var last := {}                  # what the main thread did since the frame before (_count)
var most := {}                  # the most of each since _watch
var _ran := 0.0
var _bytes := 0


## The timing of a recorded frame. Whoever encodes it waits here, except the main thread: that would never
## be told to go on.
class Stuck extends FrameTrace.Sample:
	var was: FrameTrace.Sample
	var reached := false
	var by_main := false
	var go := false

	func data() -> Dictionary:
		by_main = OS.get_thread_caller_id() == OS.get_main_thread_id()
		reached = true
		var until := Time.get_ticks_msec() + 20_000
		while not go and not by_main and Time.get_ticks_msec() < until:
			OS.delay_usec(100)
		return was.data()


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(64, 64))
	left = U.controller(&"left_hand")
	right = U.controller(&"right_hand")
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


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


## Someone puts the headset on. Returns how many frames listened to it until control had ended.
func _put_on() -> int:
	hmd.sensor = true
	var heard := 0
	var at := server.views._listened
	var start := Time.get_ticks_msec()
	while server.control and Time.get_ticks_msec() - start < 20_000:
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


## Until ready, with the game going on. False if that takes a minute.
func _until(ready: Callable) -> bool:
	var start := Time.get_ticks_msec()
	while not ready.call():
		if Time.get_ticks_msec() - start > 60_000:
			return false
		await process_frame
	return true


func _stop_at(n: int) -> Stuck:
	var f := Frame.new()
	var recorded := server._frame(n)
	for key in Frame.fields(Frame):
		f.set(key, recorded.get(key))
	var stuck := Stuck.new()
	stuck.was = f.timing
	f.timing = stuck
	server.history[n % Server.CAPACITY] = f
	return stuck


## The history as after a long play: all its places taken by one recording, with every toy there may be
## on the move. Returns its first frame.
func _fill() -> int:
	for i in 40:
		right.set_input(&"by_button", i % 2 == 0)
		left.set_input(&"ax_button", i % 2 == 0)
		await process_frame
	var from := server.last
	while server.last < from + LIVE:
		var t := server.last * 0.05
		hmd.head = Transform3D(Basis(Vector3.UP, 0.3 * sin(t)), Vector3(0.02 * sin(2.0 * t), 1.64, 0.0))
		for h in [left, right]:
			h.set_pose(&"grip", Transform3D(Basis(Vector3.UP, 0.1 * sin(t)), Vector3(0.1, 1.2 + 0.05 * sin(t), -0.4)),
					Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		if server.last % 60 == 1:
			for b in main.toys.world.balls + main.toys.world.cubes:
				b.U += Vector4(0.0, 0.5, 0.5, 0.0)
				b.still = 0.0
		await process_frame
	await _take()
	var some := range(server.last - LIVE + 1, server.last + 1).map(server._frame)
	var first := server.last + 1
	for i in Server.CAPACITY:
		var f := Frame.new()
		for key in Frame.fields(Frame):
			f.set(key, some[i % LIVE].get(key))
		f.number = first + i
		f.parent = f.number - 1
		f.updates = main.hands.frames - Server.CAPACITY + 1 + i
		server.history[f.number % Server.CAPACITY] = f
	server.last = first + Server.CAPACITY - 1
	server.current = server._frame(server.last)
	server.control.original = server.current
	U.check("a whole history", server._first() == first and server._frame(first).number == first)
	return first


## The most the main thread does in a frame of such a call for the last count frames, or of an episode of them.
func _cost(tool: String, count: int) -> Dictionary:
	var args := {"first": server.last - count + 1, "last": server.last}
	if tool == "replay":
		args.changes = {"color": {"object": server.current.bodies[0].id, "rgb": [1, 0, 0]}}
	elif tool == "play_episode":
		var clip := await _call("save_episode", args)
		args = {"episode": clip.episode, "mode": "state", "until": clip.first}
	await _watch()
	var start := Time.get_ticks_usec()
	if tool != "replay":
		await _call(tool, args)
	else:
		# until its third frame, or it would go on through all the history
		client.begin("tools/call", {"name": tool, "arguments": args})
		if not U.check("the replay begins", await _until(func() -> bool: return not server.job.is_empty() and server.job.index > args.first + 2)):
			await _reply(tool)
	var cost := most.duplicate()
	cost.all = (Time.get_ticks_usec() - start) / 1000.0
	if tool == "replay":
		client.close()
		await _until(func() -> bool: return server.control == null)
		await client.open(server.server.get_local_port())
		await _take()
	return cost


## A recording as long as the whole history costs the main thread no more in any frame than a short one.
func _light() -> void:
	var save := INF     # ms
	for tool: String in ["save_episode", "play_episode", "replay"]:
		var costs := {}
		for count: int in [SHORT, Server.CAPACITY]:
			costs[count] = {"lines": 0.0, "bytes": 0.0, "ms": INF}
			for i in PASSES:
				var cost := await _cost(tool, count)
				costs[count].lines = maxf(costs[count].lines, cost.lines)
				costs[count].bytes = maxf(costs[count].bytes, cost.bytes)
				costs[count].ms = minf(costs[count].ms, cost.ms)
				if tool == "save_episode" and count > SHORT:
					save = minf(save, cost.all)
		var whole: Dictionary = costs[Server.CAPACITY]
		var short: Dictionary = costs[SHORT]
		U.check("%s for the whole history: the main thread runs no more script in a frame than for %d" % [tool, SHORT],
				whole.lines < short.lines + LINES, "%d lines, %d" % [whole.lines, short.lines])
		U.check("... reads and writes no file", whole.bytes < BYTES, "%d bytes" % whole.bytes)
		U.check("... and leaves nothing long to the engine", whole.ms < short.ms + SHARE * save,
				"%.1f ms in a frame, %.1f, and all of a save takes %.0f" % [whole.ms, short.ms, save])


## What Godot itself would write of these frames, uncompressed.
func _expected(first: int, end: int) -> PackedByteArray:
	var clip := Episode.new(main.scene)
	var out := StreamPeerBuffer.new()
	out.put_var([clip._schema(), clip._scene, {"build": "test", "marker": main.build_info,
			"engine": Engine.get_version_info().string, "first": first, "last": end}])
	for n in range(first, end + 1):
		out.put_var(clip._encode(server._frame(n)))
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
	return DirAccess.open(Episode.DIRECTORY).get_files()


## A save of the whole history, its worker waiting at the first of these frames of it.
func _begin_save(at: Array) -> Array:
	var first := server._first()
	var stops := at.map(func(i: int) -> Stuck: return _stop_at(first + i))
	client.begin("tools/call", {"name": "save_episode", "arguments": {"first": first, "last": server.last}})
	U.check("a save is under way, on another thread", await _until(func() -> bool: return stops[0].reached) and not stops[0].by_main)
	return stops


## The game records again and its ring drops the first frames of the episode before they are encoded.
func _worn_while_saving() -> void:
	var first := server._first()
	var end := server.last
	var expected := _expected(first, end)
	var stops := await _begin_save([2, 5000])
	await _worn("in the middle of a save")
	var tenth: WeakRef = weakref(server._frame(first + 10))
	await _until(func() -> bool: return server.last > end + 20)
	U.check("the game records and drops the first frames", server.last > end + 20 and server._frame(first + 10) == null)
	stops[0].go = true
	await _until(func() -> bool: return stops[1].reached)
	U.check("the save keeps none of them longer than it needs it", tenth.get_ref() == null)
	stops[1].go = true
	var clip := await _reply("save_episode")
	U.check("the save goes on to its end", clip.get("first") == first and clip.get("last") == end)
	var path := Episode._path(clip.get("episode", ""))
	U.check("the file has what Godot itself would write of the frames as they were", _same(clip.get("episode", ""), expected),
			"%.1f MB of %.1f" % [FileAccess.get_size(path) / 1048576.0, expected.size() / 1048576.0])
	U.check("nothing else is left of it", not Array(_files()).any(func(f: String) -> bool: return f.ends_with(".tmp")))
	client.begin("tools/call", {"name": "replay", "arguments": {"first": server.last}})
	await _no("the next command says why control is over", "worn")
	await _take()
	var shown := await _call("play_episode", {"episode": clip.get("episode", ""), "mode": "state", "until": first + 40})
	U.check("the episode plays", shown.get("frame") == first + 40 and shown.get("difference", {1: 1}).is_empty())


## The answer of the worker comes after control has ended.
func _worn_while_opening() -> void:
	var clip := await _call("save_episode", {"first": server.last - 5, "last": server.last})
	for call: Array in [["play_episode", {"episode": clip.get("episode", ""), "mode": "state"}], ["replay", {"first": server.last}]]:
		client.begin("tools/call", {"name": call[0], "arguments": call[1]})
		var peer = server.clients[-1]
		await _until(func() -> bool: return peer._then.is_valid())
		var then: Callable = peer._then
		var made := []
		peer._then = made.append
		await _worn("before %s has begun" % call[0])
		await _until(func() -> bool: return not made.is_empty())
		then.call(made[0])
		await _no("... which then does not begin", "worn")
		U.check("... and leaves the scene to the wearer", server.job.is_empty() and main.drive == main.live_frame)
		await _take()


func _worn_while_replaying() -> void:
	var clip := await _call("save_episode", {"first": server._first(), "last": server.last})
	for mode in ["state", "simulate"]:
		client.begin("tools/call", {"name": "play_episode", "arguments": {"episode": clip.get("episode", ""), "mode": mode}})
		await _until(func() -> bool: return not server.job.is_empty() and server.job.index > clip.first + 5)
		await _worn("in the middle of a long episode (%s)" % mode)
		await _no("... which ends there", "worn")
		await _take()


## Nobody will learn the episode's name. Control ends with the client as always.
func _gone_while_saving() -> void:
	var before := _files()
	for at: Array in [[2, 5000], [Server.CAPACITY - 1]]:
		var stops := await _begin_save(at)
		client.close()
		for i in 3:
			await process_frame
		stops[0].go = true
		U.check("the client goes %s: control ends" % ("in the middle of a save" if at.size() > 1 else "as the file is to be written"),
				await _until(func() -> bool: return server.control == null and server.clients.is_empty()))
		U.check("... %sno file is left" % ("the rest is not even encoded, " if at.size() > 1 else ""),
				not stops[-1].reached == (at.size() > 1) and _files() == before, str(_files()))
		stops[-1].go = true     # it stays in the history
		await client.open(server.server.get_local_port())
		await _take()


## The game exits in the middle of a save. It ends that at once and waits for the worker.
func _exit() -> Array:
	var stops := await _begin_save([2, 5000])
	await _put_on()
	return stops


func _run() -> void:
	await main.ready
	main.wear = Main.Wear.new(hmd)
	main.submitted.connect(_count)
	server = Server.new(main, "test", 0)
	main.add_child(server)
	for i in 12:
		await process_frame
	await client.open(server.server.get_local_port())
	await _fill()
	await _light()
	await _worn_while_saving()
	await _worn_while_opening()
	await _worn_while_replaying()
	await _gone_while_saving()
	var before := _files()
	var stops := await _exit()
	stops[0].go = true
	var old := server
	main.remove_child(old)
	U.check("the server goes in the middle of a save: no file is left", not stops[1].reached and _files() == before, str(_files()))
	stops[1].go = true
	# and once more with all of the game
	server = Server.new(main, "test", 0)
	main.add_child(server)
	server.history.assign(old.history)
	server.last = old.last
	server.current = old.current
	old.free()
	await client.open(server.server.get_local_port())
	await _take()
	stops = await _exit()
	stops[0].go = true
	U.finish(self, hmd, [left, right])
