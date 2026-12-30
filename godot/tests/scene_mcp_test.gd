extends SceneTree
## A client on the same stream tools/frame.sh forwards. Use a real multiview viewport
## and the game's own hands, physics, drawing and HUD. The physical trackers keep
## changing while the client rewinds. A disconnect must return control. Capture
## a live throw before takeover, then change even the headset calibration.
##   godot --path . --fixed-fps 60 -s res://tests/scene_mcp_test.gd

const U := preload("res://tests/util.gd")
const Client := preload("res://tests/mcp_client.gd")
const Server := preload("res://scene/mcp.gd")
const Codec := Server.History.Codec
var main: Main
var hmd
var right: XRControllerTracker
var left: XRControllerTracker     # _support_episode's
var server: Server
var client := Client.new(self)
var paces := 0


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(320, 352))
	right = U.controller(&"right_hand")
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	RenderingServer.frame_pre_draw.connect(_pace)
	_run()


## No wait below has a limit of its own. A game that gets nowhere ends the test here.
func _process(_delta: float) -> bool:
	if client.stuck():
		U.finish(self)
	return false


## Only once the scene is gone. If an agent is in control at the exit, the server first gives the headset
## back to Godot (views.gd), and a simulated one left there crashes it.
func _finalize() -> void:
	U.unplug(hmd, [left, right] if left else [right])


## Pace the frames as OpenXR does, so the toys' physics runs after a frame is submitted, for the
## next one (Main._drawn). Of every seven frames one takes twice the time foreseen, and what the
## physics lacks is made up before that frame is drawn. Another takes two thirds of it, and its
## toys are drawn ahead of the clock.
func _pace() -> void:
	paces += 1
	if main.rate.trace.current:
		main.rate.trace.current.paced_ns = roundi(1e9 / 60.0 * {0: 0.5, 3: 1.5}.get(paces % 7, 1.0))


## A recording says nothing about the headset if the toys were not stepped as in it.
func _stepped_ahead(first: int, end: int) -> bool:
	var frames := range(first, end + 1).map(server.history.frame)
	return frames.all(func(f: Server.Frame) -> bool: return f.ahead > 0.0) \
			and frames.any(func(f: Server.Frame) -> bool: return f.lead > 0.005) \
			and frames.any(func(f: Server.Frame) -> bool: return f.ahead < 0.75 / 60.0 and f.lead == 0.0)


func _call(tool: String, args := {}) -> Dictionary:
	var reply: Dictionary = await client.call_tool(tool, args)
	var good: bool = reply.has("result") and not reply.result.get("isError", false)
	if not U.check(tool, good, "" if good else str(reply).left(300)):
		await _finish()
	return reply.result


func _state(tool: String, args := {}) -> Dictionary:
	var result := await _call(tool, args)
	return result.data


func _connect() -> void:
	var init: Dictionary = await client.open(server.server.get_local_port())
	U.check("initialized", init.result.serverInfo.version == "test" and init.result.capabilities.has("tools"))


func _reject(name: String, args: Dictionary, reason: String) -> void:
	var reply := await client.rpc("tools/call", {"name": name, "arguments": args})
	U.check(name + " rejects " + reason, reply.result.get("isError", false)
			and reason in reply.result.content[0].text and server.control != null, str(reply.result.content[0].text).left(110))


## What a client shows its model has to be enough to call a tool. Codex passes on the
## descriptions alone, without the limits and defaults beside them.
func _described(schema: Dictionary, path: String) -> Array:
	var missing := []
	for key in schema.get("properties", {}):
		var field: Dictionary = schema.properties[key]
		var text: String = field.get("description", "")
		var needs := []
		if field.get("maximum", 0) and field.maximum < 2147483647:
			needs = [field.minimum, field.maximum]
		elif field.type == "array" and field.items.has("maximum"):
			needs = [field.items.minimum, field.items.maximum]
		if field.has("default"):
			needs.append(field.default)
		if text == "" or needs.any(func(v): return not text.contains(JSON.stringify(v).trim_suffix(".0"))):
			missing.append(path + "." + key)
		missing.append_array(_described(field, path + "." + key))
	return missing


## Every row reaches the agent, however many there are: Codex silently cuts the middle out
## of a reply over 48 000 bytes.
func _whole(result: Dictionary) -> bool:
	return not result.has("structuredContent") and result.content[0].text.to_utf8_buffer().size() < 48000


## A long reply comes together over several draws. One that fits into a single draw's wait
## on this machine can still cost the wearer a frame on the headset.
func _long_replies(object: String) -> void:
	var from := server.history.last
	while server.history.last < from + Server.Tools.WINDOW:
		await process_frame
	var last := server.history.last
	var ask := {"first": last - 119, "last": last, "samples": 120, "object": object}
	client.begin("tools/call", {"name": "history", "arguments": ask})
	var draws := [0]
	var count := func() -> void: draws[0] += int(server.clients.any(func(c): return c.get("_piece") and c._piece.is_valid()))
	process_frame.connect(count)
	var reply: Dictionary = await client.reply("tools/call")
	process_frame.disconnect(count)
	var rows: Array = reply.result.data.samples
	U.check("every one of 120 frames in one reply", rows.size() == 120 and rows[0].frame == last - 119 and rows[-1].frame == last
			and reply.result.data.get("next") == null and _whole(reply.result), "%d bytes" % reply.result.content[0].text.length())
	U.check("the reply took several draws", draws[0] > 1, "%d" % draws[0])
	var exact := await _state("state", {"frame": last - 60})
	var ball: Dictionary = exact.objects.filter(func(o): return o.id == object)[0]
	U.check("a row agrees with the state of its frame", rows[59].us == exact.us and absf(rows[59].object.l - ball.l) < 0.001
			and absf(rows[59].head[1] - exact.head.position[1]) < 0.001, str(rows[59]))
	ask.timing = true
	var seen := []
	for i in 4:
		var part := await _call("history", ask)
		U.check("part %d of the timed rows is whole" % i, _whole(part))
		seen.append_array(part.data.samples.map(func(row): return int(row.frame)))
		if part.data.next == null:
			break
		ask.first = part.data.next
	U.check("next leads through every frame once", seen == range(last - 119, last + 1), "%d rows" % seen.size())
	var timed := await _state("history", {"first": last - 60, "last": last - 60, "timing": true})
	U.check("a row's dt shows a late frame", absf(timed.samples[0].dt - exact.dt) < 1e-6, "%s, %s" % [timed.samples[0].dt, exact.dt])
	var none: Dictionary = await client.call_tool("history", {"first": last - 5, "last": last, "object": "no such toy"})
	U.check("a wrong id is an error, not a toy that never existed", none.result.get("isError", false)
			and "no such toy" in none.result.content[0].text, str(none.result.content[0].text))

	# Pieces of a known length, by the same connection.
	var peer: Server.Peer = server.clients[-1]
	var pieces := [0]
	peer.gather(func() -> bool:
		OS.delay_usec(Server.Peer.SLICE_US / 2 + 1)
		pieces[0] += 1
		return pieces[0] < 10)
	var most := 0
	while peer._piece.is_valid():
		var before: int = pieces[0]
		await process_frame
		most = maxi(most, pieces[0] - before)
	U.check("no more than its time between two draws", pieces[0] == 10 and most == 1, "%d pieces at once" % most)

	var few := await _state("history")
	U.check("defaults as described", few.samples.size() == 20 and few.samples[-1].frame - few.samples[0].frame == 299
			and not few.samples[0].has("timing"))
	for i in 200:
		server.logbook._log_message("%d %s" % [i, "я".repeat(1000)], false)
	var logs := await _call("logs", {"limit": 200})
	var lines: Array = logs.data.lines
	U.check("the newest messages that fit, and a sign of the others", _whole(logs) and lines[-1].text.begins_with("199 ")
			and lines[0].text.begins_with("%d " % (200 - lines.size())) and logs.data.older, "%d lines" % lines.size())
	var book := Server.Log.new()
	book.lines = [10, 20, 20, 30, 40].map(func(us): return {"us": us})
	var times := func(limit: int, us: int, radius: int) -> Array:
		var found := book.recent(limit, us, radius)
		return [found.older, found.lines.map(func(line): return line.us)]
	U.check("messages near a frame", times.call(9, 25, 5) == [false, [20, 20, 30]] and times.call(2, 25, 5) == [true, [20, 30]]
			and times.call(9, 100, 5) == [false, []] and times.call(2, 0, 0) == [true, [30, 40]])
	var later := Time.get_ticks_usec() + 1_000_000
	book.lines = [{"us": 1}, {"us": later}]
	book._log_message("said before, written after", false)
	U.check("a line the journal writes late keeps its place in time", book.lines.size() == 3 and book.lines[2].us == later
			and book.lines[1].text == "said before, written after")


