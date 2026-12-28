extends RefCounted
## The public scene operations. No paths on disk, evaluation or calls into arbitrary nodes.

const FRAME := {"type": "integer", "minimum": 1, "maximum": 2147483647}
const ID := {"type": "string", "description": "Object id from state, as a string"}
const BOOL := {"type": "boolean"}


static func _object(fields: Dictionary, required := []) -> Dictionary:
	return {"type": "object", "properties": fields, "required": required, "additionalProperties": false}


static func _int(lo: int, hi: int, desc := "") -> Dictionary:
	return {"type": "integer", "minimum": lo, "maximum": hi, "description": desc}


static func _num(lo: float, hi: float) -> Dictionary:
	return {"type": "number", "minimum": lo, "maximum": hi}


static func _vector(n: int, lo: float, hi: float, desc: String) -> Dictionary:
	return {"type": "array", "items": _num(lo, hi), "minItems": n, "maxItems": n, "description": desc}


static func _hand(left: bool) -> Dictionary:
	var buttons := ["ax_button", "by_button", "bumper", "dpad_down" if left else "primary_click"]
	return _object({
		"position": _vector(3, -20.0, 20.0, "Grip in room metres, x right, y up, -z forward. Enables tracking."),
		"angles": _vector(3, -360, 360, "Absolute [yaw right, pitch up, roll clockwise] in degrees"),
		"grip": _num(0, 1), "trigger": _num(0, 1), "stick": _vector(2, -1, 1, "[right, forward]"),
		"buttons": {"type": "array", "items": {"type": "string", "enum": buttons}, "minItems": 0, "maxItems": buttons.size()}})


static func list() -> Dictionary:
	var tools := {}
	var add := func(name: String, description: String, fields: Dictionary, write := false, required := []) -> void:
		tools[name] = {"name": name, "description": description, "inputSchema": _object(fields, required),
			"annotations": {"readOnlyHint": not write, "destructiveHint": false, "openWorldHint": false}}
	add.call("state", "Read the current or a recorded frame. Build, settings, head, inputs, objects and both eyes. Room transforms use metres and xyzw quaternions. In the wormhole l is signed axial distance, n a unit vector, U tangent velocity. headset is free now, or says why control would be refused.", {"frame": FRAME})
	add.call("history", "Find motion in recent frames by time, head direction, buttons, held toys and optionally one object's position. Each parent identifies the preceding simulation step. Live timing includes OpenXR predictions and matched viewport queries. A null result is unavailable or still pending.", {
		"first": FRAME, "last": FRAME, "samples": _int(1, 120), "object": ID})
	add.call("tree", "Inspect live scene nodes under Main, their transforms, scripts and properties. Pass a path from the previous result to expand it.", {
		"path": {"type": "string"}, "depth": _int(0, 8)})
	add.call("logs", "Recent game messages and errors. Times are monotonic microseconds as in state. Optionally select a frame and a radius in milliseconds.", {
		"frame": FRAME, "radius_ms": _int(0, 60000), "limit": _int(1, 200)})
	add.call("eyes", "Capture the next rendered stereo pair (left PNG then right PNG) with its state. Width per eye defaults to 640, zero for native. Compare size and rgb8_sha256 in images.left and images.right on the same recorded frame. A readback can stall rendering. Replayed images are rendered afresh.", {
		"width": _int(0, 4096)})
	add.call("take_control", "ONLY with explicit permission and an unworn headset. Stops the picture in the headset and pauses the live scene for this connection. Refused while the headset is worn, moving or its sensor is silent. The saved scene returns on release, disconnect or inactivity, and as soon as someone picks the headset up.", {}, true)
	# The other commands only touch a scene that comes back. This one stops the headset's
	# picture. Say so, or Codex runs it without putting it to the owner at all.
	tools.take_control.annotations.destructiveHint = true
	var changes := _object({
		"foveation": _int(0, Menu.FOVEATIONS.size() - 1), "gravity_view": _int(0, Renderer.GRAVITY_VIEWS.size() - 1),
		"tail": BOOL, "tail_strips": BOOL, "fall": BOOL,
		"color": _object({"object": ID, "rgb": _vector(3, 0, 1, "Linear RGB for visibility comparisons")}, ["object", "rgb"])})
	add.call("replay", "Under control, restore first and pause, or play through last, one recorded state per draw. Includes hands, motion and objects. Optional changes apply to each frame. The recording stays intact.", {
		"first": FRAME, "last": FRAME, "changes": changes}, true, ["first"])
	add.call("save_episode", "Under control, persist an inclusive continuous range on this device. Returns a content ID, source build and toy events. The first state seeds simulation. No images or paths.", {
		"first": FRAME, "last": FRAME}, true, ["first", "last"])
	add.call("play_episode", "Under control, replay a saved episode through the requested frame (default last). state restores each recorded state. simulate restores only the first and runs recorded inputs. Returns the first difference, events and original timing. Use eyes for new images.", {
		"episode": {"type": "string", "description": "ID from save_episode"},
		"mode": {"type": "string", "enum": ["state", "simulate"]}, "until": FRAME}, true, ["episode", "mode"])
	add.call("step", "Under control, advance then pause. Each frame defaults to one fixed physics step (%.8f s). Interpolates head and grip poses. Omitted poses and grip persist. Sticks, triggers and buttons return to neutral unless specified. Right by_button creates a ball, left ax_button a cube, right ax_button resets. Grip 1 holds, 0 releases." % BallWorld.DT, {
		"frames": _int(1, 360), "seconds_per_frame": _num(0.001, 0.1),
		"head": _object({"position": _vector(3, -20, 20, "Absolute room metres [right, up, back]"),
			"angles": _vector(3, -360, 360, "Absolute [yaw right, pitch up, roll clockwise] in degrees")}),
		"left": _hand(true), "right": _hand(false), "changes": changes}, true)
	add.call("release", "End control. Restore the scene from before take_control and give tracking back to the wearer.", {}, true)
	return tools
