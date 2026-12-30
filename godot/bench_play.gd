class_name BenchPlay
extends RefCounted
## tools/frame.sh run --bench --play. The ordinary game on a headset nobody wears. The tour
## (Bench) holds the scene still, so its frames say nothing about physics, hands, pulls, new toys
## and the scene history, whose bursts can delay a frame while the GPU has time to spare.
## Here Main runs as in play. Only the controllers' samples (Main.controls_from) come from a script.
##
## Every step gives its duration in seconds and the input at t seconds from its start. The head is
## the resting headset's, so the view turns with the right stick. Hands are placed relative to the
## head, in the room's axes turned to its heading: x right, y up, z back.

const REST := [Vector3(-0.22, -0.32, -0.38), Vector3(0.22, -0.32, -0.38)]
const THROW := 1.2       # s from one throw to the next
const PULL := 2.0        # s from one pull to the next
const CHOICES := "user://bench_settings.cfg"    # what the script chooses in the menu, apart from the wearer's
const LOWEST := -1.0     # m: how far the menu's row takes the throat's centre down (_height)
const HIGHEST := 1.0     # and up again: the floor goes through the throat all the way

var main: Main
var choices := Settings.new(CHOICES)
var step := {}           # the one running, {} between steps
var t := 0.0
var _smooth: bool
var _fall: bool


func _init(m: Main) -> void:
	main = m


## The trial's (own.py, not to be merged): the owner's place alone.
func steps() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"secs": 3.0, "what": "own: prepare", "input": _there.bind(5, true)}]
	for level: int in [5, 0, 5, 0]:
		for toys: bool in [true, false]:
			out.append({"secs": 1.5, "what": "own: before the next", "input": _there.bind(5, toys)})
			out.append({"secs": 8.0, "what": "own: foveation %d, %s" % [level, "the toys" if toys else "no toys"], "input": _there.bind(level, toys)})
	# the same cheap frames at half the rate: not the GPU is late but the main thread, which sleeps longer than a refresh. What the GPU's passes take more
	# there is not the scene's
	for toys: bool in [false, true]:
		for late: bool in [false, true, false]:
			out.append({"secs": 6.0, "what": "own: foveation 5, %s, %s" % ["the toys" if toys else "no toys", "asleep 9 ms a frame" if late else "awake"],
					"input": _there.bind(5, toys, late)})
	return out


var _now := []
func _there(_c: Controls, level: int, toys: bool, late := false) -> void:
	if late:
		OS.delay_usec(9000)
	if _now != [level, toys]:
		if _now.is_empty() or _now[1] != toys:
			main.toys.demo = false
			main.menu.set_open(false)
			main.bench.put_scene(Main.LENGTH, Bench.FLOOR_LOW)
			if toys:
				main.bench.lay_in_throat()
			else:
				main.toys.world.reset()
		main.foveation.set_level(level)
		_now = [level, toys]
	main.viewer.gravity = false
	main.place_head(-0.2, Vector3.RIGHT, Main.ON_AXIS, 90.0 + 45.0 * t, -10.0, 0.0)
	main.held_head = []


## Take over from the wearer's controllers until stop().
func start() -> void:
	_smooth = main.smooth_turn
	_fall = main.viewer.gravity
	main.smooth_turn = true
	if main.renderer.gravity_view != 0:
		main.set_gravity_view(0)
	main.hold = false
	main.controls_from = _controls
	main.menu.choices = choices


func stop() -> void:
	step = {}
	main.controls_from = Controls.devices
	main.menu.choices = main.settings
	choices.close()
	main.smooth_turn = _smooth
	main.viewer.gravity = _fall
	main.hands.empty()
	main.hands.forget_motion()
	main.hold = true


## Where the feet are and the head looks (Bench.pose).
func pose() -> Array:
	var look := main.look_angles()
	return [main.viewer.l, look.x, look.y, 0.0]


func _controls(_main: Main) -> Controls:
	var c := Controls.new()
	for i in 2:
		_place(c.hands[i], REST[i])
	if not step.is_empty():
		step.input.call(c)
	return c


func _place(h: Controls.Hand, at: Vector3, turn := Basis.IDENTITY) -> void:
	var head := main.camera.transform
	var f := main._head_forward_xz()
	var room := Basis(Vector3(-f.y, 0.0, f.x), Vector3.UP, Vector3(-f.x, 0.0, -f.y))
	h.grip = Transform3D(room * turn, head.origin + room * at)
	h.aim = h.grip
	h.tracked = true
	h.pointed = true