## A headset laid down may keep the app running without a picture. The last one it showed must
## not pass for the frame asked about.
func _hidden() -> void:
	var rest: Transform3D = hmd.head
	hmd.shows = false
	hmd.head = rest * Transform3D(Basis(Vector3.UP, 0.5), Vector3.ZERO)
	for i in 3:
		await process_frame
	var reply: Dictionary = await client.call_tool("eyes", {"width": 0})
	U.check("a hidden session has no picture to give", reply.result.get("isError", false)
			and "no picture" in reply.result.content[0].text, str(reply.result.content[0].text).left(110))
	U.check("... but still a state", (await _state("state")).eyes.size() == 2)
	hmd.shows = true
	var shot := await _call("eyes", {"width": 0})
	U.check("the picture is back with the session", shot.content.size() == 3)
	hmd.head = rest


## Between the question and its first piece the node may go.
func _node_goes() -> void:
	var node := Node3D.new()
	node.name = "Brief"
	main.add_child(node)
	client.begin("tools/call", {"name": "tree", "arguments": {"path": "Brief"}})
	while not server.clients.any(func(c): return c._piece.is_valid()):
		await process_frame
	main.remove_child(node)
	var reply: Dictionary = await client.reply("tools/call")
	U.check("a node that went away still gets an answer", reply.result.get("isError", false)
			and "gone" in reply.result.content[0].text, str(reply.result.content[0].text))
	node.free()


## A client leaves while a worker still encodes its pictures. The game must not wait for it.
func _gone() -> void:
	await _connect()
	await _state("state")    # nothing left to read: the game sees at once that the client has gone
	var peer: Server.Peer = server.clients[-1]
	while peer._task >= 0:
		await process_frame
	# It works until five frames are drawn, or for ten times as long as they take here without it.
	var usual := Time.get_ticks_msec()
	for i in 5:
		await process_frame
	var until := Time.get_ticks_msec() + maxi(1000, 10 * (Time.get_ticks_msec() - usual))
	var draws := [0]
	peer._task = WorkerThreadPool.add_task(func() -> void:
		while draws[0] < 5 and Time.get_ticks_msec() < until:
			OS.delay_msec(1))
	client.close()
	while peer in server.clients:
		await process_frame
		draws[0] += 1
	U.check("a client that left does not hold the frame", draws[0] >= 5 and peer._task < 0, "%d draws" % draws[0])


## The sensor agrees and the headset has lain still for the whole time. Move the clock
## instead of waiting: how long a frame takes here must not decide what the game sees.
func _free() -> void:
	for i in 3:
		await process_frame
	main.wear._moved = Time.get_ticks_msec() - Main.Wear.STILL_MS
	main.wear._rested = main.wear._moved
	await process_frame
	U.check("the headset is free", main.wear.busy == "", main.wear.busy)


func _take() -> Dictionary:
	await _free()
	return await _state("take_control")


func _refused(reason: String) -> void:
	for i in 3:
		await process_frame
	var live := await _state("state")
	var reply: Dictionary = await client.call_tool("take_control")
	U.check("control refused: " + reason, reply.result.get("isError", false) and reason in reply.result.content[0].text
			and reason in live.headset and not server.control and XRServer.primary_interface == hmd, live.headset)


## Follow the rounds that listen to the headset, until control ends or there were so many.
func _listen(most: int) -> int:
	var heard := 0
	var at := server.views._beat
	while server.control and heard < most:
		await process_frame
		if server.views._beat != at:
			at = server.views._beat
			heard += 1
	return heard


## Whoever wears the headset keeps its picture, and an agent can still read the scene.
## The sensor and the movement each suffice, since either can fail.
func _in_use() -> void:
	await _refused("worn")
	for tool in ["history", "logs", "tree", "eyes"]:
		var read: Dictionary = await client.call_tool(tool)
		U.check("%s while worn" % tool, read.has("result") and not read.result.get("isError", false))
	hmd.sensor = null
	await _refused("no reading")
	hmd.sensor = false
	hmd.session = OpenXRInterface.SESSION_STATE_IDLE
	await _refused("no reading")
	hmd.session = OpenXRInterface.SESSION_STATE_FOCUSED
	await _free()
	hmd.head.origin.y += 0.06
	await _refused("moved")
	await _free()
	hmd.head.basis = Basis(Vector3.UP, deg_to_rad(6.0)) * hmd.head.basis
	await _refused("moved")
	# Slow drift adds up to more than a move, but never within the time.
	await _free()
	for i in 3:
		hmd.head.origin.z += 0.04
		for k in 3:
			await process_frame
		main.wear._rested -= Main.Wear.STILL_MS
		await process_frame
	U.check("drift is not a move", main.wear.busy == "", main.wear.busy)
	for sign in ["worn", "moved"]:
		var live := await _take()
		# Tracking of a headset at rest wanders. The scene under control must not follow.
		var rest: Transform3D = hmd.head
		hmd.head.origin.x += 0.03
		main.recentered = true
		# There Godot complains of a frame without a picture. The game's own lines must survive it.
		var said := []
		hmd.at_end = func() -> void:
			print("no picture, ", sign)
			Journal.line("meanwhile ", said.size(), ", ", sign)
			said.append("meanwhile %d, %s" % [said.size(), sign])
			OS.delay_msec(5)      # time enough for the log's thread
		# Asked as it is drawn: before ControlSession.hold such a frame has the headset's camera.
		var follows := []
		var look := func() -> void:
			if server.views.listening:
				follows.append(main.recentered or main.camera.transform == hmd.head)
		RenderingServer.frame_pre_draw.connect(look)
		U.check("listening to the headset", await _listen(3) == 3)
		RenderingServer.frame_pre_draw.disconnect(look)
		hmd.at_end = Callable()
		var shot := await _call("eyes")
		U.check("control outlasts a headset at rest, the scene stays put", server.control != null
				and shot.data.head == live.head and shot.data.eyes == live.eyes
				and follows.size() > 1 and true not in follows, "%s" % [follows])
		var kept: Array = server.logbook.recent(4096, 0, 0).lines.map(func(l: Dictionary) -> String: return l.text)
		U.check("no complaint in the log, and no line lost", said.size() > 1 and said.all(func(t: String) -> bool: return t in kept)
				and not "no picture, " + sign in kept, "%s of %s" % [said.filter(func(t: String) -> bool: return t in kept), said])
		if sign == "worn":
			hmd.sensor = true
		else:
			hmd.head = rest.translated(Vector3(0.0, 0.3, 0.0))
		# One round may already be past its last reading when the headset changes. The next ends early.
		var heard := await _listen(3)
		U.check("%s: the picture is back" % sign, not server.control and heard <= 1
				and XRServer.primary_interface == hmd and XRServer.get_interfaces().any(func(x): return x.name == &"FakeHMD")
				and main.rate.is_processing() and main.menu.is_processing() and Engine.print_to_stdout, "after listening %d times" % heard)
		var late: Dictionary = await client.call_tool("step")
		U.check("%s: the client learns why" % sign, late.result.get("isError", false) and sign in late.result.content[0].text,
				late.result.content[0].text)
		hmd.sensor = false
	await _take()
	client.begin("tools/call", {"name": "step", "arguments": {"frames": 360}})
	for i in 5:
		await process_frame
	U.check("a long step is under way", not server.job.is_empty())
	hmd.sensor = true
	await _listen(3)
	var cut: Dictionary = await client.reply("tools/call")
	U.check("putting the headset on interrupts a long step", not server.control and server.job.is_empty()
			and cut.result.get("isError", false) and "worn" in cut.result.content[0].text)
	var log := await _state("logs", {"limit": 200})
	U.check("the journal has the sensor's changes", ["wear sensor: worn", "wear sensor: not worn", "wear sensor: no reading", "headset: free"].all(
			func(text): return log.lines.any(func(line): return line.text == text)))
	hmd.sensor = false


