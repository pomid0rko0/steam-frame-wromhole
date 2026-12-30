extends SceneTree
## Grabbing and throwing balls and cubes with the controllers' grips, through the code path the
## headset uses: the simulated headset (tests/fake_hmd.gd) and two controller trackers whose grip
## poses and inputs the test sets by the action names of openxr_action_map.tres. Run with
## --fixed-fps 60 under a display (xvfb-run: it looks at the left eye's picture); exit status 1
## on any failure:
##   godot --path . --fixed-fps 60 -s res://tests/grab_test.gd
## 1. each hand is a ball on the curved space, where the controller's grip is; the renderer gets
##    them, and the left eye sees the hand's ball where it is; a small ball just in front of the
##    eye, toward the corner of a wide frustum, is drawn (the near plane lies farther along a
##    corner ray)
## 2. near a ball the hand turns green; the grip takes the ball, which follows the hand
## 3. let go while the hand moves, the ball flies off with the hand's velocity: along a line,
##    and along an arc (no lag: the direction right)
## 4. left X with the grip closed: a new cube in the left hand; it turns with the hand, and let go
##    it spins as the hand turned and moves as the hand did (not with the wrist's turn times its
##    lever to the cube's centre)
## 5. right B with the grip closed: a new ball in the right hand; the left hand takes it over
## 6. the hand pushes a ball and a cube it meets, softly (one pressed into the floor is not flung);
##    a held ball pushes a ball
## 7. a half-open grip keeps holding, more open lets go; a hand that loses its tracking leaves its
##    ball in the air, at rest (a ball set on it is not flung), and let go then it falls from rest
## 8. while the speed check holds the viewer, the hands are not drawn and grab nothing, B and X
##    make nothing; while the menu is open, B, X and the D-pad down make nothing either (the B
##    that closes it neither), A does not reset; the D-pad down makes a cube as X does; A puts
##    everything back and empties the hands
## 9. hovering in the middle of the throat: the hand is a head-to-hand geodesic away, the held ball
##    keeps its offset in the hand's axes through the curved space, and leaves the hand smoothly
## 10. from the start, a ball thrown up into the mouth ends up in universe B
## 11. a ball held with the hand inside it, lowered onto the floor under the mouth and let go with
##     the hand still: it is set down at rest, the hand that let it go does not push it, and gravity
##     rolls it away from under the mouth by itself
## 13. the throat's length changes as the menu changes it (the stick held: smoothly, A: at once):
##     thrown while it stretches, the ball leaves with the hand's velocity as in 3; let go by a still
##     hand, wherever the body is, it is set down at rest
## 14. SteamVR takes the input away (its button held, the dashboard open): OpenXR reports neither poses
##     nor grips, long before the session's event says so or not at all. The hands keep their toys
##     until the grips are heard again, in whatever order it all comes, and then hold on or let go as
##     the grips are
## 15. a hand that opens out of the cameras' sight lets go in the same frame; one whose controller was
##     switched off, or whose pose comes and goes, lets go some seconds later
## 16. the grip alone leaps from full to 0, or goes a frame after the pose: the hand, still or moving, keeps
##     its toy if the grip is soon back; if not, the toy leaves soon with the velocity it had at the leap.
##     The presses of SteamVR's button and the releases of a session on the Frame: none lets go, all let go
## 17. the log says when the pose and the grip went and for how long, whichever goes first; and with what
##     speed a hand let go, with what speed it began to open, and how high above the floor or a toy
## 18. a ball let go by a still hand, on the floor or a little above it, stays there whichever way the hand
##     then leaves, also jerked as it opens, also one that has just brought it. A hand that comes back
##     pushes it, and one it was tossed from catches it on the palm. A cube is not set spinning either
## 19. a hand that moves rolls, tosses or sets adrift its toy with its own velocity, however slow: no speed at
##     which the toy's jumps
## 12. both hands hold the oldest toys, then demo throws fill and overfill the world

const U := preload("res://tests/util.gd")
const SIZE := 160                    # each eye's picture
const FRUSTUM := U.FRUSTUM_0         # util.gd's headset, case 0
const IPD := U.IPD
const HEAD := U.HEAD_0
var main: Main
var spawned: Array                   # [balls, cubes] the demo's spawn makes
var hmd
var left: XRControllerTracker
var right: XRControllerTracker
var opening := []                    # the hands' trackers (_open)


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	left = U.controller(&"left_hand")
	right = U.controller(&"right_hand")
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.demo = false
	root.add_child(main)
	_run()


## Continue where a frame is about to be drawn, with everything as it will be seen. After that the
## toys are already on their way to the next one (Main._drawn).
func _step(n := 1) -> void:
	for _k in n:
		await RenderingServer.frame_pre_draw
		for t in opening:
			t.set_input(&"grip", 0.0)
		opening.clear()


## The hand opens as a real one does: for a frame its grip is seen on the way to 0. A grip that leaps there is
## believed later (_grip_alone).
func _open(t: XRControllerTracker) -> void:
	t.set_input(&"grip", 0.3)
	opening.append(t)


## A hand's grip pose in the room; untracked, the controller has lost it (as Godot's OpenXR
## reports a pose without tracking: the tracker's pose invalidated).
func _pose(t: XRControllerTracker, p: Vector3, b := Basis.IDENTITY, tracked := true) -> void:
	if tracked:
		t.set_pose(&"grip", Transform3D(b, p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	else:
		t.invalidate_pose(&"grip")


## The room against chart A at the start (feet at Main.START_POS, facing -x: START_FORWARD; the head
## above the room's origin): right is +y, up +z, back +x.
static func _chart(p: Vector3) -> Vector3:
	return Vector3(Main.START_POS.x + p.z, p.x, p.y)


static func _play(c: Vector3) -> Vector3:
	return Vector3(c.y, c.z, c.x - Main.START_POS.x)


static func _chart_dir(v: Vector3) -> Vector3:
	return Vector3(v.z, v.x, v.y)


func _at(b: BallWorld.Body) -> Vector3:
	return main.space.chart_position(b.l, b.n)


func _vel(b: BallWorld.Body) -> Vector3:
	return WormholeSpace.vector_to_chart(signf(b.l), b.n, b.U)


func _hand(i: int) -> Hands.Hand:
	return main.hands.list[i]


func _ball_at(c: Vector3, radius: float) -> BallWorld.Ball:
	var p: Array = main.space.point_from_chart(1.0, c)
	return main.toys.world.add(p[0], p[1], Vector4.ZERO, radius, Color(0.9, 0.2, 0.2))


func _clear() -> void:
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()


## The hands' colours the renderer got (the balls of the hands' radius).
func _hand_colors() -> Array:
	var out := []
	var col: PackedVector4Array = main.renderer.ball_col
	for k in col.size():
		if absf(col[k].w - Hands.RADIUS) < 1e-6:
			out.append(Color(col[k].x, col[k].y, col[k].z))
	return out


func _left_eye() -> Image:
	var img: Image = RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), 0)
	img.convert(Image.FORMAT_RGB8)
	return img


func _run() -> void:
	await _step(3)
	U.check("main runs in XR, so it reads the controllers", main.in_xr, "in_xr %s" % main.in_xr)
	main.menu.visible = false        # it follows the head: in every view
	spawned = [main.toys.world.balls.size(), main.toys.world.cubes.size()]
	U.check("the demo's toys are there", spawned == [Toys.BALLS_A.size() + 1, Toys.CUBES_A.size() + 1], str(spawned))
	_clear()
	# a grip that is a button knows but 0 and 1: its 0 is believed at once
	var ball := await _hold_ball()
	right.set_input(&"grip", 0.0)
	await _step(1)
	U.check("a grip that is a button lets go at once", ball != null and ball.held == &"", "held by '%s'" % (ball.held if ball else &"nothing"))
	_clear()
	# as on the Frame, the grips have values between 0 and 1, and the game knows it (Controls.Hearing.analog)
	for t in [left, right]:
		t.set_input(&"grip", 0.5)
	await _step(1)
	for t in [left, right]:
		t.set_input(&"grip", 0.0)
	await _step(1)
	await _hands()
	await _near_eye()
	await _grab_and_throw()
	await _cube_and_spin()
	await _hand_over()
	await _capacity()
	await _pushes()
	await _grip_and_tracking()
	await _hold_and_reset()
	await _throat()
	await _into_b()
	await _set_down()
	await _length_changes()
	main.xr_view.render_target_update_mode = SubViewport.UPDATE_DISABLED    # no picture is looked at below: three minutes less
	await _dashboard()
	await _unseen()
	await _grip_alone()
	await _log()
	await _stays()
	await _slow()
	main.xr_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	U.finish(self, hmd, [left, right])


