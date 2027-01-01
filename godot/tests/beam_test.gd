extends SceneTree
## What hides a line in the picture, and how a hand's beam looks, in each eye's picture (tests/fake_hmd.gd),
## with foveation off and at its strongest. Exit status 1 on any failure:
##   godot --path . --fixed-fps 60 -s res://tests/beam_test.gd
## The reference is worked out here, by WormholeSpace's own steps, not by the shaders' closed forms:
## along the beam from the hand, each point's direction from the eye is found by Newton's steps from
## the one before (_seen). A picture's difference with the beam and without it is the beam (_changed).
## 1. the beam is one line: every pixel of it lies on that curve, half its width off at most, and
##    all along the curve there is a pixel of it: at the toy it aims at through the throat, past the
##    mouth, along the throat, round it and across it, for hands beside, under and in front of the head
##    A hand that turns slowly takes it along every frame, not in jumps
## 2. it ends at the toy it aims at, else at the floor, as far as a hand aims (PULL_RANGE, the way through the
##    curved zone not counted) or where rays that leave the hand side by side meet again, and up to there it runs to its vanishing point, never back from it.
##    At the toy it ends where, seen from the hand, it passes nearest it, at every frame: also when the
##    hand that locked on it turns, the toy rolls away or the throat changes under them
## 3. a ball in universe B before the beam, seen through the throat's end, hides it; the same ball
##    beyond the beam does not
## 4. so with the field lines, and a ball in the curved zone and one seen straight past the throat's mouth too, each drawn by its own programs,
##    inside a line: its edges are only a part of a pixel. With foveation the eyes look there: elsewhere lines so far off are thinner than its texels
## 5. there too, and in the throat, the lines are over a ball what they are over the floor and the sky: as much of them in every pixel, in no teeth and nowhere torn, and
##    nothing of what is behind the ball

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(450, 495)           # enough for the beam to be a pixel wide far off, as it is in the headset
const EDGE := 1.6                    # pixels: how far off its place a pixel of the line may be (its own half, MSAA)
# _stand: inside the throat by universe B's mouth. From here too the bodies out there are only the
# quad's, and they are as large as they are near: from universe A the throat makes them ten times less
const INSIDE := ["", -3.5, 0.0]
# turned to where the field lines stand: [where the balls are, _stand, in which universe (1 A, -1 B, 0 the throat's cylinder), places in the picture, pixels
# that are the line's to each side of one]. Round the throat the light comes to the lines again and again: the thin ones are further on than where it does first
const LINES := [["in universe B, through the throat,", ["", -4.5, 65.0], -1, 6, 1], ["round the throat", ["", 0.0, 90.0], 0, 3, 3],
		["in universe A, past the mouth,", ["", 9.0, 30.0], 1, 3, 1]]
# (5) [where the lines are, _stand, whether that is in the throat, how large a ball is behind them], how many such places for an eye, and how far beside them the eyes look, in shares of the
# picture's width: there foveation's texels are as wide as a line, and it covers a half of one and a half of the next as often as all of one
const OVER := [["past the mouth", ["", 9.0, 30.0], false, 1.0], ["in the throat", ["", 3.0, 30.0], true, 0.5]]
const OVER_PLACES := 2
const LOOK_ASIDE := 0.2
const OVER_OFF := 10                 # of 255: a pixel's colour may be so far off: each is worked out of five, rounded to one
const FAR_OFF := Vector3(0.0, 0.2, 3.0)   # the room: the other hand, behind the head and pointing back
const PAST := 5e-4                   # of the way to the toy (1.4 cm at 27 m): how much nearer it than the beam's end the path may pass
const ASTRAY := 0.005                # m: how far the beam's points may be off the hand's geodesic
# [what, the body: "start", or the head's l on the axis and its yaw; the hand off the head (room), where it
# points (room; "ring": at the ball of Toys.ring_point), how the beam ends]
const CASES := [
	["at the ball seen through the throat", "start", 0.0, Vector3(0.25, -0.35, -0.35), "ring", "toy"],
	["the same, the hand before the face", "start", 0.0, Vector3(0.05, -0.12, -0.45), "ring", "toy"],
	["into the throat, over the ball", "start", 0.0, Vector3(-0.25, -0.35, -0.35), Vector3(0.03, 0.47, -1.0), "sky"],
	["into the throat, at B's floor", "start", 0.0, Vector3(-0.25, -0.35, -0.35), Vector3(0.03, 0.36, -1.0), "floor"],
	["past the mouth", "start", 0.0, Vector3(0.25, -0.35, -0.35), Vector3(0.5, 0.4, -1.0), "range"],
	["bent round the mouth's rim", "start", 0.0, Vector3(0.25, -0.35, -0.35), Vector3(0.25, 0.4, -1.0), "focus"],
	["at the floor", "start", 0.0, Vector3(0.25, -0.35, -0.35), Vector3(0.05, -0.35, -1.0), "floor"],
	["along the throat from its middle", 0.0, 0.0, Vector3(0.25, -0.35, -0.35), Vector3(0.3, -0.25, -1.0), "floor"],
	["round the throat", 0.0, 90.0, Vector3(0.25, -0.35, -0.35), Vector3(0.0, 0.0, -1.0), "focus"],
	["across the throat", 0.0, 60.0, Vector3(0.25, -0.35, -0.35), Vector3(0.0, -0.1, -1.0), "focus"],
	["across it, the left hand's side", 1.0, -50.0, Vector3(-0.3, -0.3, -0.4), Vector3(0.1, 0.1, -1.0), "focus"],
	["from the mouth's edge into it", 5.0, 0.0, Vector3(0.25, -0.35, -0.35), Vector3(0.0, 0.12, -1.0), "sky"],
	["from universe B back at the mouth", -9.0, 180.0, Vector3(0.25, -0.35, -0.35), Vector3(-0.12, 0.15, -1.0), "range past the zone"]]

