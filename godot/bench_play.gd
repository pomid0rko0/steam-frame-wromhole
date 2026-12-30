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
const HIGH := 15.0       # m: where the throat's centre comes down from onto all the toys (_lower, tests/length_hold_test.gd)
const LOWEST := -1.0     # m: how far the menu's row takes the throat's centre down (_height)
const HIGHEST := 1.0     # and up again: the floor goes through the throat all the way
const CLOSED := -3.4     # and until it is closed, the toys squeezed out of it (_close)

var main: Main
var choices := Settings.new(CHOICES)
var step := {}           # the one running, {} between steps
var t := 0.0
var _smooth: bool
var _fall: bool


func _init(m: Main) -> void:
	main = m


## One lap, from the start through the throat into the other world. In 80 m of cylinder the
## first flight ends 25 m from its middle, where the owner's logs had the longest frames.
func steps() -> Array[Dictionary]:
	return [
		{"secs": 8.0, "what": "the start, the throw and the drop, looking round", "input": _demo, "from_start": true},
		{"secs": 7.2, "what": "throwing balls and cubes", "input": _throws},
		{"secs": 8.0, "what": "pulling toys", "input": _pulls},
		{"secs": 7.0, "what": "taking off, flying into the throat", "input": _fly_in},
		{"secs": 12.0, "what": "across the throat, throwing balls and cubes", "input": _across},
		{"secs": 5.0, "what": "the field lines", "input": _lines},
		{"secs": 1.0, "what": "falling in the throat", "input": _falling},
		{"secs": 19.0, "what": "through the throat into world B", "input": _fly_out},
		{"secs": 4.0, "what": "turning round", "input": _turn_round},
		# as many toys as the game keeps lie under the throat, and the menu's row brings it down on them: each takes its time
		# of every frame the row is held
		{"secs": 21.0, "what": "the menu's height, down onto all the toys under the throat", "input": _lower, "from_start": true},
		{"secs": 12.0, "what": "the menu's height, up and down round all the toys in the throat", "input": _height},
		{"secs": 9.0, "what": "the menu's height, closing the throat on them and up again", "input": _close},
		{"secs": 8.0, "what": "walking into the lowered throat", "input": _walk_in},
	]


## Take over from the wearer's controllers until stop().
func start() -> void:
	_smooth = main.smooth_turn
	_fall = main.viewer.gravity
	main.smooth_turn = true
	if main.renderer.gravity_view != 0:
		main.set_gravity_view(0)
	main.hold = false
	main.controls_from = _controls
	main.renderer.trial_on = true
	main.menu.choices = choices


func stop() -> void:
	step = {}
	main.controls_from = Controls.devices
	main.renderer.trial_on = false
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


func _lower(c: Controls) -> void:
	if t < 0.05:
		main.viewer.gravity = _fall
		main.set_lift(HIGH)
		full_set()
	if t < 1.5:
		c.left.stick.y = 1.0
	elif t > 3.5:
		_slide_height(c, LOWEST)


## All the toys of the game at rest on the floor under the throat, none on another.
func full_set() -> void:
	var toys := main.toys
	toys.launch_in = -1.0
	toys.drop_in = -1.0
	toys.world.reset()
	var all := BallWorld.MAX_BALLS + BallWorld.MAX_CUBES
	for i in all:
		var xy := Vector2(1.8 * sqrt((i + 0.5) / all), 0.0).rotated(2.4 * i)
		var color: Color = Toys.BALL_COLORS[i % Toys.BALL_COLORS.size()]
		if i % 7 < 4:
			toys.ball_on_floor(1.0, xy, 0.12, color)
		else:
			toys.cube_on_floor(1.0, xy, 0.12, i, color)


func _height(c: Controls) -> void:
	_slide_height(c, HIGHEST if fposmod(t, 6.0) < 3.0 else LOWEST)


func _close(c: Controls) -> void:
	_slide_height(c, CLOSED if t < 4.0 else LOWEST)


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