# 1
func _hands() -> void:
	var pr := Vector3(0.15, 1.45, -0.4)
	var pl := Vector3(-0.2, 1.1, -0.35)
	_pose(right, pr)
	_pose(left, pl)
	await _step(3)
	var hr := _hand(1)
	var hl := _hand(0)
	var ok := hr.on and hl.on
	var detail := ""
	if ok:
		var cr: Vector3 = main.space.chart_position(hr.ball.l, hr.ball.n)
		var cl: Vector3 = main.space.chart_position(hl.ball.l, hl.ball.n)
		ok = cr.distance_to(_chart(pr)) < 1e-4 and cl.distance_to(_chart(pl)) < 1e-4
		detail = "right at %s (%s), left at %s (%s)" % [cr, _chart(pr), cl, _chart(pl)]
	U.check("each hand where its grip is, on the curved space", ok, detail)
	var nb: int = main.renderer.ball_col.size()
	U.check("the renderer draws both hands", nb == 2, "balls drawn %d (2)" % nb)
	# the left eye's picture with the right hand and without it
	var with_hand := _left_eye()
	_pose(right, pr, Basis.IDENTITY, false)
	await _step(3)
	U.check("a hand that loses its tracking is not drawn", main.renderer.ball_col.size() == 1,
			"balls drawn %d" % main.renderer.ball_col.size())
	var without := _left_eye()
	var sum := Vector2.ZERO
	var count := 0
	var hue := Vector3.ZERO
	for y in SIZE:
		for x in SIZE:
			var a := with_hand.get_pixel(x, y)
			var b := without.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.1:
				sum += Vector2(x + 0.5, y + 0.5)
				count += 1
				hue += Vector3(a.r, a.g, a.b)
	# where the left eye sees the hand's centre (the eye IPD / 2 to the left of the head)
	var d := pr - (HEAD - Vector3(0.5 * IPD, 0.0, 0.0))
	var want := Vector2((d.x / -d.z + 1.0) * 0.5 * SIZE, (1.0 - d.y / -d.z / FRUSTUM.w) * 0.5 * SIZE)
	var got := sum / maxf(count, 1)
	# the disc: the ball's angular radius in pixels across and (a taller frustum) down
	var rx: float = Hands.RADIUS / d.length() * 0.5 * SIZE
	var area := PI * rx * rx / FRUSTUM.w
	U.check("the left eye sees the hand's ball where the hand is", count > 0 and got.distance_to(want) < 2.0
			and count > 0.6 * area and count < 2.0 * area,
			"centre of the changed pixels %s, expected %s; %d pixels (a disc of about %.0f)" % [got, want, count, area])
	hue /= maxf(count, 1)
	U.check("an empty hand is grey-blue", hue.z > hue.x, "mean colour %s" % hue)
	_pose(right, pr)
	await _step(2)


# 1
## A frustum wider than this test's (tangents 1.8, 61 degrees, its corner 69 degrees off the axis)
## and a ball of radius 5 mm 3 cm in front of the left eye toward its corner: 1.2 cm along the view
## axis, beyond the near plane (Main.NEAR), which lies 2.5 cm from the eye along that ray.
func _near_eye() -> void:
	_clear()
	var pr := Vector3(0.3, 0.8, 0.3)          # the hands low and behind: out of view
	var pl := Vector3(-0.3, 0.8, 0.3)
	_pose(right, pr)
	_pose(left, pl)
	var wide := Vector4(-1.8, 1.8, -1.8, 1.8)
	hmd.setup(Transform3D(Basis.IDENTITY, HEAD), IPD, 0.0, wide)
	var eye := HEAD - Vector3(0.5 * IPD, 0.0, 0.0)
	var dir := Vector3(0.9 * wide.x, 0.9 * wide.w, -1.0).normalized()   # toward the upper left corner
	var r := 0.005
	var ball := _ball_at(_chart(eye + dir * 0.03), r)
	ball.held = &"test"                      # kinematic: it stays where it is put
	await _step(3)
	var seen := _left_eye()
	var red := 0
	for y in SIZE:
		for x in SIZE:
			var b := seen.get_pixel(x, y)
			if b.r > 0.5 and b.g < 0.35:
				red += 1
	U.check("a small ball just in front of the eye, toward a wide frustum's corner: drawn", red > 0,
			"the ball covers %d pixels" % red)
	_clear()
	hmd.setup(Transform3D(Basis.IDENTITY, HEAD), IPD, 0.0, FRUSTUM)
	_pose(right, Vector3(0.15, 1.45, -0.4))   # where _hands left them
	_pose(left, Vector3(-0.2, 1.1, -0.35))
	await _step(2)


# 2, 3
func _grab_and_throw() -> void:
	_clear()
	var ball := _ball_at(Vector3(9.5, 0.3, 0.2), 0.2)
	var p0 := _play(Vector3(9.5, 0.3, 0.45))       # 5 cm above its surface
	_pose(right, p0)
	await _step(3)
	var cols := _hand_colors()
	U.check("near a ball the hand turns green", _hand(1).ready and cols.has(Hands.COLOR_READY),
			"ready %s, hand colours %s" % [_hand(1).ready, cols])
	right.set_input(&"grip", 1.0)
	await _step(1)
	U.check("the grip takes the ball", ball.held == &"right_hand" and _hand(1).held != null, "held by '%s'" % ball.held)
	# up and away, 1 cm a frame: the ball keeps 25 cm below the hand
	var worst := 0.0
	var p := p0
	for k in 20:
		p += Vector3(0.0, 0.01, -0.01)
		_pose(right, p)
		await _step(1)
		var h := _hand(1)
		var hc: Vector3 = main.space.chart_position(h.ball.l, h.ball.n)
		worst = U.worst(worst, _at(ball).distance_to(hc + Vector3(0.0, 0.0, -0.25)))
	U.check("the held ball follows the hand", worst < 1e-3, "farthest from its place under the hand %.5f m" % worst)
	# a straight throw: 4 m/s forward, 2 m/s up, let go on the 8th frame
	var v := Vector3(0.0, 2.0, -4.0)
	for k in 8:
		p += v / 60.0
		_pose(right, p)
		if k == 7:
			_open(right)
		await _step(1)
	var got := _vel(ball)
	var want := _chart_dir(v)
	U.check("let go, the ball flies off with the hand's velocity", ball.held == &"" and got.distance_to(want) < 0.02,
			"chart velocity %s, expected %s" % [got, want])
	var before := _at(ball)
	await _step(12)
	var moved := _at(ball) - before
	U.check("... and keeps flying", absf(moved.x - want.x * 0.2) < 0.03, "0.2 s later %s along chart x (%.2f)" % [moved.x, want.x * 0.2])
	# along an arc: a circle in the room's y-z plane, let go when the hand moves straight up; an
	# average over the last VELOCITY_WINDOW would point back along the arc by half the turn in it
	_clear()
	right.set_input(&"grip", 1.0)
	var c := Vector3(0.2, 1.0, -0.1)
	var w := 8.0
	var th := -1.2
	_pose(right, c + 0.5 * Vector3(0.0, sin(th), -cos(th)))
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	var held := _hand(1).held as BallWorld.Ball
	U.check("right B with the grip closed: a new ball in the right hand", held != null
			and held.radius == Hands.NEW_BALL_RADIUS, "held %s" % [_hand(1).held])
	for k in 9:
		th = -1.2 + (k + 1) * w / 60.0          # 0 at the last
		_pose(right, c + 0.5 * Vector3(0.0, sin(th), -cos(th)))
		if k == 8:
			_open(right)
		await _step(1)
	got = _vel(held)
	want = _chart_dir(0.5 * w * Vector3(0.0, 1.0, 0.0))
	var angle := rad_to_deg(got.angle_to(want))
	U.check("thrown along an arc, the ball leaves along it", angle < 2.0 and absf(got.length() / want.length() - 1.0) < 0.04,
			"%.2f degrees off, speed %.3f m/s (%.3f)" % [angle, got.length(), want.length()])


# 4
func _cube_and_spin() -> void:
	_clear()
	var pl := Vector3(-0.3, 1.2, -0.4)
	_pose(left, pl)
	left.set_input(&"grip", 1.0)
	await _step(2)
	left.set_input(&"ax_button", true)
	await _step(1)
	left.set_input(&"ax_button", false)
	var cube := _hand(0).held as BallWorld.Cube
	var reach: float = Hands.NEW_CUBE_HALF + Hands.RADIUS + 0.01
	var ok := cube != null and cube.held == &"left_hand"
	U.check("left X with the grip closed: a new cube in the left hand", ok and _at(cube).distance_to(_chart(pl + Vector3(0.0, 0.0, -reach))) < 1e-3,
			"cube at %s, expected %s" % [_at(cube) if ok else Vector3.ZERO, _chart(pl + Vector3(0.0, 0.0, -reach))])
	if not ok:
		return
	# the hand turns about the vertical at 3 rad/s, in place
	var w := 3.0
	var worst := 0.0
	var worst_ax := 0.0
	var th := 0.0
	for k in 16:
		th += w / 60.0
		var b := Basis(Vector3.UP, th)
		_pose(left, pl, b)
		if k == 15:
			_open(left)
		await _step(1)
		if k < 15:
			worst = U.worst(worst, _at(cube).distance_to(_chart(pl + b * Vector3(0.0, 0.0, -reach))))
			for a in 3:
				var A: Vector3 = WormholeSpace.vector_to_chart(1.0, cube.n, cube.F[a])
				worst_ax = U.worst(worst_ax, A.distance_to(_chart_dir(b[a])))
	U.check("the held cube turns with the hand", worst < 1e-3 and worst_ax < 1e-3,
			"centre off by %.5f m, axes by %.5f" % [worst, worst_ax])
	var spin: Vector3 = cube.w
	var got_v := _vel(cube)
	# with the hand's velocity, not its own: the hand turned in place, so the cube only spins (its
	# centre moved round the hand at the wrist's turn times the lever, which no throw gets)
	U.check("let go, it spins as the hand turned and moves as the hand did (it stood)",
			spin.distance_to(Vector3(0.0, w, 0.0)) < 0.03 * w and got_v.length() < 0.01,
			"spin %s rad/s (body; (0, %.1f, 0)), velocity %s" % [spin, w, got_v])