var main: Main
var hmd
var left: XRControllerTracker
var right: XRControllerTracker


func _initialize() -> void:
	hmd = U.headset(0, 0.0, SIZE)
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


func _pose(t: XRControllerTracker, p: Vector3, b := Basis.IDENTITY) -> void:
	for pose in [&"grip", &"aim"]:
		t.set_pose(pose, Transform3D(b, p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)


func _run() -> void:
	await _step(6)
	U.check("main runs in XR, both eyes", main.in_xr)
	main.menu.visible = false
	main.menu.strip_on = false
	main.menu.strip.visible = false
	_pose(left, FAR_OFF, Basis.looking_at(Vector3(0.0, -1.0, 1.0)))
	for level in [0, Foveation.LEVELS.size()]:
		main.foveation.set_level(level)
		for c: Array in CASES:
			await _line(c, ", foveation %d" % level)
		await _hidden_beam(", foveation %d" % level)
		if level == 0:
			await _slow_hand()
			await _still_at_it()
		for at: Array in LINES:
			await _hidden_lines(level, at)
		for over: Array in OVER:
			await _lines_over(level, over)
	U.finish(self, hmd, [left, right])


# ---------------------------------------------------------------- the pictures

func _eyes() -> Array:
	var out := []
	for v in 2:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
		img.convert(Image.FORMAT_RGBF)
		out.append(img)
	return out


## The pixels that differ between two pictures: a map, 1 where they do.
func _changed(a: Image, b: Image) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(SIZE.x * SIZE.y)
	var p := a.get_data().to_float32_array()
	var q := b.get_data().to_float32_array()
	for i in out.size():
		var d := absf(p[3 * i] - q[3 * i]) + absf(p[3 * i + 1] - q[3 * i + 1]) + absf(p[3 * i + 2] - q[3 * i + 2])
		out[i] = 1 if d > 0.06 else 0
	return out


## Frames at the same time by the hands' clock: a toy aimed at glows as brightly in every picture.
func _still(n: int) -> void:
	for _k in n:
		main.hands.clock = 100.0
		await process_frame


## Each eye's pixels that something changes: what turns it on, and off.
func _with(on: Callable, off: Callable) -> Array:
	off.call()
	await _still(Hands.AIM_EVERY + 2)
	var without := _eyes()
	on.call()
	await _still(Hands.AIM_EVERY + 2)
	var with := _eyes()
	return [_changed(with[0], without[0]), _changed(with[1], without[1])]


# ---------------------------------------------------------------- the reference

## Eye v's place (l, n) and the room's axes there.
func _eye(v: int) -> Array:
	var head := main.camera.transform
	var hp := main.viewer.head(head.origin.y)
	var off := head.basis * Vector3((v - 0.5) * U.IPD, 0.0, 0.0)
	var D := WormholeSpace.combine(hp[2], off)
	return main.space.geodesic(hp[0], hp[1], D / D.length(), D.length(), hp[2])


## The tangent vector D at the eye whose geodesic, D.length() long, ends at the point C of R^4: Newton's
## steps from D. Null where they do not come together.
func _seen(eye: Array, C: Vector4, D: Vector4) -> Variant:
	var sp := main.space
	var f: Array = eye[2]
	var x := BallWorld.to_body(f, D)
	for _it in 12:
		var V := WormholeSpace.combine(f, x)
		var g := sp.geodesic(eye[0], eye[1], V / V.length(), V.length(), [])
		var E := sp.embed(g[0], g[1])
		if (C - E).length() < 1e-4:
			return V
		var e := sp.project(g[0], g[1], C - E)
		var J := Basis()
		var h := 1e-4 * maxf(x.length(), 0.1)
		for k in 3:
			var y := x
			y[k] += h
			var W := WormholeSpace.combine(f, y)
			var q := sp.geodesic(eye[0], eye[1], W / W.length(), W.length(), [])
			J[k] = BallWorld.to_body(_tangents(g[1]), sp.project(g[0], g[1], sp.embed(q[0], q[1]) - E)) / h
		if absf(J.determinant()) < 1e-9:
			return null
		x += (J.inverse() * BallWorld.to_body(_tangents(g[1]), e)).limit_length(0.5 * x.length() + 0.1)
	return null


## Three orthonormal tangent vectors at the point of direction n: along l, up the sphere of directions and across.
static func _tangents(n: Vector3) -> Array:
	var u := Vector3(0.0, 0.0, 1.0) - n.z * n
	if u.length() < 0.1:
		u = Vector3(1.0, 0.0, 0.0) - n.x * n
	u = u.normalized()
	var w := n.cross(u)
	return [Vector4(1.0, 0.0, 0.0, 0.0), Vector4(0.0, u.x, u.y, u.z), Vector4(0.0, w.x, w.y, w.z)]


## Where a direction D at the eye is in its picture, in pixels; null behind it.
func _pixel(eye: Array, D: Vector4) -> Variant:
	var d := main.camera.transform.basis.inverse() * BallWorld.to_body(eye[2], D)
	if d.z > -1e-3 * d.length():
		return null
	var f := U.FRUSTUM_0
	return Vector2((d.x / -d.z - f.x) / (f.y - f.x) * SIZE.x, (f.w - d.y / -d.z) / (f.w - f.z) * SIZE.y)


## The direction at the eye through a pixel's centre (a unit tangent vector).
func _through(eye: Array, p: Vector2) -> Vector4:
	return WormholeSpace.combine(eye[2], main.camera.transform.basis * _toward(p))


## And in the head's space.
static func _toward(p: Vector2) -> Vector3:
	var f := U.FRUSTUM_0
	return Vector3(f.x + p.x / SIZE.x * (f.y - f.x), f.w - p.y / SIZE.y * (f.w - f.z), -1.0).normalized()


## The hand's beam as the eye sees it, by the points Hands gave: [pixel or null, the direction with the
## light's way as its length, the half width in pixels] each.
func _curve(eye: Array, pts: PackedVector4Array, radii: PackedFloat32Array) -> Array:
	var out := []
	var D := main.space.project(eye[0], eye[1], pts[0] - main.space.embed(eye[0], eye[1]))
	for k in pts.size():
		var at := main.space.point_of(pts[k])       # the beam's points are on chords, a hair off the space
		var got: Variant = _seen(eye, main.space.embed(at[0], at[1]), D)
		if got == null:
			return []
		# the next one's first guess: as far on as from the last
		D = 2.0 * (got as Vector4) - (out[k - 1][1] if k > 0 else got)
		var w: float = radii[k] / (got as Vector4).length() * SIZE.x / (U.FRUSTUM_0.y - U.FRUSTUM_0.x)
		var p: Variant = _pixel(eye, got)
		if p != null:
			# pixels a radian: the picture is flat, more off its middle
			w *= 1.0 + ((p as Vector2) / Vector2(SIZE) * 2.0 - Vector2.ONE).length_squared()
		out.append([p, got, w])
	return out


static func _to_segment(p: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	return (p - a - clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-12), 0.0, 1.0) * ab).length()


