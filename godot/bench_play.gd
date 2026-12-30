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
# The piles that cost the physics the most of those tried (issue #321): the more faces of cubes press on each other, the
# more, and balls against them keep them awake. Where the left hand sets six cubes down and the right one the balls on one of
# four sides, m: right and back from the pile's middle, up from the floor. throw: how high the last ball flies at it.
const HALF := Hands.NEW_CUBE_HALF
const BALL := Hands.NEW_BALL_RADIUS
const TOWER := {"cubes": [Vector3(0.0, HALF, 0.0), Vector3(0.0, 3.0 * HALF, 0.0), Vector3(0.0, 5.0 * HALF, 0.0),
		Vector3(0.0, 7.0 * HALF, 0.0), Vector3(0.0, 9.0 * HALF, 0.0), Vector3(0.0, 11.0 * HALF, 0.0)],
		"balls": [Vector3(0.0, BALL, HALF + BALL), Vector3(0.0, 3.0 * BALL, HALF + BALL)], "throw": 1.2}
const BLOCK := {"cubes": [Vector3(-HALF, HALF, -HALF), Vector3(HALF, HALF, -HALF), Vector3(-HALF, HALF, HALF),
		Vector3(HALF, HALF, HALF), Vector3(-HALF, 3.0 * HALF, 0.0), Vector3(HALF, 3.0 * HALF, 0.0)],
		"balls": [Vector3(-BALL, BALL, 2.0 * HALF + BALL), Vector3(BALL, BALL, 2.0 * HALF + BALL)], "throw": 0.7}
const AHEAD := 1.2       # m from the wearer to the pile's middle
# times as far from there, or they would be made in each other. The gaps stay under BallWorld.SLOP: farther apart, the toys
# do not touch, and the pile costs half as much
const APART := 1.001
const SET := 0.35        # s from one toy set down to the next
const BALLS := 7         # round the pile. The eighth is thrown at it,
const THROWN := 0.95     # s after the last one is set down
const PILE := 8.0        # s: built, hit by the ball, and come down

var main: Main
var choices := Settings.new(CHOICES)
var step := {}           # the one running, {} between steps
var t := 0.0
var _ground := Transform3D.IDENTITY     # the floor under the head as the step began, turned as the head was (_pile)
var _grounded := {}      # that step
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
		# up to a floor that is a hollow: on the ridge it is below, a pile comes down as it is built
		{"secs": 5.0, "what": "the menu's height, up with the wearer in the throat", "input": _raise},
		{"secs": PILE, "what": "a pile of cubes and balls on the floor in the throat", "input": _pile.bind(BLOCK)},
		{"secs": PILE, "what": "a tower of cubes with balls against it", "input": _pile.bind(TOWER), "from_start": true},
		{"secs": 2.0, "what": "turning away from it", "input": _turn_round},
		{"secs": PILE, "what": "a pile of cubes and balls", "input": _pile.bind(BLOCK)},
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


func _room() -> Basis:
	var f := main._head_forward_xz()
	return Basis(Vector3(-f.y, 0.0, f.x), Vector3.UP, Vector3(-f.x, 0.0, -f.y))


func _place(h: Controls.Hand, at: Vector3, turn := Basis.IDENTITY) -> void:
	var room := _room()
	h.grip = Transform3D(room * turn, main.camera.transform.origin + room * at)
	h.aim = h.grip
	h.tracked = true
	h.pointed = true


## Up till it is there or past it, and the menu closed: with it open the hands make no toys.
func _raise(c: Controls) -> void:
	if main.chosen_lift() < HIGHEST - 0.011:
		_slide_height(c, HIGHEST)
	else:
		_close_menu(c)