# 5
func _hand_over() -> void:
	_clear()
	var pr := Vector3(0.3, 1.2, -0.3)
	_pose(right, pr)
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	var ball := _hand(1).held
	# the left hand at the ball's left side, 5 cm from its surface
	var c := _play(_at(ball))
	_pose(left, c + Vector3(-(Hands.NEW_BALL_RADIUS + 0.05), 0.0, 0.0))
	await _step(2)
	left.set_input(&"grip", 1.0)
	await _step(1)
	U.check("the left hand takes the ball over from the right", ball.held == &"left_hand"
			and _hand(0).held == ball and _hand(1).held == null, "held by '%s'" % ball.held)
	_open(right)
	await _step(2)
	U.check("... and the right grip, let go, throws nothing", ball.held == &"left_hand", "held by '%s'" % ball.held)
	_open(left)
	await _step(2)
	U.check("the left lets it go", ball.held == &"", "held by '%s'" % ball.held)


# 12. Hold the oldest of each kind. Only the next oldest may make room for
# a throw. The actual hands are drawn too, without using up either toy limit.
func _capacity() -> void:
	_clear()
	var w := main.toys.world
	_pose(left, Vector3(-0.4, 1.3, -0.5))
	_pose(right, Vector3(0.4, 1.3, -0.5))
	left.set_input(&"grip", 1.0)
	right.set_input(&"grip", 1.0)
	left.set_input(&"dpad_down", true)
	right.set_input(&"by_button", true)
	await _step()
	left.set_input(&"dpad_down", false)
	right.set_input(&"by_button", false)
	var ball := _hand(1).held
	var cube := _hand(0).held
	for i in BallWorld.MAX_BALLS - 2:
		main.toys.ball_on_floor(1, Vector2(18, i), 0.2, Color.RED)
	for i in BallWorld.MAX_CUBES - 2:
		main.toys.cube_on_floor(1, Vector2(20, i), 0.2, 0, Color.GREEN)
	await _step()
	var full := BallWorld.MAX_BALLS + BallWorld.MAX_CUBES + 2
	U.check("one free place of each kind, hands included", main.renderer.toy_count == full - 2)
	var victims := [w.cubes[1], w.balls[1]]
	for over in [false, true]:
		main.toys.launch_in = 0.0
		await _step()
		var removed := w.events.filter(func(e): return e.action == "removed")
		U.check("only the oldest free toys go, only on overflow", removed.size() == (2 if over else 0)
				and removed.all(func(e): return e.reason == "capacity")
				and removed.map(func(e): return e.id) == (victims.map(func(b): return b.id) if over else []), str(removed))
		U.check("both held toys survive", ball != null and cube != null and w.balls[0] == ball and w.cubes[0] == cube
				and _hand(1).held == ball and _hand(0).held == cube)
		var drawn := main.renderer.bodies.map(func(row): return row[1])
		var physical := w.balls + main.hands.balls() + w.cubes
		U.check("every collider including the new toys reaches the renderer", physical.size() == full
				and drawn == physical.map(func(b): return main.space.embed(b.l, b.n)))
	# Release just the right grip. A button press at capacity must make a new
	# ball, leaving the other hand and all cubes alone.
	_open(right)
	await _step()
	var before := w.cubes.duplicate()
	right.set_input(&"by_button", true)
	await _step()
	right.set_input(&"by_button", false)
	U.check("button replaces only the released ball", not w.balls.has(ball) and w.balls.size() == BallWorld.MAX_BALLS
			and before == w.cubes and _hand(0).held == cube and main.renderer.toy_count == full
			and w.events.any(func(e): return e.id == ball.id and e.action == "removed" and e.reason == "capacity"))
	_open(left)
	await _step()
	# Two controllers cannot occupy every place today. Exercise that boundary
	# separately so lowering a limit can never turn a held toy into a victim.
	var toys := Toys.new(main.space, main.scene)
	for i in BallWorld.MAX_BALLS:
		toys.ball_on_floor(1, Vector2(18, i), 0.2, Color.WHITE).held = &"right_hand"
	var kept := toys.world.balls.duplicate()
	var extra := toys.ball_on_floor(1, Vector2(18, -1), 0.2, Color.WHITE)
	U.check("no free victim leaves the world unchanged", extra == null and toys.world.balls == kept
			and toys.world.events.size() == kept.size())


# 6
func _pushes() -> void:
	_clear()
	var ball := _ball_at(Vector3(9.0, 0.0, 0.2), 0.2)
	var cube: BallWorld.Cube = main.toys.cube_on_floor(1.0, Vector2(9.0, -1.2), 0.15, 0.0, Color.WHITE)
	_pose(left, Vector3(-2.0, 1.0, 0.5))          # out of the way
	# the right hand sweeps along +y (room +x) at 2 m/s through the ball's centre height
	var p := Vector3(-0.5, 0.2, -1.0)
	for k in 30:
		_pose(right, p)
		p += Vector3(2.0 / 60.0, 0.0, 0.0)
		await _step(1)
	var v := _vel(ball)
	U.check("the hand pushes a ball it meets, softly", v.y > 1.5 and v.y < 1.35 * 2.0 and absf(v.x) < 0.3,
			"ball's chart velocity %s (hand 2 m/s)" % v)
	# the left hand through the cube at 1.5 m/s, 10 cm above the floor
	var c0 := _at(cube)
	p = Vector3(-1.6, 0.1, -1.0)
	for k in 30:
		_pose(left, p)
		p += Vector3(1.5 / 60.0, 0.0, 0.0)
		await _step(1)
	_pose(left, Vector3(-2.0, 1.0, 0.5))
	await _step(30)
	var moved := _at(cube) - c0
	U.check("the hand pushes a cube it meets", moved.y > 0.1, "the cube moved %s" % moved)
	# the right hand, held still above a ball, then pressing it into the floor at 0.3 m/s
	_clear()
	_pose(right, Vector3(0.6, 0.5, -1.0))
	await _step(5)
	ball = _ball_at(Vector3(9.0, 0.6, 0.2), 0.2)
	var fastest := 0.0
	for k in 40:
		_pose(right, Vector3(0.6, 0.5 - 0.3 * k / 60.0, -1.0))
		await _step(1)
		fastest = U.worst(fastest, _vel(ball).length())
	U.check("a ball pressed into the floor by the hand is not flung", fastest < 0.5, "fastest %.2f m/s (hand 0.3 m/s)" % fastest)
	_pose(right, Vector3(0.6, 1.0, -0.3))
	await _step(5)
	# a held ball against a ball at rest
	_clear()
	var target := _ball_at(Vector3(9.0, 0.0, 0.2), 0.2)
	p = Vector3(-0.8, 0.45, -1.0)
	_pose(right, p)
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	for k in 30:
		p += Vector3(2.0 / 60.0, -0.25 / 30.0, 0.0)
		_pose(right, p)
		await _step(1)
	v = _vel(target)
	U.check("a held ball pushes a ball it meets", v.y > 1.0, "the ball's chart velocity %s" % v)
	_open(right)
	await _step(2)


