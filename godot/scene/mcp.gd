extends Node
## A loopback-only MCP server for the running XR scene. Record after Main has advanced
## and the menu has followed the head. Publish only after the actual views of that draw
## are known. Replaying a range never writes it back into the ring. A step branches from
## the viewed frame and runs the normal simulation with the supplied controller inputs.
## Control stops the picture in the headset. wear.gd decides when that harms nobody.

const Peer := preload("res://scene/peer.gd")
const Frame := preload("res://scene/frame.gd")
const Episode := preload("res://scene/episode.gd")
const ControlSession := preload("res://scene/control.gd")
const Tools := preload("res://scene/tools.gd")
const Views := preload("res://scene/views.gd")
const Eyes := preload("res://scene/eyes.gd")
const OldEpisode := preload("res://scene/episode_old.gd")
var trial_old := false      # TRIAL
var trial_ms := -1
var trial_gap := 0
var trial_last := 0
const Log := preload("res://scene/log.gd")
const CAPACITY := Tools.HISTORY
const FRAME_BYTES := 40 << 10    # a frame of the history with many toys on the move, about 30 KB, and the heap's own needs
const IDLE_MS := 120000
const NO_CONTROL := "This connection needs take_control first. Only with permission and nobody wearing the headset."
var server := TCPServer.new()
var clients: Array[Peer] = []
var tools := Tools.list()
var views := Views.new()
var eyes: Eyes
var logbook := Log.new()
var main: Main
var build: String
var port: int
var history: Array[Frame] = []
var _top: PackedByteArray  # _reserve
var last := 0
var current: Frame
var control: ControlSession
## For a long reply in a draw under control. No frame goes to the headset then, but whoever puts it on
## waits for this one to end.
var control_us := 3000
var controller: Peer
var job := {}
var _draw: Frame
var _record: Callable      # fills _draw once it is submitted
var _store := false
var _shot: Peer
var _width := 0
var _requested := 0
var _since_release := -1
var _releasing: Peer       # to answer once the picture is back


func _init(m: Main, version: String, listen_port := 47653) -> void:
	main = m
	build = version
	port = listen_port
	Journal.add_logger(logbook)


func _ready() -> void:
	if server.listen(port, "127.0.0.1") != OK:
		push_warning("Scene MCP: loopback port unavailable")
		queue_free()
		return
	history.resize(CAPACITY)
	_reserve(CAPACITY * FRAME_BYTES)
	views.xr = main.xr
	views.foveation = main.foveation
	XRServer.add_interface(views)
	eyes = Eyes.new(main.xr_view)
	if main.wear and (FileAccess.file_exists("/opt/steamvr/bin/linuxarm64/vrcmd") or OS.get_environment("WH_TRIAL")):    # not in the tests
		main.wear.sensor = Main.Wear.Pretend.new(main.wear.sensor, views)
	add_child(eyes)
	RenderingServer.frame_pre_draw.connect(_before_draw)
	main.submitted.connect(_drawn)
	Journal.line("Scene MCP: ", build, " on loopback port ", server.get_local_port())


## Take the memory of a full history now, while the app starts. Otherwise the heap grows for the
## first minute of play, 2 MB at a time. SteamOS backs each such step with one huge page, and to
## find it the kernel may first have to move other pages, in the middle of a frame: up to 12 ms
## of the main thread, twice a second.
## glibc keeps freed memory unless it is at the top of the heap, so the last block stays. It takes
## a block from the heap only below its mmap threshold, which rises to the size of the largest
## one freed (mallopt(3)). Another allocator would just lose the effect.
func _reserve(bytes: int) -> void:
	var block := 6 << 20
	var larger := PackedByteArray()
	larger.resize(2 * block)
	larger = PackedByteArray()
	var blocks: Array[PackedByteArray] = []
	for i in ceili(float(bytes) / block) + 1:
		blocks.append(PackedByteArray())
		blocks[-1].resize(block)      # writes zeros, so every page is really there
	_top = blocks[-1]


func _exit_tree() -> void:
	Journal.remove_logger(logbook)
	if not server.is_listening():
		return
	server.stop()
	for c in clients:
		c.close()
	if control:
		views.release()
	RenderingServer.frame_pre_draw.disconnect(_before_draw)
	main.submitted.disconnect(_drawn)
	XRServer.remove_interface(views)
	eyes.release()