# ---------------------------------------------------------------- 1, 2

## Nothing in the picture but the curved space, the ball of Toys.ring_point and the hand.
func _bare() -> void:
	main.toys.spawn()
	var w := main.toys.world
	var ring := w.balls[3]
	w.balls.clear()
	w.balls.append(ring)
	w.cubes.clear()
	main.renderer.show_scene(false)


func _stand(c: Array) -> void:
	if c[1] is String:
		main.place(main.START_POS, main.START_FORWARD)
		main.set_fall(true)
	else:
		main.set_fall(false)
		main.place_on_axis(c[1], c[2])


## How far the points stray from the geodesic hand h points along (dir in the room): each to the
## geodesic's point nearest it, looked for about as far along as it is itself.
func _astray(h: Hands.Hand, dir: Vector3, pts: PackedVector4Array) -> float:
	var sp := main.space
	var D := WormholeSpace.combine(h.room, dir)
	var on := []
	for P in pts:
		var q := sp.point_of(P)       # the points are on chords, up to centimetres off the space: as drawn
		on.append(sp.embed(q[0], q[1]))
	var off := func(k: int, s: float) -> float:
		var g := sp.geodesic(h.ball.l, h.ball.n, D, s, [])
		return (sp.embed(g[0], g[1]) - on[k]).length()
	var worst := 0.0
	var s := 0.0
	for k in range(1, pts.size()):
		# chords fall short of their arcs, so it is a little farther on
		var lo := s + 0.9 * (pts[k] - pts[k - 1]).length()
		var hi := s + 1.1 * (pts[k] - pts[k - 1]).length() + 0.02
		for _it in 24:
			var a := lo + 0.382 * (hi - lo)
			var b := lo + 0.618 * (hi - lo)
			if off.call(k, a) < off.call(k, b):
				hi = b
			else:
				lo = a
		s = 0.5 * (lo + hi)
		worst = U.worst(worst, off.call(k, s))
	return worst