# 7
func _grip_and_tracking() -> void:
	_clear()
	var ball := _ball_at(Vector3(9.5, 0.3, 0.2), 0.2)
	var p := _play(Vector3(9.5, 0.3, 0.45))
	_pose(right, p)
	await _step(2)
	right.set_input(&"grip", 1.0)
	await _step(1)
	right.set_input(&"grip", 0.6)
	await _step(3)
	var kept: bool = ball.held == &"right_hand"
	right.set_input(&"grip", 0.4)
	await _step(1)
	U.check("a half-open grip keeps the ball, more open lets go", kept and ball.held == &"", "kept %s, then held by '%s'" % [kept, ball.held])
	right.set_input(&"grip", 1.0)
	await _step(1)
	for k in 10:
		p += Vector3(0.0, 0.03, 0.0)
		_pose(right, p)
		await _step(1)
	_pose(right, p, Basis.IDENTITY, false)
	await _step(1)
	var at := _at(ball)
	await _step(10)
	var nb: int = main.renderer.ball_col.size()
	U.check("a hand that loses its tracking leaves its ball where it was", ball.held == &"right_hand"
			and _at(ball).distance_to(at) < 1e-6 and nb == 2, "moved %.6f m, balls drawn %d (the ball and the left hand)" % [_at(ball).distance_to(at), nb])
	# at rest there: a ball set on it is not flung with the velocity the hand last had
	var other := _ball_at(at + Vector3(0.0, 0.0, 0.39), 0.2)
	await _step(3)
	U.check("... at rest: it pushes nothing with the hand's last velocity", ball.U == Vector4.ZERO
			and _vel(other).length() < 0.5, "its velocity %s, the ball on it %s" % [ball.U, _vel(other)])
	main.toys.world.balls.erase(other)
	_open(right)
	await _step(1)
	U.check("... and let go then, it falls from rest", ball.held == &"" and _vel(ball).length() < 0.2, "chart velocity %s" % _vel(ball))
	_pose(right, p)


# 8
func _hold_and_reset() -> void:
	_clear()
	var ball := _ball_at(Vector3(9.5, 0.3, 0.2), 0.2)
	_pose(right, _play(Vector3(9.5, 0.3, 0.45)))
	await _step(2)
	main.hold = true
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	left.set_input(&"grip", 1.0)
	left.set_input(&"ax_button", true)
	await _step(2)
	right.set_input(&"by_button", false)
	left.set_input(&"ax_button", false)
	var nb: int = main.renderer.ball_col.size()
	U.check("during the speed check: no hands drawn, no grab, B and X make nothing",
			nb == 1 and ball.held == &"" and main.toys.world.balls.size() == 1 and main.toys.world.cubes.is_empty(),
			"balls drawn %d, held by '%s', %d balls, %d cubes" % [nb, ball.held, main.toys.world.balls.size(), main.toys.world.cubes.size()])
	main.hold = false
	# the menu open: B, X and the D-pad down are its, and A; B closes it and makes no ball
	_pose(left, _play(Vector3(9.5, -0.6, 0.45)))
	left.set_input(&"menu_button", true)
	await _step(2)
	left.set_input(&"menu_button", false)
	var opened: bool = main.menu.open
	left.set_input(&"ax_button", true)
	left.set_input(&"dpad_down", true)
	right.set_input(&"ax_button", true)
	await _step(2)
	left.set_input(&"ax_button", false)
	left.set_input(&"dpad_down", false)
	right.set_input(&"ax_button", false)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(2)
	right.set_input(&"by_button", false)
	await _step(2)
	U.check("menu open: X, the D-pad down and A make nothing, the B that closes it no ball",
			opened and not main.menu.open and main.toys.world.balls.size() == 1 and main.toys.world.cubes.is_empty(),
			"opened %s, open %s, %d balls, %d cubes" % [opened, main.menu.open, main.toys.world.balls.size(), main.toys.world.cubes.size()])
	left.set_input(&"dpad_down", true)
	await _step(1)
	left.set_input(&"dpad_down", false)
	await _step(1)
	U.check("menu closed: the D-pad down puts a new cube in the left hand", main.toys.world.cubes.size() == 1
			and _hand(0).held is BallWorld.Cube, "%d cubes" % main.toys.world.cubes.size())
	_open(right)
	_open(left)
	await _step(2)
	right.set_input(&"grip", 1.0)
	await _step(2)
	var took: bool = ball.held == &"right_hand"
	right.set_input(&"ax_button", true)
	await _step(1)
	right.set_input(&"ax_button", false)
	await _step(1)
	var free := true
	for b in main.toys.world.balls + main.toys.world.cubes:
		free = free and b.held == &""
	U.check("A puts everything back and empties the hands", took and free and _hand(1).held == null
			and [main.toys.world.balls.size(), main.toys.world.cubes.size()] == spawned,
			"took %s, %d balls, %d cubes, all free %s" % [took, main.toys.world.balls.size(), main.toys.world.cubes.size(), free])
	_open(right)
	await _step(1)


# 9
func _throat() -> void:
	_clear()
	main.place_on_axis(0.0, 90.0)
	main.set_fall(false)
	var sp: WormholeSpace = main.space
	var p := Vector3(0.25, 1.3, -0.45)
	_pose(right, p)
	_pose(left, Vector3(-2.0, 1.0, 0.5))
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	var ball := _hand(1).held
	if ball == null:
		U.check("a new ball in the hand in the throat", false, "none")
		return
	# hand and head: the geodesic between them is as long as the hand is from the head in the room
	var h := _hand(1)
	var head: Array = main.renderer.space_eyes._head
	var gap := sp.toward(head[0], head[1], h.ball.l, h.ball.n).length()
	U.check("in the throat the hand is the room's distance from the head along the space", absf(gap - (p - HEAD).length()) < 1e-3,
			"%.4f m (%.4f)" % [gap, (p - HEAD).length()])
	# round and turning, 30 frames: the ball keeps its offset in the hand's axes
	var off := h.off
	var worst := 0.0
	var p0 := p
	for k in 30:
		var t := (k + 1) / 60.0
		var b := Basis.from_euler(Vector3(0.8 * sin(5.0 * t), 2.5 * t, 0.3 * t))
		p = p0 + Vector3(0.3 * sin(4.0 * t), 0.2 * (1.0 - cos(4.0 * t)), -0.2 * t)
		_pose(right, p, b)
		await _step(1)
		h = _hand(1)
		var D := sp.toward(h.ball.l, h.ball.n, ball.l, ball.n)
		worst = U.worst(worst, BallWorld.to_body(h.F, D).distance_to(off))
	U.check("in the throat the held ball keeps its offset in the hand's axes", worst < 1e-3,
			"off by %.5f m at most (offset %.3f m)" % [worst, off.length()])
	# a straight move at constant speed, let go: the ball leaves the hand smoothly
	var v := Vector3(0.0, 0.5, -3.0)
	var E := []
	for k in 10:
		p += v / 60.0
		_pose(right, p, Basis.from_euler(Vector3(0.8 * sin(2.5), 1.25, 0.15)))
		if k == 7:
			_open(right)
		await _step(1)
		E.append(sp.embed(ball.l, ball.n))
	var before: Vector4 = (E[7] - E[6]) * 60.0
	var after: Vector4 = (E[8] - E[7]) * 60.0
	U.check("in the throat the ball leaves the hand smoothly", ball.held == &"" and (after - before).length() < 0.1,
			"%.3f m/s in the hand, %.3f m/s just after, apart by %.3f" % [before.length(), after.length(), (after - before).length()])
	main.place(main.START_POS, main.START_FORWARD)
	main.set_fall(true)
	await _step(1)


# 10
func _into_b() -> void:
	_clear()
	var p := Vector3(0.25, 1.3, -0.3)
	_pose(right, p)
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	var ball := _hand(1).held
	var v := Vector3(-0.3, 8.0, -10.0)      # chart A (-10, -0.3, 8): up into the mouth
	for k in 8:
		p += v / 60.0
		_pose(right, p)
		if k == 7:
			_open(right)
		await _step(1)
	_pose(right, Vector3(0.25, 1.0, -0.3))
	await _step(240)
	U.check("a ball thrown from the start up into the mouth ends up in universe B",
			ball != null and ball.l < -main.space.L, "l = %.2f (universe B: below %.2f)" % [ball.l if ball else 0.0, -main.space.L])


# 11
func _set_down() -> void:
	_clear()
	var sp: WormholeSpace = main.space
	# feet 5.8 m along the floor from under the throat's centre, facing away from it: the ball goes
	# down 7 m off it, where the floor's push only just beats rolling friction (a stronger one would
	# move it within the third of a second the hand is checked in)
	main.place(Vector3(5.8, 0.0, 0.0), Vector3(1.0, 0.0, 0.0))
	_pose(left, Vector3(-2.0, 1.0, 0.5))
	var p := Vector3(0.0, 0.8, -1.1)
	_pose(right, p)
	await _step(3)
	# a ball whose centre is 10 cm in front of the hand: the hand is inside it
	var rad := 0.2
	var c: Array = sp.point_from_chart(1.0, Vector3(7.0, 0.0, 0.8))
	var ball: BallWorld.Ball = main.toys.world.add(c[0], c[1], Vector4.ZERO, rad, Color(0.95, 0.95, 0.97))
	right.set_input(&"grip", 1.0)
	await _step(1)
	if ball.held != &"right_hand":
		U.check("a ball at the shell's edge taken", false, "held by '%s'" % ball.held)
		return
	# down at 0.3 m/s until the ball is 1 cm above the floor, still for half a second, let go
	while p.y > rad + 0.01:
		p.y = maxf(p.y - 0.3 / 60.0, rad + 0.01)
		_pose(right, p)
		await _step(1)
	await _step(30)
	_open(right)
	await _step(1)
	var E0: Vector4 = sp.embed(ball.l, ball.n)
	var v0 := _vel(ball).length()
	U.check("let go with the hand still, the ball is set down at rest", ball.held == &"" and v0 < 1e-3,
			"%.4f m/s, at chart A %s" % [v0, _at(ball)])
	await _step(20)
	var moved: float = (sp.embed(ball.l, ball.n) - E0).length()
	U.check("the hand that let it go, still inside it, does not push it", moved < 0.01,
			"moved %.4f m in 1/3 s, %.3f m/s" % [moved, _vel(ball).length()])
	var x0 := _at(ball)
	_pose(right, Vector3(0.6, 1.2, -0.3))
	await _step(8 * 60)
	var x1 := _at(ball)
	U.check("set down under the mouth, the ball rolls away from under it by itself", x1.x - x0.x > 0.2 and absf(x1.y - x0.y) < 0.01,
			"chart A %s -> %s in 8 s, %.3f m/s" % [x0, x1, _vel(ball).length()])


