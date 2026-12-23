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


func _initialize() -> void:
	hmd = U.headset(1, 10.0, Vector2i(320, 352))
	right = U.controller(&"right_hand")
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


func _rpc(method: String, params := {}) -> Dictionary:
	serial += 1
	var msg := {"jsonrpc": "2.0", "id": serial, "method": method, "params": params}
	socket.put_data((JSON.stringify(msg) + "\n").to_utf8_buffer())
	var bytes := PackedByteArray()
	for i in 300:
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
	right.set_input(&"grip", 1.0)
	right.set_input(&"by_button", true)
	for i in 12:
		var grip := Transform3D(Basis.IDENTITY, Vector3(0.1, 1.5, -0.5 - 0.022 * i))
		right.set_pose(&"grip", grip, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		await process_frame
		right.set_input(&"by_button", false)
	var held := await _state("state")
	U.check("live hand holds a ball", not held.controlled and held.controllers[1].held != null)
	right.set_input(&"grip", 0.0)
	for i in 6:
		hmd.head.basis = Basis(Vector3.UP, 0.06 * i)
		await process_frame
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
	await _state("release")
	var back := await _state("state")
	U.check("back to live views and settings", XRServer.primary_interface == hmd and main.rate.is_processing()
			and back.eyes == live.eyes and back.settings == live.settings and not back.controllers[1].tracked)


func _run() -> void:
	await main.ready
	server = Server.new(main, "test", 0)
	main.add_child(server)
	for i in 12:
		await process_frame
	await _connect()
	var listing := await _rpc("tools/list")
	U.check("tools and input schema", listing.result.tools.size() == 9 and listing.result.tools[0].inputSchema.type == "object")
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
	U.check("throw by grip, with velocity", str(ball.get_instance_id()) == id and ball.held == &"" and ball.U.length() > 1)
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
	var released := await _state("release")
	U.check("restored live settings", released.restored == start.frame and main.foveation.level == start.settings.foveation)
	U.check("the experiment leaves the next toy's colour alone", main.hands.colors.state == colors)
	U.check("physical head and both pose names", main.camera.transform.is_equal_approx(hmd.head) and main.grips[1].pose == &"grip" and main.right_hand.pose == &"aim" and main.gaze.pose == &"eye_gaze_pose")
	await _state("take_control")
	await _state("step", {"changes": {"foveation": 1}})
	socket.disconnect_from_host()
	for i in 30:
		await process_frame
		if not server.control:
			break
	U.check("disconnect restores control and settings", not server.control and main.is_processing() and main.menu.is_processing() and main.foveation.level == start.settings.foveation)
	await _live_throw()
	_finish()