## Poll between complete draws. A client may replace the input to the next
## frame, including the two projections and the size of the XR viewport.
func _poll() -> void:
	# Whoever took the headset needs a picture sooner than a full frame rate in its first third of a second.
	if control and main.wear.busy != "":
		if not control.ended:
			controller.ended = "Control has ended and the live scene is back. %s " % main.wear.busy
			if not job.is_empty():
				controller.fail(controller.ended)
			_release(true)
		else:
			_return(true)
	elif control and control.ended:
		_return()
	if server.is_connection_available():
		var socket := server.take_connection()
		if clients.size() < 8:
			clients.append(Peer.new(socket))
		else:
			socket.disconnect_from_host()
	for i in range(clients.size() - 1, -1, -1):
		var c := clients[i]
		if not c.poll(build, tools, _call, control_us if control else Peer.SLICE_US):
			if c == controller:
				_release()
			if c == _releasing:
				_releasing = null
			if c == _shot:
				_shot = null
			c.close()
			clients.remove_at(i)
	var now := Time.get_ticks_msec()
	if controller and now - controller.last_ms > IDLE_MS:
		if not job.is_empty():
			controller.fail("No frames drawn for two minutes")
		_release()
	if _shot and now - maxi(_requested, eyes.last_ms) > 10000:
		_shot.fail("No stereo image within 10 seconds")
		_shot = null
	if not job.is_empty() and not job.step:
		var clip: Episode = job.get("clip")
		if clip:
			var previous := clip.source
			var error := clip.read(job.index)
			if error != "":
				controller.fail(error)
				_release()
				return
			job.reference = clip.source
			if previous and job.args.mode == "simulate":
				control.simulate(clip.source, previous)
				return
		else:
			job.reference = _frame(job.index)
		control.show(job.reference, job.args.get("changes", {}))


func _play(_delta: float) -> void:
	control.hold()
	if job.get("step", false):
		# A command advances simulation time. A slow draw or a different display must
		# not turn the same hand trajectory into a different throw.
		control.step(job.start, job.args, float(job.index) / job.end, job.dt)


func _before_draw() -> void:
	eyes.fit(main.xr_view.size)
	# The bench holds a scene of its own, except in its scripted play, an ordinary one to record.
	if main.hold or main.await_pose or main.warm <= Main.WARM_FOVEATION.size():
		return
	_store = not control or job.get("step", false)
	if _store:
		var dt: float = job.dt if control else main.get_process_delta_time()
		var parent := current.number if current and current.recorded.is_empty() else 0
		_draw = Frame.new()
		_record = _draw.record.bind(main, last + 1, parent, dt, current.state if current else {})
		_draw.activity = "step" if control else ("eyes" if _shot else "live")
		if control and job.index == 1:
			_draw.recolor = job.args.get("changes", {}).get("color")
		if not control and _since_release >= 0:
			_draw.since_release = _since_release
			_since_release += 1
	elif not job.is_empty() or (_shot and _width >= 0):
		var f: Frame = current if job.is_empty() else job.reference
		_draw = Frame.new()
		_record = _draw.record.bind(main, f.number, f.parent, f.dt, f.state)
		_draw.us = f.us
		_draw.recorded = f.recorded
		_draw.activity = "capture" if job.is_empty() else job.args.get("mode", "replay")
	if _shot and _width >= 0:
		eyes.request(_width, _draw, _captured.bind(_shot, _requested, _draw))
		_width = -1
	# While control ends, the frames are for nobody (ControlSession.end) and nothing records them.
	var drawn := Frame.new() if not _draw and control and control.ended else _draw
	# Record with the clipping planes Godot actually stored on the camera. Its
	# single-precision near plane differs from the literal used to set it.
	var size := main.xr_view.size
	RenderingServer.call_on_render_thread(views.prepare.bind(drawn, size, main.camera.near, main.camera.far))


## Nothing has changed the scene since it was drawn. Copy it only now: before submitting, the
## copying would delay the headset's frame (Main._drawn).
func _drawn() -> void:
	var now := Time.get_ticks_usec()
	trial_gap = maxi(trial_gap, now - trial_last)
	trial_last = now
	var sensor: Main.Wear.Pretend = (main.wear.sensor as Main.Wear.Pretend) if main.wear else null
	if sensor and sensor.heard and not sensor.told and not control and _since_release == 1:
		sensor.told = true
		Journal.line("TRIAL: worn %.1f ms ago, the first live frame is with the runtime, longest wait between two draws %.1f ms" % [
				(now - sensor.on_us) / 1000.0, trial_gap / 1000.0])
	views.rest()
	eyes.pull()
	if _draw:
		_record.call()
		_publish(_draw)
		_draw = null
	_poll()
	if control:
		views.listen()