# 13
func _length_changes() -> void:
	_clear()
	main.place(Main.START_POS, Main.START_FORWARD)
	_pose(left, Vector3(-2.0, 1.0, 0.5))
	var p := Vector3(0.25, 1.2, 0.2)
	_pose(right, p)
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	var ball := _hand(1).held
	var row := U.length_row(main)
	var from := 2.0 * main.space.Lc
	var v := Vector3(0.0, 2.0, -4.0)
	for k in 12:
		p += v / 60.0
		_pose(right, p)
		row.slide(1, 1.0 / 60.0)
		if k == 11:
			_open(right)
		await _step(1)
	U.check("thrown while the throat stretches, the ball flies off with the hand's velocity", 2.0 * main.space.Lc > from + 0.5
			and ball != null and ball.held == &"" and _vel(ball).distance_to(_chart_dir(v)) < 0.02,
			"%.2f to %.2f m, chart velocity %s, expected %s" % [from, 2.0 * main.space.Lc, _vel(ball), _chart_dir(v)])
	main.set_fall(false)
	p = Vector3(0.25, 1.3, -0.45)
	# standing at the start; on the axis in the middle of the cylinder, just inside its end, on the
	# fillet, just outside the curved zone
	for place in 5:
		for length: float in [0.0, 3.0, 80.0]:
			U.set_length(main, length)
			_stand(place)
			_clear()
			_pose(right, p)
			right.set_input(&"grip", 1.0)
			await _step(2)
			right.set_input(&"by_button", true)
			await _step(1)
			right.set_input(&"by_button", false)
			await _step(10)
			ball = _hand(1).held
			row.act()
			_open(right)
			await _step(1)
			U.check("%s, a still hand lets go as A takes the throat from %.0f to 8 m: set down at rest" % [PLACES[place], length],
					is_equal_approx(2.0 * main.space.Lc, Main.LENGTH) and ball.held == &"" and ball.U == Vector4.ZERO,
					"%.3f m/s" % ball.U.length())
		for dir in [1, -1]:
			U.set_length(main, 0.0 if dir > 0 else 3.0)
			_stand(place)
			await _step(10)
			var fastest := 0.0
			for k in 150:
				row.slide(dir, 1.0 / 60.0)
				await _step(1)
				fastest = U.worst(fastest, _hand(1).ball.U.length())
			U.check("%s, the throat smoothly %s: a still hand stays slower than a set-down" % [PLACES[place],
					"from 0 to 5 m" if dir > 0 else "from 3 to 0 m"], fastest < 0.15
					and (is_zero_approx(main.space.Lc) if dir < 0 else main.space.Lc > 2.0), "%.3f m/s at most, now %.2f m" % [fastest, 2.0 * main.space.Lc])
		for lifts: Array in [[Main.LIFT, 1.0], [1.0, -1.5], [-1.5, Main.LIFT]]:
			U.set_length(main, 3.0)
			main.set_lift(lifts[0])
			_stand(place)
			await _step(10)
			_clear()
			right.set_input(&"grip", 1.0)
			await _step(2)
			right.set_input(&"by_button", true)
			await _step(1)
			right.set_input(&"by_button", false)
			await _step(10)
			var fastest := 0.0
			var other := {}
			var heights := {}
			for k in 150:
				main.lift_to(lerpf(lifts[0], lifts[1], (k + 1) / 150.0))
				await _step(1)
				fastest = U.worst(fastest, _hand(1).ball.U.length())
				heights[main.space.lift] = true
				for what in _other_height():
					other[what] = main.space.lift
			U.check("%s, the throat's centre from %.1f to %.1f m: all that a frame is drawn from is for one height" % ([PLACES[place]] + lifts),
					other.is_empty() and heights.size() >= 149, "%d heights, not so: %s" % [heights.size(), other])
			_open(right)
			await _step(2)
			U.check("%s, the throat's centre from %.1f to %.1f m over the floor: a still hand stays slower than a set-down" % ([PLACES[place]]
					+ lifts), fastest < 0.15, "%.3f m/s at most" % fastest)
	main.set_lift(Main.LIFT)
	U.set_length(main, Main.LENGTH)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.set_fall(true)


## What of the frame about to be drawn is not where the throat's height, as it is now, would have it.
func _other_height() -> Array:
	var sp := main.space
	var v := main.viewer
	var out := []
	if main.renderer.materials().any(func(m: ShaderMaterial) -> bool: return m.get_shader_parameter("g_space") != sp.numbers()):
		out.append("the shaders")
	var state := v.get_state()
	var head := v.head(main.camera.transform.origin.y)
	v.set_state(state)
	if not _is_at(main._head_pose, head):
		out.append("the head")
	if v.standing and absf(sp.height(v.l, v.n)) > 1e-5:
		out.append("the feet")
	var h := _hand(1)
	var hand := [h.ball.l, h.ball.n]
	main.hands._put(h, head)
	if not _is_at(hand, [h.ball.l, h.ball.n]):
		out.append("the hand")
	if h.held == null or not _is_at([h.held.l, h.held.n], main.hands._hold_point(h)):
		out.append("the ball in it")
	for b: BallWorld.Body in main.toys.world.balls + main.toys.world.cubes:
		if not main.renderer.bodies.any(func(d: Array) -> bool: return (d[1] as Vector4).distance_to(sp.embed(b.l, b.n)) < 1e-4):
			out.append("a toy as drawn")
	return out


func _is_at(a: Array, b: Array) -> bool:
	return main.space.embed(a[0], a[1]).distance_to(main.space.embed(b[0], b[1])) < 1e-4


const PLACES := ["at the start", "in the middle of the cylinder", "just inside its end", "on the fillet", "just outside the curved zone"]


func _stand(place: int) -> void:
	var sp := main.space
	if place == 0:
		main.place(Main.START_POS, Main.START_FORWARD)
	else:
		main.place_on_axis([0.0, maxf(sp.Lc - 0.3, 0.0), 0.5 * (sp.Lc + sp.L), sp.L + 0.3][place - 1], 40.0)


## What Godot makes of OpenXR's actions gone inactive: no pose, every value 0.
func _silence(t: XRControllerTracker) -> void:
	t.invalidate_pose(&"grip")
	t.invalidate_pose(&"aim")
	t.set_input(&"grip", 0.0)


## Both controllers heard, the right hand's grip as given.
func _heard(grip: float) -> void:
	_pose(left, Vector3(-2.0, 1.0, 0.5))
	_pose(right, HOLD)
	right.set_input(&"grip", grip)


const HOLD := Vector3(0.25, 1.3, -0.45)


## The right hand, still at HOLD, with a new ball in it and the focus here.
func _hold_ball() -> BallWorld.Ball:
	_clear()
	main._on_session_focussed()
	_heard(0.0)
	await _step(30)
	right.set_input(&"grip", 1.0)
	await _step(2)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	await _step(3)
	return _hand(1).held as BallWorld.Ball


## Steps n frames. How many of them the ball spent in the right hand.
func _held_for(ball: BallWorld.Ball, n: int) -> int:
	var held := 0
	for k in n:
		await _step(1)
		held += int(ball != null and _hand(1).held == ball and ball.held == &"right_hand")
	return held