## Awaited, it never returns: this frame is the last, and the rest would only trip over what has failed.
func _finish() -> void:
	U.finish(self)
	await process_frame


## In flight the feet follow the head. Returning via the feet alone and calculating
## the head again changes a throw, even after the player has stopped moving.
func _hover_throw() -> void:
	var dt := 1.0 / 90.0
	await _state("step", {"head": {"position": [0, 1.6, 0], "angles": [0, 0, 0]},
			"right": {"buttons": ["ax_button"], "position": [0.02, 1.56, -0.52], "angles": [0, 0, 0]}})
	await _state("step", {"frames": 19, "seconds_per_frame": dt, "left": {"stick": [0, 1]},
			"right": {"trigger": 0.67}, "changes": {"fall": false}})
	await _state("step", {"right": {"buttons": ["by_button"], "grip": 1}})
	var before := await _state("step", {"frames": 9, "seconds_per_frame": dt, "right": {"position": [0.02, 1.58, -0.8]}})
	U.check("holding a ball in flight", not before.viewer.standing and before.controllers[1].held != null)
	var let_go := {"seconds_per_frame": dt, "right": {"grip": 0}}
	var original := await _state("step", let_go)
	await _state("step", {"right": {"buttons": ["ax_button"]}})
	await _state("replay", {"first": before.frame})
	var branch := await _state("step", let_go)
	U.check("same flying pose after a branch", branch.viewer == original.viewer)
	U.check("same throw from a hover after a reset", branch.objects == original.objects)


