class_name Main
extends Node3D
## Scene root. See README.md, «Устройство» for the project map and «Управление» for controls.

signal submitted                # the frame is with the runtime, the scene still as it was drawn

const Wear := preload("res://scene/wear.gd")
# The video's profile in metres (docs/geometry.md, «Пространство»). HALF_LENGTH is h in R^4.
# Resetting a menu row restores the cylinder length LENGTH or the starting height LIFT.
const INPUTS := preload("res://inputs.json")
const THROAT_RADIUS: float = INPUTS.data.throat_radius_m
const HALF_LENGTH: float = INPUTS.data.half_length_m
const FILLET: float = INPUTS.data.fillet_radius_m
const LENGTH := 2.0 * (HALF_LENGTH - FILLET)
const LIFT: float = INPUTS.data.lift_m   # from the floor to the centre at the start
const WALK_SPEED := 1.5             # metres per second at full stick
const RUN_SPEED := 4.0              # m/s
const FLY_SPEED := 4.0              # flying: metres per second at full stick or trigger
const STICK_DEAD_ZONE := 0.15
const SNAP_ANGLE := deg_to_rad(30.0)
const SMOOTH_TURN_SPEED := deg_to_rad(90.0)   # per second at full stick
const TILT_SPEED := deg_to_rad(60.0)   # flying: pitch per second at full stick, roll with a bumper held
const START_POS := Vector3(10.0, 0.0, 0.0)   # chart A, metres on the floor
const START_FORWARD := Vector3(-1.0, 0.0, 0.0)
const NEAR := 0.01                  # m: the camera's near plane: what comes closer to an eye is cut
const FAR := 4000.0                 # m: the far plane (far over near well under float32's 1e7, or Godot can't
                                    # read it back from the projection)
const DESKTOP_HEAD_HEIGHT := 1.6    # m
const MOUSE_SENS := 0.003           # radians per pixel of relative mouse motion
const HIDDEN_FPS := 60              # frames a second while the headset shows none of them
const GAZE_DOT_DIST := 1.5          # m along the gaze: where the gaze dot is drawn
const GAZE_HOLD := 0.5              # s the foveation's fovea stays where the eyes last looked while they are not tracked (a blink)
# Reserve a sphere per grip before XR starts. hands.list is still empty then.
const HAND_TRACKERS := [&"left_hand", &"right_hand"]
const PLAY_BODIES := BallWorld.MAX_BALLS + BallWorld.MAX_CUBES + len(HAND_TRACKERS)

var settings := Settings.new()    # what the wearer chose, here and at the starts before
var space := _kept_space(settings)
var viewer := Viewer.new(space)
var scene: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scene.json"))
var toys := Toys.new(space, scene)
var hands := Hands.new(space, toys.world)
var xr_name := "OpenXR"         # tests: "FakeHMD" (tests/fake_hmd.gd), "Native mobile", "none" (the desktop)
var show_check := OS.has_feature("check")   # the export preset for the one-eye check (tools/export.sh --check)
var xr: XRInterface
var in_xr := false
var xr_view: SubViewport        # XR renders here, so the desktop window gets no mirror image
var origin: XROrigin3D
var camera: XRCamera3D
var renderer: Renderer
var foveation: Foveation
var rate: FrameRate
var menu: Menu
var bench: Bench
var overlay: Node3D             # the stereo check's Godot geometry in chart A (_update_chart_map)
var chart_map_stale := false    # the body was where there is no chart map: made again once out
var left_hand: XRController3D   # at their aim pose: the buttons and sticks (XR only)
var right_hand: XRController3D
var grips: Array[XRController3D] = []
var controls := Controls.new()
var focused := true             # the controllers' input comes here, not to the SteamVR dashboard
var hearing := [Controls.Hearing.new(), Controls.Hearing.new()]   # the live controllers, left and right
var controls_from: Callable = Controls.devices   # or the scripted play of the speed check (BenchPlay)
var build_info := {}
var drive: Callable = live_frame     # the running scene, or a control session in scene/mcp.gd
var wear: Wear                  # whether someone uses the headset (OpenXR only)
var gaze: XRNode3D              # where the eyes look (XR_EXT_eye_gaze_interaction), XR only
var gaze_dot: MeshInstance3D    # drawn where they look, if the menu says so
var vis_mask: VisualInstance3D  # the runtime's hidden area of each eye (OpenXR only)
var logged_mask := false
var gaze_dir := Vector3.FORWARD # where they look in the head's space, for the foveation's fovea
var gaze_lost := INF            # s since they were last tracked
var prev_head := Vector2.ZERO
var recentered := false         # the runtime moved the play space: not a step
var await_pose := false         # XR: place the viewer once head tracking delivers a pose
# Bench owns the pose and test scene. Keep sampling the headset, but ignore player motion,
# resets and gravity view changes, and suspend toy physics and tracked hands (advance).
var hold := false
var held_head := []             # the head's pose meanwhile, whatever the headset does (place_head)
var desktop_yaw := 0.0
var desktop_pitch := 0.0
var smooth_turn := true         # false: snaps of SNAP_ANGLE
var snap_armed := true          # the right stick went back to the middle since the last turn
var roll_armed := true          # the bumpers let go since the last roll in snaps
var menu_active := false        # Menu.handle_input includes both opening and closing frames
var tilting := false            # flying, pitched or rolled this frame (_turns_and_reset)
var was := {}                   # buttons down last frame (_pressed)
var logged_profiles := {}
# FrameTrace uses the start time in microseconds and durations in milliseconds.
# Keep PARTS in the order of the intervals measured in advance. "toys" is only what their
# physics could not do ahead (_step_toys).
var scripts_ms := 0.0
const PARTS := ["input and motion", "head", "toys", "hands", "drawing", "to the shaders"]
var parts_ms := PackedFloat32Array([0, 0, 0, 0, 0, 0])
var started_us := 0
const BLINK := 0.12               # s for the view to go black, and to come back
const THROWN := 0.25             # m and radians: the head's jump that hides
const THROWN_TURN := 0.26
var _dark := 0.0                 # how much of the view is black
var _next_lift := NAN            # the menu's height until the throat gets it (_move_throat)
var live := true                # the scene follows the clock, not a control session (scene/control.gd)
var shown := true               # the runtime shows our frames, or there is no runtime (pace)
# The toys' physics runs right after a frame is submitted, for the next one (_drawn). At 144 Hz
# SteamVR on Frame lets a frame begin about 8 ms before it must be ready, and the GPU starts only
# once the main thread has recorded it. All the main thread does first is taken from the GPU's
# time, but after submitting it would just sleep until the next frame. The physics needs no pose
# of the next frame: the toys meet the hands where the last one drew them, as they always did.
var ahead := -1.0               # s the toys were stepped for the next frame, -1: they were not
var stepped := -1.0             # the same for the frame being drawn (the scene history)
var lead := 0.0                 # s the toys are ahead of the simulation (the frames' real lengths differ)
var _head_pose: Array = [0.0, Vector3.RIGHT, []]   # the head this frame: [l, n, frame] (the speed check's cube)


