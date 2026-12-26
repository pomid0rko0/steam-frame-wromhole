extends RefCounted
## The public scene operations. No paths on disk, evaluation or calls into arbitrary nodes.
## A client reads this instead of the code. Codex 0.177 hands its model the descriptions without
## minimum, maximum, maxItems and default, so each text names its own limits and default.
## peer.gd fills in the defaults from here.

const Peer := preload("res://scene/peer.gd")
const HISTORY := 8192    # frames kept in memory
const WINDOW := 300      # frames history looks at by default
const OBJECT := "Object id as in state.objects, a string"


static func _object(fields: Dictionary, desc := "", required := []) -> Dictionary:
	var schema := {"type": "object", "properties": fields, "required": required, "additionalProperties": false}
	if desc != "":
		schema.description = desc
	return schema


static func _with_default(schema: Dictionary, value: Variant) -> Dictionary:
	if value != null:
		schema.default = value
		schema.description += " Default %s." % JSON.stringify(value)
	return schema


static func _int(lo: int, hi: int, desc: String, value: Variant = null) -> Dictionary:
	return _with_default({"type": "integer", "minimum": lo, "maximum": hi, "description": "%s From %d to %d." % [desc, lo, hi]}, value)


static func _num(lo: float, hi: float, desc: String, value: Variant = null) -> Dictionary:
	return _with_default({"type": "number", "minimum": lo, "maximum": hi, "description": "%s From %s to %s." % [desc, lo, hi]}, value)


static func _text(desc: String, value: Variant = null) -> Dictionary:
	return _with_default({"type": "string", "description": desc}, value)


static func _bool(desc: String, value: Variant = null) -> Dictionary:
	return _with_default({"type": "boolean", "description": desc}, value)


static func _frame(desc: String) -> Dictionary:
	return {"type": "integer", "minimum": 1, "maximum": 2147483647, "description": desc}


static func _vector(n: int, lo: float, hi: float, desc: String) -> Dictionary:
	return {"type": "array", "items": {"type": "number", "minimum": lo, "maximum": hi}, "minItems": n, "maxItems": n,
		"description": "%s Each from %s to %s." % [desc, lo, hi]}


## The value is the place in names.
static func _choice(names: Array, desc: String) -> Dictionary:
	var values := PackedStringArray()
	for i in names.size():
		values.append("%d %s" % [i, names[i]])
	return {"type": "integer", "minimum": 0, "maximum": names.size() - 1, "description": "%s: %s." % [desc, ", ".join(values)]}


static func _pose(place: String) -> Dictionary:
	return {"position": _vector(3, -20.0, 20.0, place + " in the room, metres [right, up, back]. Omit to stay."),
		"angles": _vector(3, -360.0, 360.0, "Orientation in the room, degrees [yaw right, pitch up, roll clockwise], not a change. Omit to keep.")}


static func _hand(left: bool) -> Dictionary:
	var buttons := ["ax_button", "by_button", "bumper", "dpad_down" if left else "primary_click"]
	var action := _pose("Grip")
	action.position.description += " A position also turns tracking on."
	action.merge({
		"grip": _num(0.0, 1.0, "Squeeze: above %s takes a toy, below %s lets go. Omit to keep." % [Hands.GRIP_ON, Hands.GRIP_OFF]),
		"trigger": _num(0.0, 1.0, "Above 0.5 runs while walking, in flight goes down. Omitted: 0." if left else "Takes off and goes up. Omitted: 0."),
		"stick": _vector(2, -1.0, 1.0, "[right, forward]. Moves. Omitted: [0, 0]." if left
				else "[right, up]. Turns, and pitches in flight. Omitted: [0, 0]."),
		"buttons": {"type": "array", "items": {"type": "string", "enum": buttons}, "minItems": 0, "maxItems": buttons.size(),
			"description": ("Held for the whole step, released in the next unless repeated. ax_button or dpad_down makes a cube at this hand, by_button switches the gravity view, bumper rolls left in flight."
					if left else "Held for the whole step, released in the next unless repeated. by_button makes a ball at this hand, ax_button returns the viewer to the start and resets the toys, primary_click switches fall, bumper rolls right in flight.")}})
	return _object(action, "Left hand" if left else "Right hand")


static func _changes(desc: String) -> Dictionary:
	return _object({
		"foveation": _choice(Menu.FOV_LOG, "Coarser floor, sky and far repeats away from the gaze"),
		"gravity_view": _choice(Renderer.GRAVITY_VIEWS, "Where gravity is drawn"),
		"tail": _bool("Draw the repeated images of an object in the throat beyond its first %d. false hides them." % Renderer.ZONE_IMAGES),
		"tail_strips": _bool("Search those far repeats in a narrow strip each, as in play. false searches one wide band: the same picture at another GPU cost."),
		"fall": _bool("Gravity acts on a flying viewer. false hovers."),
		"color": _object({"object": _text(OBJECT + "."),
			"rgb": _vector(3, 0.0, 1.0, "[red, green, blue] in sRGB, the scale of color in state.")},
			"Repaint one object, e.g. to see which pixels it changes in each eye", ["object", "rgb"])}, desc)


