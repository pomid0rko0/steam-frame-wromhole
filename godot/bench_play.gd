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
var step := {}           # the one running, {} between steps
var t := 0.0
var _smooth: bool
var _fall: bool


func _init(m: Main) -> void:
	main = m


## The trial of PR 345 only: the owner's place of 29 December 2026, 23:06, from the recorded state (trial6.py).
const PLACE := {"lift": 1.02, "l": 0.44576166, "n": [0.00662293, 0.99921381, 0.0390894], "axes": [[-0.99574596, -0.09213953, 0.00061071, -0.0], [0.0, -0.00025908, -0.03908854, 0.99923575], [0.09214155, -0.99572402, 0.0065998, -0.0]], "head": {"position": [-0.00823339, 1.15804875, -0.01349241], "rotation": [-0.11901334, 0.0225222, 0.02402043, 0.99234653]}, "gaze": [-0.05711146, 0.00646313, -0.99834692], "hands": [[{"position": [-0.10301594, 0.68025917, -0.33695367], "rotation": [0.0204374, -0.33610895, -0.1902789, 0.92217517]}, {"position": [-0.05151186, 0.64451885, -0.39145321], "rotation": [-0.31752071, -0.24348411, -0.29981801, 0.86602843]}], [{"position": [0.07177117, 0.6826942, -0.34931257], "rotation": [0.02336377, 0.3305445, 0.11815272, 0.93607396]}, {"position": [0.01644779, 0.6522209, -0.40326571], "rotation": [-0.31986859, 0.26462585, 0.23063579, 0.88003659]}]], "toys": [{"l": -44.12032278, "n": [0.92610979, 0.35587314, -0.12519988], "color": [0.2, 0.60000002, 0.94999999], "radius": 0.2, "still": 0.40273784}, {"l": -46.77959905, "n": [0.80035961, 0.59287059, -0.08904523], "color": [0.94999999, 0.55000001, 0.15000001], "radius": 0.2, "still": 0.40110833}, {"l": -53.85412203, "n": [0.98981243, 0.1331746, -0.05035827], "color": [0.92000002, 0.25, 0.2], "radius": 0.2, "still": 0.40414781}, {"l": -52.28166341, "n": [0.73216516, 0.67884248, -0.05574111], "color": [0.75, 0.34999999, 0.89999998], "radius": 0.2, "still": 0.403857}, {"l": 47.79914784, "n": [0.98693603, 0.13975057, -0.08016932], "color": [0.30000001, 0.85000002, 0.40000001], "radius": 0.2, "still": 0.40432367}, {"l": -53.15072741, "n": [0.97950667, -0.19441347, -0.05263181], "color": [0.30000001, 0.85000002, 0.40000001], "radius": 0.2, "still": 0.40066459}, {"l": -52.15602898, "n": [0.98933429, 0.13437594, -0.05622125], "color": [0.94999999, 0.55000001, 0.15000001], "radius": 0.2, "still": 0.40246811}, {"l": -44.6992058, "n": [0.98914212, 0.09146219, -0.11503267], "color": [0.92000002, 0.25, 0.2], "radius": 0.2, "still": 0.40378086}, {"l": 40.31223736, "n": [0.95806211, 0.00185529, -0.28655484], "color": [0.93000001, 0.93000001, 0.88], "half": 0.15, "axes": [[0.05838735, -0.00060994, 0.99828404, 0.0044241], [-0.09558661, 0.28524014, 0.00153851, 0.95367652], [0.9937073, 0.02747364, -0.05850827, 0.09147604]], "still": 0.40694444}, {"l": -39.7779085, "n": [0.89410335, -0.3389686, -0.29271063], "color": [0.34999999, 0.80000001, 0.75], "half": 0.15, "axes": [[0.01540124, 0.35425878, 0.93502039, -0.00067841], [-2.73e-05, 0.27395299, -0.10310058, 0.95620084], [0.99988145, -0.00544919, -0.014405, 3.656e-05]], "still": 0.40600767}, {"l": -39.85040216, "n": [0.9251619, -0.2417088, -0.29266441], "color": [0.94999999, 0.44999999, 0.55000001], "half": 0.15, "axes": [[0.02054862, 0.25259534, 0.9673537, -0.00043166], [0.00100492, 0.28326875, -0.07356178, 0.95621467], [0.9997884, -0.00547631, -0.01980805, -0.00095225]], "still": 0.40600767}, {"l": -40.00144249, "n": [0.95635444, -0.01362925, -0.29189116], "color": [0.93000001, 0.93000001, 0.88], "half": 0.15, "axes": [[-0.00237798, 0.01443848, 0.99989277, 0.00061842], [0.01222176, 0.2918309, -0.00477649, 0.95637995], [0.99992251, -0.00353263, 0.00243629, -0.01168808]], "still": 0.40694444}, {"l": 39.62901352, "n": [0.94633961, -0.1374073, -0.29250765], "color": [0.55000001, 0.60000002, 0.94999999], "half": 0.15, "axes": [[0.1488115, 0.14234103, 0.97856712, 0.00082284], [-9.7e-07, 0.28934699, -0.04289195, 0.95626283], [0.98886561, -0.0214202, -0.14726175, -0.00012289]], "still": 0.40694444}, {"l": -40.31858847, "n": [0.95761591, -0.0307164, -0.28640598], "color": [0.60000002, 0.85000002, 0.34999999], "half": 0.15, "axes": [[0.04028344, 0.03084448, 0.99870425, -0.0039784], [0.09649583, 0.28493077, -0.0088933, 0.95363718], [0.99451792, -0.02889556, -0.03959011, -0.09236813]], "still": 0.40694444}]}