## The throat as the wearer left it. Read before anything is built by the space: read later, all that was built by then
## would have to be told, and what was forgotten would stay with a throat nobody is in (issue #350).
static func _kept_space(from: Settings) -> WormholeSpace:
	var kept := WormholeSpace.new(THROAT_RADIUS, HALF_LENGTH, FILLET, float(from.value("throat", "lift", LIFT)))
	kept.set_length(float(from.value("throat", "length", LENGTH)))
	return kept


func _ready() -> void:
	# which build this is (tools/export.sh writes it into the export)
	var build: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://build.json")) \
			if FileAccess.file_exists("res://build.json") else null
	if build is Dictionary:
		build_info = build
	var version: String = build_info.get("commit", "the source, not an export")
	# Validate before connecting XR signals or allocating the zone's buffers.
	# SceneTree.quit still lets this frame run, including _process.
	renderer = Renderer.new(space, scene)
	var error := renderer.capacity_error(PLAY_BODIES)
	if error != "":
		push_error(error)
		process_mode = Node.PROCESS_MODE_DISABLED
		renderer.free()
		get_tree().quit(1)
		return
	Journal.start()
	xr = XRServer.find_interface(xr_name)
	var monitor: Node
	if xr is OpenXRInterface and xr.is_initialized() and not show_check:
		monitor = preload("res://scene/mcp.gd").new(self, version)
	Journal.line("build: ", version)
	var host: Node = self
	if xr and xr.is_initialized():
		in_xr = true
		var oxr := xr as OpenXRInterface
		if oxr:
			# methods, not lambdas: a lambda left connected to the interface corrupts memory at exit (Monado)
			oxr.pose_recentered.connect(_on_recentered)
			wear = Wear.new(oxr)
			# for godot.log: input reaches the app only while the session is focused (an open
			# SteamVR dashboard takes the focus away)
			oxr.session_visible.connect(_on_session_visible)
			oxr.session_focussed.connect(_on_session_focussed)
			oxr.session_synchronized.connect(_on_session_hidden)
			oxr.session_stopping.connect(_on_session_hidden)
			oxr.session_loss_pending.connect(_on_session_hidden)
			oxr.instance_exiting.connect(_on_session_hidden)
			_on_session_hidden()
		await_pose = true
		# Render XR from a SubViewport. With XR on the root viewport Godot also mirrors the left
		# eye into the desktop window, and SteamVR may show that window on a virtual screen
		# inside the headset. The window shows a notice instead.
		xr_view = SubViewport.new()
		xr_view.use_xr = true
		xr_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		add_child(xr_view)
		host = xr_view
		_add_window_notice()
		get_tree().root.size_changed.connect(_draw_window)
		_draw_window()
	else:
		xr = null
	var target: Viewport = xr_view if in_xr else get_viewport()
	Journal.line("throat: ", throat_text())

	origin = XROrigin3D.new()
	host.add_child(origin)
	camera = XRCamera3D.new()
	camera.near = NEAR
	camera.far = FAR
	camera.compositor = Compositor.new()
	origin.add_child(camera)
	if in_xr and xr_name == "OpenXR":
		# the parts of each eye's picture the lenses never show (the runtime's hidden area,
		# XR_KHR_visibility_mask), black at the near plane before the floor's quad: the quad's
		# pixels there, and a body's behind it, are not worked out
		vis_mask = OpenXRVisibilityMask.new()
		camera.add_child(vis_mask)
	if in_xr:
		_add_controllers()
	else:
		camera.position = Vector3(0.0, DESKTOP_HEAD_HEIGHT, 0.0)
	renderer.xr = xr
	camera.add_child(renderer)
	foveation = renderer.foveation
	foveation.picture_moved.connect(_take_vis_mask)
	foveation.target = target
	camera.compositor.compositor_effects = [renderer.space_eyes, foveation, renderer.zone_sections]

	rate = FrameRate.new()
	rate.main = self
	rate.target = target
	rate.xr = xr as OpenXRInterface
	rate.settings = settings
	add_child(rate)
	bench = Bench.new()
	bench.main = self
	menu = Menu.new()
	menu.main = self
	menu.rate = rate
	menu.xr = xr as OpenXRInterface
	menu.head = camera
	menu.choices = settings
	bench.menu = menu
	add_child(bench)                # first: the menu asks it what it compares
	origin.add_child(menu)          # it has the level kept, in a headset
	if not in_xr:
		target.size_changed.connect(foveation.resize)
	foveation.resize()

	place(START_POS, START_FORWARD)
	if show_check:
		toys.enabled = false            # the check's red balls take the shader's ball slots
		overlay = Node3D.new()
		origin.add_child(overlay)
		CheckScene.build(overlay, space, renderer)
		_update_chart_map()
	elif toys.enabled:
		toys.spawn()
		draw_toys()

	if monitor:
		add_child(monitor)
	RenderingServer.frame_post_draw.connect(_sched_wrap)
	add_child(Last.new(_sched_processed))
	tree_exiting.connect(_leave)


