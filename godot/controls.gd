class_name Controls
extends RefCounted
## The input to one simulation step. Read the hardware once, then use that same sample
## for the menu, locomotion, the hands and the frame history. Haptic pulses are outputs of the
## step: only its caller at a physical controller sends them to OpenXR.

const BUTTONS := [&"ax_button", &"by_button", &"dpad_up", &"dpad_down", &"dpad_left",
	&"dpad_right", &"primary_click", &"bumper", &"menu_button"]
const NO_PROFILE := "/interaction_profiles/none"     # Godot's name for a controller that has none


class Hand:
	var grip := Transform3D.IDENTITY
	var aim := Transform3D.IDENTITY
	var tracked := false
	var pointed := false
	var squeeze := 0.0
	var trigger := 0.0
	var stick := Vector2.ZERO
	var down: Array = []
	var pulses: Array[Vector2] = []
	# A live pull decides when to yield by the clock. A simulation replay uses
	# that same number of flights even on a faster or slower machine.
	var flights := -1
	# a pose or any input came this frame; else since when none has (the clock of the log's lines)
	var heard := false
	var silent_us := 0
	# s for which a grip of 0 is still not believed (keep_grip)
	var doubt := 0.0

	const LOST := 5.0    # s, longer than SteamVR's button is held: silent for so long, the controller is off
	const WAKE := 0.5    # s, longer than a tap of that button: how late after the pose the grip may come back

	func read(g: XRController3D, a: XRController3D) -> void:
		grip = g.transform
		aim = a.transform
		var tracker := XRServer.get_tracker(g.tracker) as XRControllerTracker
		if tracker == null or tracker.profile == NO_PROFILE:
			return    # Godot no longer reads it: its last pose and grip would stay for ever
		tracked = g.get_has_tracking_data()
		pointed = a.get_has_tracking_data()
		squeeze = g.get_float(&"grip")
		trigger = a.get_float(&"trigger")
		stick = a.get_vector2(&"primary")
		for button in BUTTONS:
			if a.is_button_pressed(button):
				down.append(button)
		heard = tracked or pointed or squeeze != 0.0 or trigger != 0.0 or stick != Vector2.ZERO or not down.is_empty()

	## A grip of 0 may be no news of the grip at all: Godot reports 0 for every action the runtime has
	## made inactive. SteamVR does so to all of them while its dashboard is open, and already before
	## the session's event says so, also with a gap between. So no event is asked, but what else
	## fell silent: a hand that opens changes its own grip alone. If its pose or the other
	## controller went in the same frame (taken), the input was taken away, and the grip stays as last
	## heard (last: the frame before) until the controller is heard again, and WAKE longer if its
	## grip is late. A controller switched off is just as silent: with the input focus here its
	## toy hangs in the air for LOST at most.
	func keep_grip(last: Hand, taken: bool, focused: bool, dt: float) -> void:
		if not heard and (last.heard and (taken or not focused) or last.doubt > 0.0 and not focused):
			doubt = LOST
		elif heard and not last.heard and last.doubt > 0.0:
			doubt = WAKE
		else:
			doubt = maxf(last.doubt - dt, 0.0)
		if squeeze > 0.0:
			doubt = 0.0
		elif doubt > 0.0:
			squeeze = last.squeeze

	func pulse(amplitude: float, seconds: float) -> void:
		pulses.append(Vector2(amplitude, seconds))

	func tick() -> void:
		pulse(0.25, 0.015)

	func send_pulses(device: XRController3D) -> void:
		for p in pulses:
			device.trigger_haptic_pulse(&"haptic", 0.0, p.x, p.y, 0.0)


var left := Hand.new()
var right := Hand.new()
var hands := [left, right]
var gaze: Variant               # pose in the room, or null without tracking
var keys := []
var recentered := false
var menu_active := false
var gravity_view := 0
var fall := false
var smooth_turn := false


## The devices' sample now (Main.controls_from).
static func devices(main: Main) -> Controls:
	var c := Controls.new()
	c.read(main)
	return c


func read(main: Main) -> void:
	if main.in_xr:
		left.read(main.grips[0], main.left_hand)
		right.read(main.grips[1], main.right_hand)
		var last: Array = main.controls.hands
		var dt := minf(main.get_process_delta_time(), 0.1)
		for i in 2:
			var h: Hand = hands[i]
			var before: Hand = last[i]
			var grip := h.squeeze
			var other: bool = last[1 - i].heard and not hands[1 - i].heard
			h.keep_grip(before, before.tracked or before.pointed or other, main.focused, dt)
			_log(h, before, grip, main, "right" if i else "left")
		if main.gaze.get_has_tracking_data():
			gaze = main.gaze.transform
	for key in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SHIFT, KEY_SPACE, KEY_C, KEY_L, KEY_J, KEY_F,
			KEY_E, KEY_Q, KEY_I, KEY_K, KEY_TAB, KEY_R, KEY_G,
			KEY_M, KEY_ENTER, KEY_BACKSPACE, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		if Input.is_key_pressed(key):
			keys.append(key)


## The silences to the log, on the clock of its timing lines (us): what SteamVR's button and dashboard do to
## the input, in what order and for how long, is known from a worn headset alone. grip: as read, before keep_grip.
static func _log(h: Hand, last: Hand, grip: float, main: Main, side: String) -> void:
	h.silent_us = last.silent_us
	var at := "at %.3f s, input focus %s" % [main.started_us / 1e6, "here" if main.focused else "away"]
	var since := (main.started_us - last.silent_us) / 1e6
	if last.heard and not h.heard:
		h.silent_us = main.started_us
		Journal.line("input: %s controller silent %s, its grip was %.2f, its pose %s" % [side, at, last.squeeze,
				"here" if last.tracked else "lost before"])
	elif h.heard and not last.heard:
		Journal.line("input: %s controller heard after %.3f s, %s, grip %.2f, its pose %s" % [side, since, at, grip,
				"here" if h.tracked else "lost"])
	elif last.doubt > 0.0 and h.doubt == 0.0:
		Journal.line("input: %s grip %.2f %s, %.3f s after the controller fell silent" % [side, grip,
				"is back" if grip != 0.0 else "counts as open", since])
	elif h.heard and grip == 0.0 and last.squeeze > Hands.GRIP_ON and h.doubt == 0.0:
		Journal.line("input: %s grip %.2f to 0 in one frame %s, its pose %s" % [side, last.squeeze, at, "here" if h.tracked else "lost"])
