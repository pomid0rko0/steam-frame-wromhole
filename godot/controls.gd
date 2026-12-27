class_name Controls
extends RefCounted
## The input to one simulation step. Read the hardware once, then use that same sample
## for the menu, locomotion, the hands and the frame history. Haptic pulses are outputs of the
## step: only its caller at a physical controller sends them to OpenXR.

const BUTTONS := [&"ax_button", &"by_button", &"dpad_up", &"dpad_down", &"dpad_left",
	&"dpad_right", &"primary_click", &"bumper", &"menu_button"]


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

	func read(g: XRController3D, a: XRController3D) -> void:
		grip = g.transform
		aim = a.transform
		tracked = g.get_has_tracking_data()
		pointed = a.get_has_tracking_data()
		squeeze = g.get_float(&"grip")
		trigger = a.get_float(&"trigger")
		stick = a.get_vector2(&"primary")
		for button in BUTTONS:
			if a.is_button_pressed(button):
				down.append(button)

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
		if main.gaze.get_has_tracking_data():
			gaze = main.gaze.transform
	for key in [KEY_W, KEY_A, KEY_S, KEY_D, KEY_SHIFT, KEY_SPACE, KEY_C, KEY_L, KEY_J, KEY_F,
			KEY_E, KEY_Q, KEY_I, KEY_K, KEY_TAB, KEY_R, KEY_G,
			KEY_M, KEY_ENTER, KEY_BACKSPACE, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]:
		if Input.is_key_pressed(key):
			keys.append(key)
