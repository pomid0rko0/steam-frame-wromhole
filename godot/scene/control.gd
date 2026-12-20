extends RefCounted
## Temporary control of the same Main. A step supplies the same Controls value as the devices.
## Pause the physical headset, its frame timing and the menu until the client releases.
## The saved live frame is independent of the history ring and survives arbitrarily long runs.

const Frame := preload("res://scene/frame.gd")
const Views := preload("res://scene/views.gd")
var m: Main
var original: Frame
var views: Views


func _init(main: Main, live: Frame, stereo: Views) -> void:
	m = main
	original = live
	m.menu.set_process(false)
	m.rate.set_process(false)
	views = stereo
	views.take(live)


func release() -> void:
	views.release()
	original.restore(m)
	m.recentered = true   # the wearer might have moved: never turn that jump into a throw
	m.rate.set_process(true)
	m.menu._on_rate()
	m.menu.set_process(true)


func _draw() -> void:
	m.draw_toys()
	var hp := m._head_pose
	m.renderer.set_head(hp[0], hp[1], hp[2], m.camera.position)


func show(frame: Frame, changes: Dictionary) -> void:
	views.select(frame)
	frame.restore(m, changes)
	_draw()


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


func step(start: Frame, args: Dictionary, fraction: float, dt: float) -> void:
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
	m.menu_active = m.menu.open
	m.advance(dt, input)
	m.menu._follow(dt)
