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
##    7.4 degrees too low (LOW), so that its geodesic mostly ends at the floor, it takes the toy all the same;
## 2. on the start's throat every image of one ball, those that the light makes going round the throat
##    too: it comes the way it is seen, by the turn of that image round the throat's centre;
## 3. the hand drawn back half a metre and the head walked on by a metre while the toy flies: caught
## 5. a toy behind the throat, seen round it on every side (behind): at whichever side the hand points, and
##    7.4 degrees past that too, it takes the toy, and the toy comes
## 4. a hand that points into the throat takes no toy of its own universe that it sees elsewhere, though
##    the geodesic passes metres from it as it winds round the rim
## 6. the floor hides what is behind it: where a toy in universe B would be seen but for the floor that rises
##    into the throat, or has it all under it (HIDDEN), a hand takes nothing. A hand itself a little under
##    the floor (UNDER) takes a toy that lies on it all the same, straight and through the throat, and its
##    beam goes to it

const U := preload("res://tests/util.gd")
const SIZE := 96
const AIM := Hands.AIM_EVERY + 1     # frames after pointing: each hand has aimed
# [radius, cylinder's length, fillet, lift], m. A throat with its centre under the floor shows little of
# universe B's floor from the start: the straight ways through it dip under
const SHAPES := [["the start's throat", 3.0, 8.0, 1.0, 5.0], ["one with its centre on the floor", 3.0, 8.0, 1.0, 0.0],
		["one with its centre under the floor", 3.0, 0.0, 0.5, -0.5], ["a low one", 3.0, 8.0, 1.0, 2.0],
		["one with no cylinder", 3.0, 0.0, 1.0, 1.0], ["a narrow one", 0.6, 2.0, 0.3, 1.2],
		["a wide one", 8.0, 6.0, 4.0, 1.0], ["one 80 m long", 3.0, 80.0, 1.0, 2.0],
		["one 80 m long and high", 3.0, 80.0, 1.0, 5.0], ["one 60 m long and high", 3.0, 60.0, 1.0, 5.0]]
const PLACES := [Vector2(-1.0, 0.0), Vector2(-1.5, -0.4), Vector2(-2.0, 1.0), Vector2(0.5, 1.3)]    # chart B, times Rout + 2 m
const HAND := Vector3(0.2, 1.3, -0.3)     # the room: the right hand that pulls
const FRAMES := 300
const LOW := deg_to_rad(7.4)              # rad: in numbers, for a hand allowed to miss by less must fail here
const INTO := 60                          # directions into the throat's mouth (4)
const DIRECTIONS := 360                   # _images looks along so many first,
const PART := 0.15                        # rad: and between them until neighbours part by no more than this
# (5): [throat, its shape, the hand's height, the toy's distance behind the throat's centre (negative: in
# universe B, seen round the throat's inside), how far it is off the line from the hand through the
# centre (degrees at the centre), sides of 12 it is seen on at least]
const BEHIND := [["the start's throat", [3.0, 8.0, 1.0, 5.0], 10.6, 8.0, 0.0, 12],
		["the start's throat", [3.0, 8.0, 1.0, 5.0], 10.6, 7.0, 2.0, 12],
		["a throat 1 m above the floor", [3.0, 8.0, 1.0, 1.0], 1.3, 12.0, 0.0, 7],
		["the start's throat", [3.0, 8.0, 1.0, 5.0], 1.3, -8.0, 1.0, 12],
		["a throat 1 m above the floor", [3.0, 8.0, 1.0, 1.0], 1.3, 12.0, 4.0, 2]]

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


## The throat of these sizes, m (SHAPES), and the head at the start, as far from it as from the app's.
func _shape(radius: float, length: float, fillet: float, lift: float) -> void:
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.hands.empty()
	main.space.set_profile(radius, 0.5 * length + fillet, fillet)
	main.renderer.upload_space()
	_stand()
	main.set_lift(lift)
	_stand()