## The children have left by now, with their last lines.
func _leave() -> void:
	if RenderingServer.frame_post_draw.is_connected(_sched_wrap):
		RenderingServer.frame_post_draw.disconnect(_sched_wrap)
	Engine.max_fps = 0
	Journal.stop()


## The controllers, at their aim pose (the buttons and sticks) and at their grip pose (the hands),
## and the eyes' gaze with its dot.
func _add_controllers() -> void:
	for t in HAND_TRACKERS:
		var c := XRController3D.new()
		c.tracker = t
		c.pose = &"aim"
		origin.add_child(c)
		var g := XRController3D.new()
		g.tracker = t
		g.pose = &"grip"           # where the hand holds the controller: what it grabs with
		origin.add_child(g)
		grips.append(g)
		hands.add(t)
		if t == &"left_hand":
			left_hand = c
		else:
			right_hand = c
	# the eyes' gaze, from SteamVR's eye tracking: in the log's lines, and a dot drawn there on
	# request (the menu), to see whether the foveation's fovea follows it
	gaze = XRNode3D.new()
	gaze.tracker = &"/user/eyes_ext"
	gaze.pose = &"eye_gaze_pose"
	origin.add_child(gaze)
	gaze_dot = MeshInstance3D.new()
	var dot := SphereMesh.new()
	dot.radius = 0.006
	dot.height = 0.012
	gaze_dot.mesh = dot
	var dot_mat := StandardMaterial3D.new()
	dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dot_mat.albedo_color = Color(1.0, 0.15, 0.9)
	dot_mat.no_depth_test = true
	dot_mat.render_priority = 24
	gaze_dot.material_override = dot_mat
	gaze_dot.visible = false
	origin.add_child(gaze_dot)


## The app exits, the last frame is drawn and everything below has let go. Godot 4.7.2 never ends its
## process if a low-priority task still waits its turn then, such as a pipeline to compile after a
## new view: its worker threads fall asleep beside the queue and nothing wakes them once it is empty
## (WorkerThreadPool::exit_languages_threads, github.com/godotengine/godot/issues/126038). They are
## taken in turn, so once this one is done none waits.
func _exit_tree() -> void:
	RenderingServer.force_sync()
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(func() -> void: pass, false, "exit"))


func _process(delta: float) -> void:
	if wear:
		wear.poll()
	_marks = [_mark()]
	started_us = Time.get_ticks_usec()
	parts_ms.fill(0.0)
	drive.call(delta)
	scripts_ms = (Time.get_ticks_usec() - started_us) / 1000.0


## The trial: where one stretch of the main thread ends and the next begins: [us, waited us; ran us; us, waited us].
## The kernel brings "ran" up to date as it takes the thread off its processor, hence the shortest sleep.
static func _mark() -> PackedInt64Array:
	var a := _pair()
	OS.delay_usec(1)
	var ran := _schedstat(0)
	var b := _pair()
	return PackedInt64Array([a[0], a[1], ran, b[0], b[1]])


static func _pair() -> PackedInt64Array:
	return PackedInt64Array([Time.get_ticks_usec(), _schedstat(1)])


static func _schedstat(i: int) -> int:
	var f := FileAccess.open("/proc/thread-self/schedstat", FileAccess.READ)
	return f.get_line().get_slice(" ", i).to_int() / 1000 if f else 0


## How many pages of memory this thread has had to wait for, and how many pipelines the renderer has compiled.
static func _waits() -> PackedInt64Array:
	var f := FileAccess.open("/proc/thread-self/stat", FileAccess.READ)
	var stat := f.get_line().get_slice(") ", 1).split(" ") if f else PackedStringArray()
	var made := 0
	for what: RenderingServer.RenderingInfo in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW,
			RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SPECIALIZATION]:
		made += RenderingServer.get_rendering_info(what)
	return PackedInt64Array([stat[7].to_int() + stat[9].to_int() if stat.size() > 9 else 0, made])


var sched := []
var _had := PackedInt64Array([0, 0])
var _marks := []


## After the last node's _process.
class Last:
	extends Node
	var note: Callable
	func _init(f: Callable) -> void:
		process_priority = 1000
		note = f
	func _process(_delta: float) -> void:
		note.call()


func _sched_processed() -> void:
	_marks.append(_mark())
	_marks.append(_mark())


## The scripts before the draw, nothing, the draw with all around it, the scripts after it: wall, without a processor,
## asleep, ms each. Then the length, the toys' part, their physics ahead, how many toys, how many awake; pages waited for
## and pipelines compiled since the last frame.
func _sched_wrap() -> void:
	_marks.append(_mark())
	_drawn()
	_marks.append(_mark())
	if _marks.size() != 5 or bench.phase != "tour" or bench.play == null or bench.play.step.is_empty():
		return
	var text := "hold %s" % bench.play.step.what
	for i in 4:
		var a: PackedInt64Array = _marks[i]
		var b: PackedInt64Array = _marks[i + 1]
		var wall := b[0] - a[3]
		var waited := b[1] - a[4]
		text += "|%.3f %.3f %.3f" % [wall / 1000.0, waited / 1000.0, maxi(wall - waited - (b[2] - a[2]), 0) / 1000.0]
	var all := toys.world.balls + toys.world.cubes
	var have := _waits()
	sched.append(text + "|%.3f|%.3f %.3f|%d %d|%d %d" % [2.0 * space.Lc, parts_ms[2], rate.trace.current.ahead_ms if rate.trace.current else 0.0,
			all.size(), all.filter(func(b: BallWorld.Body) -> bool: return not BallWorld.asleep(b)).size(),
			have[0] - _had[0], have[1] - _had[1]])
	_had = have


