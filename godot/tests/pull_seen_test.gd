extends SceneTree
## Whatever toy a hand sees, through a throat of any shape and at any height, and points at, it pulls
## to itself: through the code path the headset uses, as tests/pull_test.gd, which has the rest of the
## pulling on the start's throat. Run with --fixed-fps 60 under a display; exit status 1 on any failure:
##   godot --path . --fixed-fps 60 -s res://tests/pull_seen_test.gd
## The directions a hand sees a toy in are looked for among WormholeSpace.ray's paths (_images), not by
## what the hands lead a toy with. For each of SHAPES, the hand by the start:
## 1. toys on universe B's floor in front of the throat and beside it (PLACES), balls and cubes, each at
##    its first image: aimed at, pulled and caught;
##    A hand may miss the image, as small as the throat makes it, by as much as a toy seen straight:
##    almost AIM_ANGLE too low, so that its geodesic mostly ends at the floor, it takes the toy all the same;
## 2. on the start's throat every image of one ball, those that the light makes going round the throat
##    too: it comes the way it is seen, by the turn of that image round the throat's centre;
## 3. the hand drawn back half a metre and the head walked on by a metre while the toy flies: caught
## 4. a hand that points into the throat takes no toy of its own universe that it sees elsewhere, though
##    the geodesic passes metres from it as it winds round the rim

const U := preload("res://tests/util.gd")
const SIZE := 96
const AIM := Hands.AIM_EVERY + 1     # frames after pointing: each hand has aimed
# [radius, cylinder's length, fillet, lift], m. A throat with its centre under the floor shows little of
# universe B's floor from the start: the straight ways through it dip under
const SHAPES := [["the start's throat", 3.0, 8.0, 1.0, 5.0], ["one with its centre on the floor", 3.0, 8.0, 1.0, 0.0],
		["one with its centre under the floor", 3.0, 0.0, 0.5, -0.5], ["a low one", 3.0, 8.0, 1.0, 2.0],
		["one with no cylinder", 3.0, 0.0, 1.0, 1.0], ["a narrow one", 0.6, 2.0, 0.3, 1.2],
		["a wide one", 8.0, 6.0, 4.0, 1.0], ["one 80 m long", 3.0, 80.0, 1.0, 2.0]]
const PLACES := [Vector2(-1.0, 0.0), Vector2(-1.5, -0.4), Vector2(-2.0, 1.0), Vector2(0.5, 1.3)]    # chart B, times Rout + 2 m
const HAND := Vector3(0.2, 1.3, -0.3)     # the room: the right hand that pulls
const FRAMES := 300
const LOW := Hands.AIM_ANGLE - 0.01       # rad
const INTO := 60                          # directions into the throat's mouth (4)
const DIRECTIONS := 720                   # _images looks along so many first

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	left = U.controller(&"left_hand")
	right = U.controller(&"right_hand")
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


func _step(n := 1) -> void:
	for _k in n:
		await process_frame


