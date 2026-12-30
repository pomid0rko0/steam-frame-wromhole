extends SceneTree
## A step under MCP control changes the throat's height and length as the wearer does by the menu's rows. The D-pad is held in the
## headset first, then the same scene goes back to the frame before and a step has the same values to reach: every frame has to come
## out the same to the last bit, with the toys the floor closes on and with the viewer it throws out of the throat. Exit status 1 on
## any failure:
##   godot --path . --resolution 64x64 --fixed-fps 64 -s res://tests/throat_step_test.gd
## A step is a frame that lasts as long as foreseen. At 64 a second a frame is a whole number of nanoseconds, in which the runtime
## foresees it (_pace), and with as many physics ticks Godot has no rounding to carry from one frame to the next.

const U := preload("res://tests/util.gd")
const Client := preload("res://tests/mcp_client.gd")
const Server := preload("res://scene/mcp.gd")
const RATE := 64
const STEP := {"seconds_per_frame": 1.0 / RATE}
## What differs between a frame of the wearer's and a step's: which it is, how long the machine took for it, and the buttons, as a
## step has the rows' values instead. The history gives each frame bodies and hands of its own: their values tell whether they are the same.
const OTHER := [&"number", &"parent", &"us", &"draw_us", &"activity", &"since_release", &"timing", &"script_ms", &"hz", &"controls", &"buttons",
	&"objects", &"bodies", &"hands", &"fields_of"]
const REST := 32                # frames looked at after the row is let go: the toys go on rolling

var main: Main
var hmd
var left: XRControllerTracker
var server: Server
var client := Client.new(self)


func _initialize() -> void:
	Engine.physics_ticks_per_second = RATE
	hmd = U.headset(0, 0.0, Vector2i(96, 96))
	left = U.controller(&"left_hand")
	hmd.sensor = false
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	RenderingServer.frame_pre_draw.connect(_pace)
	_run()


func _process(_delta: float) -> bool:
	if client.stuck():
		U.finish(self)
	return false


## Only once the scene is gone, as in scene_mcp_test.gd.
func _finalize() -> void:
	U.unplug(hmd, [left])


func _pace() -> void:
	if main.rate.trace.current:
		main.rate.trace.current.paced_ns = 1_000_000_000 / RATE


func _call(tool: String, args := {}) -> Dictionary:
	var reply: Dictionary = await client.call_tool(tool, args)
	if not reply.has("result") or reply.result.get("isError", false):
		U.check(tool, false, str(reply).left(300))
		U.finish(self)
		await process_frame
	return reply.result


func _state(tool: String, args := {}) -> Dictionary:
	return (await _call(tool, args)).data


func _take() -> void:
	for i in 3:
		await process_frame
	main.wear._moved = Time.get_ticks_msec() - Main.Wear.STILL_MS
	main.wear._rested = main.wear._moved
	await _state("take_control")


## The throat at rest with toys on its floor, the menu open at that row, the viewer way metres in from the start.
func _scene(row: String, lift: float, way: float) -> void:
	main.set_length(Main.LENGTH)
	main.set_lift(lift)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.viewer.push(Vector3(0.0, 0.0, -1.0), way, main.camera.transform.origin.y)
	main.toys.world.reset()
	var sp := main.space
	for i in 4:
		var z := -lift / sp.rho0 - 0.02
		var angle := 0.25 * i - 0.4
		var at := Vector3(sqrt(1.0 - z * z) * cos(angle), sqrt(1.0 - z * z) * sin(angle), z) if absf(z) < 1.0 else Vector3(0.0, 0.0, -signf(lift))
		var l := (0.4 * i - 0.5) * sp.Lc
		if i % 2:
			main.toys.world.settle(main.toys.world.add(l, at, Vector4.ZERO, 0.25, Color.WHITE))
		else:
			var e := at.cross(Vector3.UP).normalized()
			var g := at.cross(e)
			main.toys.world.settle(main.toys.world.add_cube(l, at, Vector4.ZERO, [Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, g.x, g.y, g.z),
					Vector4(1.0, 0.0, 0.0, 0.0)], Vector3.ZERO, 0.2, Color.WHITE))
	main.menu.set_open(true)
	main.menu.select(row)
	for i in RATE / 2:
		await process_frame


## The D-pad held while still is true, at a frame's start, and let go for REST frames. The number of the frame before it.
## A picture of each eye is taken of the first frame of which look is true.
func _hold(button: StringName, still: Callable, look: Callable, shots: Array) -> int:
	await process_frame
	var before := server.history.last
	left.set_input(button, true)
	await process_frame
	var rest := REST
	while rest > 0:
		if shots.is_empty() and look.call():
			shots.append({})
			(func() -> void: shots[0] = await _call("eyes", {"width": 0})).call()
		if rest == REST and not still.call():
			left.set_input(button, false)
		rest -= int(not left.get_input(button))
		await process_frame
	var last := server.history.last
	while shots and shots[0].is_empty():
		await process_frame
	server.set_meta("last", last)
	return before


