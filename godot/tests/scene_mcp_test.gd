extends SceneTree
## A client on the same stream tools/frame.sh forwards. Use a real multiview viewport
## and the game's own hands, physics, drawing and HUD. The physical trackers keep
## changing while the client rewinds. A disconnect must return control. Capture
## a live throw before takeover, then change even the headset calibration.
##   godot --path . --fixed-fps 60 -s res://tests/scene_mcp_test.gd

const U := preload("res://tests/util.gd")
const Server := preload("res://scene/mcp.gd")
var main: Main
var hmd
var right: XRControllerTracker
var server: Server
var socket := StreamPeerTCP.new()
var serial := 0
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
	var frames := range(first, end + 1).map(func(n: int) -> Server.Frame: return server.history[n % Server.CAPACITY])
	return frames.all(func(f: Server.Frame) -> bool: return f.ahead > 0.0) \
			and frames.any(func(f: Server.Frame) -> bool: return f.lead > 0.005) \
			and frames.any(func(f: Server.Frame) -> bool: return f.ahead < 0.75 / 60.0 and f.lead == 0.0)


func _rpc(method: String, params := {}) -> Dictionary:
	serial += 1
	var msg := {"jsonrpc": "2.0", "id": serial, "method": method, "params": params}
	socket.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer())
	var bytes := PackedByteArray()
	# Frames are not a clock here. With nothing to draw or present, hundreds pass while a
	# worker encodes the pictures. The server itself gives up on them after 10 s.
	var until := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < until:
		await process_frame
		socket.poll()
		var n := socket.get_available_bytes()
		if n:
			bytes.append_array(socket.get_data(n)[1])
			if bytes[-1] == 10:
				var response: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
				U.check("response to %s" % method, response.id == serial and response.jsonrpc == "2.0")
				return response
	U.check("reply to " + method, false)
	_finish()
	return {}


func _call(tool: String, args := {}) -> Dictionary:
	var reply := await _rpc("tools/call", {"name": tool, "arguments": args})
	if not U.check(tool, reply.has("result") and not reply.result.get("isError", false), str(reply.get("error", ""))):
		_finish()
		return {}
	return reply.result


func _state(tool: String, args := {}) -> Dictionary:
	var result := await _call(tool, args)
	return result.structuredContent