func live_frame(delta: float) -> void:
	if await_pose and not camera.transform.is_equal_approx(Transform3D.IDENTITY):
		# the first tracked pose: face the start direction from where the head actually is
		await_pose = false
		place(START_POS, START_FORWARD)
	if in_xr:
		_log_profiles()
	var input: Controls = controls_from.call(self)
	menu_active = menu.handle_input(minf(delta, 0.1), input)
	advance(delta, input)
	if in_xr:
		input.left.send_pulses(left_hand)
		input.right.send_pulses(right_hand)


## Advance the scene once after the inputs are ready. A step under MCP control uses
## the same simulation without pressing buttons in the wearer's settings menu.
func advance(delta: float, input: Controls) -> void:
	# These enter the step from the menu or runtime. The buttons can also
	# change them during the step, so the end state alone is insufficient.
	input.menu_active = menu_active
	input.recentered = recentered
	input.gravity_view = renderer.gravity_view
	input.fall = viewer.gravity
	input.smooth_turn = smooth_turn
	stepped = ahead
	ahead = -1.0
	if stepped < 0.0:
		# Even an empty list may belong to a frame in history.
		toys.world.events = []
	controls = input
	var t0 := started_us
	# Bound stick travel after a long frame, e.g. when returning from the SteamVR dashboard.
	var dt := minf(delta, 0.1)
	var moved := false if hold else _turns_and_reset(dt, camera.transform.origin.y)
	# Sample shared buttons even when the menu owns them. Calling _pressed before the
	# menu_active check keeps a held button from firing again on the first frame back.
	var grav_down := controls.keys.has(KEY_G)
	if in_xr:
		for b in [&"by_button", &"dpad_up", &"dpad_left", &"dpad_right"]:
			grav_down = grav_down or controls.left.down.has(b)
	if _pressed("gravity", grav_down) and not hold and not menu_active:
		set_gravity_view((renderer.gravity_view + 1) % Renderer.GRAVITY_VIEWS.size())

	var head := camera.transform   # play space (the origin never moves)
	var hz := Vector2(head.origin.x, head.origin.z)
	if recentered:
		# The runtime moved the origin. Counting the offset as a step would move the viewer.
		prev_head = hz
		recentered = false
		moved = true
		hands.forget_motion()
	var step := hz - prev_head
	prev_head = hz
	if hold:
		# with the menu open the wearer's eyes are too: the world stays put in the room then
		if not held_head.is_empty() and not menu_active:
			_keep_head()
	elif _locomotion(step, dt, head.origin.y):
		moved = true
	if moved:
		# the controls or a recentre moved the world against the room; physical walking does not
		_update_chart_map()
	if gaze_dot and gaze_dot.visible and controls.gaze != null:
		gaze_dot.position = controls.gaze.origin - controls.gaze.basis.z * GAZE_DOT_DIST
	# the foveation's fovea where the eyes look, in the head's space. Without eye tracking and in the
	# speed check, whose cost would follow the eyes, ahead
	if controls.gaze != null and not hold:
		gaze_dir = camera.transform.basis.inverse() * -controls.gaze.basis.z
		gaze_lost = 0.0
	else:
		gaze_lost += delta
		if gaze_lost > GAZE_HOLD:
			gaze_dir = Vector3.FORWARD
	foveation.set_gaze(gaze_dir, gaze_lost <= GAZE_HOLD)

	# the head along up from the feet; the shader moves from the head to each eye
	var t1 := Time.get_ticks_usec()
	var hp := viewer.head(head.origin.y)
	if overlay:
		# the chart -> play map only exists with the feet in the flat part of sheet A, and Godot's
		# geometry is seen right only from there: the head there too
		var shown: bool = viewer.l > space.L and hp[0] > space.L
		if not shown:
			chart_map_stale = true
		elif chart_map_stale:
			_update_chart_map()
		overlay.visible = shown
	_head_pose = hp
	# Free toys collide with the hands at their previous poses. Releasing after this step
	# leaves a toy at the current hand pose for this draw. Its free flight starts next step.
	var active := toys.enabled and not await_pose and not hold
	var t2 := Time.get_ticks_usec()
	if active:
		_step_toys(delta)
	else:
		lead = 0.0
	var t3 := Time.get_ticks_usec()
	var new_ball := in_xr and _pressed("new_ball", controls.right.down.has(&"by_button")) and not menu_active
	var new_cube := in_xr and _pressed("new_cube", controls.left.down.has(&"ax_button")
			or controls.left.down.has(&"dpad_down")) and not menu_active
	hands.update(delta, hp, head, controls, active, new_ball, new_cube)
	var t4 := Time.get_ticks_usec()
	if toys.enabled:
		draw_toys()
	var t5 := Time.get_ticks_usec()
	renderer.set_head(hp[0], hp[1], hp[2], head.origin)
	var t6 := Time.get_ticks_usec()
	var stamps := [t0, t1, t2, t3, t4, t5, t6]
	for i in PARTS.size():
		parts_ms[i] = (stamps[i + 1] - stamps[i]) / 1000.0


## Step the toys for the next frame, which OpenXR paces. The scene history records this one
## first, and a client may take control there. The second's figures reach the menu after that too.
## Nobody paces the frames on a desktop. A guess from the last one would throw the toys ahead
## after every slow frame, so there each frame steps them itself.
func _drawn() -> void:
	submitted.emit()
	rate.submitted()
	var t := Time.get_ticks_usec()
	if live:
		_move_throat(get_process_delta_time())
	var drawn := rate.trace.current
	if not live or not toys.enabled or await_pose or hold or drawn == null or drawn.paced_ns <= 0:
		return
	step_ahead(maxf(drawn.paced_ns / 1e9 - lead, 0.0))
	drawn.ahead_ms = (Time.get_ticks_usec() - t) / 1000.0


