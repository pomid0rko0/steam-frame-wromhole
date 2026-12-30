extends RefCounted
## The public scene operations. No paths on disk, evaluation or calls into arbitrary nodes.
## A client reads this instead of the code. Codex 0.177 hands its model the descriptions without
## minimum, maximum, maxItems and default, so each text names its own limits and default.
## peer.gd fills in the defaults from here.

const HISTORY := 8192    # frames kept in memory
const WINDOW := 300      # frames history looks at by default
const STEPS := 2048      # frames in one step. The throat goes from its shortest to its longest in 1300 of the default ones
const LIFT_MAX := 100.0  # m up or down. The menu has no limit, the schema of a call needs one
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
	return {"position": _vector(3, -20.0, 20.0, place + " in the room, metres [right, up, back] from the middle of its floor. Omit to stay."),
		"angles": _vector(3, -360.0, 360.0, "Orientation in the room, degrees [yaw right, pitch up, roll clockwise], turned in that order, not a change. Omit to keep.")}


static func _hand(left: bool) -> Dictionary:
	var buttons := ["ax_button", "by_button", "bumper", "dpad_down" if left else "primary_click"]
	var action := _pose("Grip")
	action.position.description += " Turns tracking on."
	action.merge({
		"grip": _num(0.0, 1.0, "Squeeze: above %s takes a toy, below %s lets go. Omit to keep." % [Hands.GRIP_ON, Hands.GRIP_OFF]),
		"trigger": _num(0.0, 1.0, ("Above 0.5 runs while walking. In flight goes down, up to %s m/s, below %s nothing." if left else "Takes off and goes up, up to %s m/s, below %s nothing.") % [Main.FLY_SPEED, Main.STICK_DEAD_ZONE]),
		"stick": _vector(2, -1.0, 1.0, "[right, forward]. Moves, forward is where the head looks: up to %s m/s, running %s, in flight %s. Below %s nothing." % [Main.WALK_SPEED, Main.RUN_SPEED, Main.FLY_SPEED, Main.STICK_DEAD_ZONE] if left
				else "[right, up]. Turns at up to %d degrees/s and in flight pitches up at up to %d. If settings.smooth_turn is false, by %d degrees per push past 0.7, centre it between pushes. Below %s nothing." % [
				roundi(rad_to_deg(Main.SMOOTH_TURN_SPEED)), roundi(rad_to_deg(Main.TILT_SPEED)), roundi(rad_to_deg(Main.SNAP_ANGLE)), Main.STICK_DEAD_ZONE]),
		"buttons": {"type": "array", "items": {"type": "string", "enum": buttons}, "minItems": 0, "maxItems": buttons.size(),
			"description": ("One press, held through the step. To press again, put a step without it between. ax_button or dpad_down makes a cube at this hand, by_button switches to the next gravity view, bumper rolls left in flight."
					if left else "One press, held through the step. To press again, put a step without it between. by_button makes a ball at this hand, ax_button returns the viewer to the start and resets the toys, primary_click switches fall, bumper rolls right in flight.")}})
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
	add.call("state", "Read the current or a recorded frame: build, settings, head, controllers, objects, both eyes. In the room positions are metres [right, up, back] from the middle of its floor, rotations xyzw quaternions. In the wormhole l is the signed distance in metres from the throat's middle, + towards world A, - towards B, n the unit vector from the throat's centre (z is up), U the velocity in m/s [towards larger l, then x, y, z across]. settings.length_m and lift_m are the throat's length and its centre's height above the floor. dark is how black the view is, from 0 to 1: for a moment, while the floor closes the throat and takes a viewer in its middle to the mouth. color is sRGB. Times in us are of one clock, dt is in seconds. The game keeps the last %d frames, %d s at 144 Hz (refresh_hz is the real rate): oldest and latest are their numbers. The field headset is \"free\", or says why take_control would be refused." % [HISTORY, roundi(HISTORY / 144.0)], {
		"frame": _frame("Recorded frame, from oldest to latest. Omit for the current one, under control the one on show.")})
	add.call("history", "Find motion among the last %d frames (%d s at 144 Hz) by time, head position and direction, both hands, the throat's length and height, toys created or removed (events) and optionally one object. held (object id or null), buttons and grips are [left, right], throat is [length_m, lift_m]. Fields are as in state, rounded to 3 decimals. parent is the frame this one continued from. If next is not null, the rows stop before that frame: call again with first = next, the same last and samples less the rows you have. Fewer samples than frames skip the frames between, with their events." % [HISTORY, roundi(HISTORY / 144.0)], {
		"first": _frame("First frame of the range. Default: %d before last, or the oldest." % (WINDOW - 1)),
		"last": _frame("Last frame of the range. Default: the latest."),
		"samples": _int(1, 120, "Rows, spread evenly from first to last with both ends. The whole range if it has fewer frames.", 20),
		"object": _text(OBJECT + ". Adds its l, n and U to each row, null in frames without it. An error if no row has it."),
		"timing": _bool("Add dt, frames_since_release (since control last ended, -1 if it never has) and timing: the measured times of a live frame, units in the names. to_next is the refreshes until the next frame by OpenXR's prediction: 1 is normal, 3 means two went without a new frame. null is unavailable or still pending. A reply then holds about 50 rows.", false)})
	add.call("tree", "Inspect live scene nodes under Main, their transforms and scripts, and the properties of the node at path. A large tree is read over several draws.", {
		"path": _text("Node path relative to Main, as in path of a result.", "."),
		"depth": _int(0, 8, "Levels of children to list.", 2)})
	add.call("logs", "Recent game messages and errors, oldest first. us is on the clock of state. older says that earlier matching lines were left out, by limit or by size.", {
		"frame": _frame("Look around the time of this recorded frame. Omit for the newest lines."),
		"radius_ms": _int(0, 60000, "How far from frame to look either way, in milliseconds. Only with frame.", 1000),
		"limit": _int(1, 200, "At most this many of the matching lines, the latest.", 40)})
	add.call("eyes", "Capture the next rendered stereo pair (left PNG then right PNG) with its state, before the lens correction. Delays nobody's frames. Fails while the headset shows no picture, unless under control. A full-size pair takes one to two seconds. To compare two captures of one recorded frame, compare pixels_sha256 in images.left, then in images.right, at equal size. Replayed images are rendered afresh.", {
		"width": _int(0, 4096, "Pixels across each picture, scaled down. 0, or more than the eye has, for the rendered size.", 640)})
	add.call("take_control", "ONLY with explicit permission and an unworn headset. Stops the picture in the headset and pauses the live scene for this connection. Refused while the headset is worn, moving or its sensor is silent. The saved scene returns on release, disconnect or two minutes without a command, and as soon as someone picks the headset up.", {}, true)
	# The other commands only touch a scene that comes back. This one stops the headset's
	# picture. Say so, or Codex runs it without putting it to the owner at all.
	tools.take_control.annotations.destructiveHint = true
	add.call("replay", "Under control, restore first and pause, or play through last, one recorded state per draw. Includes hands, motion and objects. The recording stays intact. Returns the state on show.", {
		"first": _frame("Frame to restore, from oldest to latest in state."),
		"last": _frame("Play on to this frame. In between each frame must continue from the one before (parent in history). Default: first alone."),
		"changes": _changes("Applied on top of every replayed frame, and kept by later steps until replay or release. The rest stays as recorded.")}, true, ["first"])
	add.call("save_episode", "Under control, persist an inclusive continuous range on this device. Returns its ID, source build and toy events. A whole history takes a few seconds, or up to a minute if someone puts the headset on meanwhile: the save goes on and delays nobody's frames. Other builds with the same scene can play it on this device. No images.", {
		"first": _frame("First frame to save, before the event."), "last": _frame("Last frame to save.")}, true, ["first", "last"])
	add.call("play_episode", "Under control, replay a saved episode. Returns the state on show, difference (the first field that came out otherwise, {} if none), timeline (toy events) and recorded (the original timing). Use eyes for new images.", {
		"episode": _text("ID from save_episode."),
		"mode": {"type": "string", "enum": ["state", "simulate"], "description": "state restores each recorded state. simulate restores only the first and runs the recorded inputs."},
		"until": _frame("Stop after this frame, by its number in the recording. Default: its last.")}, true, ["episode", "mode"])
	add.call("step", "Under control, advance then pause. Head and hands move evenly to the given poses over the step, everything else holds from its first frame. Omitted poses and grip persist. Sticks, triggers, buttons and the throat's rows return to neutral unless specified. Returns the state on show. Stepped frames join the history with new numbers. While settings.menu_open is true, the left stick and the buttons that make toys, return to the start or switch the gravity view do nothing, as in play.", {
		"frames": _int(1, STEPS, "Frames to advance, each drawn.", 1),
		"seconds_per_frame": _num(0.001, 0.1, "Simulated seconds in each frame. The default is one step of the physics. Above %.2f the toys fall behind: they never move for longer than that in a frame." % (1.5 * BallWorld.DT * BallWorld.MAX_SUBSTEPS), BallWorld.DT),
		"head": _object(_pose("Head"), "Headset"),
		"left": _hand(true), "right": _hand(false),
		"throat": _object({
			"length_m": _num(0.0, WormholeSpace.LENGTH_MAX, "Length of its cylinder, metres. The longer, the faster: length + %s grows or shrinks %.2f times a second, %.1f s from end to end." % [
				Menu.LENGTH_PAD, exp(Menu.LENGTH_RATE), log(1.0 + WormholeSpace.LENGTH_MAX / Menu.LENGTH_PAD) / Menu.LENGTH_RATE]),
			"lift_m": _num(-LIFT_MAX, LIFT_MAX, "Height of its centre above the floor, metres, to the nearest %s. 1 m a second." % (1.0 / Menu.LiftRow.DIVISIONS))},
			"The throat, as the wearer changes it: its rows of the menu are held towards these values, each until it is there, and the toys and the viewer go with the throat. That takes time, so give the step enough frames * seconds_per_frame. A shorter one leaves the throat on its way, and the next step with the same value goes on. settings says where it is, and while dark is above 0 the new height still waits for the view to go black. The menu need not be open."),
		"changes": _changes("Applied before the first frame. Later steps keep what they do not change, until replay or release.")}, true)
	add.call("release", "End control. Restore the scene from before take_control and give the picture and tracking back to the wearer. Answers once the picture is there, up to 0.2 s.", {}, true)
	return tools
