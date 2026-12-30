extends RefCounted
## Temporary control of the same Main. A step supplies the same Controls value as the devices.
## Pause the physical headset, its frame timing and the menu until the client releases. A step works only the menu's rows of
## the throat, and keeps nothing of them for the next start.
## The saved live frame is independent of the history ring and survives arbitrarily long runs.

const Frame := preload("res://scene/frame.gd")
const Views := preload("res://scene/views.gd")
const WARM_MS := 200     # the longest wait for the clock (README.md). A round of Views.listen under way ends first
var m: Main
var original: Frame
var views: Views
var clock: int           # the GPU's before control, MHz (0: the kernel does not show it)
var ended := 0           # Time.get_ticks_msec() when its client let go, 0: it has not (end)


func _init(main: Main, live: Frame, stereo: Views) -> void:
	m = main
	m.live = false
	original = live
	clock = m.rate.gpu_mhz()
	m.menu.set_process(false)
	m.menu.controlled = true
	m.rate.pause()
	views = stereo
	views.take(live, m.started_us)


## The kernel lowers the GPU's clock while the picture stands still, within a second to a quarter on
## Frame. It looks at the load again only every 50 ms, so the headset's first frames would take up
## to four times as long, and SteamVR answers a few of those in a row with half the frame rate for
## the next 23 (#195). Draw the saved scene for nobody until the clock is back, then release.
func end() -> void:
	ended = Time.get_ticks_msec()
	show(original, {})


func warm() -> bool:
	return m.rate.gpu_mhz() >= clock or Time.get_ticks_msec() - ended >= WARM_MS


func clocks() -> String:
	return "GPU clock %d MHz, %d before control" % [m.rate.gpu_mhz(), clock] if clock else "no GPU clock"


func release() -> void:
	views.release()
	original.restore(m)
	m.live = true
	m.pace()
	m.recentered = true   # the wearer might have moved: never turn that jump into a throw
	m.menu.controlled = false
	m.rate.resume()
	m.menu.set_process(true)


## A frame that listens to the headset also moves the camera to its pose and may report
## a recentre. Neither belongs to the scene under control.
func hold() -> void:
	m.camera.transform = views._head
	m.recentered = false


func _draw() -> void:
	m.draw_toys()
	var hp := m._head_pose
	m.renderer.set_head(hp[0], hp[1], hp[2], m.camera.position)


func show(frame: Frame, changes: Dictionary) -> void:
	views.select(frame)
	frame.restore(m, changes)
	_draw()


# Only the first frame restores the simulation. Apply the runtime inputs and
# menu actions between steps, leaving the buttons in Main.advance to affect
# the *simulated* state. Never send haptics, save settings or start a benchmark.
func simulate(frame: Frame, previous: Frame) -> void:
	m._move_throat(previous.dt)       # before the toys' step, as in Main._drawn
	if frame.ahead >= 0.0:
		m.step_ahead(frame.ahead)
	views.select(frame)
	m.camera.transform = frame.head
	var input := frame.controls
	m.menu_active = input.menu_active
	m.recentered = input.recentered
	if input.fall != previous.settings.fall:
		m.viewer.gravity = input.fall
	if input.smooth_turn != previous.settings.smooth_turn:
		m.smooth_turn = input.smooth_turn
	if input.gravity_view != previous.settings.gravity_view:
		m.set_gravity_view(input.gravity_view)
	if frame.settings.length_m != m.space.Lc * 2.0:
		m.set_length(frame.settings.length_m)
	# The height chosen, not the one the throat has got to: on its way there it may stop at others, and the view go black.
	if frame.chosen_lift() != m.chosen_lift():
		m.lift_to(frame.chosen_lift())
	if frame.recolor:
		Frame.configure(m, {"color": frame.recolor})
	m.hands.beam = frame.settings.beam
	m.gaze_dot.visible = frame.settings.gaze_dot
	m.advance(frame.dt, input)
	frame.restore_display(m, {}, true)


static func _move(start: Transform3D, action: Dictionary, fraction: float) -> Transform3D:
	var pose := start
	if action.has("position"):
		var p: Array = action.position
		pose.origin = start.origin.lerp(Vector3(p[0], p[1], p[2]), fraction)
	if action.has("angles"):
		var a: Array = action.angles
		var target := Basis.from_euler(Vector3(deg_to_rad(a[1]), -deg_to_rad(a[0]), -deg_to_rad(a[2])))
		pose.basis = start.basis.slerp(target, fraction)
	return pose


## In the order of a frame in the headset: the throat and the toys' physics since the last one (Main._drawn), the menu, then the rest. The
## throat moves by the menu's own rows, so all that depends on it comes out as when the wearer holds the stick.
func step(start: Frame, args: Dictionary, fraction: float, dt: float, before: float) -> void:
	m._move_throat(before)
	m.step_ahead(maxf(dt - m.lead, 0.0))
	var head := _move(start.head, args.get("head", {}), fraction)
	views.move(head)
	m.camera.transform = head
	var input := Controls.new()
	if start.controls.gaze != null:
		input.gaze = head * start.head.affine_inverse() * start.controls.gaze
	for i in input.hands.size():
		var action: Dictionary = args.get("left" if i == 0 else "right", {})
		var p: Controls.Hand = start.controls.hands[i]
		var hand: Controls.Hand = input.hands[i]
		hand.grip = _move(p.grip, action, fraction)
		hand.aim = hand.grip * p.grip.affine_inverse() * p.aim if p.pointed else hand.grip
		hand.tracked = p.tracked or action.has("position")
		hand.pointed = p.pointed or action.has("position")
		hand.squeeze = action.get("grip", p.squeeze)
		hand.trigger = action.get("trigger", 0.0)
		var stick: Array = action.get("stick", [0, 0])
		hand.stick = Vector2(stick[0], stick[1])
		hand.down = action.get("buttons", [])
	m.menu.hold_throat(args.get("throat", {}), dt)
	m.menu_active = m.menu.open
	m.advance(dt, input)
	m.menu._follow(dt)