## Everything up to take_control comes from trackers. A different live projection,
## resolution or IPD must not perturb even one pixel of either recorded view.
func _live_throw() -> void:
	await _connect()
	hmd.head = Transform3D(Basis.IDENTITY, Vector3(0, 1.64, 0))
	hmd.gaze = Vector3(0.3, -0.05, -1).normalized()
	right.set_input(&"ax_button", true)
	for i in 3:
		await process_frame
	right.set_input(&"ax_button", false)
	# Floor contacts still give cubes tiny velocities until they sleep.
	# Let them settle so only the thrown ball tests the change in drag.
	for i in ceili(60.0 * BallWorld.SLEEP_TIME):
		await process_frame
	var first := server.history.last
	right.set_input(&"grip", 1.0)
	right.set_input(&"by_button", true)
	for i in 12:
		var grip := Transform3D(Basis.IDENTITY, Vector3(0.1, 1.5, -0.5 - 0.022 * i))
		right.set_pose(&"grip", grip, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		await process_frame
		right.set_input(&"by_button", false)
	# Release before waiting for a network reply, with the hand still on its way.
	# Holding the last pose for one more draw turns a throw into a set-down.
	var held_at := server.history.last
	right.set_pose(&"grip", Transform3D(Basis.IDENTITY, Vector3(0.1, 1.5, -0.5 - 0.022 * 12)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	right.set_input(&"grip", 0.0)
	for i in 6:
		hmd.head.basis = Basis(Vector3.UP, 0.06 * i)
		await process_frame
	var held := await _state("state", {"frame": held_at})
	U.check("live hand holds a ball", not held.controlled and held.controllers[1].held != null)
	var plain := await _call("eyes", {"width": 0})
	main.menu._set_foveation(4)
	var warped := await _call("eyes", {"width": 0})
	U.check("live release with gaze", plain.data.controllers[1].held == null and warped.data.gaze_tracked_or_held)
	hmd.setup(Transform3D(Basis(Vector3.UP, -1.2), Vector3(-0.2, 1.5, 0.3)),
			0.07, 0, Vector4(-0.96, 1.08, -0.94, 1.07))
	hmd.gaze = Vector3(-0.2, 0.1, -1).normalized()
	hmd.size = Vector2i(304, 288)
	main.menu._set_foveation(2)
	main.set_length(74.0)
	main.set_lift(1.0)
	right.invalidate_pose(&"grip")
	right.set_input(&"ax_button", true)
	for i in 6:
		await process_frame
	right.set_input(&"ax_button", false)
	var save := {"first": first, "last": warped.data.frame}
	var denied := await client.rpc("tools/call", {"name": "save_episode", "arguments": save})
	U.check("disk capture only under control", denied.has("result") and denied.result.isError)
	var live := await _take()
	U.check("scene and device changed", live.settings.lift_m == 1.0 and live.settings.eye_size != plain.data.settings.eye_size
			and live.eyes != plain.data.eyes and live.objects != plain.data.objects)
	for pair in [warped, plain]:
		var f: Dictionary = pair.data
		var recalled := await _state("replay", {"first": held.frame, "last": f.frame})
		var shot := await _call("eyes", {"width": 0})
		U.check("the cut is restored for replay", main.space.lift == f.settings.lift_m)
		for key in ["head", "gaze", "viewer", "controllers", "objects", "settings", "eyes", "us", "dt"]:
			U.check("live frame %d: %s" % [f.frame, key], f[key] == recalled[key] and f[key] == shot.data[key])
		for i in 2:
			U.check("live frame %d: same PNG for eye %d" % [f.frame, i], pair.content[i+1].data == shot.content[i+1].data)
	U.check("the throw was recorded with the physics after submission", _stepped_ahead(save.first, save.last))
	var clip := await _state("save_episode", save)
	var layout := main.scene.duplicate(true)
	layout["_comment"] = "Updated description"
	U.check("a comment edit keeps old episodes playable", Server.Episode.new(layout).open(clip.episode) == "")
	layout.erase("_comment")
	var spheres: Array = layout.spheres_A
	layout.erase("spheres_A")
	layout.spheres_A = spheres
	U.check("key order does not change the scene", Server.Episode.new(layout).open(clip.episode) == "")
	spheres.reverse()
	U.check("sphere order determines colour", "static scene" in Server.Episode.new(layout).open(clip.episode))
	spheres.reverse()
	layout.pillars_A[0][0] += 0.01
	U.check("moving a pillar changes the scene", "static scene" in Server.Episode.new(layout).open(clip.episode))
	var id: String = held.controllers[1].held
	U.check("episode records the birth and release of the same toy",
			clip.events.size() == 3 and clip.events[0].id == id and clip.events[0].action == "created"
			and clip.events.any(func(e): return e.id == id and e.reason == "throw" and e.frame > held.frame))
	for mode in ["state", "simulate"]:
		var playback := await _state("play_episode", {"episode": clip.episode, "mode": mode})
		U.check("same %s across the throw" % mode, playback.difference.is_empty() and playback.timeline == clip.events
				and playback.objects == warped.data.objects
				and playback.controllers == warped.data.controllers and playback.eyes == warped.data.eyes,
				str(playback.get("difference")))
		U.check("replay and source timings are separate", playback.timing == null and playback.recorded.timing != null)
		var shot := await _call("eyes", {"width": 0})
		for i in 2:
			var eye := "left" if i == 0 else "right"
			var expected: Dictionary = warped.data.images[eye]
			var got: Dictionary = shot.data.images[eye]
			U.check("episode %s: identical eye %d" % [mode, i], shot.content[i+1].data == warped.content[i+1].data
					and expected.pixels_sha256 == got.pixels_sha256 and got.size == expected.size
					and shot.data.recorded.episode == clip.episode)
	# Change only the free-flight law. State replay must remain identical,
	# simulation must catch the first free step even when seeded mid-grip.
	var flight := await _state("save_episode", {"first": held.frame, "last": save.last})
	var args := {"episode": flight.episode, "mode": "simulate"}
	var same := await _state("play_episode", args)
	U.check("throw history survives a mid-grip start", same.difference.is_empty())
	main.toys.world.air = false
	var changed := await _state("play_episode", args)
	var original := await _state("play_episode", {"episode": flight.episode, "mode": "state"})
	main.toys.world.air = true
	U.check("without drag only simulation diverges, on the very first free step",
			original.difference.is_empty() and changed.difference.get("field") == "objects"
			and changed.difference.frame == flight.events[0].frame + 1 and changed.difference.actual.id == id
			and changed.objects != original.objects, str(changed.difference))
	var part := await _state("play_episode", args.merged({"until": plain.data.frame}))
	U.check("stop at the chosen frame before the change of foveation",
			part.difference.is_empty() and part.eyes == plain.data.eyes and part.frame == plain.data.frame)
	await _reject("play_episode", {"episode": "../settings.cfg", "mode": "state"}, "hex")
	await _reject("play_episode", {"episode": "0".repeat(64), "mode": "state"}, "not found")
	await _reject("play_episode", args.merged({"until": flight.last + 1}), "outside")
	await _reject("play_episode", args.merged({"until": flight.first}), "initial state")
	var bad_path := await client.rpc("tools/call", {"name": "save_episode", "arguments": save.merged({"path": "../data"})})
	U.check("no path accepted on save", bad_path.error.code == -32602)
	var path := Server.Episode._path(flight.episode)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string("incomplete")
	file.close()
	await _reject("play_episode", args, "SHA-256")
	U.check("unusable episode left the selected frame alone", server.current.number == part.frame)
	await _state("release")
	var back := await _state("state")
	U.check("the return interval is marked separately", back.frames_since_release >= 0 and back.activity == "live"
			and not back.has("recorded") and not back.controlled)
	U.check("back to live views and settings", XRServer.primary_interface == hmd and main.rate.is_processing()
			and back.eyes == live.eyes and back.settings == live.settings and not back.controllers[1].tracked)


## The menu slides the throat's height and length while a ball rests where the floor bends and
## another falls. A simulated episode has to slide them in the same frames.
func _slide_episode() -> void:
	main.hands.empty()
	main.toys.world.reset()
	var throat := [main.space.lift, 2.0 * main.space.Lc]
	main.set_lift(1.0)
	main.place(Vector3(6.0, 0.0, 0.0), Main.START_FORWARD)
	main.toys.ball_on_floor(1.0, Vector2(3.1, 0.4), 0.2, Color.WHITE)
	main.toys.drop()
	for i in 3:
		await process_frame
	var first := server.history.last
	for i in 12:
		if i % 3 == 0:
			main.set_length(2.0 * main.space.Lc + 0.3)
		else:
			main.lift_to(main.chosen_lift() + (0.02 if i < 6 else -0.05))
		await process_frame
	await process_frame             # the throat gets the last height once that frame is submitted
	var last := server.history.last
	await _state("take_control")
	var clip := await _state("save_episode", {"first": first, "last": last})
	var replayed := await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
	U.check("the throat slides in a simulated episode as it did live", replayed.difference.is_empty()
			and is_equal_approx(replayed.settings.lift_m, 0.88), str(replayed.difference).left(200))
	await _state("release")
	main.lift_to(throat[0])
	main.set_length(throat[1])
	await process_frame


## The menu open in a recorded frame: a value stepped to and not yet in effect, the speed check's
## result, every row. By the time of the replay all of it is different, and release brings that back.
func _open_menu() -> void:
	var p := main.menu
	var length := 2.0 * main.space.Lc
	p.set_open(true)
	p.bench_status("замер: 6,9 мс\nпропусков 0 из 100")
	p.select("fly")
	p.change(1)
	# However many frames the pictures take, the value still waits and the head's lines stay.
	p.pending_t = -60.0
	main.rate.pause()
	var was := U.menu_look(p)
	var shot := await _call("eyes", {"width": 0})
	U.check("recorded with a value picked, not yet in effect", p.pending == 1 and U.menu_look(p) == was
			and str(was).contains("без гравитации") and str(was).contains(str(Menu.COLOR_PENDING)))
	main.rate.resume()
	p.move(1)
	for i in 6:
		await process_frame
	main.set_gravity_view(1)
	main.set_length(30.0)
	p.show_beam(not main.hands.beam)
	p.set_strip(false)
	p.bench_status("замер: другой")
	p.move(1)
	for i in 6:
		await process_frame
	var live := await _take()
	var now := U.menu_look(p)
	U.check("other settings since", live.settings.menu_open and not live.settings.fall and now != was)
	var frame: int = JSON.parse_string(shot.content[0].text).frame
	await _state("replay", {"first": frame})
	U.check("replay: the menu as it was", U.menu_look(p) == was, _missing(was, U.menu_look(p)))
	var again := await _call("eyes", {"width": 0})
	for i in 2:
		U.check("replay: the whole picture of eye %d with the menu open" % i, again.content[1 + i].data == shot.content[1 + i].data)
	await _state("step", {"frames": 3, "changes": {"gravity_view": 2}})
	U.check("a step from there: the menu stays the frame's", U.menu_look(p) == was, _missing(was, U.menu_look(p)))
	var clip := await _state("save_episode", {"first": frame - 2, "last": frame})
	for mode in ["state", "simulate"]:
		await _state("replay", {"first": live.frame})
		U.check("back at the last live frame, the menu too", U.menu_look(p) == now, _missing(now, U.menu_look(p)))
		var played := await _state("play_episode", {"episode": clip.episode, "mode": mode})
		U.check("episode, %s: the menu as it was" % mode, played.difference.is_empty() and U.menu_look(p) == was, _missing(was, U.menu_look(p)))
	# A recording of a build whose menu had one row less, its columns narrower.
	var short: Dictionary = server.history.frame(frame).rows
	short.lines.pop_back()
	short.width -= 0.05
	p.show_recorded("", short, Color.BLACK)
	U.check("another menu's rows: all of them and no others", p.labels.all(func(l: Array) -> bool:
			return l[0].visible == (p.labels.find(l) < short.lines.size())))
	await _state("release")
	var after := U.menu_look(p)
	# The head's lines count the frames of the second, so they move on.
	var steady := func(look: Array) -> Array: return look.filter(func(s: String) -> bool: return not s.contains("кадр/с"))
	U.check("release: the menu of now", steady.call(after) == steady.call(now) and p.pending == -1, _missing(steady.call(now), after))
	main.set_gravity_view(0)
	main.set_length(length)
	main.set_fall(true)
	p.show_beam(not main.hands.beam)
	p.set_strip(true)
	p.bench_status("")
	p.set_open(false)


## What one look has and the other lacks.
func _missing(want: Array, got: Array) -> String:
	return str(want.filter(func(s: String) -> bool: return not got.has(s))).left(300)


# A pull up to the frame after the flick, the ball on its way. Returns null if the hand pulled nothing.
func _begin_pull() -> BallWorld.Body:
	hmd.head = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	for i in 4:
		await process_frame
	main.place(Main.START_POS, Main.START_FORWARD)
	main.hands.empty()
	main.toys.world.reset()
	var toy := main.toys.ball_on_floor(1.0, Vector2(13, 0.4), 0.25, Color.WHITE)
	var at := Vector3(0.2, 1.2, -0.3)
	var b := Basis.looking_at(Vector3(0.4, 0.25, 3.0) - at)
	right.set_input(&"grip", 0.0)
	main.drive = main.live_frame
	for name in [&"grip", &"aim"]:
		right.set_pose(name, Transform3D(b, at), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	for i in Hands.AIM_EVERY + 1:
		await process_frame
	right.set_input(&"grip", 1.0)
	await process_frame
	var hand := main.hands.list[1]
	for i in 8:
		var grip := Transform3D(b * Basis(Vector3.RIGHT, (i + 1) * 10.0 / 60.0), at)
		right.set_pose(&"grip", grip, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		await process_frame
		if hand.pull:
			await process_frame
			return toy
	return null


# Start before the flick and replay the pull to its catch.
func _pull_episode() -> void:
	var toy := await _begin_pull()
	var hand := main.hands.list[1]
	var first := server.history.last - 3
	for i in 90:
		if hand.held:
			break
		await process_frame
	if not U.check("recorded a pull from before its flick to a catch", toy != null and hand.held == toy):
		return
	var end := server.history.last
	U.check("the pull was recorded with the physics after submission", _stepped_ahead(first, end))
	var live := await _take()
	var clip := await _state("save_episode", {"first": first, "last": end})
	var args := {"episode": clip.episode, "mode": "simulate"}
	var replayed := await _state("play_episode", args)
	U.check("the same flick, flight and catch", replayed.difference.is_empty()
			and replayed.timeline == clip.events and replayed.controllers[1].held == toy.id
			and clip.events[0].reason == "pull" and clip.events[0].frame > first, str(replayed.difference))
	# Drop a second playback in the middle, while the two hands and the
	# selected view belong to a different object graph.
	client.begin("tools/call", {"name": "play_episode", "arguments": args})
	# How many frames the worker takes to open it depends on this machine.
	while server.job.get("index", 0) < first + 3:
		await process_frame
	U.check("episode under way", not server.job.is_empty() and main.hands.list[1] != hand)
	client.close()
	for i in 30:
		await process_frame
		if not server.control:
			break
	U.check("disconnect in a saved episode returns the original hand, toy and views",
			not server.control and server.job.is_empty() and main.hands.list[1] == hand and hand.held == toy
			and server.current.number == live.frame and XRServer.primary_interface == hmd and main.rate.is_processing())


# A pulled ball on its way. Control, a replay and the return each put back both the pull and the ball,
# also when the replayed frame has another throat length than the live scene.
func _pull_control() -> void:
	await _connect()
	var hand := main.hands.list[1]
	for stretched in [false, true]:
		var what := "the length changed since" if stretched else "taken over in its flight"
		var toy := await _begin_pull()
		var still := func(_dt: float) -> void: pass    # wait here for the request to arrive
		main.drive = still
		await process_frame
		if not U.check("a ball is on its way (%s)" % what, toy != null and hand.pull != null and toy.held == &""):
			return
		var flying := server.history.last
		if stretched:
			main.set_length(2.0 * main.space.Lc - 10.0)
			main.drive = main.live_frame
			for i in 60:
				await process_frame
			U.check("%s: the ball was caught meanwhile" % what, hand.held == toy and hand.pull == null)
			right.set_input(&"grip", 0.0)
			for i in 5:
				await process_frame
		var live := await _take()
		var seen := await _state("replay", {"first": flying})
		U.check("%s: the replayed ball flies again" % what, _object(seen, toy.id).held == ""
				and seen.controllers[1].pull == toy.id and seen.controllers[1].held == null)
		var caught := await _state("step", {"frames": 90, "seconds_per_frame": 1.0 / 60.0})
		U.check("%s: under control it comes and is caught" % what, caught.controllers[1].held == toy.id
				and caught.controllers[1].pull == null and _object(caught, toy.id).held == "right_hand")
		await _state("replay", {"first": flying})
		var missed := await _state("step", {"frames": 150, "seconds_per_frame": 1.0 / 60.0, "right": {"grip": 0}})
		U.check("%s: the grip opened, it is free" % what, missed.controllers[1].held == null
				and missed.controllers[1].pull == null and _object(missed, toy.id).held == "")
		await _state("replay", {"first": flying})
		await _state("release")
		U.check("%s: back in the scene before control" % what, 2.0 * main.space.Lc == live.settings.length_m
				and seen.settings.length_m == live.settings.length_m + (10.0 if stretched else 0.0))
		for i in 90:
			await process_frame
		if stretched:
			U.check("%s: the ball stays free" % what, toy.held == &"" and hand.held == null and hand.pull == null)
		else:
			U.check("%s: the live pull goes on to the catch" % what, hand.held == toy and toy.held == &"right_hand"
					and hand.pull == null)
	right.set_input(&"grip", 0.0)


static func _object(state: Dictionary, id: String) -> Dictionary:
	return state.objects.filter(func(b: Dictionary) -> bool: return b.id == id)[0]


# A stack settles, sleeps, and comes down when a new cube takes the place of the oldest, its bottom
# one. The impulses the contacts go on from (BallWorld.pushes) and what a sleeping cube rests on
# belong to the scene as much as the toys' places: without either a replay parts from the recording.
func _support_episode() -> void:
	await _connect()
	main.drive = main.live_frame
	right.set_input(&"grip", 0.0)
	left = U.controller(&"left_hand")
	left.set_pose(&"grip", Transform3D(Basis.IDENTITY, Vector3(-0.3, 1.2, -0.4)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	main.hands.empty()
	main.toys.world.reset()
	var half := Hands.NEW_CUBE_HALF
	var cubes: Array[BallWorld.Cube] = []
	for i in BallWorld.MAX_CUBES:
		var x := Vector3(13.0 + 0.02 * (i % 2), 0.4, half + (2.0 * half + 0.01) * i) if i < 3 else Vector3(11.0 + i, -2.0, half)
		var p := main.space.point_from_chart(1.0, x)
		var axes := []
		for ax: Vector3 in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
			axes.append(WormholeSpace.vector_from_chart(1.0, p[1], ax))
		cubes.append(main.toys.world.add_cube(p[0], p[1], Vector4.ZERO, axes, Vector3.ZERO, half, Color.WHITE))
	for i in 8:
		await process_frame
	var first := server.history.last
	var awake := not BallWorld.asleep(cubes[2]) and not main.toys.world.pushes.is_empty()
	for i in 72:
		await process_frame
	var slept := cubes.all(BallWorld.asleep)
	var up := main.space.height(cubes[2].l, cubes[2].n)
	left.set_input(&"ax_button", true)
	await process_frame
	left.set_input(&"ax_button", false)
	for i in 20:
		await process_frame
	var fell := up - main.space.height(cubes[2].l, cubes[2].n)
	var end := server.history.last
	await _take()
	var clip := await _state("save_episode", {"first": first, "last": end})
	var replayed := await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
	U.check("same stack settling and same fall without its bottom cube", awake and slept and fell > 0.2 and replayed.difference.is_empty()
			and clip.events.any(func(e): return e.id == cubes[0].id and e.reason == "capacity"),
			"slept %s, fell %.2f m, %s" % [slept, fell, replayed.difference])
	await _state("release")


func _lifetimes() -> void:
	var start := await _state("step", {"right": {"buttons": ["ax_button"], "position": [0.2, 1.1, -0.3]}})
	var victim: String = start.objects[0].id
	var added: Dictionary
	for i in BallWorld.MAX_BALLS + 1 - start.objects.filter(func(b): return b.kind == "ball").size():
		await _state("step", {"seconds_per_frame": 0.008})
		added = await _state("step", {"right": {"buttons": ["by_button"]}})
	var born: String = added.events[-1].id
	# Recordings may come from a build with different toy limits. Keep the
	# same total and turn just the first cube into one ball too many.
	var data := Codec.nested(Codec.timed(Codec.encode(server.current)))
	U.check("full ball list decodes", Codec.decode(data.duplicate(true)) != null)
	data[5][BallWorld.MAX_BALLS] = data[5][0].duplicate(true)
	U.check("reject a recording over the ball limit", Codec.decode(data) == null)
	await _state("step", {"changes": {"color": {"object": born, "rgb": [1, 0, 0]}}})
	var end := await _state("step", {"right": {"buttons": ["ax_button"]}})
	var clip := await _state("save_episode", {"first": start.frame, "last": end.frame})
	var actual := await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
	U.check("removal at capacity distinguished from a reset, even after re-creating the scene",
		actual.difference.is_empty() and actual.timeline == clip.events and actual.recorded.timing == null
		and actual.timeline.any(func(e): return e.id == victim and e.reason == "capacity" and e.frame == added.frame)
		and actual.timeline.any(func(e): return e.id == born and e.reason == "reset" and e.frame == end.frame))
	await _state("replay", {"first": start.frame})
	var branch := await _state("step")
	await _reject("save_episode", {"first": start.frame, "last": branch.frame}, "branch")


class Drawn extends CompositorEffect:
	var n := 0

	func _init() -> void:
		effect_callback_type = CompositorEffect.EFFECT_CALLBACK_TYPE_POST_TRANSPARENT

	func _render_callback(_type: int, _data: RenderData) -> void:
		n += 1


## So many frames of the scene's own. Those that ask the headset about its wearer come between them (_asked).
func _own(count: int) -> void:
	while count > 0:
		await process_frame
		count -= int(server.views.listening == 0)


## While the picture stands still the kernel lowers the GPU's clock. The headset must not get its
## frames before the clock is back, and the GPU gets work meanwhile, or the clock would stay (#195).
func _clock() -> void:
	if client.socket.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		await client.open(server.server.get_local_port())
	var dir := "user://gpu"
	DirAccess.make_dir_recursive_absolute(dir)
	var run_at := func(mhz: int) -> void:
		var f := FileAccess.open(dir + "/cur_freq", FileAccess.WRITE)
		f.store_line(str(mhz * 1_000_000))
	main.rate.gpu_clock = dir
	var effect := Drawn.new()
	var compositor := main.camera.compositor
	compositor.compositor_effects = compositor.compositor_effects + [effect]
	for fall in [422, 834]:
		run_at.call(834)
		await _take()
		var original := server.control.original
		run_at.call(fall)
		var reply := []
		(func() -> void: reply.append(await _state("release"))).call()
		while server.controller:
			await process_frame
		if fall == 834:
			U.check("a clock that never fell delays nothing", server.control == null and XRServer.primary_interface == hmd)
		else:
			if server.control:
				server.control.ended += 60_000    # not the time limit
			var before := effect.n
			await _own(8)
			U.check("a lowered GPU clock: the headset waits, so does the answer", server.control != null
					and XRServer.primary_interface == server.views and not main.rate.is_processing() and reply.is_empty())
			U.check("... and every frame of the scene's own is drawn meanwhile", effect.n >= before + 7, "%d of 8" % (effect.n - before))
			run_at.call(903)
			await _own(3)
			U.check("the clock is back: so is the picture", server.control == null and XRServer.primary_interface == hmd
					and main.rate.is_processing())
		while reply.is_empty():
			await process_frame
		U.check("the answer names the saved frame", reply[0].released and reply[0].restored == original.number)
	# The clock never comes back. README.md promises the picture after 0.2 s all the same. Set the
	# time of release instead of measuring the wait: a loaded machine draws slowly.
	for late in [false, true]:
		run_at.call(834)
		await _take()
		run_at.call(231)
		var reply := []
		(func() -> void: reply.append(await _state("release"))).call()
		while server.controller:
			await process_frame
		if server.control:
			server.control.ended = Time.get_ticks_msec() + (-200 if late else 60_000)
		await _own(3)
		U.check("0.2 s are over: the picture is back at any clock" if late else "a clock that stays low: the headset still waits",
				(server.control == null) == late)
		if server.control:
			server.control.ended = 1
		while reply.is_empty():
			await process_frame
	# wear.gd promises a wearer the picture within one listening frame. No waiting for the clock then.
	for waiting in [false, true]:
		run_at.call(834)
		await _take()
		run_at.call(231)
		if waiting:
			client.begin("tools/call", {"name": "release", "arguments": {}})
			while server.controller:
				await process_frame
			server.control.ended += 60_000
			for i in 3:
				await process_frame
		var held := server.control != null
		hmd.sensor = true
		while main.wear.busy == "":
			await process_frame
		U.check("%s, the GPU still slow, the headset is put on: its picture is back in the same frame"
				% ("control is ending" if waiting else "under control"), held and server.control == null
				and XRServer.primary_interface == hmd)
		if waiting:
			await client.reply("tools/call")
		hmd.sensor = false
	compositor.compositor_effects = compositor.compositor_effects.filter(func(e: CompositorEffect) -> bool: return e != effect)
	main.rate.gpu_clock = ""


## The frames that ask the headset about its wearer must never be late (Views.listen). So nothing is drawn in
## them, nor in the one before, which lets the GPU finish, and the headset's two begin when told to, not at the
## scene's own pace. The agent's work goes on around them, and comes out the same whether the headset was asked
## all the time or not at all.
func _asked() -> void:
	var effect := Drawn.new()
	var compositor := main.camera.compositor
	compositor.compositor_effects = compositor.compositor_effects + [effect]
	await _take()
	var start: int = (await _state("step", {"frames": 2, "seconds_per_frame": 0.008})).frame
	var throw := {"frames": 30, "seconds_per_frame": 0.008, "right": {"grip": 1, "position": [0.1, 1.5, -0.8]}}
	var ends := {}
	for often in [false, true]:
		var draws := {false: [], true: []}    # how often the eyes were drawn, by whether that frame was for asking
		var order := []                       # of those: which one, whether the headset was there, the pace
		var pace := Engine.max_fps
		var paces := {}                       # of the scene's own
		var seen := [0, effect.n]
		var watch := func() -> void:
			var now := server.views.listening
			draws[seen[0] > 0].append(effect.n - seen[1])
			seen[0] = now
			seen[1] = effect.n
			if now:
				order.append([now, XRServer.get_interfaces().any(func(x: Dictionary) -> bool: return x.name == &"FakeHMD"), Engine.max_fps])
			else:
				paces[Engine.max_fps] = true
				server.views._beat = 0 if often else Time.get_ticks_usec()
		server.views._beat = Time.get_ticks_usec()
		await process_frame
		seen[1] = effect.n
		RenderingServer.frame_pre_draw.connect(watch)
		var results := []
		await _state("replay", {"first": start})
		var end := await _state("step", throw)
		results.append([end.viewer, end.objects, end.controllers, end.frame - end.first])
		var clip := await _state("save_episode", {"first": end.first, "last": end.frame})
		var again := await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
		results.append([again.difference, again.objects == end.objects, again.frame == end.frame])
		var shown := await _state("replay", {"first": end.first, "last": end.frame})
		results.append([shown.objects == end.objects, shown.frame == end.frame])
		var shot := await _call("eyes", {"width": 64})
		results.append(shot.data.frame == end.frame and shot.content.size() == 3)
		RenderingServer.frame_pre_draw.disconnect(watch)
		ends[often] = results
		U.check("the headset asked %s: nothing drawn meanwhile" % ("all the time" if often else "not at all"),
				(draws[true].size() > 150) == often and draws[true].all(func(n: int) -> bool: return n == 0)
				and draws[false].count(1) > 90, "%d such frames, %s draws. Others: %d, %d without a draw" % [draws[true].size(),
				draws[true].reduce(func(a: int, n: int) -> int: return a + n, 0), draws[false].size(), draws[false].count(0)])
		if often:
			var round := [[1, false, pace], [2, true, 0], [3, true, 0]]
			U.check("each time one frame without the headset, then two with it", range(order.size()).all(
					func(i: int) -> bool: return order[i] == round[i % 3]), str(order.slice(0, 7)))
			U.check("the scene keeps its own pace between them", pace > 0 and paces.keys() == [pace], "%s, not %d" % [paces.keys(), pace])
	U.check("a step, an episode, a replay and a capture come out the same", ends[true] == ends[false]
			and ends[true][1] == [{}, true, true] and ends[true][2] == [true, true], str(ends).left(600))
	compositor.compositor_effects = compositor.compositor_effects.filter(func(e: CompositorEffect) -> bool: return e != effect)
	await _on_beat()
	await _state("release")


## The runtime gives a frame after a pause whatever is left of the display's current refresh. So the first one has to
## begin early in a refresh. The next one waits for the runtime, and sets the clock for the next time. A refresh is
## 0.4 s here, so that a busy machine is not taken for a wrong clock. Left alone, they would begin at 0.63 of it
## (Views.LISTEN_US) or later, the last at 0.13 of the next.
func _on_beat() -> void:
	const PERIOD := 400_000
	server.views._period = PERIOD
	var began := {}
	var phases := []
	var beats := []
	var watch := func() -> void:
		if server.views.listening == 2:
			phases.append(posmod(main.started_us - server.views._beat, PERIOD) / float(PERIOD))
		began[server.views.listening] = main.started_us
	RenderingServer.frame_pre_draw.connect(watch)
	for i in 4:
		OS.delay_msec(150 * i)
		await _listen(1)
		beats.append(server.views._beat == began[3])
	RenderingServer.frame_pre_draw.disconnect(watch)
	U.check("the headset is asked early in a refresh", phases.size() == 4
			and phases.all(func(p: float) -> bool: return p >= 0.25 and p < 0.5), str(phases))
	U.check("... counted from the last frame that waited for the runtime", beats.all(func(x: bool) -> bool: return x))


func _run() -> void:
	await main.ready
	main.wear = Main.Wear.new(hmd)
	server = Server.new(main, "test", 0)
	main.add_child(server)
	for i in 12:
		await process_frame
	await _connect()
	var listing := await client.rpc("tools/list")
	U.check("tools and input schema", listing.result.tools.size() == 11 and listing.result.tools[0].inputSchema.type == "object")
	var vague := []
	for tool in listing.result.tools:
		vague.append_array(_described(tool.inputSchema, tool.name))
	U.check("every parameter says what it is, its limits and default", vague.is_empty(), str(vague))
	var denied := await client.rpc("tools/call", {"name": "step"})
	U.check("cannot change the live scene", denied.result.isError and not server.control)
	var invalid := await client.rpc("tools/call", {"name": "step", "arguments": {"head": {"position": [1, 2]}}})
	U.check("invalid input rejected", invalid.error.code == -32602 and "3 items" in invalid.error.message, invalid.error.message)
	for wrong in [["history", {"samples": 121}, "from 1 to 120"], ["history", {"count": 5}, "samples"],
			["play_episode", {"episode": "0", "mode": "fast"}, "simulate"]]:
		invalid = await client.rpc("tools/call", {"name": wrong[0], "arguments": wrong[1]})
		U.check("the message says how to correct %s" % wrong[1], wrong[2] in invalid.error.message, invalid.error.message)
	await _hidden()
	await _node_goes()
	await _in_use()
	# Frame timing starts over after a release.
	for i in 12:
		await process_frame
	var tree := await _state("tree", {"depth": 2})
	U.check("running scene", tree.path == "." and tree.script == "res://main.gd" and tree.children > 0 and tree.has("properties"))
	var inner: Array = tree.nodes.filter(func(n): return n.children > 0)
	U.check("the tree to its depth", tree.nodes.size() == tree.children and inner.size() > 0 and inner.all(func(n):
			return n.nodes.size() == n.children and n.nodes.all(func(x): return x.path.begins_with(n.path + "/") and not x.has("nodes"))))
	var node := await _state("tree", {"path": inner[0].nodes[0].path, "depth": 0})
	U.check("one node and its properties", node.path == inner[0].nodes[0].path and node.has("properties") and not node.has("nodes"))
	var live := await _state("state")
	U.check("live stereo data", live.build == "test" and live.eyes.size() == 2 and live.eyes[0].eye == "left" and live.eyes[1].eye == "right")
	var sample := await _state("history", {"first": live.frame - 6, "last": live.frame - 5, "samples": 2, "timing": true})
	var previous: Dictionary = sample.samples[0]
	var t: Dictionary = previous.timing
	var snapshot := await _state("state", {"frame": previous.frame})
	U.check("delayed viewport queries belong to the recorded live draw", t == JSON.parse_string(JSON.stringify(Server.Frame._rounded(snapshot.timing)))
			and t.rd != null and t.gpu_ms > 0 and t.render_ms >= 0 and t.sim < sample.samples[1].timing.sim
			and t.draw < sample.samples[1].timing.draw and t.pre_us >= previous.us
			and t.post_us > t.pre_us and t.next_us == sample.samples[1].us, str(t))
	await _long_replies(live.objects[0].id)
	var start := await _take()
	U.check("no headset frame spans control", not main.rate.is_processing() and main.rate.trace.current == null and main.rate.trace.recent.is_empty())
	var colors := main.hands.colors.state
	var held := await _state("step", {"head": {"angles": [0, 0, 0], "position": [0, 1.6, 0]},
			"right": {"position": [0.1, 1.45, -0.5], "angles": [0, 0, 0], "grip": 1, "buttons": ["by_button"]}})
	U.check("a simulated step has no live timing", held.timing == null)
	var id: Variant = held.controllers[1].held
	if not U.check("the right hand actually grabbed the new ball", id != null and main.hands.list[1].held != null):
		await _finish()
	var before := await _state("step", {"frames": 7, "right": {"position": [0.1, 1.56, -0.83]}})
	var thrown := await _state("step", {"right": {"grip": 0}})
	var ball := main.toys.world.balls.back() as BallWorld.Ball
	U.check("throw by grip, with velocity", ball.id == id and ball.held == &"" and ball.U.length() > 1)
	var velocity := ball.U
	var first := await _call("eyes", {"width": 0})
	var turn := await _state("step", {"head": {"angles": [40, 0, 0]}, "frames": 12})
	U.check("head turned, ball travelled", turn.head != thrown.head and turn.objects != thrown.objects)
	var after := await _call("eyes", {"width": 0})
	var history := await _state("history", {"first": thrown.frame, "last": turn.frame, "samples": 3, "object": id})
	U.check("history with a midpoint", history.samples[1].frame == thrown.frame + 6 and history.samples[2].object != history.samples[0].object)
	var logs := await _state("logs", {"frame": thrown.frame, "radius_ms": 2000})
	U.check("log at the same time", logs.lines.any(func(line): return "lets a ball go" in line.text))
	# Replace the lot. The recorded body has to come back, including throw history.
	await _state("step", {"right": {"buttons": ["ax_button"]}})
	U.check("reset removed the ball", not main.toys.world.balls.has(ball))
	await _state("replay", {"first": before.frame})
	var again := await _state("step", {"right": {"grip": 0}})
	U.check("branch from the last held frame gives the same throw", again.parent == before.frame
			and main.toys.world.balls.back().U == velocity and again.objects == thrown.objects)
	var back := await _state("replay", {"first": thrown.frame})
	U.check("state restored", back.head == thrown.head and back.objects == thrown.objects and back.controllers == thrown.controllers)
	var replay := await _call("eyes", {"width": 0})
	for i in 2:
		var a: Dictionary = first.content[1 + i]
		U.check("PNG for eye %d actually turned" % i, a.mimeType == "image/png" and a.data != after.content[1 + i].data)
		U.check("the whole frame of eye %d on returning" % i, a.data == replay.content[1 + i].data)
	var made: Dictionary = thrown.objects.filter(func(o): return o.id == id)[0]
	await _state("replay", {"first": thrown.frame, "changes": {"color": {"object": id, "rgb": made.color}}})
	var painted := await _call("eyes", {"width": 0})
	U.check("the object's own colour from state changes no pixel", painted.data.images == first.data.images)
	await _state("replay", {"first": thrown.frame, "changes": {"color": {"object": id, "rgb": [0.5, 0.5, 0.5]}}})
	painted = await _call("eyes", {"width": 0})
	var paint := Color(0.5, 0.5, 0.5).srgb_to_linear()
	var balls: MultiMesh = main.renderer.balls.multimesh
	U.check("rgb is sRGB, and the pictures show it", painted.data.images != first.data.images
			and range(balls.visible_instance_count).any(func(i):
				var c := balls.get_instance_custom_data(i)
				return Vector3(c.r - paint.r, c.g - paint.g, c.b - paint.b).length() < 0.001))
	await _state("replay", {"first": thrown.frame})
	# Another eye calibration, and as far as a headset at rest may wander (wear.gd).
	hmd.setup(hmd.head * Transform3D(Basis(Vector3.UP, -0.06), Vector3(0.02, -0.02, 0.02)), 0.06, 4.0, Vector4(-1.1, 1.0, -1.0, 1.05))
	right.set_pose(&"grip", Transform3D(Basis.IDENTITY, Vector3(0, 1, -1)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var changed := await _state("replay", {"first": thrown.frame, "last": turn.frame, "changes": {"foveation": 2}})
	U.check("same motion, different render setting", changed.objects == turn.objects and changed.head == turn.head and changed.settings.foveation == 2)
	for i in 2:
		var a: Array = turn.eyes[i].pose.position
		var b: Array = changed.eyes[i].pose.position
		U.check("the physical headset moved, eye %d still in place" % i, Vector3(a[0], a[1], a[2]).distance_to(Vector3(b[0], b[1], b[2])) < 0.00001)
	var old := await _state("state", {"frame": turn.frame})
	U.check("the original is intact", old.settings == turn.settings and old.objects == turn.objects)
	await _hover_throw()
	await _lifetimes()
	var released := await _state("release")
	U.check("restored live settings", released.restored == start.frame and main.foveation.level == start.settings.foveation)
	U.check("the experiment leaves the next toy's colour alone", main.hands.colors.state == colors)
	U.check("physical head and both pose names", main.camera.transform.is_equal_approx(hmd.head) and main.grips[1].pose == &"grip" and main.right_hand.pose == &"aim" and main.gaze.pose == &"eye_gaze_pose")
	main._on_session_hidden()
	U.check("an unworn headset holds the frames back", Engine.max_fps == Main.HIDDEN_FPS)
	await _take()
	await _state("step", {"changes": {"foveation": 1}})
	U.check("the next step keeps the change", (await _state("step")).settings.foveation == 1)
	main._on_session_visible()      # put on under control
	main._on_session_focussed()
	U.check("control keeps its own pace", Engine.max_fps > 0)
	client.close()
	for i in 30:
		await process_frame
		if not server.control:
			break
	U.check("disconnect restores control and settings", not server.control and main.is_processing() and main.menu.is_processing() and main.foveation.level == start.settings.foveation)
	U.check("the headset put on meanwhile sets the pace", Engine.max_fps == 0)
	await _gone()
	await _live_throw()
	await _slide_episode()
	await _open_menu()
	await _pull_episode()
	await _pull_control()
	await _support_episode()
	await _clock()
	await _asked()
	# The wearer may leave in the middle of a capture. Godot drops the readbacks under way late in
	# its exit, after the scripts. Large eyes, so that it is far from its end.
	hmd.size = Vector2i(700, 700)
	for i in 3:
		await process_frame
	client.begin("tools/call", {"name": "eyes", "arguments": {"width": 0}})
	while not (server.eyes._shot and server.eyes._shot.asked > 600_000):
		await process_frame
	U.check("leaving in the middle of a capture", server.eyes._shot.asked < 2 * server.eyes._shot.bytes())
	U.finish(self)