## Frames of the two branches alike to the last bit, in what a client can read of them and in all that is recorded, but OTHER.
func _same(what: String, live: int, stepped: int, count: int) -> void:
	var worst := ""
	for i in count:
		var a: Server.Frame = server.history.frame(live + i)
		var b: Server.Frame = server.history.frame(stepped + i)
		var x := a.describe()
		var y := b.describe()
		var pairs := {}             # what: [by the menu, by the step]
		for key in ["dt", "head", "viewer", "objects", "settings", "dark", "eyes", "events", "gaze"]:
			pairs[key] = [x[key], y[key]]
		for key: StringName in Server.Frame.fields(Server.Frame):
			if key not in OTHER:
				pairs[key] = [a.get(key), b.get(key)]
		pairs.bodies = [a.bodies.size(), b.bodies.size()]
		var at := 0
		for n in a.types.size() if a.types == b.types else 0:
			var type: int = a.types[n]
			for name: StringName in Server.Frame.names[type]:
				pairs["%s %d.%s" % [(Server.Frame.TYPES[type] as Script).get_global_name(), n, name]] = [a.fields_of[at], b.fields_of[at]]
				at += 1
		for key: String in pairs:
			if worst == "" and var_to_bytes(pairs[key][0]) != var_to_bytes(pairs[key][1]):
				worst = "frame %d of %d, %s: %s, by the menu %s" % [i + 1, count, key, str(pairs[key][1]).left(300), str(pairs[key][0]).left(300)]
	U.check(what, worst == "" and count > 0, "%d frames" % count if worst == "" else worst)


## One call lowers the centre from -1.5 m to -4.6 m onto the toys that lie in the throat. The floor closes it at -3 m.
func _close() -> void:
	await _scene("lift", -1.5, 2.0)
	var ids := main.toys.world.balls.map(func(b: BallWorld.Body) -> String: return b.id)
	var shots := []
	var before := await _hold(&"dpad_left", func() -> bool: return main.chosen_lift() > -4.6,
			func() -> bool: return main.space.lift < -2.5, shots)
	var count: int = server.get_meta("last") - before
	var shot: int = shots[0].data.frame - before
	await _take()
	await _state("replay", {"first": before})
	var end := await _state("step", STEP.merged({"frames": count, "throat": {"lift_m": -4.6}}))
	U.check("one step takes the centre from -1.5 to -4.6 m, a metre a second", end.settings.lift_m == -4.6 and end.frame - end.first + 1 == count
			and absf((count - REST) / float(RATE) - 3.1) < 0.05, "%.2f m after %d frames of 1/%d s" % [end.settings.lift_m, count - REST, RATE])
	_same("every frame of it is the menu's", before + 1, end.first, count)
	var moved: Array = server.history.frame(end.first).describe().objects.filter(func(o): return o.id == ids[0])
	U.check("... in which the floor takes the toys along", end.objects.filter(func(o): return o.id == ids[0])[0].l != moved[0].l)

	var rows: Array = []
	var ask := {"first": end.first, "last": end.frame, "samples": 120, "object": ids[0]}
	while true:
		var part := await _state("history", ask)
		rows.append_array(part.samples)
		if part.next == null:
			break
		ask.first = part.next
		ask.samples = 120 - rows.size()
	var falls := range(1, rows.size()).all(func(i: int) -> bool: return rows[i].throat[1] <= rows[i - 1].throat[1])
	U.check("the history shows the way down and the toy in it", rows.size() == 120 and falls and rows[-1].throat == [Main.LENGTH, -4.6]
			and is_equal_approx(rows[0].throat[1], server.history.frame(before + 1).settings.lift_m)
			and rows[0].object.l != rows[-1].object.l, "%d rows, %s to %s" % [rows.size(), rows[0].throat, rows[-1].throat])
	var middle := await _state("state", {"frame": end.first + shot - 1})
	U.check("state of a frame on the way", middle.settings.lift_m == shots[0].data.settings.lift_m and middle.objects == shots[0].data.objects)
	await _look("the picture of a frame on the way is the menu's, its row too", end.first + shot - 1, shots[0])

	var clip := await _state("save_episode", {"first": end.first, "last": end.frame})
	var played := await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
	U.check("an episode of the step comes out the same", played.difference.is_empty() and played.objects == end.objects, str(played.difference).left(200))

	# As a hand on the stick may be watched: a frame at a time, each with a look at it. One press all the same.
	await _state("replay", {"first": before})
	var first := server.history.last + 1
	for i in 24:
		await _state("step", STEP.merged({"throat": {"lift_m": -4.6}}))
	_same("steps of a frame go on with the same press", before + 1, first, 24)
	await _state("replay", {"first": before + 24})
	end = await _state("step", STEP.merged({"frames": count - 24, "throat": {"lift_m": -4.6}}))
	_same("... and so does one that begins at a frame of the wearer's own press", before + 25, end.first, count - 24)
	await _state("release")


