extends RefCounted
## One simulation frame. Keep the identities of the toys so a hand, its aim and its pull all
## refer to the same body after a rewind, even across a reset. All mutable values are saved
## separately. Nothing here retains GPU resources or pixels from past frames.

var number: int
var parent: int
var us: int
var draw_us := Time.get_ticks_usec()
var dt: float
var head: Transform3D
var pose: Array
var head_pose: Array
var settings: Dictionary
var bodies: Array = []
var state := {}   # object -> its script fields, in declaration order
var controls: Controls
var hands: Array[Hands.Hand] = []
var buttons: Dictionary
var strip: String
var strip_visible: bool
var plate: Color
var status: String
var rows: Dictionary    # Menu.drawn: the same value in every frame until the menu draws again
var notice: String
var notice_left: float
var snap: bool
var roll: bool
var launch: float
var drop: float
var births: int
var events: Array
var activity := "live"
var recorded: Dictionary    # only a playback result, never serialized into the ring
var recolor: Variant
var since_release := -1
var pushes: Dictionary
var ahead: float     # Main.stepped and lead: how the toys came to this frame
var lead: float
var clock: float
var updates: int
var colors: int
var gaze: Vector3
var lost: float
var dot: Transform3D
var menu_transform: Transform3D
var menu_yaw: float
var turning: bool
var lift_held: float     # Menu's: a step from here goes on with the same press
var lift_waiting: float  # Main._next_lift and _dark: the menu's height waits, for a black view if it throws the viewer
var dark: float
var timing: FrameTrace.Sample   # original live draw only, updated when its GPU queries return
var script_ms: float
var hz: float
# Filled at draw time (views.gd). Eye poses include the runtime's late tracking update.
var eyes: Array[Transform3D] = []
var projections: Array[Projection] = []
var centres: Array[Vector2] = []
var fovea := PackedFloat32Array()


# Body, Hand and Pull form a small graph. Save each once by identity, including a hand's
# rolling history. Only these simulation objects are visited, never nodes. An unchanged row is
# shared with the last frame.
static var _fields := {}


static func fields(script: Script) -> Array:
	if not _fields.has(script):
		var names: Array[StringName] = []
		for p in script.get_script_property_list():
			if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
				names.append(p.name)
		_fields[script] = names
	return _fields[script]


func _remember(obj: RefCounted, previous: Dictionary) -> void:
	var values := fields(obj.get_script()).map(obj.get)
	if previous.has(obj) and values == previous[obj]:
		state[obj] = previous[obj]
	else:
		state[obj] = _frozen(values)


# Array windows change in place. The entries themselves (samples, axes) are immutable.
static func _frozen(values: Array) -> Array:
	for i in values.size():
		if values[i] is Array:
			values[i] = values[i].duplicate()
	return values


func _read(obj: RefCounted) -> Dictionary:
	if not obj:
		return {}
	var names: Array = _fields[obj.get_script()]
	var result := {}
	for i in names.size():
		result[names[i]] = state[obj][i]
	return result


## The scene as Main left it for the draw. The views (views.gd) and mcp.gd fill in the rest.
func record(m: Main, id: int, previous: int, delta: float, prior: Dictionary) -> void:
	number = id
	if us == 0:
		us = m.started_us
	if m.rate.trace.current and m.rate.trace.current.us == us:
		timing = m.rate.trace.current
	parent = previous
	dt = delta
	head = m.camera.transform
	pose = m.get_pose()
	head_pose = m._head_pose
	settings = {"length_m": m.space.Lc * 2.0, "lift_m": m.space.lift, "fall": m.viewer.gravity, "smooth_turn": m.smooth_turn,
		"gravity_view": m.renderer.gravity_view, "tail": m.renderer.tail_shown, "tail_strips": m.renderer.tail_strips,
		"foveation": m.foveation.level, "show_foveation": m.foveation.show, "beam": m.hands.beam,
		"gaze_dot": m.gaze_dot.visible, "menu_open": m.menu.open, "strip": m.menu.strip_on,
		"demo": m.toys.demo, "eye_size": [m.xr_view.size.x, m.xr_view.size.y]}
	bodies = m.toys.world.balls + m.toys.world.cubes
	for b in bodies:
		_remember(b, prior)
	hands = m.hands.list.duplicate()
	for h in hands:
		_remember(h, prior)
		_remember(h.ball, prior)
		# The other hand may just have evicted an aimed or flying toy.
		if h.aimed and not state.has(h.aimed):
			_remember(h.aimed, prior)
		if h.pull:
			_remember(h.pull, prior)
			if not state.has(h.pull.toy):
				_remember(h.pull.toy, prior)
	controls = m.controls
	buttons = m.was.duplicate()
	strip = m.menu.strip_label.text
	strip_visible = m.menu.strip.visible
	plate = m.menu.plate_mat.albedo_color
	status = m.menu.text
	rows = m.menu.drawn
	notice = m.menu.notice_text
	notice_left = m.menu.notice_left
	snap = m.snap_armed
	roll = m.roll_armed
	launch = m.toys.launch_in
	drop = m.toys.drop_in
	births = m.toys.world.births
	events = m.toys.world.events
	pushes = m.toys.world.pushes
	ahead = m.stepped
	lead = m.lead
	clock = m.hands.clock
	updates = m.hands.frames
	colors = m.hands.colors.state
	gaze = m.gaze_dir
	lost = m.gaze_lost
	dot = m.gaze_dot.transform
	menu_transform = m.menu.transform
	menu_yaw = m.menu.yaw
	turning = m.menu.turning
	lift_held = m.menu.lift_held
	lift_waiting = m._next_lift
	dark = m._dark
	script_ms = m.scripts_ms
	hz = m.rate.rate