## The toys' next step, before the frame it belongs to (seconds of it). advance settles the rest.
func step_ahead(seconds: float) -> void:
	toys.world.events = []
	ahead = seconds
	if seconds > 0.0:
		toys.step(seconds, hands.balls())


## What is left of the toys' step in a frame that took delta seconds. A few tenths of a
## millisecond either way go into the next step ahead. A late frame lasted longer than foreseen,
## and what it lacks of a physics step or more is made up now.
func _step_toys(delta: float) -> void:
	if stepped < 0.0:
		toys.step(delta, hands.balls())
		return
	lead += stepped - delta
	if lead <= -BallWorld.DT:
		toys.step(-lead, hands.balls())
		lead = 0.0


## Each frame does it once, as its last step (advance): the menu's row held changes the space in every frame.
## Who changes the space or the toys after that draws them anew (Bench._draw_toys).
func draw_toys() -> void:
	toys.draw(renderer, hands.drawn(), bench.extras(_head_pose, camera.transform.basis), hands.lit())
	var b := hands.beams()
	for i in b.size():
		renderer.set_beam(i, b[i][0], b[i][1], b[i][2])


## Stand on the floor of universe side (+1 A, -1 B) at chart position pos (its z ignored), looking
## along forward (its part along the floor). The head's own pitch and roll stay: the room is level.
func place(pos: Vector3, forward: Vector3, side := 1.0) -> void:
	var f := Vector3(forward.x, forward.y, 0.0).normalized()
	viewer.stand_at(side, Vector2(pos.x, pos.y), Vector3(0.0, 0.0, 1.0).cross(-f), -f)
	held_head = []
	_face_head()
	hands.forget_motion()


# On the axis through the throat's centre (n = +x: in chart A the line (x, 0, space.lift), in chart B
# (-x, 0, space.lift)): right, up, back as (U_l, u). Back is +l, so it looks toward falling l (toward the
# throat at l > 0, away from it at l < 0), right is +y of chart A. A radial path carries every
# vector as it is, so they are upright in chart B too.
const ON_AXIS: Array[Vector4] = [Vector4(0.0, 0.0, 1.0, 0.0), Vector4(0.0, 0.0, 0.0, 1.0), Vector4(1.0, 0.0, 0.0, 0.0)]

## Fly, at rest, with the head at l on the axis, the room upright, looking yaw degrees to the right
## of the way ahead (the head's own yaw is taken out, its pitch and roll stay).
func place_on_axis(l: float, yaw := 0.0) -> void:
	viewer.fly_at(l, Vector3.RIGHT, ON_AXIS, camera.transform.origin.y)
	viewer.turn(deg_to_rad(yaw))
	held_head = []
	_face_head()
	hands.forget_motion()


## The whole pose of the head: at (l, n), yaw degrees right, pitch up and roll (right side up) of
## looking along the axes there [right, up, back]. The room takes the headset's own turn and height
## out, during hold in every frame. For the speed check: a headset at rest lies differently every
## time, one on a head sways, and the picture's cost changes with the direction of the view. The room
## is left tilted, so nothing may fall (hold).
func place_head(l: float, n: Vector3, axes: Array, yaw := 0.0, pitch := 0.0, roll := 0.0) -> void:
	var look := Basis(Vector3.UP, -deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(pitch)) * Basis(Vector3.BACK, deg_to_rad(roll))
	held_head = [l, n, _turned(axes, look)]
	_keep_head()
	hands.forget_motion()


func _keep_head() -> void:
	var head := camera.transform
	viewer.fly_at(held_head[0], held_head[1], _turned(held_head[2], head.basis.inverse()), head.origin.y)
	prev_head = Vector2(head.origin.x, head.origin.z)
	_update_chart_map()


static func _turned(axes: Array, by: Basis) -> Array:
	return [WormholeSpace.combine(axes, by.x), WormholeSpace.combine(axes, by.y), WormholeSpace.combine(axes, by.z)]


## Where the body is (Viewer.get_state: the feet, the frame there, ...), to come back to (set_pose).
func get_pose() -> Array:
	return viewer.get_state()


func set_pose(p: Array) -> void:
	viewer.set_state(p)
	held_head = []
	prev_head = Vector2(camera.position.x, camera.position.z)
	_update_chart_map()
	hands.forget_motion()


## Where the head looks: degrees from the direction to the throat's centre (falling |l| at the
## head) along the room's floor, and degrees up in the room.
func look_angles() -> Vector2:
	var f := -camera.transform.basis.z
	var hf: Array = _head_pose[2]
	if hf.is_empty():
		return Vector2.ZERO
	var T: Vector4 = f.x * hf[0] + f.z * hf[2]          # along the room's floor, as (U_l, u)
	var R := Vector4(-1.0 if _head_pose[0] > 0.0 else 1.0, 0.0, 0.0, 0.0)
	R -= R.dot(hf[1]) * (hf[1] as Vector4)               # along the room's floor too
	var c := T.length() * R.length()
	var yaw := rad_to_deg(acos(clampf(T.dot(R) / c, -1.0, 1.0))) if c > 1e-6 else 0.0
	return Vector2(yaw, rad_to_deg(asin(clampf(f.y, -1.0, 1.0))))


## Where the eyes look against where the head looks: degrees right and up, or null while there
## is no gaze (no eye tracking, or it lost the eyes).
func gaze_angles() -> Variant:
	if gaze == null or not gaze.get_has_tracking_data():
		return null
	var d: Vector3 = camera.transform.basis.inverse() * -gaze.transform.basis.z
	return Vector2(rad_to_deg(atan2(d.x, -d.z)), rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))


## The same for the log.
func gaze_text() -> String:
	var g: Variant = gaze_angles()
	return "none" if g == null else "%.0f deg right %.0f deg up" % [g.x, g.y]