## The viewer stands in the middle of the throat as the floor closes it. They have to go to its mouth, in the black.
func _throw() -> void:
	await _scene("lift", -2.9, main.space.L + 5.5)
	var from: float = main.viewer.l
	var shots := []
	var before := await _hold(&"dpad_left", func() -> bool: return main.chosen_lift() > -3.3, func() -> bool: return main._dark > 0.3, shots)
	var count: int = server.get_meta("last") - before
	var shot: int = shots[0].data.frame - before
	var live := range(before + 1, before + count + 1).map(func(n: int) -> float: return server.history.frame(n).dark)
	U.check("the menu's way: the view goes black, and the viewer out of the middle", live.max() == 1.0 and live[-1] == 0.0
			and absf(main.viewer.l) > absf(from) + 1.0 and shots[0].data.dark > 0.0, "l %.1f to %.1f m" % [from, main.viewer.l])
	await _take()
	await _state("replay", {"first": before})
	var end := await _state("step", STEP.merged({"frames": count, "throat": {"lift_m": -3.3}}))
	_same("a step throws the viewer in the same frame, as black", before + 1, end.first, count)
	await _look("the picture is as black", end.first + shot - 1, shots[0])
	await _state("replay", {"first": before + shot})
	end = await _state("step", STEP.merged({"frames": count - shot, "throat": {"lift_m": -3.3}}))
	_same("a step from the middle of the black goes on with it", before + shot + 1, end.first, count - shot)
	var clip := await _state("save_episode", {"first": before + 1, "last": before + count})
	var play := {"episode": clip.episode, "mode": "simulate"}
	var played := await _state("play_episode", play)
	U.check("an episode of the wearer's press comes out the same, the throw too", played.difference.is_empty(), str(played.difference).left(300))
	played = await _state("play_episode", play.merged({"until": before + shot}))
	U.check("... and stops in the middle of the black", played.dark == shots[0].data.dark, "%s" % played.dark)
	await _look("... with its picture", -1, shots[0])
	clip = await _state("save_episode", {"first": before + shot, "last": before + count})
	played = await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
	U.check("... and one that begins there", played.difference.is_empty(), str(played.difference).left(300))
	await _state("replay", {"first": before})
	end = await _state("step", STEP.merged({"frames": count, "throat": {"lift_m": -3.3, "length_m": 12}}))
	clip = await _state("save_episode", {"first": end.first, "last": end.frame})
	played = await _state("play_episode", {"episode": clip.episode, "mode": "simulate"})
	U.check("an episode of a throw while the length changes too", played.difference.is_empty() and end.settings.length_m > Main.LENGTH
			and absf(end.viewer.l) > absf(from) + 1.0, str(played.difference).left(300))
	await _state("release")


## The pictures of a recorded frame, or of the one on show, against those the wearer had.
func _look(what: String, frame: int, shot: Dictionary) -> void:
	if frame >= 0:
		await _state("replay", {"first": frame})
	var again := await _call("eyes", {"width": 0})
	U.check(what, range(1, 3).all(func(i: int) -> bool: return again.content[i].data == shot.content[i].data), str(again.data.images))


func _length() -> void:
	await _scene("length", -1.5, 2.0)
	var shots := []
	var frames := [RATE]
	var before := await _hold(&"dpad_right", func() -> bool:
			frames[0] -= 1
			return frames[0] > 0, func() -> bool: return false, shots)
	await _take()
	await _state("replay", {"first": before})
	var held := await _state("step", STEP.merged({"frames": RATE, "throat": {"length_m": 80}}))
	var longer: float = 2.0 * main.space.Lc
	await _state("step", STEP.merged({"frames": REST}))
	U.check("a step without a value lets the row go, short of the longest throat", 2.0 * main.space.Lc == longer and longer > Main.LENGTH + 2.0
			and longer < 80.0, "%.2f m" % longer)
	_same("the length held for a second, then let go: every frame is the menu's", before + 1, held.first, RATE + REST)
	var there := await _state("step", STEP.merged({"frames": 2 * RATE, "throat": {"length_m": 7.3, "lift_m": -1.7}}))
	U.check("both at once, each stops at its value", there.settings.length_m == 7.3 and there.settings.lift_m == -1.7, str(there.settings))
	there = await _state("step", {"seconds_per_frame": 0.1, "frames": 3, "throat": {"lift_m": -1.51}})
	U.check("long frames do not go past it, and it is a height the menu has", there.settings.lift_m in [-1.5, -1.52], str(there.settings.lift_m))
	await _state("release")
	U.check("the wearer has the throat they left, and keeps it for the next start", main.space.lift == -1.5 and 2.0 * main.space.Lc == longer
			and is_equal_approx(U.kept(main, "throat", "length", INF), longer) and U.kept(main, "throat", "lift", INF) == -1.5,
			"%.2f and %.2f m, kept %.2f and %.2f" % [2.0 * main.space.Lc, main.space.lift, U.kept(main, "throat", "length", INF), U.kept(main, "throat", "lift", INF)])


func _run() -> void:
	await main.ready
	main.wear = Main.Wear.new(hmd)
	server = Server.new(main, "test", 0)
	main.add_child(server)
	for i in 10:
		await process_frame
	# The menu's head counts frames by the clock on the wall.
	main.rate.changed.disconnect(main.menu._on_rate)
	await client.open(server.server.get_local_port())
	await _close()
	await _throw()
	await _length()
	U.finish(self)