## As Main.chosen_lift.
func chosen_lift() -> float:
	return settings.lift_m if is_nan(lift_waiting) else lift_waiting


func body(id: String) -> BallWorld.Body:
	for b in bodies:
		if b.id == id:
			return b
	return null


func restore(m: Main, changes := {}) -> void:
	if m.space.Lc * 2.0 != settings.length_m:
		m.set_length(settings.length_m)
	m.set_lift(settings.lift_m, lift_waiting, dark)
	m.camera.transform = head
	m.set_pose(pose)
	m._head_pose = head_pose
	m.viewer.gravity = settings.fall
	m.smooth_turn = settings.smooth_turn
	m.hands.beam = settings.beam
	m.toys.demo = settings.demo
	m.toys.world.balls.clear()
	m.toys.world.cubes.clear()
	for b in bodies:
		if b is BallWorld.Cube:
			m.toys.world.cubes.append(b)
		else:
			m.toys.world.balls.append(b)
	for obj: RefCounted in state:
		var names: Array = _fields[obj.get_script()]
		var values := _frozen(state[obj].duplicate())
		for i in names.size():
			obj.set(names[i], values[i])
	m.hands.list.assign(hands)
	m.toys.world.births = births
	m.toys.world.events = events
	m.controls = controls
	m.was = buttons.duplicate()
	m.snap_armed = snap
	m.roll_armed = roll
	m.toys.launch_in = launch
	m.toys.drop_in = drop
	m.toys.world.pushes = pushes
	m.ahead = -1.0
	m.lead = lead
	m.hands.clock = clock
	m.hands.frames = updates
	m.hands.seen = head
	m.hands.colors.state = colors
	m.gaze_dir = gaze
	m.gaze_lost = lost
	m.gaze_dot.transform = dot
	m.gaze_dot.visible = settings.gaze_dot
	restore_display(m, changes)


# Replay the HUD and render inputs without executing menu actions (including
# persistent settings, benchmark launches and changes to the headset rate).
func restore_display(m: Main, changes := {}, simulation := false) -> void:
	m.menu.transform = menu_transform
	m.menu.yaw = menu_yaw
	m.menu.turning = turning
	m.menu.lift_held = lift_held
	m.menu.open = settings.menu_open
	m.menu.menu.visible = m.menu.open
	m.menu.strip_on = settings.strip
	m.menu.strip.visible = strip_visible
	m.menu.notice_text = notice
	m.menu.notice_left = notice_left
	m.menu.show_recorded(status, rows, plate)
	if m.menu.strip_label.text != strip:
		m.menu.display_line(strip)
	m.foveation.show = settings.show_foveation
	m.foveation.set_gaze(gaze, lost <= Main.GAZE_HOLD)
	var values := settings.merged(changes, true)
	if simulation:
		values.erase("fall")
		values.erase("gravity_view")
	configure(m, values)
	if not centres.is_empty():
		RenderingServer.call_on_render_thread(m.foveation.restore_centres.bind(centres))


static func configure(m: Main, values: Dictionary) -> void:
	var r := m.renderer
	if values.has("foveation") and values.foveation != m.foveation.level:
		m.foveation.set_level(int(values.foveation))
	elif values.has("eye_size") and values.eye_size != [m.xr_view.size.x, m.xr_view.size.y]:
		m.foveation.resize()
	if values.has("gravity_view") and values.gravity_view != r.gravity_view:
		m.set_gravity_view(int(values.gravity_view))
	if values.has("tail"):
		r.tail_shown = values.tail
	if values.has("tail_strips"):
		r.tail_strips = values.tail_strips
	if values.has("fall"):
		m.viewer.gravity = values.fall
	if values.has("color"):
		var rgb: Array = values.color.rgb
		for b in m.toys.world.balls + m.toys.world.cubes:
			if b.id == values.color.object:
				b.color = Color(rgb[0], rgb[1], rgb[2])


