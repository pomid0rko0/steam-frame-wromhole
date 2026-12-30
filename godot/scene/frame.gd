extends RefCounted
## One simulation frame. Keep the identities of the toys so a hand, its aim and its pull all
## refer to the same body after a rewind, even across a reset. All mutable values are saved
## separately. Nothing here retains GPU resources or pixels from past frames.
## Only the last frame is kept like this, and the live one under control. The history has all of them as
## plain values (codec.gd) and gives them back with toys and hands of their own, again one body for all
## that refer to it.
##
## Each frame of the game is recorded, and by then the game's own work has put the record of the one before out
## of the near caches. What a record costs the Frame's main thread is how many pieces of memory it is made of,
## not how many instructions make it. So the values of all objects are in one list.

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
# All that the state is in: the toys (bodies), each hand and its ball, the hands' pulls and what these alone still
# refer to. Then each one's place in TYPES and, all in one list, their script fields in declaration order. A field that
# refers to an object has its place in objects, or, after all these, in controls.hands.
var objects: Array = []
var types: Array[int] = []
var fields_of: Array = []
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
var timing: Variant  # original live draw only: a FrameTrace.Sample, updated when its GPU queries return, or its data
var script_ms: float
var hz: float
# Filled at draw time (views.gd). Eye poses include the runtime's late tracking update.
var eyes: Array[Transform3D] = []
var projections: Array[Projection] = []
var centres: Array[Vector2] = []
var fovea := PackedFloat32Array()


# Body, Hand and Pull form a small graph. Save each once by identity, including a hand's
# rolling history. Only these simulation objects are visited, never nodes.
const TYPES := [BallWorld.Ball, BallWorld.Cube, Hands.Hand, Hands.Pull]
const BALL := 0
const CUBE := 1
const HAND := 2
const PULL := 3
static var names := TYPES.map(fields)       # of what their values() have
static var links := TYPES.map(_places_of_links)     # which of these refer to an object
static var _input: int = names[HAND].find(&"input")
static var _ball: int = names[HAND].find(&"ball")
static var _held: int = names[HAND].find(&"held")
static var _aimed: int = names[HAND].find(&"aimed")
static var _pull: int = names[HAND].find(&"pull")
static var _toy: int = names[PULL].find(&"toy")


static func _places_of_links(script: Script) -> Array:
	var refer := script.get_script_property_list().filter(func(p): return p.type == TYPE_OBJECT).map(func(p): return p.name)
	return range(fields(script).size()).filter(func(i): return fields(script)[i] in refer)


static func fields(script: Script) -> Array:
	var list: Array[StringName] = []
	for p in script.get_script_property_list():
		if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
			list.append(p.name)
	return list


## All but what refers to objects, as BallWorld.Ball.values.
func values() -> Array:
	return [number, parent, us, draw_us, dt, head, pose, head_pose, settings, buttons, strip, strip_visible, plate, status,
		rows, notice, notice_left, snap, roll, launch, drop, births, events, activity, recolor, since_release,
		pushes, ahead, lead, clock, updates, colors, gaze, lost, dot, menu_transform, menu_yaw, turning, lift_held, lift_waiting, dark,
		script_ms, hz,
		eyes, projections, centres, fovea]


func _read(obj: RefCounted) -> Dictionary:
	if not obj:
		return {}
	var k := objects.find(obj)
	var at := _start(k)
	var has: Array = names[types[k]]
	var result := {}
	for i in has.size():
		result[has[i]] = fields_of[at + i]
	for i: int in links[types[k]]:
		result[has[i]] = _linked(result[has[i]])
	return result


## Where the values of the k-th object begin.
func _start(k: int) -> int:
	var at := 0
	for i in k:
		at += names[types[i]].size()
	return at


func _linked(place: Variant) -> RefCounted:
	if place == null:
		return null
	return objects[place] if place < objects.size() else controls.hands[place - objects.size()]


func _add(type: int, values: Array) -> void:
	types.append(type)
	fields_of.append_array(values)


## Its place in objects. The other hand may just have evicted a toy this one aims at or pulls.
func _place(obj: RefCounted) -> int:
	var k := objects.find(obj)
	if k < 0:
		k = objects.size()
		objects.append(obj)
	return k


## The scene as Main left it for the draw. The views (views.gd) and mcp.gd fill in the rest.
func record(m: Main, id: int, previous: int, delta: float) -> void:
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
	controls = m.controls
	bodies = m.toys.world.balls + m.toys.world.cubes
	for b in m.toys.world.balls:
		_add(BALL, b.values())
	for c in m.toys.world.cubes:
		_add(CUBE, c.values())
	hands = m.hands.list.duplicate()
	objects = bodies.duplicate()
	for h in hands:
		objects.append(h)
		objects.append(h.ball)
	var inputs := []                    # where the hands' links to them are
	for h in hands:
		var values := h.values()
		values[_ball] = objects.find(h.ball)
		if h.held:
			values[_held] = _place(h.held)
		if h.aimed:
			values[_aimed] = _place(h.aimed)
		if h.pull:
			values[_pull] = _place(h.pull)
		inputs.append(fields_of.size() + _input)
		_add(HAND, values)
		_add(BALL, h.ball.values())
	while types.size() < objects.size():
		var obj: RefCounted = objects[types.size()]
		var values: Array = obj.values()
		if obj is Hands.Pull:
			values[_toy] = _place(obj.toy)
		_add(PULL if obj is Hands.Pull else CUBE if obj is BallWorld.Cube else BALL, values)
	for i in hands.size():
		fields_of[inputs[i]] = objects.size() + controls.hands.find(hands[i].input)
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
		if object_id(b) == id:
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
	for obj: RefCounted in objects:
		var has := _read(obj)
		for name: StringName in has:
			# The scene changes its lists in place, their entries (samples, axes) it replaces.
			var value: Variant = has[name]
			obj.set(name, value.duplicate() if value is Array else value)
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


func object_id(b: BallWorld.Body) -> Variant:
	return _field(b, &"id") if b else null


## What the original live draw took, as far as it is known, null for any other.
static func measured(time: Variant) -> Variant:
	return time.data() if time is FrameTrace.Sample else time


## One recorded field of an object. The others would cost most of a history row's time.
func _field(obj: RefCounted, name: StringName) -> Variant:
	var k := objects.find(obj)
	var i: int = names[types[k]].find(name)
	var value: Variant = fields_of[_start(k) + i]
	return _linked(value) if i in links[types[k]] else value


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
		row.merge({"frames_since_release": since_release, "timing": measured(timing)})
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
		"timing": measured(timing),
		"strip_text": strip if strip_visible else "", "menu_status": status if settings.menu_open else ""}