## The room's direction from hand h to the ball of Toys.ring_point: looked for from that of the
## throat's middle, as long as the way there.
func _to_ring(h: Hands.Hand) -> Vector3:
	var ball: BallWorld.Body = main.toys.world.balls[0]
	var D: Vector4 = _seen([h.ball.l, h.ball.n, h.room], main.space.embed(ball.l, ball.n),
			Vector4(-1.0, 0.0, 0.0, 0.0) * (h.ball.l - ball.l))
	return BallWorld.to_body(h.room, D).normalized()


func _line(c: Array, suffix: String) -> void:
	_bare()
	if c[5] != "toy":
		main.toys.world.balls.clear()
	_stand(c)
	await _step(2)
	var head := main.camera.transform.origin
	var at: Vector3 = head + c[3]
	_pose(right, at)
	await _step(2)
	var h: Hands.Hand = main.hands.list[1]
	var dir := Vector3.FORWARD
	if c[4] is String:
		dir = _to_ring(h)
	else:
		dir = (c[4] as Vector3).normalized()
	_pose(right, at, Basis.looking_at(dir))
	var name: String = c[0] + suffix
	var seen: Array = await _with(main.menu.show_beam.bind(true), main.menu.show_beam.bind(false))
	var pts := h.beam_pts
	if not U.check(name + ": a beam", pts.size() > 2, "%d points" % pts.size()):
		return
	var last := pts[pts.size() - 1]
	var length := 0.0
	for k in pts.size() - 1:
		length += (pts[k + 1] - pts[k]).length()
	var astray := _astray(h, dir, pts)
	U.check(name + ": along the hand's geodesic", astray < ASTRAY, "%.4f m off it at most" % astray)
	var ok := false
	var through := Hands.PULL_RANGE + 2.0 * main.space.L
	match c[5]:
		"toy": ok = h.aimed == main.toys.world.balls[0] and (last - main.space.embed(h.aimed.l, h.aimed.n)).length() < 0.1
		"sky": ok = h.aimed == null and last.w < 0.0 and length > through - 0.4    # its chords fall short of it
		"range": ok = h.aimed == null and absf(length - Hands.PULL_RANGE) < 0.2
		"range past the zone": ok = h.aimed == null and absf(length - through) < 0.2
		"floor": ok = h.aimed == null and absf(last.z + main.space.lift) < 1e-3
		"focus": ok = h.aimed == null and length < Hands.PULL_RANGE - 1.0 and last.z > -main.space.lift + 0.01
	U.check("%s: ends at the %s" % [name, c[5]], ok, "%.2f m long, %.2f m over the floor, aimed %s" % [length, last.z + main.space.lift, h.aimed])
	for v in 2:
		var eye := _eye(v)
		var curve := _curve(eye, pts, h.beam_r)
		var what := "%s, the %s eye" % [name, "left" if v == 0 else "right"]
		if not U.check(what + ": the reference found", not curve.is_empty()):
			continue
		_compare(what, seen[v], curve, eye)
		# no two rays from the eye's sides may have to part to follow it: beside the hand the beam's own
		# direction carried to the eye is where it goes, and its angle from there only falls
		var D := WormholeSpace.combine(h.room, dir)
		var to := BallWorld.to_body(eye[2], WormholeSpace.combine(eye[2], BallWorld.to_body(h.room, D))).normalized()
		var worst := 0.0
		var least := INF
		for e: Array in curve:
			var a := BallWorld.to_body(eye[2], e[1]).angle_to(to)
			least = minf(least, a)
			worst = U.worst(worst, a - least)
		U.check(what + ": it runs to its vanishing point and not back", h.aimed != null or worst < deg_to_rad(6.0),
				"%.1f degrees back at most, %.1f from it at the nearest" % [rad_to_deg(worst), rad_to_deg(least)])