## The cubes set down one after another, then the balls round them, by hands that point down from over the place, and a ball
## thrown into it all. (A hand makes its toy just in front of it: Hands._new_toy.) The head sways, the pile's place does not.
func _pile(c: Controls, of: Dictionary) -> void:
	if not is_same(_grounded, step):
		_grounded = step
		var head := main.camera.transform.origin
		_ground = Transform3D(_room(), Vector3(head.x, 0.0, head.z))
	var eyes := Vector3(0.0, main.camera.position.y, 0.0)
	var built: float = SET * of.cubes.size()
	_set_down(c.hands[0], 0.0, &"dpad_down", HALF, of.cubes, eyes + REST[0], eyes + REST[0])
	_set_down(c.hands[1], built, &"by_button", BALL, range(BALLS).map(func(i: int) -> Vector3:
			return (of.balls[i / 4] as Vector3).rotated(Vector3.UP, PI / 2.0 * i)), eyes + REST[1], Vector3(0.05, of.throw, 0.1))
	var s := t - built - SET * BALLS - THROWN
	if s < -0.35:
		return
	# a ball in the closed hand, swung forward and let go
	var h: Controls.Hand = c.hands[1]
	h.squeeze = 1.0 if s < 0.0 else 0.0
	if s > -0.3 and s < -0.2:
		h.down.append(&"by_button")
	_hold(h, Vector3(0.05, of.throw, 0.1 - 4.0 * clampf(s + 0.1, 0.0, 0.15)), 1.0)


## From start on a toy every SET seconds at each place round the pile's middle: the hand comes there from rest, or from the last place round
## the pile, down onto it, makes the toy once it has been still, or the toy would get its speed (Hands.VELOCITY_WINDOW), and goes
## up, at last to then. Straight from one side to the next it would knock the tower down.
func _set_down(h: Controls.Hand, start: float, button: StringName, size: float, places: Array, from: Vector3, then: Vector3) -> void:
	var middle := Vector3(0.0, 0.0, -AHEAD)
	var over := Vector3(0.0, size + Hands.RADIUS + 0.01, 0.0)
	var i := floori((t - start) / SET)
	if i < 0:
		# over the first place in good time
		_hold(h, from.lerp(middle + APART * places[0] + over + Vector3(0.0, 0.3, 0.0), smoothstep(-1.0, 0.0, t - start)))
		return
	if i >= places.size():
		# and back the way round
		var done: Vector3 = places[-1]
		var k := smoothstep(0.0, 0.5, t - start - SET * places.size())
		_hold(h, middle + _round(done, then - middle, k) + Vector3(0.0, lerpf(done.y + over.y + 0.3, then.y, k * k), 0.0), k)
		return
	var s := (t - start) / SET - i
	var at: Vector3 = places[i]
	var last: Vector3 = places[maxi(i - 1, 0)]
	var up := 0.3 * (1.0 - smoothstep(0.1, 0.45, s) + smoothstep(0.85, 1.0, s))
	if s > 0.66 and s < 0.85:
		h.down.append(button)
	_hold(h, middle + _round(APART * last, APART * at, smoothstep(0.0, 0.35, s)) + Vector3(0.0, APART * at.y + over.y + up, 0.0))


## Level, a share k of the way from a to b round the axis at 0, no nearer to it than they are.
static func _round(a: Vector3, b: Vector3, k: float) -> Vector3:
	var from := Vector2(a.x, a.z)
	var to := Vector2(b.x, b.z)
	var out := Vector2.from_angle(lerp_angle(from.angle(), to.angle(), k)) * lerpf(from.length(), to.length(), k)
	return Vector3(out.x, 0.0, out.y)


## A hand at a place over the floor of the pile, pointing down, or by a share of the way ahead.
func _hold(h: Controls.Hand, at: Vector3, ahead := 0.0) -> void:
	h.grip = _ground * Transform3D(Basis(Vector3.RIGHT, -PI / 2.0 * (1.0 - ahead)), at)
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
		_close_menu(c)
	else:
		c.left.stick.y = 1.0


func _close_menu(c: Controls) -> void:
	if main.menu.open and fposmod(t, 0.2) < 0.1:
		c.left.down.append(&"menu_button")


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