static func list() -> Dictionary:
	var tools := {}
	var add := func(name: String, description: String, fields: Dictionary, write := false, required := []) -> void:
		tools[name] = {"name": name, "description": description, "inputSchema": _object(fields, "", required),
			"annotations": {"readOnlyHint": not write, "destructiveHint": false, "openWorldHint": false}}
	add.call("state", "Read the current or a recorded frame. Build, settings, head, inputs, objects and both eyes. Room transforms use metres and xyzw quaternions. In the wormhole l is signed axial distance, n a unit vector, U tangent velocity. color is sRGB. The game keeps the last %d frames, %d s at 144 Hz: oldest and latest are their numbers. headset is free now, or says why control would be refused." % [HISTORY, roundi(HISTORY / 144.0)], {
		"frame": _frame("Recorded frame, from oldest to latest. Omit for the current one.")})
	add.call("history", "Find motion among the last %d frames (%d s at 144 Hz) by time, head position and direction, buttons, held toys, toy events and optionally one object. Numbers are rounded to 3 decimals, state has them exactly. parent is the preceding simulation step. A reply holds about %d KB. If next is not null, the rows stop before that frame: call again with first set to it. Fewer samples than frames can miss a short event." % [HISTORY, roundi(HISTORY / 144.0), Peer.WHOLE / 1000], {
		"first": _frame("First frame of the range. Default: %d before last, or the oldest." % (WINDOW - 1)),
		"last": _frame("Last frame of the range. Default: the latest."),
		"samples": _int(1, 120, "Rows, spread evenly from first to last with both ends. The whole range if it has fewer frames.", 20),
		"object": _text(OBJECT + ". Adds its l, n and U to each row, null while it does not exist."),
		"timing": _bool("Add dt, timing and frames_since_release, as in state: the measured times of a live frame. A reply then holds about 50 rows. A null time is unavailable or still pending.", false)})
	add.call("tree", "Inspect live scene nodes under Main, their transforms and scripts, and the properties of the node at path. A large tree is read over several draws.", {
		"path": _text("Node path relative to Main, as in path of a result.", "."),
		"depth": _int(0, 8, "Levels of children to list.", 2)})
	add.call("logs", "Recent game messages and errors, oldest first. Times are monotonic microseconds as in state. older says that earlier matching lines were left out. A reply holds about %d KB." % (Peer.WHOLE / 1000), {
		"frame": _frame("Look around the time of this recorded frame. Omit for the newest lines."),
		"radius_ms": _int(0, 60000, "How far from frame to look either way, in milliseconds. Only with frame.", 1000),
		"limit": _int(1, 200, "At most this many of the matching lines, the newest.", 40)})
	add.call("eyes", "Capture the next rendered stereo pair (left PNG then right PNG) with its state. Compare size and rgb8_sha256 in images.left and images.right on the same recorded frame. A readback can stall rendering. Replayed images are rendered afresh.", {
		"width": _int(0, 4096, "Pixels across each picture. 0, or more than the eye has, for the rendered size.", 640)})
	add.call("take_control", "ONLY with explicit permission and an unworn headset. Stops the picture in the headset and pauses the live scene for this connection. Refused while the headset is worn, moving or its sensor is silent. The saved scene returns on release, disconnect or inactivity, and as soon as someone picks the headset up.", {}, true)
	# The other commands only touch a scene that comes back. This one stops the headset's
	# picture. Say so, or Codex runs it without putting it to the owner at all.
	tools.take_control.annotations.destructiveHint = true
	add.call("replay", "Under control, restore first and pause, or play through last, one recorded state per draw. Includes hands, motion and objects. The recording stays intact.", {
		"first": _frame("Frame to restore, from oldest to latest in state."),
		"last": _frame("Play on to this frame of the same branch. Default: first alone."),
		"changes": _changes("Applied on top of every replayed frame. The rest stays as recorded.")}, true, ["first"])
	add.call("save_episode", "Under control, persist an inclusive continuous range on this device. Returns a content ID, source build and toy events. The first state seeds simulation. No images or paths.", {
		"first": _frame("First frame to save, before the event."), "last": _frame("Last frame to save.")}, true, ["first", "last"])
	add.call("play_episode", "Under control, replay a saved episode. Returns the first difference, events and original timing. Use eyes for new images.", {
		"episode": _text("ID from save_episode."),
		"mode": {"type": "string", "enum": ["state", "simulate"], "description": "state restores each recorded state. simulate restores only the first and runs the recorded inputs."},
		"until": _frame("Stop after this frame, by its number in the recording. Default: its last.")}, true, ["episode", "mode"])
	add.call("step", "Under control, advance then pause. The head and grips move evenly to the given poses over the step. Omitted poses and grip persist. Sticks, triggers and buttons return to neutral unless specified. While settings.menu_open is true, the left stick and the buttons for toys, start and gravity view do nothing, as in play.", {
		"frames": _int(1, 360, "Frames to advance, each drawn.", 1),
		"seconds_per_frame": _num(0.001, 0.1, "Simulated seconds in each frame. The default is one fixed physics step.", BallWorld.DT),
		"head": _object(_pose("Head"), "Headset"),
		"left": _hand(true), "right": _hand(false),
		"changes": _changes("Applied before the first frame. Later steps keep it until replay or release.")}, true)
	add.call("release", "End control. Restore the scene from before take_control and give tracking back to the wearer.", {}, true)
	return tools