## The hand's grip and aim poses in the room, the same.
func _pose(t: XRControllerTracker, p: Vector3, b := Basis.IDENTITY) -> void:
	for pose in [&"grip", &"aim"]:
		t.set_pose(pose, Transform3D(b, p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)


static func _toward(dir: Vector3) -> Basis:
	return Basis.looking_at(dir.normalized(), Vector3.UP if absf(dir.normalized().y) < 0.99 else Vector3.BACK)


static func _xyz(P: Vector4) -> Vector3:
	return Vector3(P.x, P.y, P.z)


## Where the geodesic from hand h along D, down to the floor, passes nearest C: [m from it, m along,
## how far it has turned round the throat's centre].
func _near(h: Hands.Hand, D: Vector4, C: Vector4) -> Array:
	var r := main.space.ray(h.ball.l, h.ball.n, D, 150.0)
	var out := [INF, 0.0, 0.0]
	var turn := 0.0
	for j in r[0].size() - 1:
		var A: Vector4 = r[0][j]
		var AB: Vector4 = r[0][j + 1] - A
		var t := clampf((C - A).dot(AB) / maxf(AB.length_squared(), 1e-12), 0.0, 1.0)
		var gap := (C - A - t * AB).length()
		if gap < out[0]:
			out = [gap, r[1][j] + t * (r[1][j + 1] - r[1][j]), turn + _xyz(A).angle_to(_xyz(A + t * AB))]
		turn += _xyz(A).angle_to(_xyz(r[0][j + 1]))
	return out


## The images hand h sees the toy in, the nearest first: [direction in the room, m along, turn]. All lie
## in the plane of the hand, the toy and the throat's centre (docs/geometry.md, «Луч и линза»).
func _images(h: Hands.Hand, toy: BallWorld.Body) -> Array:
	var C := main.space.embed(toy.l, toy.n)
	var n := h.ball.n
	var e := (toy.n - toy.n.dot(n) * n).normalized()
	var along := func(k: float) -> Vector4:
		var a := TAU * k / DIRECTIONS
		return Vector4(cos(a), sin(a) * e.x, sin(a) * e.y, sin(a) * e.z)
	var gaps := []
	for k in DIRECTIONS:
		gaps.append(_near(h, along.call(k), C)[0])
	var out := []
	for k in DIRECTIONS:
		if gaps[k] > gaps[(k + 1) % DIRECTIONS] or gaps[k] >= gaps[k - 1] or gaps[k] > 3.0:
			continue
		var a := k - 1.0
		var z := k + 1.0
		for _i in 30:
			var p := lerpf(a, z, 0.382)
			var q := lerpf(a, z, 0.618)
			if _near(h, along.call(p), C)[0] < _near(h, along.call(q), C)[0]:
				z = q
			else:
				a = p
		var D: Vector4 = along.call(0.5 * (a + z))
		var got := _near(h, D, C)
		if got[0] < 0.05:
			out.append([BallWorld.to_body(h.room, D), got[1], got[2]])
	out.sort_custom(func(x: Array, y: Array) -> bool: return x[1] < y[1])
	return out


## The right hand, empty and open, and a toy on universe B's floor at chart position at.
func _set_up(at: Vector2, cube: bool) -> BallWorld.Body:
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.hands.empty()
	right.set_input(&"grip", 0.0)
	main.place(Main.start_pos(main.space), Main.START_FORWARD)
	_pose(right, HAND)
	await _step(2)
	var toy: BallWorld.Body
	if cube:
		toy = main.toys.cube_on_floor(-1.0, at, 0.25, 0.4, Color.WHITE)
	else:
		toy = main.toys.ball_on_floor(-1.0, at, 0.3, Color.WHITE)
	await _step(1)
	return toy


## The right hand points at image im of toy, closes and flicks, meanwhile drawn back by away in all:
## [aimed at it, frames until it was caught (-1: not), how far the toy turned round the centre].
func _pull(toy: BallWorld.Body, im: Array, away := Vector3.ZERO, walk := Vector2.ZERO) -> Array:
	var h: Hands.Hand = main.hands.list[1]
	var b0 := _toward(im[0])
	_pose(right, HAND, b0)
	await _step(AIM)
	var aimed := h.aimed == toy
	right.set_input(&"grip", 1.0)
	await _step(1)
	var turned := 0.0
	var n := toy.n
	for k in FRAMES:
		_pose(right, HAND + away * minf((k + 1) / 30.0, 1.0), b0 * Basis(Vector3.RIGHT, minf(k + 1, 8) * 10.0 / 60.0))
		if walk != Vector2.ZERO and k < 60:
			main.viewer.move(walk.x / 60.0 * main.viewer.frame[0] + walk.y / 60.0 * main.viewer.frame[2])
		await _step(1)
		turned += n.angle_to(toy.n)
		n = toy.n
		if h.held == toy:
			return [aimed, k, turned]
		if k > 10 and h.pull == null:
			break
	return [aimed, -1, turned]


func _run() -> void:
	await _step(AIM)
	main.menu.visible = false
	_pose(left, Vector3(-2.0, 1.0, 0.8))
	var h: Hands.Hand = main.hands.list[1]
	var short := 0
	for s: Array in SHAPES:
		main.set_shape(s[1], s[2], s[3], s[4])
		var seen := 0
		for i in PLACES.size():
			var toy: BallWorld.Body = await _set_up(PLACES[i] * (main.space.Rout + 2.0), i % 2 == 1)
			var images := _images(h, toy)
			if images.is_empty():
				continue
			seen += 1
			var got: Array = await _pull(toy, images[0])
			U.check("%s, a %s at %s in universe B: aimed at, pulled and caught" % [s[0], "cube" if i % 2 else "ball", PLACES[i] * (main.space.Rout + 2.0)],
					got[0] and got[1] >= 0, "%.1f m along, aimed %s, caught %s" % [images[0][1], got[0],
					"after %.2f s" % (got[1] / 60.0) if got[1] >= 0 else "no"])
			toy = await _set_up(PLACES[i] * (main.space.Rout + 2.0), i % 2 == 1)
			var low := _toward(images[0][0]) * Vector3(0.0, -sin(LOW), -cos(LOW))
			var end := main.space.ray(h.ball.l, h.ball.n, WormholeSpace.combine(h.room, low), 150.0)
			short += int(end[1][-1] < images[0][1] - 1.0)
			got = await _pull(toy, [low])
			U.check("%s, the same, the hand pointing %.1f degrees too low" % [s[0], rad_to_deg(LOW)], got[0] and got[1] >= 0,
					"its geodesic %.1f m long, the toy %.1f m off; aimed %s, caught %s" % [end[1][-1], images[0][1], got[0], got[1] >= 0])
		U.check("%s: toys in universe B are seen from the start" % s[0], seen >= (1 if s[4] < 0.0 else PLACES.size()), "%d of %d" % [seen, PLACES.size()])

	U.check("hands that point too low mostly have the floor in the way", short >= 2 * SHAPES.size(), "%d times" % short)

	# 2
	main.set_shape.callv(Main.SHAPE)
	var at: Vector2 = PLACES[1] * (main.space.Rout + 2.0)
	var ball: BallWorld.Body = await _set_up(at, false)
	var all := _images(h, ball)
	U.check("the ball is seen in several images", all.size() >= 3, "%d" % all.size())
	for i in all.size():
		ball = await _set_up(at, false)
		var got: Array = await _pull(ball, all[i])
		# of all the images' turns, that image's is the nearest to the ball's
		var near := range(all.size())
		near.sort_custom(func(x: int, y: int) -> bool: return absf(all[x][2] - got[2]) < absf(all[y][2] - got[2]))
		U.check("image %d of it: pulled the way it is seen there, and caught" % (i + 1), got[0] and got[1] >= 0 and near[0] == i,
				"%.1f m along, a turn of %.2f, the ball's %.2f; caught %s" % [all[i][1], all[i][2], got[2],
				"after %.2f s" % (got[1] / 60.0) if got[1] >= 0 else "no"])

	# 3
	ball = await _set_up(at, false)
	var moved: Array = await _pull(ball, _images(h, ball)[0], Vector3(0.1, 0.2, 0.45), Vector2(0.6, 0.8))
	U.check("the hand drawn back and the head walking while the ball flies: caught", moved[0] and moved[1] >= 0, "after %d frames" % moved[1])

	# 4
	main.toys.world.balls.clear()
	main.hands.empty()
	right.set_input(&"grip", 0.0)
	main.place(Main.start_pos(main.space), Main.START_FORWARD)
	_pose(right, HAND)
	await _step(2)
	for own: Vector2 in [Vector2(0.0, 0.0), Vector2(5.5, 2.4), Vector2(3.0, -2.2), Vector2(-2.0, 1.8)]:
		main.toys.ball_on_floor(1.0, own, 0.3, Color.WHITE)
	var sp := main.space
	var P := sp.embed(h.ball.l, h.ball.n)
	var straight := func(b: BallWorld.Body) -> Vector3:            # to b, in the room
		return BallWorld.to_body(h.room, sp.project(h.ball.l, h.ball.n, sp.embed(b.l, b.n) - P))
	var centre := _toward(BallWorld.to_body(h.room, Vector4(-1.0, 0.0, 0.0, 0.0)))
	var mouth := asin(sp.rho0 / sp.r(h.ball.l))
	var tried := 0
	var wrong := []
	for k in INTO:
		# a spiral that covers the mouth evenly
		var d := centre * Basis(Vector3.BACK, k * PI * (3.0 - sqrt(5.0))) \
				* Basis(Vector3.RIGHT, mouth * sqrt((k + 0.5) / INTO)) * Vector3.FORWARD
		if main.toys.world.balls.any(func(b: BallWorld.Ball) -> bool:
				var to: Vector3 = straight.call(b)
				return d.angle_to(to) < Hands.AIM_ANGLE + b.radius / to.length() + 0.01):
			continue                               # it points at that one
		tried += 1
		_pose(right, HAND, _toward(d))
		await _step(AIM)
		if h.aimed:
			wrong.append("%.0f degrees from the ball it takes" % rad_to_deg(d.angle_to(straight.call(h.aimed))))
	U.check("pointing into the throat, past the toys before it: at none of them", tried > INTO / 2 and wrong.is_empty(),
			"%d directions; %s" % [tried, ", ".join(wrong)])
	U.finish(self, hmd, [left, right])