## The picture's changed pixels against the reference: all on the curve, all of the curve there where
## nothing hides it.
func _compare(what: String, map: PackedByteArray, curve: Array, eye: Array) -> void:
	var count := 0
	var off := 0
	var farthest := 0.0
	var segs := []
	for k in curve.size() - 1:
		if curve[k][0] != null and curve[k + 1][0] != null:
			segs.append([curve[k][0], curve[k + 1][0], maxf(curve[k][2], curve[k + 1][2])])
	for y in SIZE.y:
		for x in SIZE.x:
			if map[y * SIZE.x + x] == 0:
				continue
			count += 1
			var p := Vector2(x + 0.5, y + 0.5)
			var over := INF
			for s: Array in segs:
				over = minf(over, _to_segment(p, s[0], s[1]) - s[2])
			farthest = U.worst(farthest, over)
			if not over <= EDGE:
				off += 1
	# a place a pixel along the curve, but where the hand's ball is in the picture
	var gone := 0
	var looked := 0
	var along := 0.0
	var next := 0.0
	var hand := BallWorld.to_body(eye[2], curve[0][1])
	var ball := asin(Hands.RADIUS / hand.length()) + 2.0 / SIZE.x      # its angle, and a pixel
	for k in curve.size() - 1:
		if curve[k][0] == null or curve[k + 1][0] == null:
			continue
		var from: Vector2 = curve[k][0]
		var step: Vector2 = curve[k + 1][0] - from
		var length := step.length()
		while next < along + length:
			var t := (next - along) / length
			next += 1.0
			var p := from + t * step
			if BallWorld.to_body(eye[2], (curve[k][1] as Vector4).lerp(curve[k + 1][1], t)).angle_to(hand) < ball \
					or p.x < 2.0 or p.y < 2.0 or p.x > SIZE.x - 2.0 or p.y > SIZE.y - 2.0:
				continue
			looked += 1
			var near := false
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					near = near or map[(int(p.y) + dy) * SIZE.x + int(p.x) + dx] == 1
			if not near:
				gone += 1
		along += length
	U.check(what + ": every pixel of it on the line the eye should see", count > 0 and off == 0,
			"%d pixels, %d off it, the farthest %.1f px past its edge" % [count, off, farthest])
	# its last pixels may be inside the toy it ends in
	U.check(what + ": and all of that line there", looked > 100 and gone <= 3, "%d of %d pixels along it without it" % [gone, looked])


# 1
## A tenth of a degree a frame, through the throat: the path is the hand's own at each frame.
func _slow_hand() -> void:
	_stand(CASES[2])
	main.menu.show_beam(true)
	var at: Vector3 = main.camera.transform.origin + CASES[2][3]
	var h: Hands.Hand = main.hands.list[1]
	var worst := 0.0
	for k in 12:
		var dir := (CASES[2][4] as Vector3).normalized().rotated(Vector3.UP, deg_to_rad(0.1 * k))
		_pose(right, at, Basis.looking_at(dir))
		await _step(2 if k == 0 else 1)
		if k > 0:
			worst = U.worst(worst, _astray(h, -h.input.aim.basis.z, h.beam_pts))
	U.check("a hand turning by 0.1 degrees a frame: the beam along its geodesic at every one", worst < ASTRAY, "%.4f m off it at most" % worst)
	main.menu.show_beam(false)