static func xyz(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


static func xyzw(v: Vector4) -> Array:
	return [v.x, v.y, v.z, v.w]


static func transform(t: Transform3D) -> Dictionary:
	var q := t.basis.get_rotation_quaternion()
	return {"position": xyz(t.origin), "rotation": [q.x, q.y, q.z, q.w]}


static func object_id(b: BallWorld.Body) -> Variant:
	return b.id if b else null


## One recorded field of an object. The others would cost most of a history row's time.
func _field(obj: RefCounted, name: StringName) -> Variant:
	return state[obj][_fields[obj.get_script()].find(name)]


## Digits are most of a history row. describe() keeps them all.
static func _rounded(v: Variant) -> Variant:
	if v is float:
		return snappedf(v, 0.001)
	if v is Array:
		return v.map(_rounded)
	if v is Dictionary:
		var out := {}
		for key in v:
			out[key] = _rounded(v[key])
		return out
	return v


## A row for finding a frame in the history. Keep it short: 120 fit into one reply (Peer.WHOLE), unless large numbers late in a
## session make it two.
func sample(id: String, timed: bool) -> Dictionary:
	var row := {"frame": number, "parent": parent, "us": us, "events": events, "activity": activity,
		"head": xyz(head.origin), "forward": xyz(-head.basis.z), "l": head_pose[0], "held": [], "buttons": [], "grips": [],
		"throat": [settings.length_m, settings.lift_m]}
	for i in hands.size():
		row.held.append(object_id(_field(hands[i], &"held")))
		row.buttons.append(controls.hands[i].down)
		row.grips.append(controls.hands[i].squeeze)
	if id != "":
		var b := body(id)
		row.object = {"l": _field(b, &"l"), "n": xyz(_field(b, &"n")), "U": xyzw(_field(b, &"U"))} if b else null
	if timed:
		row.merge({"frames_since_release": since_release, "timing": timing.data() if timing else null})
	row = _rounded(row)
	if timed:
		row.dt = snappedf(dt, 0.000001)    # seconds: three digits would hide a late frame
	return row


func describe() -> Dictionary:
	var objects := []
	for item in bodies:
		var b := _read(item)
		var obj := {"id": object_id(item), "l": b.l, "n": xyz(b.n), "U": xyzw(b.U), "held": b.held,
			"color": [b.color.r, b.color.g, b.color.b], "still_s": b.still}
		if item is BallWorld.Cube:
			obj.merge({"kind": "cube", "half": b.half, "axes": b.F.map(xyzw), "spin": xyz(b.w)})
		else:
			obj.merge({"kind": "ball", "radius": b.radius})
		objects.append(obj)
	var controllers := []
	for i in hands.size():
		var h := _read(hands[i])
		var p: Controls.Hand = controls.hands[i]
		controllers.append({"hand": _read(h.ball).held, "tracked": p.tracked, "aim_tracked": p.pointed,
			"pose": transform(p.grip), "aim": transform(p.aim), "buttons": p.down, "grip": p.squeeze,
			"trigger": p.trigger, "stick": [p.stick.x, p.stick.y], "held": object_id(h.held),
			"aimed": object_id(h.aimed), "pull": object_id(_read(h.pull).toy) if h.pull else null})
	var views := []
	for i in eyes.size():
		var p := projections[i]
		var v := {"eye": "left" if i == 0 else "right", "pose": transform(eyes[i]),
			"projection_columns": [xyzw(p.x), xyzw(p.y), xyzw(p.z), xyzw(p.w)]}
		if fovea.size() >= 4 * (i + 1):
			v.fovea = Array(fovea.slice(i * 4, i * 4 + 4))
		views.append(v)
	return {"frame": number, "parent": parent, "us": us, "draw_us": draw_us, "dt": dt, "settings": settings, "dark": dark,
		"events": events, "activity": activity, "frames_since_release": since_release,
		"head": transform(head), "gaze": xyz(gaze), "gaze_tracked_or_held": lost <= Main.GAZE_HOLD,
		"viewer": {"l": pose[0], "n": xyz(pose[1]), "axes": pose[2].map(xyzw), "standing": pose[3],
			"velocity": xyzw(pose[4]), "head_l": head_pose[0], "head_n": xyz(head_pose[1]), "head_axes": head_pose[2].map(xyzw)},
		"controllers": controllers, "objects": objects, "eyes": views, "main_ms": script_ms if timing else null, "refresh_hz": hz if timing else null,
		"timing": timing.data() if timing else null,
		"strip_text": strip if strip_visible else "", "menu_status": status if settings.menu_open else ""}