func _publish(f: Frame) -> void:
	if f.eyes.size() != 2:
		if not job.is_empty():
			controller.fail("No stereo views")
			_release()
		return
	current = f
	if _store:
		last = f.number
		history[last % CAPACITY] = f
	if not job.is_empty():
		controller.last_ms = Time.get_ticks_msec()
		var clip: Episode = job.get("clip")
		if clip:
			clip.compare(f)
			f.recorded = clip.info.merged({"episode": clip.id, "mode": job.args.mode, "frame": f.number,
				"timing": clip.timing, "activity": clip.source.activity, "frames_since_release": clip.source.since_release,
				"us": clip.source.us, "draw_us": clip.source.draw_us, "refresh_hz": clip.source.hz if clip.timing else null})
		if job.index == job.end:
			var result := _state(f)
			result.first = job.first
			if clip:
				result.difference = clip.difference
				result.timeline = clip.events
			controller.answer(result)
			job = {}
		else:
			job.index += 1


func _captured(pair: Array, error: String, peer: Peer, token: int, f: Frame) -> void:
	if _shot != peer or _requested != token:
		return
	_shot = null
	if error != "":
		peer.fail(error)
		return
	var data := _state(f)
	data.images = {}
	for i in 2:
		data.images[data.eyes[i].eye] = {"pixels_sha256": pair[i].pixels_sha256, "size": pair[i].size}
	peer.answer(data, [pair[0].png, pair[1].png])


## Nobody controls the scene from here on. The headset's picture follows once the GPU is ready for it.
func _release(at_once := false) -> void:
	current = control.original
	controller = null
	job = {}
	control.end()
	_return(at_once)


func _return(at_once := false) -> void:
	if not at_once and not control.warm():
		return
	_since_release = 0
	main.drive = main.live_frame
	control.release()
	Journal.line("Scene MCP: control has ended, the headset has its picture back after %d ms (%s)" % [
			Time.get_ticks_msec() - control.ended, control.clocks()])
	control = null
	if _releasing:
		_releasing.answer({"released": true, "restored": current.number})
		_releasing = null


func _first() -> int:
	return maxi(1, last - CAPACITY + 1)


func _frame(n: int) -> Frame:
	return history[n % CAPACITY] if n >= _first() and n <= last else null


func _state(f: Frame) -> Dictionary:
	var data := f.describe()
	if not f.recorded.is_empty():
		data.recorded = f.recorded
		data.marker = main.build_info
	data.merge({"build": build, "pid": OS.get_process_id(), "oldest": _first(), "latest": last,
		"controlled": control != null, "headset": main.wear.status(), "radius_m": Main.THROAT_RADIUS, "fillet_m": Main.FILLET})
	return data


func _call(c: Peer, tool: String, args: Dictionary) -> void:
	if tool == "tree":
		var path: String = args.path
		var n := main.get_node_or_null(NodePath(path)) if not (":" in path or ".." in path or path.begins_with("/")) else null
		if n and (n == main or main.is_ancestor_of(n)):
			var root := {"nodes": []}
			c.gather(_grow.bind(c, root, [[n, root, int(args.depth)]]))
		else:
			c.fail("Unknown path under Main")
		return
	if tool == "logs" and int(args.limit) in [198, 199]:
		trial_old = int(args.limit) == 198
		trial_ms = int(args.radius_ms)
	if tool == "logs" and not args.has("frame"):
		_lines(c, args, 0, 0)
		return
	if not current or main.bench.running:
		c.fail("Waiting for a tracked stereo scene or the end of the benchmark")
		return
	var f := _frame(int(args.frame)) if args.has("frame") else current
	if not f:
		c.fail("Frame outside history [%d, %d]" % [_first(), last])
		return
	match tool:
		"state":
			c.answer(_state(f))
		"logs":
			_lines(c, args, f.us, int(args.radius_ms) * 1000)
		"history":
			var end := int(args.get("last", last))
			var first := int(args.get("first", maxi(_first(), end - Tools.WINDOW + 1)))
			if not _frame(first) or not _frame(end) or first > end:
				c.fail("Invalid range in [%d, %d]" % [_first(), last])
				return
			# Hold the frames themselves. The ring may drop the first before the last row is ready.
			var frames: Array[Frame] = []
			var n := mini(int(args.samples), end - first + 1)
			for i in n:
				frames.append(_frame(end if n == 1 else first + roundi(float(i) * (end - first) / (n - 1))))
			c.gather(_sample.bind(c, args, frames, {"oldest": _first(), "latest": last, "next": null, "samples": []}))
		"eyes":
			if _shot:
				c.fail("A stereo capture is already in progress")
				return
			_shot = c
			_width = int(args.width)
			_requested = Time.get_ticks_msec()
		"take_control":
			if control:
				c.fail("Scene already controlled")
			elif main.wear.busy != "":
				c.fail(main.wear.busy + " Someone may be using it, so the scene stays live.")
			else:
				controller = c
				c.ended = ""
				control = ControlSession.new(main, current, views)
				main.drive = _play
				c.answer(_state(current))
		_:
			if c != controller:
				c.fail(c.ended + NO_CONTROL)
			elif tool == "release":
				_releasing = c
				_release()
			else:
				if trial_ms >= 0 and main.wear.sensor is Main.Wear.Pretend:
					main.wear.sensor.arm(Time.get_ticks_usec() + 1000 * trial_ms)
				trial_ms = -1
				trial_gap = 0
				trial_last = Time.get_ticks_usec()
				(_start_old if trial_old else _start).call(c, tool, args)