# 2
func _still_at_it() -> void:
	for locked in [false, true]:
		for what: String in ["the hand turned 1 degree", "the ball rolled 4 m off", "the throat from 8 to 12 m",
				"the throat from 8 to 80 m"]:
			_bare()
			_stand(CASES[0])
			await _step(2)
			var at: Vector3 = main.camera.transform.origin + CASES[0][3]
			_pose(right, at)
			main.menu.show_beam(true)
			await _step(2)
			var h: Hands.Hand = main.hands.list[1]
			var dir := _to_ring(h)
			_pose(right, at, Basis.looking_at(dir))
			await _step(2 * Hands.AIM_EVERY)
			var ball: BallWorld.Body = main.toys.world.balls[0]
			var name := "the hand %s a ball, then %s" % ["locked on" if locked else "at", what]
			U.check(name + ": at it before", h.aimed == ball)
			if locked:
				right.set_input(&"grip", 1.0)
				await _step(1)
			match what[4]:
				"h": dir = dir.rotated(Vector3.UP, deg_to_rad(1.0))
				"b":
					var p := main.space.point_from_chart(-1.0, main.space.chart_position(ball.l, ball.n) - Vector3(4.0, 0.0, 0.0))
					ball.l = p[0]
					ball.n = p[1]
				"t": main.set_length(float(what.split(" ")[5]))
			_pose(right, at, Basis.looking_at(dir))
			await _step(1)
			# the very next frame, and as it stays; a hand may also have let it be: then the beam is at none
			for wait in [0, 2 * Hands.AIM_EVERY]:
				await _step(wait)
				var ends := _ends(h, dir) if h.aimed else [0.0, 0.0]
				U.check("%s: %d frames later the beam ends where it passes nearest the ball%s" % [name, wait + 1,
						"" if h.aimed else " (the hand is at none)"], ends[0] - ends[1] < PAST,
						"%.4f of the way to it off it, the path %.4f at least" % ends)
			right.set_input(&"grip", 0.0)
			main.menu.show_beam(false)
			main.set_length(Main.LENGTH)
			await _step(2)


## How far off the toy hand h aims at its beam ends, for the way there: as far off as the hand sees
## it. And the least of that along the geodesic the hand points along (dir in the room): its points
## every centimetre, the beam's end taken for the nearest of them.
func _ends(h: Hands.Hand, dir: Vector3) -> Array:
	var C := main.space.embed(h.aimed.l, h.aimed.n)
	var E: Vector4 = h.beam_pts[h.beam_pts.size() - 1]
	var r := main.space.ray(h.ball.l, h.ball.n, WormholeSpace.combine(h.room, dir), Hands.PULL_RANGE + WormholeSpace.LENGTH_MAX)
	var here := INF
	var off := INF
	var least := INF
	for k in r[0].size() - 1:
		var length: float = r[1][k + 1] - r[1][k]
		for j in range(1, ceili(length / 0.01) + 1):
			var x := minf(0.01 * j, length)
			var P: Vector4 = (r[0][k] as Vector4).lerp(r[0][k + 1], x / length)
			var seen: float = (P - C).length() / (r[1][k] + x)
			least = minf(least, seen)
			if (P - E).length() < here:
				here = (P - E).length()
				off = seen
	return [off, least]


# ---------------------------------------------------------------- 3, 4

## A ball of radius r round the point the light from the eye through pixel p comes from, way m off:
## put into the world's place of its last ball, kept where it is.
func _ball_on(eye: Array, D: Vector4, way: float, r: float) -> BallWorld.Ball:
	var g := main.space.geodesic(eye[0], eye[1], D, way, [])
	var w := main.toys.world
	w.balls.clear()
	w.cubes.clear()
	var b := w.add(g[0], g[1], Vector4.ZERO, r, Color(0.1, 0.5, 0.15))
	b.held = &"test"
	return b


# 3
func _hidden_beam(suffix: String) -> void:
	_bare()
	main.toys.world.balls.clear()
	_stand(INSIDE)
	await _step(2)
	_pose(right, main.camera.transform.origin + Vector3(0.25, -0.35, -0.35), Basis.looking_at(Vector3(0.0, 0.1, -1.0)))
	main.menu.show_beam(true)
	await _step(Hands.AIM_EVERY + 2)
	var h: Hands.Hand = main.hands.list[1]
	var pts := h.beam_pts
	var radii := h.beam_r
	for v in 2:
		var eye := _eye(v)
		var curve := _curve(eye, pts, radii)
		# a point of it well inside universe B, and the ball round it in this eye's picture
		var k := 0
		while k < pts.size() - 1 and not (pts[k].w < -main.space.h + 1e-4 and (curve[k][1] as Vector4).length() > 9.0):
			k += 1
		var D: Vector4 = curve[k][1]
		var p: Vector2 = curve[k][0]
		for d in [-2.0, 2.0]:
			_ball_on(eye, D.normalized(), D.length() + d, 0.5)
			var seen: Array = await _with(main.menu.show_beam.bind(true), main.menu.show_beam.bind(false))
			var there := 0
			for dy in [-1, 0, 1]:
				for dx in [-1, 0, 1]:
					there = maxi(there, seen[v][(int(p.y) + dy) * SIZE.x + int(p.x) + dx])
			U.check("a ball in universe B 2 m %s the beam %s it, the %s eye%s" % ["before" if d < 0.0 else "beyond",
					"hides" if d < 0.0 else "does not hide", "left" if v == 0 else "right", suffix], (there == 0) == (d < 0.0),
					"%s there" % ["only the ball", "the beam"][there])
	main.menu.show_beam(false)
	main.hands.empty()
	main.toys.spawn()