# 14
func _dashboard() -> void:
	for quiet: float in [0.1, 0.5, 2.0]:    # s of silence before the event
		for between in [false, true]:       # heard once more before it, as SteamVR's button is let go
			for holds_on in [true, false]:
				var ball := await _hold_ball()
				var at := _at(ball)
				var frames := 0
				var held := 0
				_silence(left)
				_silence(right)
				frames += roundi(quiet * 60.0)
				held += await _held_for(ball, roundi(quiet * 60.0))
				if between:
					_heard(1.0)
					frames += 5
					held += await _held_for(ball, 5)
					_silence(left)
					_silence(right)
				main._on_session_visible()
				frames += 60
				held += await _held_for(ball, 60)
				# the poses are back before the grips, with the dashboard still open: long before if not heard between
				var late := 15 if between else 120
				_heard(0.0)
				frames += late
				held += await _held_for(ball, late)
				if holds_on:
					right.set_input(&"grip", 1.0)
				main._on_session_focussed()
				var after := await _held_for(ball, 60)
				U.check("silent for %.1f s%s, then the dashboard opens and closes: the ball stays, then %s" % [quiet,
						", heard again" if between else "", "the hand holds on" if holds_on else "the open hand lets go in half a second"],
						held == frames and (after == 60 and _at(ball).distance_to(at) < 1e-3 if holds_on else after <= 31),
						"in the hand for %d of %d frames, then for %d of 60" % [held, frames, after])
	# Any order: silences from a frame to 2 s, the grip up to 2 s late after each (by more than half a second
	# only while the dashboard is open), the events whenever they come
	var rng := RandomNumberGenerator.new()
	rng.seed = 256
	var dropped := 0
	var silences := 0
	var latest := 0
	for run in 12:
		var ball := await _hold_ball()
		var left_out := 0
		var late := 0
		var open := false               # the dashboard, until the grip is back
		var held := 0
		for k in 600:
			if left_out > 0:
				left_out -= 1
				if left_out == 0:
					late = rng.randi_range(0, 25) if rng.randf() < 0.5 else rng.randi_range(26, 120)
					latest = maxi(latest, late)
					open = late > 25
					if open:
						main._on_session_visible()
					_heard(1.0 if late == 0 else 0.0)
			elif late > 0:
				late -= 1
				if late == 0:
					open = false
					right.set_input(&"grip", 1.0)
			elif rng.randf() < 0.05:
				left_out = rng.randi_range(1, 120)
				silences += 1
				_silence(left)
				_silence(right)
			if not open and rng.randf() < 0.03:
				if rng.randf() < 0.5:
					main._on_session_visible()
				else:
					main._on_session_focussed()
			held += await _held_for(ball, 1)
		dropped += int(held < 600)
	U.check("the silences and the focus events in any order: a closed hand never drops the ball", dropped == 0 and silences > 30 and latest > 90,
			"dropped in %d of 12 runs of 10 s, %d silences, the grip up to %d frames late" % [dropped, silences, latest])
	main._on_session_focussed()


# 15
func _unseen() -> void:
	for asleep in [false, true]:            # the other controller is silent all along
		var ball := await _hold_ball()
		if asleep:
			_silence(left)
			await _step(30)
		var p := HOLD
		var v := Vector3(0.0, 1.5, -3.0)
		for k in 10:
			p += v / 60.0
			_pose(right, p)
			await _step(1)
		_pose(right, p, Basis.IDENTITY, false)
		var held := await _held_for(ball, 2)
		_open(right)
		await _step(1)
		U.check("out of sight%s, the opening hand throws in the same frame" % (", the other controller asleep" if asleep else ""),
				held == 2 and ball.held == &"" and _vel(ball).distance_to(_chart_dir(v)) < 0.2,
				"held by '%s', chart velocity %s, expected %s" % [ball.held, _vel(ball), _chart_dir(v)])
	# the dashboard opens with the ball in a hand the cameras do not see
	var ball := await _hold_ball()
	_pose(right, HOLD, Basis.IDENTITY, false)
	var held := await _held_for(ball, 60)
	_silence(left)
	_silence(right)
	held += await _held_for(ball, 30)
	main._on_session_visible()
	held += await _held_for(ball, 60)
	_heard(1.0)
	main._on_session_focussed()
	held += await _held_for(ball, 30)
	U.check("out of sight, the dashboard opens and closes: the ball stays", held == 180, "in the hand for %d of 180 frames" % held)
	# it opens while silent, and then its pose comes and goes at the edge of the cameras' sight, or the
	# dashboard with it: only frames with the focus here count
	for dashboard in [false, true]:
		ball = await _hold_ball()
		_silence(right)
		held = await _held_for(ball, 30)
		var blinks := RandomNumberGenerator.new()
		blinks.seed = 5
		for k in 200:
			_pose(right, HOLD)
			main._on_session_focussed()
			held += await _held_for(ball, blinks.randi_range(1, 25))
			_silence(right)
			if dashboard:
				main._on_session_visible()
			var away := await _held_for(ball, blinks.randi_range(1, 10))
			held += 0 if dashboard else away
		U.check("opened while silent, the hand's pose blinking%s: it lets go within 5 s" % (" with the dashboard" if dashboard else ""),
				held > 30 and held <= 302 and ball.held == &"", "in the hand for %d frames with the focus" % held)
	main._on_session_focussed()
	# switched off: the runtime reports it silent, or without a profile, and then Godot repeats
	# the controller's last pose and grip for ever
	var profile := right.profile
	for off in ["silent", "without a profile"]:
		for dashboard in [false, true]:
			ball = await _hold_ball()
			if off == "silent":
				_silence(right)
			else:
				right.profile = "/interaction_profiles/none"
			var open := 0
			if dashboard:
				await _step(30)
				main._on_session_visible()
				open = await _held_for(ball, 600)
				main._on_session_focussed()
			var kept := await _held_for(ball, 180)
			await _step(300)
			U.check("switched off (%s)%s, the controller lets its ball fall after some seconds" % [off, ", the dashboard open for 10 s" if dashboard else ""],
					kept == 180 and (open == 600 or not dashboard) and ball.held == &"" and _hand(1).held == null,
					"in the hand for %d of 600 frames of the dashboard, then for %d of 180, 5 s later held by '%s'" % [open, kept, ball.held])
			right.profile = profile
	_heard(0.0)


# 16
func _grip_alone() -> void:
	for early in [false, true]:
		var ball := await _hold_ball()
		var held := 0
		if early:
			_pose(right, HOLD, Basis.IDENTITY, false)
			held += await _held_for(ball, 1)
			right.set_input(&"grip", 0.0)
			held += await _held_for(ball, 120)
			_pose(right, HOLD)
			held += await _held_for(ball, 9)
		else:
			right.set_input(&"grip", 0.0)
			held += await _held_for(ball, 15)
		right.set_input(&"grip", 1.0)
		held += await _held_for(ball, 30)
		var want := 160 if early else 45
		U.check("the grip goes %s: the ball stays in a still hand" % ("a frame after the pose" if early else "alone, for a quarter of a second"),
				held == want, "in the hand for %d of %d frames" % [held, want])
	var ball := await _hold_ball()
	right.set_input(&"grip", 0.0)
	var kept := await _held_for(ball, 60)
	U.check("... and is set down in 0.3 s if the grip stays away", kept >= 17 and kept <= 19 and ball.held == &"", "in the hand for %d of 60 frames" % kept)
	ball = await _hold_ball()
	_pose(right, HOLD, Basis.IDENTITY, false)
	kept = await _held_for(ball, 60)
	right.set_input(&"grip", 0.0)
	kept += await _held_for(ball, 60)
	U.check("... no longer than that out of the cameras' sight either", kept >= 77 and kept <= 79 and ball.held == &"", "in the hand for %d of 120 frames" % kept)
	ball = await _hold_ball()
	_open(right)
	await _step(1)
	U.check("... at once by a grip seen on its way", ball.held == &"", "held by '%s'" % ball.held)
	# a hand that opened within a frame after all, stopping meanwhile: the throw it was in
	var v := Vector3(0.0, 0.5, -1.2)
	ball = await _hold_ball()
	var p := HOLD
	for k in 40:
		if k < 10:
			p += v / 60.0
		_pose(right, p)
		if k == 9:
			right.set_input(&"grip", 0.0)
		await _step(1)
		if ball.held == &"":
			kept = k - 9
			break
	U.check("a moving hand's grip leaps to 0 and stays there: 0.3 s later the ball leaves as it moved then", kept >= 17 and kept <= 19
			and ball.held == &"" and _vel(ball).distance_to(_chart_dir(v)) < 0.2, "after %d frames, chart velocity %s, expected %s" % [kept, _vel(ball), _chart_dir(v)])
	# SteamVR's button in the session of 2026-12-27: [s without the grip, then s to the event and s to the
	# focus, the hand's speed]
	for press: Array in [[0.167, 0.210, 0.743, 0.0], [0.125, 0.260, 0.679, 0.0], [0.111, 0.212, 0.721, 1.36], [0.146, 0.185, 0.851, 1.14],
			[0.132, 0.211, 0.729, 1.17]]:
		ball = await _hold_ball()
		p = HOLD
		var back := roundi(press[0] * 60.0)
		var visible := back + roundi(press[1] * 60.0)
		var here := visible + roundi(press[2] * 60.0)
		var held := 0
		for k in here + 30:
			# to and fro, at that speed as the button goes down
			p.x = HOLD.x + press[3] * 0.25 * sin((k - 5.0) / 60.0 / 0.25)
			_pose(right, p)
			if k == 5:
				right.set_input(&"grip", 0.0)
			elif k == 5 + back:
				right.set_input(&"grip", 1.0)
			elif k == 5 + visible:
				main._on_session_visible()
			elif k == 5 + here:
				main._on_session_focussed()
			held += await _held_for(ball, 1)
		U.check("SteamVR's button pressed for %.3f s, the hand moving at %.2f m/s: it holds on" % [press[0], press[3]], held == here + 30,
				"in the hand for %d of %d frames" % [held, here + 30])
	# too fast for a tap: a throw
	ball = await _hold_ball()
	p = HOLD
	v = Vector3(0.0, 1.5, -3.0)
	for k in 10:
		p += v / 60.0
		_pose(right, p)
		if k == 9:
			right.set_input(&"grip", 0.0)
		await _step(1)
	U.check("a grip that leaps to 0 at %.1f m/s throws at once" % v.length(), ball.held == &"" and _vel(ball).distance_to(_chart_dir(v)) < 0.2,
			"held by '%s', chart velocity %s, expected %s" % [ball.held, _vel(ball), _chart_dir(v)])
	# the hands that opened in that session: their speeds; one grip was at 0.47 the frame before 0
	var wrong := []
	for speed: float in [0.18, 3.97, 0.0, 0.0, 0.0, 0.17, 0.21, 0.39, 0.29, 0.42, 0.49, 0.0, 0.73, 0.38, 4.93, 5.96, 5.85, 5.52, 0.0]:
		ball = await _hold_ball()
		p = HOLD
		for k in 10:
			p.x += speed / 60.0
			_pose(right, p)
			if k == 8:
				right.set_input(&"grip", 0.47 if speed == 5.52 else 0.8)
			elif k == 9:
				right.set_input(&"grip", 0.0 if speed == 5.52 else 0.3)
			await _step(1)
		var want := speed if speed > Hands.SET_DOWN_SPEED else 0.0
		if ball.held != &"" or absf(_vel(ball).length() - want) > 0.02 * speed:
			wrong.append("%.2f: held by '%s', at %.2f" % [speed, ball.held, _vel(ball).length()])
	U.check("the 19 hands that opened in that session let go at once, moving as steady hands", wrong.is_empty(), str(wrong))