## Close the hand, make a toy in it, carry it for a while and throw it ahead.
func _throw(h: Controls.Hand, i: int, s: float) -> void:
	h.squeeze = 1.0 if s > 0.05 and s < 0.75 else 0.0
	if s > 0.1 and s < 0.15:
		h.down.append(&"dpad_down" if i == 0 else &"by_button")
	var swing := clampf((s - 0.6) / 0.15, 0.0, 1.0) - clampf((s - 0.8) / 0.3, 0.0, 1.0)
	_place(h, REST[i] + swing * Vector3(0.0, 0.25, -0.5))


func _throws(c: Controls) -> void:
	for i in 2:
		_throw(c.hands[i], i, fposmod(t + 0.5 * THROW * i, THROW))


func _demo(c: Controls) -> void:
	if t < 0.05:
		main.viewer.gravity = false      # hover, so that every run flies the same way
		c.right.down.append(&"ax_button")
	c.right.stick.x = 0.7 * sin(TAU * t / 4.0)


## Point at a toy, close the grip and flick the hand up. It keeps the grip closed to catch the toy.
func _pulls(c: Controls) -> void:
	var n := int(t / PULL)
	var s := t - n * PULL
	var i := n % 2
	var h: Controls.Hand = c.hands[i]
	var lift := clampf((s - 0.5) / 0.1, 0.0, 1.0) - clampf((s - 1.6) / 0.3, 0.0, 1.0)
	_place(h, REST[i] + Vector3(0.0, 0.2 * lift, 0.0))
	h.squeeze = 1.0 if s > 0.4 and s < 1.6 else 0.0
	var me: Hands.Hand = main.hands.list[i]
	if me.room.is_empty():
		return
	var toys: Array = main.toys.world.cubes if n >= 2 else main.toys.world.balls
	var P := main.space.embed(me.ball.l, me.ball.n)
	var best := Vector4.ZERO
	for b: BallWorld.Body in toys:
		var V := main.space.embed(b.l, b.n) - P
		if V.length() > 1.0 and (best == Vector4.ZERO or V.length() < best.length()):
			best = V
	if best == Vector4.ZERO:
		return
	var d := Vector3.ZERO
	for k in 3:
		d[k] = best.dot(main.space.embed_vector(me.ball.l, me.ball.n, me.room[k]))
	h.aim = Transform3D(Basis.looking_at(d.normalized()), h.grip.origin)


func _fly_in(c: Controls) -> void:
	if t < (main.space.lift - main.camera.position.y) / Main.FLY_SPEED:
		c.right.trigger = 1.0
	elif main.viewer.l > 0.6 * main.space.L:
		c.left.stick.y = 1.0


func _across(c: Controls) -> void:
	if t < 1.0:
		c.right.stick.x = 1.0
	else:
		_throws(c)
		c.left.stick.x = 0.6 * sin(TAU * t / 4.0)


## The gravity button goes round the floor's colours, the lines and off.
func _lines(c: Controls) -> void:
	for at: float in [0.0, 0.2, 4.8]:
		if t >= at and t < at + 0.1:
			c.left.down.append(&"dpad_up")
	c.left.stick.x = 0.6 * sin(TAU * t / 4.0)


## Short enough not to drop out of an 8 m throat onto the floor.
func _falling(_c: Controls) -> void:
	main.viewer.gravity = t < 0.6


func _fly_out(c: Controls) -> void:
	if t < 1.0:
		c.right.stick.x = -1.0
	else:
		c.left.stick.y = 1.0


func _turn_round(c: Controls) -> void:
	c.right.stick.x = 1.0 if t < 2.0 else 0.0


## The toys come to rest first, those thrown too.
func _lower(c: Controls) -> void:
	if t < 0.05:
		main.viewer.gravity = _fall
		c.right.down.append(&"ax_button")
	if t < 1.5:
		c.left.stick.y = 1.0
	elif t > 7.5:
		_slide_height(c, LOWEST)


func _height(c: Controls) -> void:
	_slide_height(c, HIGHEST if fposmod(t, 6.0) < 3.0 else LOWEST)


func _walk_in(c: Controls) -> void:
	if main.menu.open:
		if fposmod(t, 0.2) < 0.1:
			c.left.down.append(&"menu_button")
	else:
		c.left.stick.y = 1.0


## As a wearer does it: the menu opened, its cursor moved to the row, the D-pad held until the centre is at lift.
func _slide_height(c: Controls, lift: float) -> void:
	var menu := main.menu
	var press := fposmod(t, 0.2) < 0.1
	if not menu.open:
		if press:
			c.left.down.append(&"menu_button")
	elif menu.picked() != "lift":
		if press:
			c.left.down.append(&"dpad_down")
	elif absf(main.chosen_lift() - lift) > 0.011:
		c.left.down.append(&"dpad_left" if main.chosen_lift() > lift else &"dpad_right")