# 4
func _hidden_lines(level: int, at: Array) -> void:
	var suffix := ", foveation %d" % level
	var side: int = at[2]
	var wide := range(-at[4], at[4] + 1)
	_bare()
	main.foveation.set_level(0)
	main.toys.world.balls.clear()
	_stand(at[1])
	await _step(2)
	var seen: Array = await _with(main.set_gravity_view.bind(2), main.set_gravity_view.bind(1))
	var sp := main.space
	for v in 2:
		var eye := _eye(v)
		# the lines stand on the surface n.x = 0: where the light through each of their pixels first crosses it
		var spots := []
		for y in range(4, SIZE.y - 4):
			for x in range(4, SIZE.x - 4):
				if spots.size() >= at[3] or wide.any(func(dy: int) -> bool: return wide.any(func(dx: int) -> bool: return seen[v][(y + dy) * SIZE.x + x + dx] == 0)):
					continue
				var D := _through(eye, Vector2(x + 0.5, y + 0.5))
				var way := _crossing(eye, D)
				if way <= 0.0:
					continue
				var there := [way - 0.9, way + 0.9].all(func(s: float) -> bool:
					var l: float = sp.geodesic(eye[0], eye[1], D, s, [])[0]
					return side * l > sp.L + 0.31 if side != 0 else absf(l) < sp.Lc)
				if there and spots.all(func(s: Array) -> bool: return (s[0] as Vector2).distance_to(Vector2(x, y)) > 12.0):
					spots.append([Vector2(x, y), D, way])
		U.check("field lines seen %s the %s eye%s" % [at[0], "left" if v == 0 else "right", suffix], spots.size() >= 3, "%d places" % spots.size())
		main.foveation.set_level(level)
		for d in [-0.9, 0.9]:
			var right_ := 0
			for s: Array in spots:
				hmd.gaze = _toward(s[0]) if level > 0 else Vector3.ZERO
				_ball_on(eye, s[1], s[2] + d, 0.3)
				var map: Array = await _with(main.set_gravity_view.bind(2), main.set_gravity_view.bind(1))
				var q: Vector2 = s[0]
				if (map[v][int(q.y) * SIZE.x + int(q.x)] == 0) == (d < 0.0):
					right_ += 1
				else:
					print("  wrong at ", q, ", the line's way ", s[2])
			U.check("a ball %s 0.9 m %s the field lines %s them, the %s eye%s" % [at[0], "before" if d < 0.0 else "beyond",
					"hides" if d < 0.0 else "does not hide", "left" if v == 0 else "right", suffix], right_ == spots.size() and right_ > 0,
					"at %d of %d places" % [right_, spots.size()])
		hmd.gaze = Vector3.ZERO
	main.set_gravity_view(0)
	main.hands.empty()
	main.toys.spawn()


## The light's way to where the ray D of the eye first crosses the surface n.x = 0; 0: nowhere in 40 m.
func _crossing(eye: Array, D: Vector4) -> float:
	var ways := _crossings(eye, D)
	return ways[0] if not ways.is_empty() else 0.0


## And to all such places in those 40 m.
func _crossings(eye: Array, D: Vector4) -> Array[float]:
	var out: Array[float] = []
	var r := main.space.ray(eye[0], eye[1], D, 40.0)
	var pts: Array = r[0]
	var lens: Array = r[1]
	for k in pts.size() - 1:
		var a: float = pts[k].x
		var b: float = pts[k + 1].x
		if a * b < 0.0:
			out.append(lens[k] + (lens[k + 1] - lens[k]) * a / (a - b))
	return out