## Frame diagnostics. Rank centres by chord distance in R^4 (metres), a lower bound
## on path length. Angles in degrees use the chord projected onto the head's tangent
## space, so they need no ray search and can differ from the apparent direction.
func view_text() -> String:
	var b := camera.transform.basis
	var hf: Array = _head_pose[2]
	var out := "head %.2f m up, right side %.0f deg up; %s; drawn %d balls, %d cubes (in the curved zone %d balls, %d cubes)" % [camera.transform.origin.y,
			rad_to_deg(asin(clampf(b.x.y, -1.0, 1.0))), "standing" if viewer.standing else "flying, the feet %.2f m over the floor" % viewer.height(),
			renderer.ball_col.size(), renderer.toy_count - renderer.ball_col.size(), renderer.zone_count.x, renderer.zone_count.y]
	if not hf.is_empty() and not renderer.bodies.is_empty():
		var P := space.embed(_head_pose[0], _head_pose[1])
		var N := space.normal4(_head_pose[0], _head_pose[1])
		var near: Array = renderer.bodies[0]
		for body: Array in renderer.bodies:
			if (body[1] - P).length() < (near[1] - P).length():
				near = body
		var V: Vector4 = near[1] - P
		var Vt := V - V.dot(N) * N
		var to := func(v: Vector3) -> Vector4: return v.x * hf[0] + v.y * hf[1] + v.z * hf[2]
		var x: float = Vt.dot(to.call(b.x))
		var y: float = Vt.dot(to.call(b.y))
		var z: float = Vt.dot(to.call(-b.z))
		out += "; nearest: %s of %s %.2f m at %.2f m from the head to its centre, %.0f deg right %.0f deg up of the view" % [
				near[0], "radius" if near[0] == "ball" else "half size", near[2], V.length(),
				rad_to_deg(atan2(x, z)), rad_to_deg(atan2(y, Vector2(x, z).length()))]
	var target: Viewport = xr_view if in_xr else get_viewport()
	var px := Vector2i(target.get_visible_rect().size)
	return out + "; gravity view %d, foveation %d, picture %dx%d, menu %s" % [renderer.gravity_view,
			foveation.level, px.x, px.y, "open" if menu.open else "closed"]


func set_gravity_view(view: int) -> void:
	renderer.set_gravity_view(view)
	menu.refresh()


## Flying with nothing pushed: fall (with gravity) or hover (Viewer.gravity); say: also on the line
## below (a button, not the menu).
func set_fall(on: bool, say := false) -> void:
	viewer.gravity = on
	Journal.line("flying, nothing pushed: ", "falls" if on else "hovers")
	menu.refresh()
	if say:
		menu.notice("полёт: " + Menu.FALLS[0 if on else 1])


## Change the cylinder length in metres. Only l changes for the viewer and toys (WormholeSpace.carried_l),
## and the hands stay with the head (Hands.space_changed). CheckScene stores embedded points in R^4,
## so even objects fixed in chart coordinates need new positions.
func set_length(cylinder: float) -> void:
	var Lc0 := space.Lc
	space.set_length(cylinder)
	if space.Lc == Lc0:
		return
	viewer.l = space.carried_l(viewer.l, Lc0)
	toys.world.carry(Lc0)
	_space_changed()


## The menu's new height of the centre. The throat gets it once the frame is submitted (_move_throat).
func lift_to(lift: float) -> void:
	_next_lift = lift


## The height as the wearer has chosen it, also while it waits. The menu shows it, keeps it and goes on from it: going on from
## the present one, a held stick would call the waiting one back in every frame.
func chosen_lift() -> float:
	return space.lift if is_nan(_next_lift) else _next_lift


## Whether that height takes the head away at a stroke. A step of the menu's row is 0.02 m, and what a floor moves
## by so much moves the head by some 0.1 m and 3 degrees at most.
func _throws(lift: float) -> bool:
	var was := viewer.get_state()
	var old := space.lift
	var pose := func() -> Array:
		var hp := viewer.head(camera.transform.origin.y)
		return [space.embed(hp[0], hp[1]), space.embed_vector(hp[0], hp[1], hp[2][1])]
	var here: Array = pose.call()
	space.lift = lift
	viewer.shifted(old)
	var there: Array = pose.call()
	space.lift = old
	viewer.set_state(was)
	return (there[0] - here[0]).length() > THROWN + absf(lift - old) or there[1].dot(here[1]) < cos(THROWN_TURN)


## The menu's height, between a frame and the toys' step to the next (_drawn). A floor that moves leaves the toys in it or over
## it, and it is that step that puts them on it: after the step they would be drawn as the floor left them, a decimetre in
## it when A takes the throat back to LIFT.
## As the centre sinks to the throat's radius under the floor, no room is left over the floor all along the throat's cylinder at
## once: who stands in the middle has to go to its mouth, up to 40 m, and up turns by most of a right angle there. The view
## goes black for that, and comes back in the new place.
func _move_throat(delta: float) -> void:
	var was := _dark
	var throws := not is_nan(_next_lift) and _throws(_next_lift)
	if throws and _dark < 1.0:
		_dark = minf(_dark + delta / BLINK, 1.0)
	else:
		if not is_nan(_next_lift):
			_put_lift(_next_lift)
			_next_lift = NAN
		if not throws:              # else the first frame there is black too
			_dark = maxf(_dark - delta / BLINK, 0.0)
	if _dark != was:
		renderer.set_dark(_dark)


## Height of the shared centre above the floor, in metres in either world, at once. In a scene that is drawn before the toys'
## next step they have to be laid out anew after it. A recorded frame (scene/frame.gd) also brings back the height that waited
## in it and how black the view was.
func set_lift(lift: float, waiting := NAN, dark := 0.0) -> void:
	_next_lift = waiting
	if _dark != dark:
		_dark = dark
		renderer.set_dark(dark)
	_put_lift(lift)


func _put_lift(lift: float) -> void:
	var old := space.lift
	if old == lift:
		return
	space.lift = lift
	viewer.shifted(old)
	toys.world.shifted(old)
	_space_changed()