func steps() -> Array[Dictionary]:
	return [
		{"secs": 2.5, "what": "place: prepare", "input": _there.bind(0.0)},
		{"secs": 5.0, "what": "place: still", "input": _there.bind(0.0)},
		{"secs": 14.0, "what": "place: turning", "input": _there.bind(20.0)},
	]


static func _v3(a: Array) -> Vector3:
	return Vector3(a[0], a[1], a[2])


static func _v4(a: Array) -> Vector4:
	return Vector4(a[0], a[1], a[2], a[3])


static func _pose(p: Dictionary) -> Transform3D:
	var q: Array = p.rotation
	return Transform3D(Basis(Quaternion(q[0], q[1], q[2], q[3]).normalized()), _v3(p.position))


## The head where the owner's was, however the headset lies, turning swing degrees to each side and back in 4 s. The hands stay in the
## owner's room, and the eyes look where the owner's did in the head.
var _arranged := false
func _there(c: Controls, swing: float) -> void:
	if not _arranged:
		_arranged = true
		_arrange()
	main.viewer.gravity = false      # hover: the room is tilted against the headset's own pose (Main._keep_head)
	var head := _pose(PLACE.head)
	head.basis = Basis(Vector3.UP, deg_to_rad(swing) * sin(TAU * t / 4.0)) * head.basis
	var axes: Array = PLACE.axes.map(_v4)
	main.held_head = [PLACE.l, _v3(PLACE.n).normalized(), Main._turned(axes, head.basis)]
	main._keep_head()
	main.held_head = []
	var eyes := main.camera.transform
	for i in 2:
		c.hands[i].grip = eyes * head.affine_inverse() * _pose(PLACE.hands[i][0])
		c.hands[i].aim = eyes * head.affine_inverse() * _pose(PLACE.hands[i][1])
	c.gaze = Transform3D(eyes.basis * Basis.looking_at(_v3(PLACE.gaze)), eyes.origin)


func _arrange() -> void:
	main.menu.set_open(false)
	main.set_length(80.0)
	main.set_lift(PLACE.lift)
	main.set_gravity_view(0)
	main.foveation.set_level(5)
	main.hands.beam = true
	main.menu.strip_on = true
	main.toys.demo = false
	main.toys.spawn()
	var world := main.toys.world
	world.reset()
	for b: Dictionary in PLACE.toys:
		var toy: BallWorld.Body
		var color := Color(b.color[0], b.color[1], b.color[2])
		if b.has("radius"):
			toy = world.add(b.l, _v3(b.n).normalized(), Vector4.ZERO, b.radius, color)
		else:
			toy = world.add_cube(b.l, _v3(b.n).normalized(), Vector4.ZERO, b.axes.map(_v4), Vector3.ZERO, b.half, color)
		toy.still = b.still


## Take over from the wearer's controllers until stop().
func start() -> void:
	_smooth = main.smooth_turn
	_fall = main.viewer.gravity
	main.smooth_turn = true
	if main.renderer.gravity_view != 0:
		main.set_gravity_view(0)
	main.hold = false
	main.controls_from = _controls
	main.menu.choices = CHOICES


func stop() -> void:
	step = {}
	main.controls_from = Controls.devices
	main.menu.choices = Menu.SETTINGS
	main.smooth_turn = _smooth
	main.viewer.gravity = _fall
	main.hands.empty()
	main.hands.forget_motion()
	main.hold = true
	main.menu.set_open(false)
	main.set_gravity_view(0)
	main.toys.demo = true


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