# 5
## What a line brings to a pixel, L, and how much of it it covers, c, are the same over anything: (1 - c) B + L. So two balls of colours B and the pictures without lines say what it has to be over what is
## behind them.
func _lines_over(level: int, over: Array) -> void:
	var in_throat: bool = over[2]
	var radius: float = over[3]
	_bare()
	main.foveation.set_level(0)
	main.toys.world.balls.clear()
	_stand(over[1])
	await _step(2)
	var lines: Array = await _with(main.set_gravity_view.bind(2), main.set_gravity_view.bind(1))
	main.foveation.set_level(level)
	var sp := main.space
	for v in 2:
		var eye := _eye(v)
		var from: float = signf(sp.embed(eye[0], eye[1]).x)
		var places := []                   # [where in the picture, the ray there, how far a ball wholly past the surface n.x = 0, where the lines are]
		for y in range(SIZE.y / 4, 3 * SIZE.y / 4, 8):
			for x in range(SIZE.x / 8, 7 * SIZE.x / 8):
				var at := Vector2(x + 0.5, y + 0.5)
				if places.size() == OVER_PLACES or lines[v][y * SIZE.x + x] == 0 or places.any(func(q: Array) -> bool: return at.distance_to(q[0]) < 0.2 * SIZE.x):
					continue
				var D := _through(eye, at)
				var ways := _crossings(eye, D)
				if ways.size() != 1:        # (a ball hides the lines where the light comes to them again: what is behind it has them)
					continue
				var way: float = ways[0]
				while way < 30.0:
					var g := sp.geodesic(eye[0], eye[1], D, way, [])
					if absf(g[0]) > sp.Lc - radius if in_throat else g[0] < sp.L + 2.0 * radius:
						break
					if -from * sp.embed(g[0], g[1]).x > radius + 0.1:
						places.append([at, D, way])
						break
					way += 0.1
		U.check("there are field lines %s, the %s eye, foveation %d" % [over[0], "left" if v == 0 else "right", level], places.size() == OVER_PLACES, "%d places" % places.size())
		for q: Array in places:
			var at: Vector2 = q[0]
			hmd.gaze = _toward(at + Vector2(LOOK_ASIDE * SIZE.x, 0.0))
			var seen := []                 # [without the lines, with them] of nothing, of a dark ball and of a light one
			for colour: float in [-1.0, 0.03, 0.6]:
				main.toys.world.balls.clear()
				if colour > 0.0:
					_ball_on(eye, q[1], q[2], radius).color = Color(colour, colour, colour)
				for view in [1, 2]:
					main.set_gravity_view(view)
					await _still(Hands.AIM_EVERY + 2)
					seen.append(_linear(_eyes()[v]))
			var ball := 0
			var lined := 0
			var off := 0
			var worst := 0.0
			for y in range(1, SIZE.y - 1):
				for x in range(1, SIZE.x - 1):
					# (not at its outline, where it is a part of a pixel)
					var k := y * SIZE.x + x
					if not [0, -1, 1, -SIZE.x, SIZE.x].all(func(d: int) -> bool: return seen[4][k + d].y - seen[2][k + d].y > 0.1):
						continue
					ball += 1
					var left: float = clampf((seen[5][k].y - seen[3][k].y) / (seen[4][k].y - seen[2][k].y), 0.0, 1.0)
					var want: Vector3 = seen[3][k] + left * (seen[0][k] - seen[2][k])
					var wrong := 0.0
					var line := 0.0
					for i in 3:
						var is_ := _shown(seen[1][k][i])
						wrong = maxf(wrong, absf(_shown(want[i]) - is_))
						line = maxf(line, absf(_shown(seen[2][k][i]) - _shown(seen[3][k][i])))
					lined += int(line > 2 * OVER_OFF)
					off += int(wrong > OVER_OFF)
					worst = maxf(worst, wrong)
			var what := "over a ball %s at %s, the %s eye, foveation %d" % [over[0], at.floor(), "left" if v == 0 else "right", level]
			U.check("field lines are seen " + what, ball > 500 and lined > 50, "%d of %d pixels" % [lined, ball])
			U.check("... and are there what they are over what is behind it", off == 0, "%d pixels of another colour, by up to %.0f of 255" % [off, worst])
	hmd.gaze = Vector3.ZERO
	main.set_gravity_view(0)
	main.hands.empty()
	main.toys.spawn()


func _linear(img: Image) -> PackedVector3Array:
	var q := img.get_data().to_float32_array()
	var out := PackedVector3Array()
	for i in range(0, q.size(), 3):
		var c := Color(q[i], q[i + 1], q[i + 2]).srgb_to_linear()
		out.append(Vector3(c.r, c.g, c.b))
	return out


func _shown(x: float) -> float:
	return 255.0 * Color(clampf(x, 0.0, 1.0), 0.0, 0.0).linear_to_srgb().r