func _space_changed() -> void:
	hands.space_changed(viewer.head(hands.seen.origin.y))
	renderer.space_changed()
	if overlay:
		for c in overlay.get_children():
			c.free()
		CheckScene.build(overlay, space, renderer)
	_update_chart_map()


func throat_text() -> String:
	return "cylinder %.2f m, the curved zone %.2f m through, worlds %.2f m apart in R^4, centre height %.2f m" \
			% [2.0 * space.Lc, 2.0 * space.L, 2.0 * space.h, chosen_lift()]


func set_smooth_turn(on: bool) -> void:
	smooth_turn = on
	Journal.line("right stick turns ", "smoothly" if smooth_turn else "in %d-degree snaps" % roundi(rad_to_deg(SNAP_ANGLE)))
	menu.refresh()


## Turn the frame so that the head's current yaw looks along its forward (play-space forward
## is -Z), and take the head's place in the room from here.
func _face_head() -> void:
	var hf := _head_forward_xz()
	viewer.turn(-atan2(hf.x, -hf.y))
	prev_head = Vector2(camera.position.x, camera.position.z)
	_update_chart_map()


func _unhandled_input(event: InputEvent) -> void:
	if in_xr:
		return
	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		desktop_yaw -= event.relative.x * MOUSE_SENS
		desktop_pitch = clampf(desktop_pitch - event.relative.y * MOUSE_SENS, -1.5, 1.5)
		camera.basis = Basis.from_euler(Vector3(desktop_pitch, desktop_yaw, 0.0))


func _on_recentered() -> void:
	recentered = true


## The runtime paces the frames it shows. While it shows none, before and after a session or on an
## unworn headset, nothing else would hold the main loop back: the window no longer does (_draw_window).
## A control session paces its own (Views.take). The headset may be put on meanwhile, so that
## session's end asks here again and does not bring back what was right at its start.
func pace() -> void:
	if live:
		Engine.max_fps = 0 if shown else HIDDEN_FPS


func _on_session_hidden() -> void:
	shown = false
	pace()


func _on_session_visible() -> void:
	focused = false
	shown = true
	pace()
	Journal.line("XR session visible (no input focus: dashboard open?) at %.3f s" % (Time.get_ticks_usec() / 1e6))
	_draw_window()
	_take_vis_mask()
	# A one-shot benchmark must wait until the headset actually draws frames.
	bench.start_if_asked()


## The hidden area as the runtime has it now (vis_mask), for the passes that work the background out; whether it gave one, to godot.log, once.
## Reading it back stops a frame. The runtime may change it (the lenses moved apart), which Godot tells nobody: then the eyes' pictures change too, so
## it is taken with every new picture and whenever the headset is put on.
func _take_vis_mask() -> void:
	if vis_mask == null:
		return
	var m := vis_mask.get_base()
	var on := m.is_valid() and RenderingServer.mesh_get_surface_count(m) > 0
	foveation.set_hidden(RenderingServer.mesh_surface_get_arrays(m, 0) if on else [])
	if logged_mask:
		return
	logged_mask = true
	Journal.line("visibility mask: ", "the runtime's hidden area is skipped" if on else "none from the runtime")


func _on_session_focussed() -> void:
	focused = true
	Journal.line("XR session focused: controller input active at %.3f s" % (Time.get_ticks_usec() / 1e6))


## Log the profile actually selected for each hand. A fallback can change which physical
## buttons fire the same action (README.md, «Как добавить действие OpenXR»).
func _log_profiles() -> void:
	for hand: XRController3D in [left_hand, right_hand]:
		var tracker := XRServer.get_tracker(hand.tracker) as XRControllerTracker
		var profile: String = tracker.profile if tracker else "(no tracker)"
		if logged_profiles.get(hand.tracker, "") != profile:
			logged_profiles[hand.tracker] = profile
			Journal.line(hand.tracker, " interaction profile: ", profile)


func _pressed(key: String, down: bool) -> bool:
	var before: bool = was.get(key, false)
	was[key] = down
	return down and not before


## Motion relative to the head's heading on the room floor, x right and y forward.
func _move_input() -> Vector2:
	var v := Vector2.ZERO
	if in_xr:
		v = controls.left.stick
	v.x += float(controls.keys.has(KEY_D)) - float(controls.keys.has(KEY_A))
	v.y += float(controls.keys.has(KEY_W)) - float(controls.keys.has(KEY_S))
	return v.limit_length(1.0)


## Signed thrust along the room's up, even when flying upside down.
func _climb_input() -> float:
	var c := float(controls.keys.has(KEY_SPACE)) - float(controls.keys.has(KEY_C))
	if in_xr:
		c += controls.right.trigger - controls.left.trigger
	return clampf(c, -1.0, 1.0)


func _run_pressed() -> bool:
	if controls.keys.has(KEY_SHIFT):
		return true
	return in_xr and controls.left.trigger > 0.5