func _start(c: Peer, tool: String, args: Dictionary) -> void:
	if tool == "play_episode":
		var opened := Episode.new(main.scene, c)
		c.work(opened.open.bind(args.episode), _show.bind(c, args, opened))
		return
	if tool == "step":
		var changes: Dictionary = args.get("changes", {})
		if changes.has("color") and not current.body(changes.color.object):
			c.fail("Unknown object in current frame")
			return
		Frame.configure(main, changes)
		job = {"step": true, "args": args, "start": current, "first": last + 1, "index": 1,
				"end": int(args.frames), "dt": args.seconds_per_frame}
		return
	var first := int(args.first)
	var end := int(args.get("last", first))
	if not _frame(first) or not _frame(end) or first > end:
		c.fail("Invalid range in [%d, %d]" % [_first(), last])
		return
	# Hold the frames themselves, the first of them last. The game may be recording again before all are taken.
	var at := first % CAPACITY
	var beyond := at + end - first + 1
	var frames := history.slice(at, beyond)
	frames.append_array(history.slice(0, maxi(beyond - CAPACITY, 0)))
	frames.reverse()
	var clip: Episode
	if tool == "save_episode":
		clip = Episode.new(main.scene, c)
		clip.begin(first, end, build, main.build_info)
	c.gather(_walk.bind(c, args, frames, clip))


## Take the next frame to replay or, with a clip, to save. They have to be one recording.
func _walk(c: Peer, args: Dictionary, frames: Array[Frame], clip: Episode) -> bool:
	var f: Frame = frames.pop_back()
	var next: Frame = frames[-1] if frames else null
	var object: String = args.get("changes", {}).get("color", {}).get("object", "")
	var error := ""
	if object != "" and not f.body(object):
		error = "Object absent at frame %d" % f.number
	elif next and next.parent != f.number:
		error = "Range crosses a branch at frame %d" % next.number
	elif next and clip and next.updates != f.updates + 1:
		error = "Missing simulation step before frame %d" % next.number
	elif clip:
		error = clip.add(f)
	if error != "":
		c.fail(error)
	elif next:
		if clip and clip.full():
			c.work(clip.pack)
		return true
	elif clip:
		c.work(clip.write, _saved.bind(c, clip))
	else:
		_show("", c, args, null)
	return false


## Whether or not control has ended meanwhile: the episode is of recorded frames, not of the scene.
func _saved(error: String, c: Peer, clip: Episode) -> void:
	if error != "":
		c.fail(error)
	else:
		c.answer(clip.info.merged({"episode": clip.id, "events": clip.events}))


## Begin with the frames of the history or of the opened clip.
func _show(error: String, c: Peer, args: Dictionary, clip: Episode) -> void:
	if error == "" and c != controller:
		error = c.ended + NO_CONTROL    # someone may have put the headset on meanwhile
	if error != "":
		c.fail(error)
		return
	var first: int = clip.info.first if clip else int(args.first)
	var end := int(args.get("until", clip.info.last) if clip else args.get("last", first))
	if clip and (end < first or end > clip.info.last):
		c.fail("Requested frame outside episode [%d, %d]" % [first, clip.info.last])
		return
	if clip and end == first and args.mode == "simulate":
		c.fail("Simulation needs input after the initial state. For one frame use mode state.")
		return
	job = {"step": false, "args": args, "first": first, "index": first, "end": end}
	if clip:
		job.clip = clip


