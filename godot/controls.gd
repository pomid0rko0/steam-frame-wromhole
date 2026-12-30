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
	# s since the grip fell at once from full to 0, while that is not believed (Hearing)
	var late := 0.0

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

	## All but the pulses, as BallWorld.Ball.values.
	func values() -> Array:
		return [grip, aim, tracked, pointed, squeeze, trigger, stick, down, late]

	func heard() -> bool:
		return tracked or pointed or squeeze != 0.0 or trigger != 0.0 or stick != Vector2.ZERO or not down.is_empty()

	func pulse(amplitude: float, seconds: float) -> void:
		pulses.append(Vector2(amplitude, seconds))

	func tick() -> void:
		pulse(0.25, 0.015)

	func send_pulses(device: XRController3D) -> void:
		for p in pulses:
			device.trigger_haptic_pulse(&"haptic", 0.0, p.x, p.y, 0.0)


## What a live controller said last, and whether its hand has opened when it says 0.
## A grip of 0 may be no news of the grip at all: Godot reports 0 for every action the runtime has made
## inactive. SteamVR's button does that to the grip on the Frame: from full to 0 in one frame, the pose
## and the focus still there, and back after 0.11 to 0.17 s (5 taps of 5 on 2026-12-27). Of 19 hands that
## opened in that session, at 144 Hz, none leapt there from full. OpenXR lets a runtime take the pose too, and all of the
## input while the focus is away. So a 0 is news with the focus here, unless the grip leapt there or something
## went with it that an opening hand does not change (taken). Until there is news the hand stays as it was.
class Hearing:
	const TAP := 0.3     # s a leap is not believed: nearly twice the longest tap measured
	const FAST := 2.5    # m/s: nobody presses the button in such a throw. The taps were at up to 1.4, the throws from 4 on
	# Chosen, not measured. The log's "input:" lines are there to measure them.
	const LOST := 5.0    # s without the grip, the focus here: nobody holds SteamVR's button so long, the controller is off
	const WAKE := 0.5    # s of them with the controller heard: its grip, late after the pose, is back by then

	var heard := false
	var grip := 0.0      # as the controller said it, and as the hand uses it (kept)
	var kept := 0.0
	var blind := INF     # s since it had a pose
	var analog := false  # its grip has values between 0 and 1: a hand that opens passes them
	var doubt := 0.0     # how many s without the grip its 0 is not believed for
	var spent := 0.0     # s of them, the focus here: from when the grip was last heard, however often the pose
	var awake := 0.0     # or the focus have come and gone; and those the controller was heard for without a break
	var pose_us := 0     # for the log: when the pose went or came, and when the grip fell from held to 0 (0: it did not)
	var grip_us := 0

	## The controller's sample h, that of hand i, the last one dt s ago. Keeps h.squeeze if its 0 is no news.
	## alone: the other controller did not fall silent in this frame.
	func listen(h: Hand, i: int, alone: bool, main: Main, dt: float) -> void:
		var here := h.tracked or h.pointed
		var said := h.squeeze
		var taken := not alone or (not here and blind < 1.5 * dt)
		var leapt := analog and grip > Hands.GRIP_ON and main.hands.speed(i) < FAST
		if said > 0.0:
			doubt = 0.0
			spent = 0.0
			awake = 0.0
		else:
			if not main.focused or (taken and grip > 0.0):
				doubt = LOST
			elif leapt:
				doubt = TAP
			spent += dt if main.focused else 0.0
			awake = awake + dt if main.focused and h.heard() else 0.0
			if spent <= doubt and awake <= WAKE:
				h.squeeze = kept
			h.late = spent if doubt == TAP and kept > 0.0 else 0.0
		_log(h, i, here, said, main)
		heard = h.heard()
		grip = said
		kept = h.squeeze
		blind = 0.0 if here else blind + dt
		analog = analog or (said > 0.0 and said < 1.0)

	## Every loss and return of the pose and of a held grip, on the clock of the log's timing lines (us), with how
	## long it lasted: what SteamVR's button and dashboard do to them, in what order and for how
	## long, is known from a worn headset alone.
	func _log(h: Hand, i: int, here: bool, said: float, main: Main) -> void:
		var news := []
		if here != (blind == 0.0):
			news.append("pose %s after %.3f s" % ["back" if here else "lost", (main.started_us - pose_us) / 1e6])
			pose_us = main.started_us
		if grip > Hands.GRIP_OFF and said == 0.0:
			news.append("grip %.2f to 0" % grip)
			grip_us = main.started_us
		elif grip_us > 0 and (said > 0.0 or (kept > 0.0 and h.squeeze == 0.0)):
			news.append("grip %s after %.3f s" % ["%.2f back" % said if said > 0.0 else "0 believed", (main.started_us - grip_us) / 1e6])
			if said > 0.0:
				grip_us = 0
		if news:
			Journal.line("input: %s at %.3f s: %s; pose %s, hand %s%s, focus %s" % ["right" if i else "left", main.started_us / 1e6,
					", ".join(news), "here" if here else "lost", "closed" if h.squeeze > Hands.GRIP_OFF else "open",
					" (kept)" if h.squeeze != said else "", "here" if main.focused else "away"])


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


## All but the hands, as BallWorld.Ball.values.
func values() -> Array:
	return [gaze, keys, recentered, menu_active, gravity_view, fall, smooth_turn]


## The devices' sample now (Main.controls_from).
static func devices(main: Main) -> Controls:
	var c := Controls.new()
	c.read(main)
	return c


func read(main: Main) -> void:
	if main.in_xr:
		left.read(main.grips[0], main.left_hand)
		right.read(main.grips[1], main.right_hand)
		var fell := [main.hearing[0].heard and not left.heard(), main.hearing[1].heard and not right.heard()]
		var dt := minf(main.get_process_delta_time(), 0.1)
		for i in 2:
			main.hearing[i].listen(hands[i], i, not fell[1 - i], main, dt)
		if main.gaze.get_has_tracking_data():
			gaze = main.gaze.transform
	for key in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SHIFT, KEY_SPACE, KEY_C, KEY_L, KEY_J, KEY_F,
			KEY_E, KEY_Q, KEY_I, KEY_K, KEY_TAB, KEY_R, KEY_G,
			KEY_M, KEY_ENTER, KEY_BACKSPACE, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		if Input.is_key_pressed(key):
			keys.append(key)