class Lines:
	extends Logger
	var got := []
	var about := "input: right"
	var mutex := Mutex.new()

	func _log_message(message: String, error: bool) -> void:
		if not error and message.begins_with(about):
			mutex.lock()
			got.append(message.strip_edges())
			mutex.unlock()


# 17
func _log() -> void:
	var lines := Lines.new()
	Journal.add_logger(lines)
	# [what goes in which frame, what comes back in which], the grip's value before
	for order: Array in [["the pose and the grip together", 5, 5, 25, 30, 1.0], ["the grip alone", -1, 5, -1, 30, 1.0],
			["the pose a frame before the grip", 4, 5, 25, 30, 1.0], ["the pose half a second before the grip", 5, 35, 60, 70, 1.0],
			["the grip alone, held at half", -1, 5, -1, 30, 0.5]]:
		await _hold_ball()
		right.set_input(&"grip", order[5])
		await _step(2)
		lines.got.clear()
		var at := {}
		for k in 80:
			if k == order[1]:
				_pose(right, HOLD, Basis.IDENTITY, false)
			if k == order[2]:
				right.set_input(&"grip", 0.0)
			if k == order[3]:
				_pose(right, HOLD)
			if k == order[4]:
				right.set_input(&"grip", order[5])
			await _step(1)
			at[k] = main.started_us     # whole us, as the log subtracts them: seconds would round otherwise at half a ms
		OS.delay_msec(100)              # the journal's thread
		var want := ["at %.3f s: .*grip %.2f to 0" % [at[order[2]] / 1e6, order[5]],
				"at %.3f s: .*grip %.2f back after %.3f s" % [at[order[4]] / 1e6, order[5], (at[order[4]] - at[order[2]]) / 1e6]]
		if order[1] >= 0:
			want += ["at %.3f s: .*pose lost" % (at[order[1]] / 1e6),
					"at %.3f s: .*pose back after %.3f s" % [at[order[3]] / 1e6, (at[order[3]] - at[order[1]]) / 1e6]]
		var missing := want.filter(func(w: String) -> bool:
				return not lines.got.any(func(line: String) -> bool: return RegEx.create_from_string(w).search(line) != null))
		U.check("%s goes: the log has when, and for how long" % order[0], missing.is_empty(), "missing %s in %s" % [missing, lines.got])
	# a hand moving at 0.3 m/s, down and aside, speeds up to 0.9 while it opens, 0.5 m above another ball
	lines.about = "throw: right"
	var way := Vector3(0.6, -0.8, 0.0)
	var p := Vector3(0.5, 1.32, -0.6)
	var toy := await _hold_at(p, Vector3(0, 1, 0), 0.2)
	var below := _ball_at(_chart(Vector3(0.6, 0.2, -0.6)), 0.2)
	lines.got.clear()
	for k in 27:
		p += way * (0.0 if k < 14 else 0.3 if k < 22 else 0.3 + 0.12 * (k - 21.5)) / 60.0
		if k > 21:
			right.set_input(&"grip", lerpf(1.0, 0.4, (k - 21.0) / 5.0))
		_pose(right, p)
		await _step(1)
	OS.delay_msec(100)
	var found := RegEx.create_from_string("the hand at ([0-9.]+) \\(([0-9.]+) level\\), at ([0-9.]+) \\(([0-9.]+) level\\) ([0-9]+) ms before.*fall, at ([0-9.]+) \\(([0-9.]+) level\\) ([0-9]+) ms before; (-?[0-9.]+) m above").search(lines.got[0] if lines.got else "")
	var got: Array = range(1, 10).map(func(k: int) -> float: return found.get_string(k).to_float()) if found else []
	var held := _play(_at(toy))
	var gap := held.y - below.radius - sqrt(0.16 - pow(held.x - 0.6, 2.0))
	var want := [0.9, 0.54, 0.3, 0.18, 83.0, 0.0, 0.0, 300.0, gap]
	var off := range(got.size()).filter(func(k: int) -> bool: return absf(got[k] - want[k]) > (1.0 if k in [4, 7] else 0.02))
	U.check("the log has the speeds of a hand that lets go, now and before it opened, and the height", got.size() == 9 and off.is_empty(),
			"%s, expected %s" % [got, want])
	Journal.remove_logger(lines)