## TRIAL: as before #320.
func _start_old(c: Peer, tool: String, args: Dictionary) -> void:
	if tool == "play_episode":
		var clip := Episode.new(main.scene)
		var error := clip.open(args.episode)
		if error != "":
			c.fail(error)
			return
		var until := int(args.get("until", clip.info.last))
		if until < clip.info.first or until > clip.info.last:
			c.fail("Requested frame outside episode [%d, %d]" % [clip.info.first, clip.info.last])
			return
		if until == clip.info.first and args.mode == "simulate":
			c.fail("Simulation needs input after the initial state. For one frame use mode state.")
			return
		job = {"step": false, "args": args, "first": clip.info.first, "index": clip.info.first,
				"end": until, "clip": clip}
		return
	var changes: Dictionary = args.get("changes", {})
	var color: Dictionary = changes.get("color", {})
	if tool == "step":
		if not color.is_empty() and not current.body(color.object):
			c.fail("Unknown object in current frame")
			return
		Frame.configure(main, changes)
		job = {"step": true, "args": args, "start": current, "first": last + 1, "index": 1,
				"end": int(args.frames), "dt": args.seconds_per_frame}
		return
	var first := int(args.first)
	var end := int(args.get("last", first))
	if not _frame(first) or not _frame(end) or first > end:
		c.fail("Invalid range in [%d, %d]" % [_first(), last])
		return
	var frames: Array[Frame] = []
	for i in range(first, end + 1):
		var f := _frame(i)
		if i > first and f.parent != i - 1:
			c.fail("Range crosses a branch at frame %d" % i)
			return
		if tool == "save_episode" and i > first and f.updates != frames[-1].updates + 1:
			c.fail("Missing simulation step before frame %d" % i)
			return
		if not color.is_empty() and not f.body(color.object):
			c.fail("Object absent at frame %d" % i)
			return
		frames.append(f)
	if tool == "save_episode":
		var clip := OldEpisode.new(main.scene)
		var error := clip.save(frames, build, main.build_info)
		if error != "":
			c.fail(error)
		else:
			c.answer(clip.info.merged({"episode": clip.id, "events": clip.events}))
		return
	job = {"step": false, "args": args, "first": first, "index": first, "end": end}


func _sample(c: Peer, args: Dictionary, frames: Array[Frame], reply: Dictionary) -> bool:
	var f := frames[reply.samples.size()]
	var row := f.sample(args.get("object", ""), args.timing)
	if c.fits(row):
		reply.samples.append(row)
		if reply.samples.size() < frames.size():
			return true
	else:
		reply.next = f.number
	# A wrong id must not read as a toy that did not exist yet.
	if args.has("object") and reply.next == null and reply.samples.all(func(r: Dictionary) -> bool: return r.object == null):
		c.fail("No object %s in any of the %d sampled frames. state.objects has the ids of a frame." % [args.object, reply.samples.size()])
	else:
		c.answer(reply)
	return false


func _lines(c: Peer, args: Dictionary, us: int, radius: int) -> void:
	c.gather(_line.bind(c, logbook.recent(int(args.limit), us, radius), {"older": false, "lines": []}))


## Newest first, so that the older ones are left out.
func _line(c: Peer, found: Dictionary, reply: Dictionary) -> bool:
	if found.lines.is_empty():
		reply.older = found.older
	elif c.fits(found.lines[-1]):
		reply.lines.append(found.lines.pop_back())
		return true
	else:
		reply.older = true
	reply.lines.reverse()
	c.answer(reply)
	return false


## Add the next node of todo to its parent's list. Between two draws it may have gone.
func _grow(c: Peer, root: Dictionary, todo: Array) -> bool:
	if todo.is_empty():
		if root.nodes.is_empty():
			c.fail("The node has just gone")
		else:
			c.answer(root.nodes[0])
		return false
	var next: Array = todo.pop_front()
	if is_instance_valid(next[0]) and next[0].is_inside_tree():
		var d := _node(next[0], is_same(next[1], root))
		next[1].nodes.append(d)
		if next[2] > 0:
			d.nodes = []
			for child in next[0].get_children():
				todo.append([child, d, next[2] - 1])
	return true


func _node(n: Node, details: bool) -> Dictionary:
	var d := {"path": str(main.get_path_to(n)), "class": n.get_class(), "children": n.get_child_count()}
	if n.get_script():
		d.script = n.get_script().resource_path
	if n is Node3D:
		d.visible = n.is_visible_in_tree()
		d.transform = Frame.transform(n.transform)
	if details:
		d.properties = {}
		for p in n.get_property_list():
			if p.usage & (PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_SCRIPT_VARIABLE) and p.type in [
					TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME, TYPE_VECTOR2,
					TYPE_VECTOR3, TYPE_VECTOR2I, TYPE_VECTOR4, TYPE_COLOR]:
				d.properties[p.name] = str(n.get(p.name)).left(256)
	return d