## True when a turn invalidated the check overlay's chart map. Reset rebuilds it in place.
## Height is measured in metres in the room so a tilt pivots about the head.
func _turns_and_reset(delta: float, height: float) -> bool:
	var s := Vector2.ZERO           # right stick: x yaw, y pitch
	var roll := float(controls.keys.has(KEY_L)) - float(controls.keys.has(KEY_J))   # to the right
	var fall_down := controls.keys.has(KEY_F)
	if in_xr:
		s = controls.right.stick
		roll += float(controls.right.down.has(&"bumper")) - float(controls.left.down.has(&"bumper"))
		fall_down = fall_down or controls.right.down.has(&"primary_click")
	s.x = clampf(s.x + float(controls.keys.has(KEY_E)) - float(controls.keys.has(KEY_Q)), -1.0, 1.0)
	s.y = clampf(s.y + float(controls.keys.has(KEY_I)) - float(controls.keys.has(KEY_K)), -1.0, 1.0)
	roll = clampf(roll, -1.0, 1.0)
	if viewer.standing:
		s.y = 0.0
		roll = 0.0
	if _pressed("turn_mode", controls.keys.has(KEY_TAB)):
		set_smooth_turn(not smooth_turn)
	if _pressed("fall", fall_down):
		set_fall(not viewer.gravity, true)
		if in_xr:
			controls.right.tick()
	var moved := false
	tilting = false
	var fwd := _head_forward_xz()
	if smooth_turn:
		# from zero at the dead zone's edge to full speed at full stick
		var a := Vector2(maxf(absf(s.x) - STICK_DEAD_ZONE, 0.0), maxf(absf(s.y) - STICK_DEAD_ZONE, 0.0)) / (1.0 - STICK_DEAD_ZONE)
		if a.x > 0.0:
			viewer.turn(signf(s.x) * a.x * SMOOTH_TURN_SPEED * delta)
			moved = true
		if a.y > 0.0 or roll != 0.0:
			viewer.tilt_at_head(height, signf(s.y) * a.y * TILT_SPEED * delta, -roll * TILT_SPEED * delta, fwd)
			moved = true
			tilting = true
		# a switch to snaps while the stick is out waits for it to come back first
		snap_armed = s.length() < 0.3
		roll_armed = roll == 0.0
	else:
		# the stick's main axis: one snap per push
		if snap_armed and s.length() > 0.7:
			if absf(s.x) >= absf(s.y):
				viewer.turn(signf(s.x) * SNAP_ANGLE)
			else:
				viewer.tilt_at_head(height, signf(s.y) * SNAP_ANGLE, 0.0, fwd)
				tilting = true
			hands.forget_motion()
			snap_armed = false
			moved = true
		elif s.length() < 0.3:
			snap_armed = true
		if roll_armed and roll != 0.0:
			viewer.tilt_at_head(height, 0.0, -roll * SNAP_ANGLE, fwd)
			hands.forget_motion()
			roll_armed = false
			moved = true
			tilting = true
		elif roll == 0.0:
			roll_armed = true
	if _pressed("reset", controls.keys.has(KEY_R) or (in_xr and controls.right.down.has(&"ax_button"))) and not menu_active:
		place(START_POS, START_FORWARD)    # also redoes the chart -> play map
		if toys.enabled:
			hands.empty()
			toys.spawn()
			Journal.line("toys: back in place", ", throwing again" if toys.demo else "")
	return moved


## Physical steps (room x, z in metres) preserve the chart map in flat space.
## Return true when virtual motion requires it to be recomputed.
func _locomotion(step: Vector2, dt: float, height: float) -> bool:
	viewer.step_room(step, height)
	var stick := Vector2.ZERO if menu_active else _move_input()
	var climb := _climb_input()     # not the menu's (as the turns)
	var speed := FLY_SPEED if not viewer.standing else (RUN_SPEED if _run_pressed() else WALK_SPEED)
	var v := Vector3.ZERO           # in the room
	if stick.length() > STICK_DEAD_ZONE:
		var fwd := _head_forward_xz()
		v += (stick.y * Vector3(fwd.x, 0.0, fwd.y) + stick.x * Vector3(-fwd.y, 0.0, fwd.x)) * speed
	if absf(climb) > STICK_DEAD_ZONE:
		v.y += climb * FLY_SPEED
	var moved := not viewer.standing
	if v.y > 0.0 and viewer.take_off(height):
		Journal.line("flying: off the floor at l %.2f" % viewer.l)
	if v != Vector3.ZERO:
		viewer.push(v, dt, height)
		moved = true
	else:
		viewer.coast(dt, height)
	# Automatic levelling would fight the player's pitch and roll.
	if not tilting:
		viewer.right_up(dt, height)
	viewer.keep_head_up(height)
	if viewer.touch_down():
		hands.forget_motion()
		Journal.line("flying: landed at l %.2f" % viewer.l)
		moved = true
	return moved


func _head_forward_xz() -> Vector2:
	var f := -camera.transform.basis.z
	var v := Vector2(f.x, f.z)
	return v.normalized() if v.length() > 1e-4 else Vector2(0.0, -1.0)


## CheckScene's reference geometry is fixed in chart A. A single rigid transform
## aligns it with the room only in the flat part of A. Transport through the curved
## zone can rotate the room, so rebuild the transform on return.
func _update_chart_map() -> void:
	if overlay == null:
		return
	if viewer.l <= space.L:
		chart_map_stale = true
		return
	chart_map_stale = false
	var n := viewer.n
	var f: Array = viewer.frame
	var fc := space.chart_position(viewer.l, n)
	# columns: where play x, y, z point in the chart
	var B := Basis(WormholeSpace.vector_to_chart(1.0, n, f[0]), WormholeSpace.vector_to_chart(1.0, n, f[1]),
			WormholeSpace.vector_to_chart(1.0, n, f[2])).orthonormalized()
	var Bt := B.transposed()
	overlay.transform = Transform3D(Bt, Vector3(prev_head.x, 0.0, prev_head.y) - Bt * fc)


## Draw the desktop window's notice for one frame and leave it on screen. Never present the
## window along with every headset frame. Godot takes and returns its image on the thread that
## feeds the headset, each time waiting for the desktop's X server and compositor and competing
## with it for the GPU. On Frame the notice cost about 1 ms of every frame, and a slow answer
## from the desktop delayed the headset with both processors idle.
func _draw_window() -> void:
	RenderingServer.viewport_set_update_mode(get_tree().root.get_viewport_rid(), RenderingServer.VIEWPORT_UPDATE_ONCE)


func _add_window_notice() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.08)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bg)
	var label := Label.new()
	label.text = "Wormhole VR is running in the headset.\nIf this screen floats in front of you in VR, close it with the Steam button.\n\nWormhole VR работает в шлеме.\nЕсли этот экран висит перед вами в VR, закройте его кнопкой Steam."
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.set_anchors_preset(Control.PRESET_FULL_RECT)
	label.add_theme_font_size_override("font_size", 28)
	layer.add_child(label)