# 18
func _stays() -> void:
	main._on_session_focussed()
	var rolled := []
	var tried := 0
	var ball: BallWorld.Ball
	var side := Vector3(1, 0, 0)
	var top := Vector3(0, 1, 0)
	for radius: float in [0.2, 0.4]:
		for above: float in [0.0, 0.1]:             # m from the floor
			for spot: Vector3 in [side, (side + top).normalized(), top]:
				for way: Vector3 in [top, side, -side, Vector3(0, 0, 1), (top - side).normalized(), Vector3(0, -0.6, 0.5).normalized(), -top]:
					# what fell from the hand is not touched by one that leaves, only by one that goes for it
					if above > 0.0 and way.dot(spot) < -0.01:
						continue
					var p := Vector3(0.5, radius + above, -0.6) + (radius + 0.02) * spot
					if p.y < 0.1 and way.y < 0.0:
						continue
					ball = await _hold_at(p, spot, radius)
					var taken := ball.held == &"right_hand"
					_open(right)
					await _step(1)
					var at := _at(ball)
					for k in 40:
						if p.y + way.y / 60.0 > 0.05:
							p += way * minf(k / 12.0, 1.0) / 60.0
						_pose(right, p)
						await _step(1)
					tried += 1
					if not taken or await _moved_from(at, ball):
						rolled.append("r %.1f, %.1f m up, the hand at %s leaving to %s: %.2f m/s" % [radius, above, spot, way, _vel(ball).length()])
	U.check("let go by a still hand, a ball stays whichever way the hand leaves", rolled.is_empty() and tried > 60,
			"%d of %d rolled: %s" % [rolled.size(), tried, rolled.slice(0, 4)])
	# The slow releases of the session of 2026-12-27, as a hand that stood and is jerked while its grip falls
	rolled = []
	for speed: float in [0.17, 0.18, 0.21, 0.29, 0.38, 0.39, 0.42, 0.49, 0.73]:
		for way: Vector3 in [side, Vector3(0, 0, 1), (top + side).normalized()]:
			for frames in [2, 5]:
				var p := Vector3(0.5, 0.4, -0.6) + 0.42 * (side + top).normalized()
				ball = await _hold_at(p, (side + top).normalized(), 0.4)
				var at := Vector3.ZERO
				for k in frames + 6:
					if k < frames:
						right.set_input(&"grip", lerpf(1.0, 0.4, (k + 1.0) / frames))
						p += way * speed / 60.0 * (k + 0.5) / frames
					elif k < frames + 3:                 # it stops as fast
						right.set_input(&"grip", 0.0)
						p += way * speed / 60.0 * (1.0 - (k - frames + 1.0) / 3.0)
					else:
						p += Vector3(0.0, 0.5, 0.0) / 60.0
					_pose(right, p)
					await _step(1)
					if k == frames - 1:
						at = _at(ball)
				if ball.held != &"" or await _moved_from(at, ball):
					rolled.append("%.2f m/s to %s in %d frames: %.2f m/s, %s" % [speed, way, frames, _vel(ball).length(), _at(ball) - at])
	U.check("jerked while its grip falls, a still hand sets its ball down all the same", rolled.is_empty(), "%d of 54 rolled: %s" % [rolled.size(), rolled.slice(0, 3)])
	# brought there, the hand stops as it opens or just before, in some frames
	rolled = []
	tried = 0
	for speed: float in [0.2, 0.3, 0.4, 0.5, 0.6, 0.8]:
		for stops in [2, 3, 4, 6]:                   # frames it takes to stop
			if speed * 60.0 / stops > 15.5:
				continue                             # m/s^2: a harder stop leaves 0.15 m/s in the hand's estimated speed
			for ahead in [0, 3]:                     # and by how many it does so before the grip has fallen
				var p := Vector3(0.2, 0.4, -0.6) + 0.42 * (side + top).normalized()
				ball = await _hold_at(p, (side + top).normalized(), 0.4)
				for k in 26:
					var still: int = k - (20 - stops - ahead)          # k = 20: the grip has fallen
					p += side * speed / 60.0 * clampf(1.0 - (still + 0.5) / stops, 0.0, 1.0)
					if k > 15:
						right.set_input(&"grip", lerpf(1.0, 0.4, minf((k - 15.0) / 5.0, 1.0)) if k <= 20 else 0.0)
					_pose(right, p)
					await _step(1)
				tried += 1
				if ball.held != &"" or await _moved_from(_at(ball), ball):
					rolled.append("at %.1f m/s, stopped in %d frames, %d before: %.2f m/s" % [speed, stops, ahead, _vel(ball).length()])
	U.check("brought by a hand that stops and opens, a ball stays", rolled.is_empty(), "%d of %d rolled: %s" % [rolled.size(), tried, rolled.slice(0, 4)])
	# a cube: turned at 2.2 rad/s by the hand's jerk, and at 4 by a hand that turns all along
	for turn: Vector2 in [Vector2(0.0, 2.2), Vector2(4.0, 4.0)]:
		_clear()
		var p := Vector3(0.5, 1.2, -0.6)
		right.set_input(&"grip", 0.0)
		_pose(right, p)
		await _step(8)
		var c: Array = main.space.point_from_chart(1.0, _chart(p - Vector3(0.0, 0.0, 0.17)))
		var axes := [Vector3.RIGHT, Vector3.UP, Vector3.BACK].map(func(ax: Vector3) -> Vector4: return WormholeSpace.vector_from_chart(1.0, c[1], ax))
		var cube := main.toys.world.add_cube(c[0], c[1], Vector4.ZERO, axes, Vector3.ZERO, 0.15, Color.WHITE)
		right.set_input(&"grip", 1.0)
		var angle := 0.0
		for k in 20:
			angle += (turn.x if k < 15 else lerpf(turn.x, turn.y, (k - 14.5) / 5.0)) / 60.0
			if k > 14:
				right.set_input(&"grip", lerpf(1.0, 0.4, (k - 14.0) / 5.0))
			_pose(right, p, Basis(Vector3.UP, angle))
			await _step(1)
		U.check("a cube let go by a hand turning at %.1f, %.1f rad/s by the end" % [turn.x, turn.y], cube.held == &"" and absf(cube.w.length() - turn.x) < 0.1,
				"held by '%s', it spins at %.2f" % [cube.held, cube.w.length()])
	# pushed from 5 cm off, a moment after it was let go
	var from := Vector3(0.5, 0.4, -0.6) + 0.42 * side
	ball = await _hold_at(from, side, 0.4)
	_open(right)
	for k in 30:
		from += side * (0.05 / 15.0 if k < 15 else 0.0)
		_pose(right, from)
		await _step(1)
	for k in 15:
		from -= side / 60.0
		_pose(right, from)
		await _step(1)
	U.check("from 5 cm off the hand pushes the ball it let go", _vel(ball).length() > 0.8, "%.2f m/s" % _vel(ball).length())
	# tossed over the palm, which stays below it
	for speed: float in [0.6, 0.8, 1.0]:
		var palm := Vector3(0.5, 0.8, -0.6)
		ball = await _hold_at(palm, -top, 0.2)
		for k in 8:
			if k < 6:
				palm.y += speed / 60.0
			if k == 5:
				_open(right)
			_pose(right, palm)
			await _step(1)
		var low := INF
		for k in 20:
			await _step(1)
			low = minf(low, _at(ball).z - palm.y)
		U.check("tossed up at %.1f m/s, the ball comes down on the palm" % speed, ball.held == &"" and low > 0.2, "its centre down to %.3f m above the hand's" % low)


## The still right hand at p in the room, holding a ball of that radius that touches it; spot: where on the ball
## the hand is.
func _hold_at(p: Vector3, spot: Vector3, radius: float) -> BallWorld.Ball:
	_clear()
	right.set_input(&"grip", 0.0)
	_pose(right, p)
	await _step(8)              # it stands there: its jump is no push
	var ball := _ball_at(_chart(p - (radius + 0.02) * spot), radius)
	right.set_input(&"grip", 1.0)
	await _step(8)
	return ball


## In a third of a second more: the ball has rolled off from at, or still does.
func _moved_from(at: Vector3, ball: BallWorld.Ball) -> bool:
	await _step(20)
	var d := _at(ball) - at
	return ball.held != &"" or Vector2(d.x, d.y).length() > 0.01 or Vector2(_vel(ball).x, _vel(ball).y).length() > 0.01


# 19
func _slow() -> void:
	main.set_fall(false)
	var before := 0.0
	var jumps := []
	var wrong := []
	for k in 25:
		var speed := 0.16 + 0.04 * k
		var p := Vector3(0.5, 0.4, -0.6) + 0.42 * Vector3(1, 0, 0)
		var ball := await _hold_at(p, Vector3(1, 0, 0), 0.4)
		for j in 16:
			p.z -= speed / 60.0
			if j > 11:
				right.set_input(&"grip", lerpf(1.0, 0.4, (j - 11.0) / 4.0))
			_pose(right, p)
			await _step(1)
		var got := _vel(ball).length()
		if ball.held != &"" or absf(got - speed) > 0.02:
			wrong.append("%.2f: %.2f" % [speed, got])
		if absf(got - before) > 0.08 and k > 0:
			jumps.append(speed)
		before = got
	U.check("a steady hand rolls its ball at its own speed, 0.16 to 1.1 m/s", wrong.is_empty() and jumps.is_empty(), "wrong %s, jumps at %s" % [wrong, jumps])
	# tosses that are still gaining speed as the hand opens, 60 ms before the end
	wrong = []
	for speed: float in [1.0, 1.5, 3.0, 5.0]:
		var p := Vector3(0.5, 0.8, -0.6)
		var ball := await _hold_at(p, Vector3(0, -1, 0), 0.2)
		for j in 12:
			p.y += speed * (j + 1.0) / 12.0 / 60.0
			if j > 7:
				right.set_input(&"grip", lerpf(1.0, 0.4, (j - 7.0) / 4.0))
			_pose(right, p)
			await _step(1)
		if ball.held != &"" or _vel(ball).length() < 0.85 * speed:
			wrong.append("%.1f: %.2f" % [speed, _vel(ball).length()])
	U.check("a ball tossed while the hand still gains speed leaves with it", wrong.is_empty(), "too slow %s" % [wrong])
	# adrift in the middle of a long throat, where nothing pulls
	U.set_length(main, 40.0)
	main.place_on_axis(0.0, 0.0)
	main.hands.forget_motion()
	_clear()
	var p := Vector3(0.3, 1.2, -0.5)
	right.set_input(&"grip", 0.0)
	_pose(right, p)
	await _step(8)
	right.set_input(&"grip", 1.0)
	right.set_input(&"by_button", true)
	await _step(1)
	right.set_input(&"by_button", false)
	await _step(8)
	var ball: BallWorld.Ball = _hand(1).held
	for j in 16:
		p.z -= 0.45 / 60.0
		if j > 11:
			right.set_input(&"grip", lerpf(1.0, 0.4, (j - 11.0) / 4.0))
		_pose(right, p)
		await _step(1)
	U.check("a ball let go at 0.45 m/s in the middle of a long throat drifts on", ball != null and ball.held == &"" and absf(ball.U.length() - 0.45) < 0.02,
			"%.2f m/s" % (ball.U.length() if ball else -1.0))
	U.set_length(main, Main.LENGTH)
	main.place(Main.START_POS, Main.START_FORWARD)
	main.set_fall(true)