func _connect() -> void:
	socket = StreamPeerTCP.new()
	socket.connect_to_host("127.0.0.1", server.server.get_local_port())
	for i in 60:
		socket.poll()
		if socket.get_status() == StreamPeerTCP.STATUS_CONNECTED:
			break
		await process_frame
	socket.set_no_delay(true)
	var init := await _rpc("initialize", {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
	U.check("initialized", init.result.serverInfo.version == "test" and init.result.capabilities.has("tools"))
	socket.put_data('{"jsonrpc":"2.0","method":"notifications/initialized"}\n'.to_utf8_buffer())


func _reject(name: String, args: Dictionary, reason: String) -> void:
	var reply := await _rpc("tools/call", {"name": name, "arguments": args})
	U.check(name + " rejects " + reason, reply.result.get("isError", false)
			and reason in reply.result.content[0].text and server.control != null, str(reply.result.content[0].text).left(110))


func _finish() -> void:
	socket.disconnect_from_host()
	U.finish(self, hmd, [right])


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
	var first := server.last
	right.set_input(&"grip", 1.0)
	right.set_input(&"by_button", true)
	for i in 12:
		var grip := Transform3D(Basis.IDENTITY, Vector3(0.1, 1.5, -0.5 - 0.022 * i))
		right.set_pose(&"grip", grip, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		await process_frame
		right.set_input(&"by_button", false)
	# Release before waiting for a network reply. Holding the last pose
	# for a few extra draws can turn a throw into a gentle set-down.
	var held_at := server.last
	right.set_input(&"grip", 0.0)
	for i in 6:
		hmd.head.basis = Basis(Vector3.UP, 0.06 * i)
		await process_frame
	var held := await _state("state", {"frame": held_at})
	U.check("live hand holds a ball", not held.controlled and held.controllers[1].held != null)
	var plain := await _call("eyes", {"width": 0})
	main.menu._set_foveation(4)
	var warped := await _call("eyes", {"width": 0})
	U.check("live release with gaze", plain.structuredContent.controllers[1].held == null and warped.structuredContent.gaze_tracked_or_held)
	hmd.setup(Transform3D(Basis(Vector3.UP, -1.2), Vector3(-0.2, 1.5, 0.3)),
			0.07, 0, Vector4(-0.96, 1.08, -0.94, 1.07))
	hmd.gaze = Vector3(-0.2, 0.1, -1).normalized()
	hmd.size = Vector2i(304, 288)
	main.menu._set_foveation(2)
	main.set_length(74.0)
	right.invalidate_pose(&"grip")
	right.set_input(&"ax_button", true)
	for i in 6:
		await process_frame
	right.set_input(&"ax_button", false)
	var save := {"first": first, "last": warped.structuredContent.frame}
	var denied := await _rpc("tools/call", {"name": "save_episode", "arguments": save})
	U.check("disk capture only under control", denied.has("result") and denied.result.isError)
	var live := await _state("take_control")
	U.check("scene and device changed", live.settings.eye_size != plain.structuredContent.settings.eye_size
			and live.eyes != plain.structuredContent.eyes and live.objects != plain.structuredContent.objects)
	for pair in [warped, plain]:
		var f: Dictionary = pair.structuredContent
		var recalled := await _state("replay", {"first": held.frame, "last": f.frame})
		var shot := await _call("eyes", {"width": 0})
		for key in ["head", "gaze", "viewer", "controllers", "objects", "settings", "eyes", "us", "dt"]:
			U.check("live frame %d: %s" % [f.frame, key], f[key] == recalled[key] and f[key] == shot.structuredContent[key])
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
				and playback.objects == warped.structuredContent.objects
				and playback.controllers == warped.structuredContent.controllers and playback.eyes == warped.structuredContent.eyes,
				str(playback.get("difference")))
		U.check("replay and source timings are separate", playback.timing == null and playback.recorded.timing != null)
		var shot := await _call("eyes", {"width": 0})
		for i in 2:
			var eye := "left" if i == 0 else "right"
			var expected: Dictionary = warped.structuredContent.images[eye]
			var got: Dictionary = shot.structuredContent.images[eye]
			U.check("episode %s: identical eye %d" % [mode, i], shot.content[i+1].data == warped.content[i+1].data
					and expected.rgb8_sha256 == got.rgb8_sha256 and got.size == expected.size
					and shot.structuredContent.recorded.episode == clip.episode)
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
	var part := await _state("play_episode", args.merged({"until": plain.structuredContent.frame}))
	U.check("stop at the chosen frame before the change of foveation",
			part.difference.is_empty() and part.eyes == plain.structuredContent.eyes and part.frame == plain.structuredContent.frame)
	await _reject("play_episode", {"episode": "../settings.cfg", "mode": "state"}, "hex")
	await _reject("play_episode", {"episode": "0".repeat(64), "mode": "state"}, "not found")
	await _reject("play_episode", args.merged({"until": flight.last + 1}), "outside")
	await _reject("play_episode", args.merged({"until": flight.first}), "initial state")
	var bad_path := await _rpc("tools/call", {"name": "save_episode", "arguments": save.merged({"path": "../data"})})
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
	var live := await _state("take_control")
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
	var short: Dictionary = server._frame(frame).rows.duplicate(true)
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


# A pull up to the first trajectory tried: the ball waits for its throw. Force a machine
# which can try only one per frame. Returns null if the hand pulled nothing.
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
	main.drive = func(dt: float) -> void:
		var input := Controls.new()
		input.read(main)
		input.right.flights = 1
		main.advance(dt, input)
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
		if hand.pull and hand.pull.tries == 1:
			return toy
	return null


# Start inside a pull and replay it on our ordinary fast machine.
func _pull_episode() -> void:
	var toy := await _begin_pull()
	var hand := main.hands.list[1]
	var first := server.last
	for i in 90:
		if hand.held:
			break
		await process_frame
	if not U.check("recorded a pull from its first iteration to a catch", toy != null and hand.held == toy):
		return
	var end := server.last
	U.check("the pull was recorded with the physics after submission", _stepped_ahead(first, end))
	var live := await _state("take_control")
	var clip := await _state("save_episode", {"first": first, "last": end})
	var args := {"episode": clip.episode, "mode": "simulate"}
	var replayed := await _state("play_episode", args)
	U.check("same trials per step, launch and catch", replayed.difference.is_empty()
			and replayed.timeline == clip.events and replayed.controllers[1].held == toy.id
			and clip.events[0].reason == "pull" and clip.events[0].frame > first + 1, str(replayed.difference))
	# Drop a second playback in the middle, while the two hands and the
	# selected view belong to a different object graph.
	var msg := {"jsonrpc": "2.0", "id": serial + 1, "method": "tools/call",
			"params": {"name": "play_episode", "arguments": args}}
	socket.put_data((JSON.stringify(msg) + "
").to_utf8_buffer())
	for i in 8:
		await process_frame
	U.check("episode under way", not server.job.is_empty() and main.hands.list[1] != hand)
	socket.disconnect_from_host()
	for i in 30:
		await process_frame
		if not server.control:
			break
	U.check("disconnect in a saved episode returns the original hand, toy and views",
			not server.control and server.job.is_empty() and main.hands.list[1] == hand and hand.held == toy
			and server.current.number == live.frame and XRServer.primary_interface == hmd and main.rate.is_processing())


# A ball that waits for its throw bears the hand's name, and only the pull takes it off again
# (Hands._fly). Control, a replay and the return each put back both or neither, also when the
# replayed frame has another throat length than the live scene.
func _pull_control() -> void:
	await _connect()
	var hand := main.hands.list[1]
	for stretched in [false, true]:
		var what := "the length changed since" if stretched else "taken over before its throw"
		var toy := await _begin_pull()
		var still := func(_dt: float) -> void: pass    # wait here for the request to arrive
		main.drive = still
		await process_frame
		if not U.check("a ball waits for its throw (%s)" % what, toy != null and hand.pull != null
				and not hand.pull.flying and toy.held == &"right_hand"):
			return
		var waiting := server.last
		if stretched:
			main.set_length(2.0 * main.space.Lc - 10.0)
			main.drive = main.live_frame
			for i in 60:
				await process_frame
			U.check("%s: the ball was caught meanwhile" % what, hand.held == toy and hand.pull == null)
			right.set_input(&"grip", 0.0)
			for i in 5:
				await process_frame
		var live := await _state("take_control")
		var seen := await _state("replay", {"first": waiting})
		U.check("%s: the replayed ball waits again" % what, _object(seen, toy.id).held == "right_hand"
				and seen.controllers[1].pull == toy.id and seen.controllers[1].held == null)
		var caught := await _state("step", {"frames": 90, "seconds_per_frame": 1.0 / 60.0})
		U.check("%s: under control it is thrown and caught" % what, caught.controllers[1].held == toy.id
				and caught.controllers[1].pull == null and _object(caught, toy.id).held == "right_hand")
		await _state("replay", {"first": waiting})
		var missed := await _state("step", {"frames": 150, "seconds_per_frame": 1.0 / 60.0, "right": {"grip": 0}})
		U.check("%s: the grip opened, it is free" % what, missed.controllers[1].held == null
				and missed.controllers[1].pull == null and _object(missed, toy.id).held == "")
		await _state("replay", {"first": waiting})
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
	var episode := Server.Episode.new(main.scene)
	var data := episode._encode(server.current)
	U.check("full ball list decodes", episode._decode(data.duplicate(true)) != null)
	data[5][BallWorld.MAX_BALLS] = data[5][0].duplicate(true)
	U.check("reject a recording over the ball limit", episode._decode(data) == null)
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


func _run() -> void:
	await main.ready
	server = Server.new(main, "test", 0)
	main.add_child(server)
	for i in 12:
		await process_frame
	await _connect()
	var listing := await _rpc("tools/list")
	U.check("tools and input schema", listing.result.tools.size() == 11 and listing.result.tools[0].inputSchema.type == "object")
	var denied := await _rpc("tools/call", {"name": "step"})
	U.check("cannot change the live scene", denied.result.isError and not server.control)
	var invalid := await _rpc("tools/call", {"name": "step", "arguments": {"head": {"position": [1, 2]}}})
	U.check("invalid input rejected", invalid.error.code == -32602)
	var tree := await _state("tree", {"depth": 2})
	U.check("running scene", tree.path == "." and tree.script == "res://main.gd" and tree.children > 0)
	var live := await _state("state")
	U.check("live stereo data", live.build == "test" and live.eyes.size() == 2 and live.eyes[0].eye == "left" and live.eyes[1].eye == "right")
	var sample := await _state("history", {"first": live.frame - 6, "last": live.frame - 5, "samples": 2})
	var previous: Dictionary = sample.samples[0]
	var t: Dictionary = previous.timing
	var snapshot := await _state("state", {"frame": previous.frame})
	U.check("delayed viewport queries belong to the recorded live draw", t == snapshot.timing
			and t.rd != null and t.gpu_ms > 0 and t.render_ms >= 0 and t.sim < sample.samples[1].timing.sim
			and t.draw < sample.samples[1].timing.draw and t.pre_us >= previous.us
			and t.post_us > t.pre_us and t.next_us == sample.samples[1].us, str(t))
	var start := await _state("take_control")
	U.check("no headset frame spans control", not main.rate.is_processing() and main.rate.trace.current == null and main.rate.trace.recent.is_empty())
	var colors := main.hands.colors.state
	var held := await _state("step", {"head": {"angles": [0, 0, 0], "position": [0, 1.6, 0]},
			"right": {"position": [0.1, 1.45, -0.5], "angles": [0, 0, 0], "grip": 1, "buttons": ["by_button"]}})
	U.check("a simulated step has no live timing", held.timing == null)
	var id: Variant = held.controllers[1].held
	if not U.check("the right hand actually grabbed the new ball", id != null and main.hands.list[1].held != null):
		_finish()
		return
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
	U.check("branch from the last held frame gives the same throw", again.parent == before.frame and ball.U == velocity and again.objects == thrown.objects)
	var back := await _state("replay", {"first": thrown.frame})
	U.check("state restored", back.head == thrown.head and back.objects == thrown.objects and back.controllers == thrown.controllers)
	var replay := await _call("eyes", {"width": 0})
	for i in 2:
		var a: Dictionary = first.content[1 + i]
		U.check("PNG for eye %d actually turned" % i, a.mimeType == "image/png" and a.data != after.content[1 + i].data)
		U.check("the whole frame of eye %d on returning" % i, a.data == replay.content[1 + i].data)
	hmd.head = Transform3D(Basis(Vector3.UP, -0.8), Vector3(1.0, 1.2, 0.3))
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
	await _state("take_control")
	await _state("step", {"changes": {"foveation": 1}})
	main._on_session_visible()      # put on under control
	U.check("control keeps its own pace", Engine.max_fps > 0)
	socket.disconnect_from_host()
	for i in 30:
		await process_frame
		if not server.control:
			break
	U.check("disconnect restores control and settings", not server.control and main.is_processing() and main.menu.is_processing() and main.foveation.level == start.settings.foveation)
	U.check("the headset put on meanwhile sets the pace", Engine.max_fps == 0)
	await _live_throw()
	await _open_menu()
	await _pull_episode()
	await _pull_control()
	_finish()