func _stand() -> void:
	main.place(Main.START_POS + Vector3(maxf(main.space.Rout - Main.THROAT_RADIUS - Main.FILLET, 0.0), 0.0, 0.0), Main.START_FORWARD)


## The hand's grip and aim poses in the room, the same.
func _pose(t: XRControllerTracker, p: Vector3, b := Basis.IDENTITY) -> void:
	for pose in [&"grip", &"aim"]:
		t.set_pose(pose, Transform3D(b, p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)


static func _toward(dir: Vector3) -> Basis:
	return Basis.looking_at(dir.normalized(), Vector3.UP if absf(dir.normalized().y) < 0.99 else Vector3.BACK)


static func _xyz(P: Vector4) -> Vector3:
	return Vector3(P.x, P.y, P.z)


## Where the geodesic from hand h along D, down to the floor (to_floor) or on through it, passes nearest C:
## [m from it, m along, how far it has turned round the throat's centre].
func _near(h: Hands.Hand, D: Vector4, C: Vector4, to_floor := true) -> Array:
	var r := main.space.ray(h.ball.l, h.ball.n, D, 150.0, to_floor)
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


## How far the geodesic from hand h along D turns round the throat's centre within 60 m past it.
func _turn(h: Hands.Hand, D: Vector4) -> float:
	var sp := main.space
	var pts: Array = sp.ray(h.ball.l, h.ball.n, D, absf(h.ball.l) + sp.L + 60.0, false)[0]
	var turn := 0.0
	for j in pts.size() - 1:
		turn += _xyz(pts[j]).angle_to(_xyz(pts[j + 1]))
	return turn


## The images hand h sees the toy in, the nearest first: [direction in the room, m along, turn]. All lie
## in the plane of the hand, the toy and the throat's centre (docs/geometry.md, «Луч и линза»). With side,
## only what it sees to that side of the centre (a unit vector across h.ball.n): paths there that come within
## near m of the toy's centre. Without to_floor also those that the floor hides.
func _images(h: Hands.Hand, toy: BallWorld.Body, side := Vector3.ZERO, near := 0.05, to_floor := true) -> Array:
	var C := main.space.embed(toy.l, toy.n)
	var n := h.ball.n
	var e := side if side != Vector3.ZERO else (toy.n - toy.n.dot(n) * n).normalized()
	var along := func(a: float) -> Vector4:
		return Vector4(cos(a), sin(a) * e.x, sin(a) * e.y, sin(a) * e.z)
	# the longer the throat, the closer together lie the directions to far apart places seen through it
	var angles := []
	var turn := [0.0, 0.0]
	for k in DIRECTIONS / (2 if side != Vector3.ZERO else 1) + 1:
		var a := TAU * k / DIRECTIONS
		var here := _turn(h, along.call(a))
		if k > 0:
			_between(func(x: float) -> float: return _turn(h, along.call(x)), angles[-1], turn[0], a, here, angles)
		angles.append(a)
		turn[0] = here
	var gaps := angles.map(func(a: float) -> float: return _near(h, along.call(a), C, to_floor)[0])
	var out := []
	for k in range(1, angles.size() - 1):
		if gaps[k] > gaps[k + 1] or gaps[k] >= gaps[k - 1] or gaps[k] > 3.0:
			continue
		var a: float = angles[k - 1]
		var z: float = angles[k + 1]
		for _i in 30:
			var p := lerpf(a, z, 0.382)
			var q := lerpf(a, z, 0.618)
			if _near(h, along.call(p), C, to_floor)[0] < _near(h, along.call(q), C, to_floor)[0]:
				z = q
			else:
				a = p
		var D: Vector4 = along.call(0.5 * (a + z))
		var got := _near(h, D, C, to_floor)
		if got[0] < near:
			out.append([BallWorld.to_body(h.room, D), got[1], got[2]])
	out.sort_custom(func(x: Array, y: Array) -> bool: return x[1] < y[1])
	return out


## Appends to out the angles between a and z, where turn is ta and tz, that part it into steps of PART. Not
## nearer than 1e-5 to where it jumps: on the rim it grows without end.
static func _between(turn: Callable, a: float, ta: float, z: float, tz: float, out: Array) -> void:
	if absf(tz - ta) <= PART or z - a < 1e-5:
		return
	var m := 0.5 * (a + z)
	var tm: float = turn.call(m)
	_between(turn, a, ta, m, tm, out)
	out.append(m)
	_between(turn, m, tm, z, tz, out)


## The right hand, empty and open, and a toy on universe B's floor at chart position at.
func _set_up(at: Vector2, cube: bool) -> BallWorld.Body:
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.hands.empty()
	right.set_input(&"grip", 0.0)
	_stand()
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
func _pull(toy: BallWorld.Body, im: Array, away := Vector3.ZERO, walk := Vector2.ZERO, at := HAND) -> Array:
	var h: Hands.Hand = main.hands.list[1]
	var b0 := _toward(im[0])
	_pose(right, at, b0)
	await _step(AIM)
	var aimed := h.aimed == toy
	right.set_input(&"grip", 1.0)
	await _step(1)
	var turned := 0.0
	var n := toy.n
	for k in FRAMES:
		_pose(right, at + away * minf((k + 1) / 30.0, 1.0), b0 * Basis(Vector3.RIGHT, minf(k + 1, 8) * 10.0 / 60.0))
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
		_shape(s[1], s[2], s[3], s[4])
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
	_shape.callv(SHAPES[0].slice(1))
	var at: Vector2 = PLACES[1] * (main.space.Rout + 2.0)
	var ball: BallWorld.Body = await _set_up(at, false)
	var all := _images(h, ball).filter(func(im: Array) -> bool: return im[1] < Hands.PULL_RANGE + 2.0 * main.space.L)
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
	_stand()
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
	await _behind()
	await _under_the_floor()
	U.finish(self, hmd, [left, right])


# 5
func _behind() -> void:
	var h: Hands.Hand = main.hands.list[1]
	for s: Array in BEHIND:
		_shape.callv(s[1])
		main.hands.empty()
		right.set_input(&"grip", 0.0)
		var at := Vector3(HAND.x, s[2], HAND.z)
		_pose(right, at)
		await _step(2)
		var sp := main.space
		var n := h.ball.n
		var across := n.cross(Vector3(0, 0, 1)).normalized()
		var to := (-n).rotated(n.cross(across), deg_to_rad(s[4]))
		var l: float = signf(s[3]) * sp.l_of_r(absf(s[3]))
		# on the floor if the line comes so near it, else in the air: it does not fall far meanwhile
		var size := minf(sp.height(l, to), 0.5) if sp.height(l, to) > 0.5 else sp.height(l, to)
		var put := func() -> BallWorld.Ball:
			main.toys.world.balls.clear()
			main.toys.world.cubes.clear()
			main.hands.empty()
			right.set_input(&"grip", 0.0)
			return main.toys.world.add(l, to, Vector4.ZERO, size, Color.WHITE)
		var ball: BallWorld.Ball
		var seen := []
		var missed := []
		var past := []
		var lost := []
		for k in 12:
			var e := across.rotated(n, TAU * k / 12.0)
			ball = put.call()
			var images := _images(h, ball, e, 0.8 * size)
			if images.is_empty():
				continue
			seen.append(k)
			var dir: Vector3 = images[0][0]
			var centre := BallWorld.to_body(h.room, Vector4(-1.0, 0.0, 0.0, 0.0))
			# beside the thin image on the toy's far side, which a hand has to hit, it may point at nothing
			var thin: bool = images[0][2] > PI and sp.r(l) * sin(deg_to_rad(s[4])) > size
			for off: float in [0.0] if thin else [0.0, LOW]:
				ball = put.call()
				_pose(right, at, _toward(dir.rotated(centre.cross(dir).normalized(), off)))
				await _step(AIM)
				if h.aimed != ball:
					(past if off > 0.0 else missed).append(k)
			if k % 3 == 0:
				ball = put.call()
				if (await _pull(ball, images[0], Vector3.ZERO, Vector2.ZERO, at))[1] < 0:
					lost.append(k)
				_pose(right, at)
				await _step(1)
		var what := "%s, the hand %.1f m high, a ball %.0f m behind the centre%s, %.0f degrees off the line" % [s[0], s[2], absf(s[3]),
				" in universe B" if l < 0.0 else "", s[4]]
		U.check(what + ": aimed at on every side it is seen on", seen.size() >= s[5] and missed.is_empty(),
				"seen on %s of 12, not aimed at on %s" % [seen, missed])
		U.check("... and %.1f degrees outside it" % rad_to_deg(LOW), past.is_empty(), "not on %s" % [past])
		U.check("... pulled and caught", lost.is_empty(), "not from %s" % [lost])


# 6
# the lifts, m: the throat's centre under the floor, room left over it in the throat, none, and none in the fillet
const HIDDEN := [-1.0, -2.5, -3.5, -4.5]
const UNDER := 0.15          # m


func _under_the_floor() -> void:
	var h: Hands.Hand = main.hands.list[1]
	for lift: float in HIDDEN:
		_shape(3.0, 8.0, 1.0, lift)
		var tried := 0
		var wrong := []
		for at: Vector2 in PLACES:
			var toy: BallWorld.Ball = await _set_up(at * (main.space.Rout + 2.0), false)
			for im: Array in _images(h, toy, Vector3.ZERO, 0.05, false):
				var low := INF
				var D := WormholeSpace.combine(h.room, im[0])
				for P: Vector4 in main.space.ray(h.ball.l, h.ball.n, D, im[1], false)[0]:
					low = minf(low, P.z + lift)
				if im[1] > main.hands._range() or low > -1.5 * toy.radius:
					continue
				tried += 1
				_pose(right, HAND, _toward(im[0]))
				await _step(AIM)
				if h.aimed == toy:
					wrong.append("%s, %.1f m off, %.2f m under the floor on the way" % [at, im[1], -low])
		U.check("the throat's centre %.1f m under the floor: no toy taken that the floor hides" % -lift, tried >= PLACES.size() and wrong.is_empty(),
				"%d tried; %s" % [tried, "; ".join(wrong)])
	for c: Array in [["on open ground", 5.0, 1.0, Vector2(14.0, 1.5)], ["through a low throat", 0.0, -1.0, Vector2(-8.0, 3.0)]]:
		_shape(3.0, 8.0, 1.0, c[1])
		var at := Vector3(HAND.x, -UNDER, HAND.z)
		_pose(right, at)
		right.set_input(&"grip", 0.0)
		await _step(2)
		var ball := main.toys.ball_on_floor(c[2], c[3], 0.3, Color.WHITE)
		await _step(1)
		var images := _images(h, ball, Vector3.ZERO, 0.05, false)
		_pose(right, at, _toward(images[0][0]) if images else Basis.IDENTITY)
		main.menu.show_beam(true)
		await _step(AIM)
		var off: float = (h.beam_pts[-1] - main.space.embed(ball.l, ball.n)).length() if h.beam_pts else INF
		main.menu.show_beam(false)
		var got: Array = await _pull(ball, images[0], Vector3.ZERO, Vector2.ZERO, at) if images else [false, -1]
		U.check("a hand %.0f cm under the floor takes a ball %s" % [100.0 * UNDER, c[0]], images and main.space.height(h.ball.l, h.ball.n) < 0.0
				and off < ball.radius and got[0] and got[1] >= 0, "its beam ends %.2f m from the ball, aimed %s, caught %s" % [off, got[0], got[1] >= 0])
