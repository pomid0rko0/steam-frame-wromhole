extends SceneTree
## Pulling toys to the hand (hands.gd's top), through the code path the headset uses: the simulated
## headset (tests/fake_hmd.gd) and two controller trackers whose grip and aim poses and inputs the
## test sets. Run with --fixed-fps 60 under a display; exit status 1 on any failure:
##   godot --path . --fixed-fps 60 -s res://tests/pull_test.gd
## 1. WormholeSpace.ray ends where geodesic does and stops at the floor; a ball with neither gravity
##    nor air flies along the geodesic of its start and direction (the beam's way), round the throat's
##    rim and into B
## 2. a hand pointing at a ball far off aims at it: the ball glows and the hand turns orange;
##    pointing 20 degrees past it, neither; pointing through two balls, at the nearer one (the
##    balls behind the start, where the floor holds them: under the mouth its push rolls them)
##    A hand may point as far under a ball on the floor as over it or past its side, whatever way off it
##    lies (SLOPPY): within 8 degrees of its surface (EDGE) it is aimed at, and comes; farther off it is not
## 3. the grip locks on it; a slow move pulls nothing, and the grip let go, nothing flies
## 4. a flick of the wrist throws the ball to the hand: it flies in the frame of the flick, along a
##    throw's parabola, is caught by the closed hand before the planned arrival and drawn in until
##    it touches
## 5. a yank of the left hand back and up pulls a cube to it
## 6. let go of the grip after the flick, the ball arrives and is not caught
## 7. a toy within reach is grabbed, not the one pointed at
## 8. from the start, balls wherever they are seen from there (SEEN): near, far, under the mouth and
##    past it, on universe B's floor through the throat, Toys.ring_point's straight down it among them,
##    in the throat: aimed at, pulled and caught in the time planned
## 9. hovering in the middle of the throat, a ball on universe A's floor (seen along no straight
##    line): aimed at, pulled up into the throat and caught
## 11. flying on the axis over the start, a ball on A's floor beyond the mouth, behind the
##    throat's sphere from the hand, seen round the throat's rim: aimed at, pulled and caught;
##    from the start, a ball seen along a straight line 35 m off is not aimed at (PULL_RANGE), one
##    25 m off is
## 12. a pulled ball gets round a pillar in its way; one that pillars stop is let be there, not flung
##    off them
## 13. what may come in between while the ball flies. The throat's length or height changed, at once or
##    all along (the menu's stick held), also with the ball on its way through it, or the speed check run,
##    which changes them too: the ball comes and is caught all the same. A throat that sinks under the floor
##    leaves no way: then the ball is free. The hand's tracking lost, the
##    ball taken by the other hand, everything put back, the oldest toys gone to make room, both hands
##    pulling one ball: it ends free (one in the air falls) or in a hand, and the same hand can pull
##    it again. MCP's take_control and replay: tests/scene_mcp_test.gd
## 14. a hand that took a toy from beside it keeps it when the pulled one arrives: that one bounces
##    off and falls; let go of in time, the hand catches the pulled one after all
## At every frame of all these a toy marked as a hand's is in that hand. Other throats and every image
## of a toy: tests/pull_seen_test.gd
## 10. the beam (the menu's «луч прицела»): off, none; on, from the hand along its pointing geodesic
##    to the ball it aims at, orange, and else to the floor, pale; through the throat into universe
##    B; none while the hand holds a toy

const U := preload("res://tests/util.gd")
const SIZE := 96
const AIM := Hands.AIM_EVERY + 1     # frames after pointing: each hand has aimed
const AT := Vector3(13.0, 0.4, 0.25)     # chart A: a ball 3.4 m from the hand, behind the start
const AIR := Vector3(13.0, 0.4, 1.3)     # chart A: one in the air there, where a toy let go falls
const HAND := Vector3(0.2, 1.2, -0.3)    # the room: the right hand that pulls it
const FALL := 240                        # frames: a ball let go or thrown there has stopped bouncing
var main: Main
var hung := ""                           # the first toy no hand answered for (_step)
var stick := 0                           # the menu's on its row of the throat's length, held (_held_stick)
var sinking := 0.0                       # m/s: and on its row of the height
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
		_answered_for()


## BallWorld leaves a toy with a hand's name on it where it is, and that hand passes it by
## (Hands._nearest). So a name left on a toy the hand does not hold hangs it.
func _answered_for() -> void:
	for b: BallWorld.Body in main.toys.world.balls + main.toys.world.cubes:
		for h: Hands.Hand in main.hands.list:
			if hung == "" and (b.held == h.ball.held) != (h.held == b):
				hung = "%s's at frame %d: held %s" % [b.held, Engine.get_process_frames(), h.held == b]


## The hand's grip and aim poses in the room, the same.
func _pose(t: XRControllerTracker, p: Vector3, b := Basis.IDENTITY) -> void:
	for pose in [&"grip", &"aim"]:
		t.set_pose(pose, Transform3D(b, p), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)


## Pointing from p in the room along dir.
static func _toward(dir: Vector3) -> Basis:
	return Basis.looking_at(dir.normalized(), Vector3.UP if absf(dir.normalized().y) < 0.99 else Vector3.BACK)


## The room against chart A at the start (feet at Main.START_POS, facing -x): right is +y, up +z,
## back +x.
static func _play(c: Vector3) -> Vector3:
	return Vector3(c.y, c.z, c.x - Main.START_POS.x)


func _hand(i: int) -> Hands.Hand:
	return main.hands.list[i]


func _ball_at(c: Vector3, radius: float, color := Color(0.2, 0.6, 0.95)) -> BallWorld.Ball:
	var p: Array = main.space.point_from_chart(1.0, c)
	return main.toys.world.add(p[0], p[1], Vector4.ZERO, radius, color)


func _clear() -> void:
	main.toys.world.balls.clear()
	main.toys.world.cubes.clear()
	main.hands.empty()


## The colour the renderer got for the ball of this radius.
func _drawn(radius: float) -> Color:
	for c: Vector4 in main.renderer.ball_col:
		if absf(c.w - radius) < 1e-6:
			return Color(c.x, c.y, c.z)
	return Color.BLACK


## The colour hand i is drawn in.
func _hand_color(i: int) -> Color:
	var at := main.space.embed(_hand(i).ball.l, _hand(i).ball.n)
	for e: Array in main.hands.drawn():
		if (e[0] - at).length() < 1e-6:
			return Color(e[1].x, e[1].y, e[1].z)
	return Color.BLACK


func _away(t: XRControllerTracker) -> void:
	_pose(t, Vector3(-2.0 if t == left else 2.0, 1.0, 0.8))


func _run() -> void:
	await _step(AIM)
	U.check("main runs in XR, so it reads the controllers", main.in_xr, "in_xr %s" % main.in_xr)
	main.menu.visible = false
	_clear()
	_no_gravity()
	_ray()
	await _aim()
	await _sloppy()
	await _lock()
	await _flick()
	await _yank()
	await _let_go()
	await _near_first()
	await _seen()
	await _from_throat()
	await _beam()
	await _far_side()
	await _in_the_way()
	await _length_changed()
	await _height_changed()
	await _stretching()
	await _stretching_through()
	await _speed_check()
	await _tracking_lost()
	await _taken_over()
	await _put_back()
	await _room_made()
	await _both_pull()
	await _hand_busy()
	await _hand_freed()
	U.check("at every frame a toy marked as a hand's is in it", hung == "", hung)
	U.finish(self, hmd, [left, right])


# 1
## dynamics_step without gravity against geodesic, 2 s at 10 m/s from 4 m up in front of the
## throat: into B, and round the rim.
func _no_gravity() -> void:
	var sp: WormholeSpace = main.space
	var p: Array = sp.point_from_chart(1.0, Vector3(9.7, 0.2, 4.0))
	for dir: Vector3 in [Vector3(-1.0, 0.0, 0.0), Vector3(-1.0, 0.36, 0.0)]:
		var through := dir.y == 0.0      # else past the throat
		var D := WormholeSpace.vector_from_chart(1.0, p[1], dir.normalized())
		var l: float = p[0]
		var n: Vector3 = p[1]
		var V := D * 10.0
		var worst := 0.0
		var lo := l
		for k in 360:
			var st := sp.dynamics_step(l, n, V, BallWorld.DT, 0.0)
			l = st[0]
			n = st[1]
			V = st[2]
			lo = minf(lo, l)
			if k % 18 == 17:
				var g := sp.geodesic(p[0], p[1], D, 10.0 * (k + 1) * BallWorld.DT, [])
				worst = U.worst(worst, (sp.embed(l, n) - sp.embed(g[0], g[1])).length())
		U.check("with neither gravity nor air a ball flies along the geodesic (the beam's way), %s" % ("into B" if through else "round the rim"),
				worst < 1e-3 and lo < sp.L and (lo < -sp.L) == through, "%.5f m apart at most over 20 m, down to l %.2f" % [worst, lo])


# 1
func _ray() -> void:
	var sp: WormholeSpace = main.space
	# level from 4 m up toward the throat: through it into universe B, as geodesic goes
	var p: Array = sp.point_from_chart(1.0, Vector3(9.0, 0.3, 4.0))
	var D := WormholeSpace.vector_from_chart(1.0, p[1], Vector3(-1.0, 0.0, 0.0))
	var r := sp.ray(p[0], p[1], D, 20.0)
	var pts: Array = r[0]
	var lens: Array = r[1]
	var g := sp.geodesic(p[0], p[1], D, lens[lens.size() - 1], [])
	var end: Vector4 = pts[pts.size() - 1]
	U.check("ray ends where geodesic does, through the throat", (end - sp.embed(g[0], g[1])).length() < 1e-4
			and g[0] < -sp.L, "%.6f m apart, %d points, at l %.2f" % [(end - sp.embed(g[0], g[1])).length(), pts.size(), g[0]])
	# 30 degrees down from 1.2 m in universe A: the floor (R^4's z = -lift) 2.4 m on
	p = sp.point_from_chart(1.0, Vector3(9.0, 0.3, 1.2))
	var Dd := WormholeSpace.vector_from_chart(1.0, p[1], Vector3(-cos(PI / 6.0), 0.0, -sin(PI / 6.0)))
	r = sp.ray(p[0], p[1], Dd, 20.0)
	lens = r[1]
	pts = r[0]
	U.check("ray stops at the floor", absf(lens[lens.size() - 1] - 2.4) < 1e-4 and absf(pts[pts.size() - 1].z + sp.lift) < 1e-5,
			"%.4f m (2.4), height %.6f" % [lens[lens.size() - 1], pts[pts.size() - 1].z + sp.lift])


# 2
func _aim() -> void:
	_clear()
	_away(left)
	var ball := _ball_at(AT, 0.25)
	var own := ball.color
	var p := Vector3(0.2, 1.2, -0.3)
	var dir := _play(AT) - p
	_pose(right, p, _toward(dir))
	await _step(AIM)
	var h := _hand(1)
	var got := _drawn(0.25)
	U.check("pointed at a ball 3.4 m off, the hand aims at it", h.aimed == ball, "aimed %s" % [h.aimed])
	U.check("... the ball glows", Vector3(got.r - own.r, got.g - own.g, got.b - own.b).length() > 0.2,
			"drawn %s, its own %s" % [got, own])
	U.check("... and the hand turns orange", _hand_color(1) == Hands.COLOR_AIM, "hand %s" % _hand_color(1))
	_pose(right, p, _toward(Basis(Vector3.UP, deg_to_rad(20.0)) * dir))
	await _step(AIM)
	U.check("pointed 20 degrees past it, neither", h.aimed == null and _drawn(0.25) == own
			and _hand_color(1) == Hands.COLOR, "aimed %s, ball %s, hand %s" % [h.aimed, _drawn(0.25), _hand_color(1)])
	# from 0.5 m up at the centre of a ball 4.8 m off, through one 2.8 m off on the way (the far one
	# first in the list)
	_clear()
	var far := _ball_at(Vector3(14.5, 0.2, 0.25), 0.25)
	var near := _ball_at(Vector3(12.5, 0.2, 0.25), 0.25)
	var q := Vector3(0.2, 0.5, -0.3)
	_pose(right, q, _toward(_play(Vector3(14.5, 0.2, 0.25)) - q))
	await _step(AIM)
	U.check("pointed through two balls, the hand aims at the nearer", h.aimed == near,
			"aimed the near one %s, the far one %s" % [h.aimed == near, h.aimed == far])


# 2
const SLOPPY := [3.4, 5.0, 8.0, 12.0, 20.0, 27.0]     # m from the hand to a ball on the floor, on open ground behind the start
const EDGE := deg_to_rad(8.0)            # off its surface: in numbers, for a hand allowed to miss by less or more must fail here
const SLOP := deg_to_rad(0.4)            # how close to the edge of what counts as pointing at it the hand is tried


func _sloppy() -> void:
	_away(left)
	var p := Vector3(0.2, 1.3, -0.3)
	var h := _hand(1)
	for far: float in SLOPPY:
		var wrong := []
		for way: Array in [["under", Vector3.DOWN], ["over", Vector3.UP], ["to the left of", Vector3.LEFT], ["to the right of", Vector3.RIGHT]]:
			for by: float in [-SLOP, SLOP]:
				_clear()
				var ball := _ball_at(Vector3(Main.START_POS.x + p.z + 0.8 * far, p.x + 0.6 * far, 0.25), 0.25)
				var to := _play(Vector3(Main.START_POS.x + p.z + 0.8 * far, p.x + 0.6 * far, 0.25)) - p
				var b := _toward(to)
				var off := EDGE + atan(0.25 / to.length()) + by
				b = _toward(b * (cos(off) * Vector3.FORWARD + sin(off) * (way[1] as Vector3)))
				_pose(right, p, b)
				await _step(AIM)
				if (h.aimed == ball) != (by < 0.0):
					wrong.append("%.1f degrees %s it: aimed %s" % [rad_to_deg(off), way[0], h.aimed == ball])
				if by < 0.0 and way[1] == Vector3.DOWN:
					await _pull(1, right, p, b, 10.0, Vector3.ZERO)
					if h.held != ball:
						wrong.append("%.1f degrees under it: does not come" % rad_to_deg(off))
				right.set_input(&"grip", 0.0)
				await _step(2)
		U.check("a ball on the floor %.1f m off: a hand may point as far under it as over it and past it" % far, wrong.is_empty(), ", ".join(wrong))


# 3
func _lock() -> void:
	_clear()
	var ball := _ball_at(AT, 0.25)
	var p := Vector3(0.2, 1.2, -0.3)
	_pose(right, p, _toward(_play(AT) - p))
	await _step(AIM)
	right.set_input(&"grip", 1.0)
	await _step(1)
	var h := _hand(1)
	var locked := h.locked and h.aimed == ball
	var b0 := _toward(_play(AT) - p)
	for k in 30:
		p += Vector3(0.0, 0.0, 0.3 / 60.0)        # back at 0.3 m/s, turning up at 1 rad/s
		_pose(right, p, b0 * Basis(Vector3.RIGHT, k / 60.0))
		await _step(1)
	U.check("the grip locks on the ball aimed at; a slow move pulls nothing", locked and h.locked and h.pull == null
			and ball.U == Vector4.ZERO, "locked %s, then %s, pull %s" % [locked, h.locked, h.pull])
	right.set_input(&"grip", 0.0)
	await _step(20)
	U.check("... and the grip let go, nothing flies", not h.locked and h.pull == null and ball.U == Vector4.ZERO,
			"locked %s, the ball at %.3f m/s" % [h.locked, ball.U.length()])


## Hand i (tracker t) at p locked on toy, then the flick: frames of the wrist turning up at
## turn rad/s, or of the hand moving at move m/s; then held still. Returns the frames until the toy
## flew, the pull, the frames until it was caught (or -1) and its places on the way.
func _pull(i: int, t: XRControllerTracker, p: Vector3, b0: Basis, turn: float, move: Vector3,
		let_go_after := -1) -> Array:
	var h := _hand(i)
	t.set_input(&"grip", 1.0)
	await _step(1)
	if not h.locked:
		return [-1, null, -1, []]
	var flew := -1
	var caught := -1
	var pull: Hands.Pull = null
	var th := 0.0
	var places := []
	for k in 240:
		if k < 8:
			th += turn / 60.0
			p += move / 60.0
		_pose(t, p, b0 * Basis(Vector3.RIGHT, th))
		if k == let_go_after:
			t.set_input(&"grip", 0.0)
		await _step(1)
		if h.pull:
			pull = h.pull
			places.append([pull.toy.l, pull.toy.n])
		if flew < 0 and pull:
			flew = k
		if pull and h.held == pull.toy:
			caught = k
			break
		if pull and h.pull == null:
			break
	return [flew, pull, caught, places]


# 4
func _flick() -> void:
	_clear()
	var ball := _ball_at(AT, 0.25)
	var p := Vector3(0.2, 1.2, -0.3)
	var b0 := _toward(_play(AT) - p)
	_pose(right, p, b0)
	await _step(AIM)
	var res: Array = await _pull(1, right, p, b0, 10.0, Vector3.ZERO)
	var pull: Hands.Pull = res[1]
	if pull == null:
		U.check("a flick of the wrist pulls the ball", false, "no pull (locked %s)" % _hand(1).locked)
		return
	# from the ball's place to the hand's in time T under g: a straight line and g t (T - t) / 2 up, t as
	# much of T as the ball has come of the way over the floor
	var sp: WormholeSpace = main.space
	var from := AT
	var to := sp.chart_position(_hand(1).ball.l, _hand(1).ball.n)
	var over := Vector3(to.x - from.x, to.y - from.y, 0.0)
	var off := 0.0
	var high := 0.0
	for k: int in res[3].size() - 1:
		var x := sp.chart_position(res[3][k][0], res[3][k][1])
		var t := (x - from).dot(over) / over.length_squared() * pull.T
		var arc := 0.5 * BallWorld.GRAVITY * t * (pull.T - t)
		high = maxf(high, arc)
		off = U.worst(off, (x - from.lerp(to, t / pull.T) - Vector3(0.0, 0.0, arc)).length())
	U.check("a flick of the wrist throws the ball, along a throw's parabola", res[0] >= 0 and off < 0.05 and high > 0.2,
			"%.3f m off it at most, %.2f m high, %.2f s to fly" % [off, high, pull.T])
	var flight: float = (res[2] - res[0]) / 60.0
	U.check("... caught by the closed hand before the planned arrival", ball.held == &"right_hand" and res[2] > 0
			and flight > 0.5 * pull.T and flight <= pull.T + 1.0 / 60.0, "held by '%s' %.2f s after it flew (%.2f)"
			% [ball.held, flight, pull.T])
	await _step(20)
	var h := _hand(1)
	var gap: float = (main.space.embed(ball.l, ball.n) - main.space.embed(h.ball.l, h.ball.n)).length()
	U.check("... and drawn in until it touches the hand", absf(gap - 0.25 - Hands.RADIUS) < 2e-3 and not h.glide,
			"centres %.4f m apart (%.4f)" % [gap, 0.25 + Hands.RADIUS])
	right.set_input(&"grip", 0.0)
	await _step(2)


# 5
func _yank() -> void:
	_clear()
	_away(right)
	var cube: BallWorld.Cube = main.toys.cube_on_floor(1.0, Vector2(7.0, -0.9), 0.2, 0.3, Color(0.35, 0.8, 0.75))
	var p := Vector3(-0.25, 1.1, -0.3)
	var b0 := _toward(_play(Vector3(7.0, -0.9, 0.2)) - p)
	_pose(left, p, b0)
	await _step(AIM)
	U.check("the left hand aims at a cube", _hand(0).aimed == cube, "aimed %s" % [_hand(0).aimed])
	var res: Array = await _pull(0, left, p, b0, 0.0, Vector3(0.0, 1.0, 1.6))
	var pull: Hands.Pull = res[1]
	U.check("a yank of the hand back and up pulls the cube to it", pull != null and cube.held == &"left_hand",
			"pull %s, held by '%s'" % [pull, cube.held])
	left.set_input(&"grip", 0.0)
	await _step(2)
	_away(left)


# 6
func _let_go() -> void:
	_clear()
	var ball := _ball_at(AT, 0.25)
	var p := Vector3(0.2, 1.2, -0.3)
	var b0 := _toward(_play(AT) - p)
	_pose(right, p, b0)
	await _step(AIM)
	var res: Array = await _pull(1, right, p, b0, 10.0, Vector3.ZERO, 3)
	var pull: Hands.Pull = res[1]
	U.check("the grip let go after the flick: the ball flies, is not caught", pull != null and res[0] >= 0
			and res[2] < 0 and ball.held == &"" and _hand(1).pull == null,
			"flew %d, caught %d, held by '%s'" % [res[0], res[2], ball.held])


# 7
func _near_first() -> void:
	_clear()
	var far := _ball_at(AT, 0.25)
	var p := Vector3(0.2, 1.2, -0.3)
	var near := _ball_at(Vector3(Main.START_POS.x + p.z, p.x, p.y - 0.29), 0.2)
	near.held = &"test"                      # kinematic: it stays where it is put
	_pose(right, p, _toward(_play(AT) - p))
	await _step(AIM)
	near.held = &""
	await _step(1)
	var aimed := _hand(1).aimed
	right.set_input(&"grip", 1.0)
	await _step(1)
	U.check("a toy within reach is grabbed, not the one pointed at", aimed == far and near.held == &"right_hand"
			and not _hand(1).locked, "aimed at the far one %s, the near one held by '%s'" % [aimed == far, near.held])
	right.set_input(&"grip", 0.0)
	await _step(2)


# 8
# [universe: A, B (chart), R (Toys.ring_point, B) or T (the throat: l, azimuth, elevation of n in
# radians), place, radius]
const SEEN := [["A", Vector3(6.5, 0.4, 0.25), 0.25], ["A", Vector3(4.6, -2.0, 0.25), 0.25],
		["A", Vector3(0.5, 4.6, 0.25), 0.25], ["A", Vector3(-6.0, 0.5, 0.25), 0.25], ["A", Vector3(-5.0, 2.5, 0.25), 0.25],
		["A", Vector3(-4.5, -1.0, 0.25), 0.25], ["A", Vector3(-8.0, 3.0, 0.25), 0.25], ["B", Vector3(-10.0, 2.0, 0.3), 0.3],
		["B", Vector3(-12.0, -2.5, 0.3), 0.3], ["B", Vector3(-13.0, 2.0, 0.3), 0.3], ["T", Vector3(0.8, -0.45, 0.0), 0.3],
		["R", Vector3.ZERO, 0.4]]


func _seen() -> void:
	_away(left)
	var sp: WormholeSpace = main.space
	var p := Vector3(0.2, 1.3, -0.3)
	for cs: Array in SEEN:
		_clear()
		_pose(right, p)
		await _step(2)
		var at: Vector3 = main.toys.ring_point() if cs[0] == "R" else cs[1]
		var q: Array = [at.x, Vector3(cos(at.y) * cos(at.z), sin(at.y) * cos(at.z), sin(at.z))] if cs[0] == "T" \
				else sp.point_from_chart(1.0 if cs[0] == "A" else -1.0, at)
		var ball := main.toys.world.add(q[0], q[1], Vector4.ZERO, cs[2], Color(0.75, 0.35, 0.9))
		ball.held = &"test"                      # kinematic: it stays where it is seen while the hand turns to it
		var h := _hand(1)
		var way := _toward_geodesic(h, sp.embed(ball.l, ball.n))
		ball.held = &""
		_pose(right, p, _toward(way[0]))
		await _step(AIM)
		var name := "a ball at %s %s" % [cs[0], at]
		U.check(name + ": aimed at", h.aimed == ball, "aimed %s, %.1f m along, the geodesic %.2f m from its centre" % [h.aimed == ball, h.aim_s, way[1]])
		var res: Array = await _pull(1, right, p, _toward(way[0]), 10.0, Vector3.ZERO)
		var pull: Hands.Pull = res[1]
		U.check(name + ": pulled and caught", pull != null and h.held == ball and (res[2] - res[0]) / 60.0 <= pull.T + 1.0 / 60.0,
				"caught %.2f s after it flew (%.2f planned)" % [(res[2] - res[0]) / 60.0, pull.T if pull else 0.0])
		right.set_input(&"grip", 0.0)
		await _step(2)


# 9
func _from_throat() -> void:
	_clear()
	_away(left)
	var sp: WormholeSpace = main.space
	main.place_on_axis(0.0, 180.0)                  # facing universe A
	main.set_fall(false)
	var ball := _ball_at(Vector3(9.0, 1.0, 0.25), 0.25)
	var p := Vector3(0.2, 1.3, -0.3)
	_pose(right, p, Basis.IDENTITY)
	await _step(2)
	var h := _hand(1)
	var way := _toward_geodesic(h, sp.embed(ball.l, ball.n), Vector2(-50, 10))
	_pose(right, p, _toward(way[0]))
	await _step(AIM)
	U.check("hovering in the throat, a ball on universe A's floor is aimed at", h.aimed == ball,
			"aimed %s, %.2f m along, the geodesic %.2f m from its centre; the hand at l %.2f" % [h.aimed, h.aim_s, way[1], h.ball.l])
	var res: Array = await _pull(1, right, p, _toward(way[0]), 10.0, Vector3.ZERO)
	var pull: Hands.Pull = res[1]
	U.check("... pulled up into the throat and caught", pull != null and ball.held == &"right_hand" and h.held == ball,
			"%.2f s to fly; caught %.2f s after it flew" % [pull.T if pull else 0.0, (res[2] - res[0]) / 60.0])
	right.set_input(&"grip", 0.0)
	await _step(2)
	main.place(main.START_POS, main.START_FORWARD)
	main.set_fall(true)
	await _step(1)


## Hand 1's beam as the renderer has it: [drawn, its points, colour].
func _drawn_beam() -> Array:
	var m: ShaderMaterial = main.renderer.beams[1].material_override
	var n: int = m.get_shader_parameter("beam_n")
	var pts: PackedVector4Array = m.get_shader_parameter("beam_p")
	return [main.renderer.beams[1].visible, pts.slice(0, n), m.get_shader_parameter("beam_col")]


# 10
func _beam() -> void:
	_clear()
	_away(left)
	var sp: WormholeSpace = main.space
	var ball := _ball_at(AT, 0.25)
	var p := Vector3(0.2, 1.2, -0.3)
	var dir := _play(AT) - p
	_pose(right, p, _toward(dir))
	await _step(AIM)
	var h := _hand(1)
	U.check("the beam off: none drawn", not main.hands.beam and not _drawn_beam()[0], "drawn %s" % _drawn_beam()[0])
	main.menu.show_beam(true)
	await _step(2)
	var b := _drawn_beam()
	var pts: PackedVector4Array = b[1]
	var at := sp.embed(h.ball.l, h.ball.n)
	var C := sp.embed(ball.l, ball.n)
	var gap := 0.0          # of what BEAM_STEP allows between two points
	for k in pts.size() - 1:
		gap = U.worst(gap, (pts[k + 1] - pts[k]).length() / (Hands.BEAM_STEP * ((pts[k] - at).length() + Hands.BEAM_NEAR)))
	U.check("the beam on: from the hand to the ball it aims at, in steps of BEAM_STEP at most, orange",
			b[0] and h.aimed == ball and pts.size() >= 2 and (pts[0] - at).length() < 1e-4
			and (pts[pts.size() - 1] - C).length() < 1e-3 and gap <= 1.001 and b[2] == Hands.COLOR_AIM,
			"drawn %s, %d points, %.4f of the step at most, from %.5f m off the hand to %.5f m off the ball's centre, colour %s"
			% [b[0], pts.size(), gap, (pts[0] - at).length(), (pts[pts.size() - 1] - C).length(), b[2]])
	# a little past it: the beam ends where, seen from the hand, it passes nearest the ball: abreast of it
	var past := Basis(Vector3.UP, deg_to_rad(4.0)) * dir
	_pose(right, p, _toward(past))
	await _step(AIM)
	b = _drawn_beam()
	pts = b[1]
	var E: Vector4 = pts[pts.size() - 1]
	var along := (C - at).normalized()
	U.check("... pointing 4 degrees past it: still at it, the beam ending abreast of the ball",
			h.aimed == ball and absf((C - E).dot(along)) < 1e-3,
			"aimed %s, the ball's centre %.4f m farther from the hand than the beam's end" % [h.aimed == ball, (C - E).dot(along)])
	_pose(right, p, _toward(Basis(Vector3.UP, deg_to_rad(20.0)) * dir))
	await _step(AIM)
	b = _drawn_beam()
	pts = b[1]
	U.check("... pointing past it: to the floor, pale", b[0] and h.aimed == null and absf(pts[pts.size() - 1].z + sp.lift) < 1e-4
			and b[2] == Hands.BEAM_COLOR, "aimed %s, ends %.5f m up, colour %s" % [h.aimed, pts[pts.size() - 1].z + sp.lift, b[2]])
	# at the throat's centre: through it into universe B
	_pose(right, p, _toward(_play(Vector3(0.0, 0.0, sp.lift)) - p))
	await _step(2)
	b = _drawn_beam()
	pts = b[1]
	var into := false
	for q: Vector4 in pts:
		into = into or (sp.point_of(q)[0] < -sp.L)
	U.check("... toward the throat: through it into universe B", b[0] and into, "%d points, into B %s" % [pts.size(), into])
	right.set_input(&"grip", 1.0)
	right.set_input(&"by_button", true)
	await _step(2)
	right.set_input(&"by_button", false)
	await _step(1)
	U.check("... none while the hand holds a toy", h.held != null and not _drawn_beam()[0], "holds %s, drawn %s" % [h.held, _drawn_beam()[0]])
	right.set_input(&"grip", 0.0)
	main.menu.show_beam(false)
	await _step(2)
	U.check("off again: none", not _drawn_beam()[0])


## The pointing direction from hand h (room) whose geodesic passes nearest C (R^4): on a grid of
## 2 degrees, pitches from pitches.x to pitches.y, then of 0.1 degrees round the best (the throat
## magnifies what is seen through it many times): [direction, how near].
func _toward_geodesic(h: Hands.Hand, C: Vector4, pitches := Vector2(-20, 50)) -> Array:
	var coarse := _grid(h, C, Vector2(-60, 60), pitches, 2.0)
	return _grid(h, C, Vector2(coarse[2].x - 2.0, coarse[2].x + 2.0), Vector2(coarse[2].y - 2.0, coarse[2].y + 2.0), 0.1)


## The grid's best: [direction, how near, (yaw, pitch)].
func _grid(h: Hands.Hand, C: Vector4, yaws: Vector2, pitches: Vector2, step: float) -> Array:
	var sp: WormholeSpace = main.space
	var best := Vector3.ZERO
	var best_at := Vector2.ZERO
	var nearest := INF
	for iy in roundi((yaws.y - yaws.x) / step) + 1:
		var yaw := yaws.x + iy * step
		for ip in roundi((pitches.y - pitches.x) / step) + 1:
			var pitch := pitches.x + ip * step
			var d := Vector3(-sin(deg_to_rad(yaw)), sin(deg_to_rad(pitch)), -cos(deg_to_rad(yaw))).normalized()
			var r := sp.ray(h.ball.l, h.ball.n, WormholeSpace.combine(h.room, d), Hands.PULL_RANGE)
			var pts: Array = r[0]
			for j in pts.size() - 1:
				var A: Vector4 = pts[j]
				var AB: Vector4 = pts[j + 1] - A
				var t := clampf((C - A).dot(AB) / maxf(AB.length_squared(), 1e-12), 0.0, 1.0)
				var dist := (C - A - t * AB).length()
				if dist < nearest:
					nearest = dist
					best = d
					best_at = Vector2(yaw, pitch)
	return [best, nearest, best_at]


# 11
func _far_side() -> void:
	_clear()
	_away(left)
	var sp: WormholeSpace = main.space
	# the head on the axis 10.4 m out (chart A (10.4, 0, lift)), facing the throat
	main.place_on_axis(12.0, 0.0)
	main.set_fall(false)
	var p := Vector3(0.2, 1.3, -0.3)
	_pose(right, p, Basis.IDENTITY)
	await _step(2)
	var h := _hand(1)
	# deep in the sphere's shadow: a path round the rim lingers there near the throat, and the least
	# change of a throw would send it elsewhere
	var ball := _ball_at(Vector3(-8.5, 1.5, 0.25), 0.25)
	var P := sp.chart_position(h.ball.l, h.ball.n)
	var V := Vector3(-8.5, 1.5, 0.25) - P
	var centre := Vector3(0.0, 0.0, sp.lift)
	var past := (P + V * (centre - P).dot(V) / V.length_squared() - centre).length()
	var way := _toward_geodesic(h, sp.embed(ball.l, ball.n))
	_pose(right, p, _toward(way[0]))
	await _step(AIM)
	U.check("flying over the start, a ball on A's floor behind the throat's sphere, seen round its rim, is aimed at",
			past < sp.Rout - 1.0 and h.aimed == ball, "the straight line %.2f m from the centre, aimed %s, the geodesic %.2f m from its centre"
			% [past, h.aimed == ball, way[1]])
	var res: Array = await _pull(1, right, p, _toward(way[0]), 10.0, Vector3.ZERO)
	U.check("... pulled round the rim and caught", res[1] != null and h.held == ball, "caught %.2f s after it flew" % ((res[2] - res[0]) / 60.0))
	right.set_input(&"grip", 0.0)
	await _step(2)
	main.place(main.START_POS, main.START_FORWARD)
	main.set_fall(true)
	await _step(1)
	# straight lines to the right, 35 and 25 m off
	for d: float in [35.0, 25.0]:
		_clear()
		var c := Vector3(9.7 - 0.3 * d, 0.2 + 0.95 * d, 0.25)
		var far := _ball_at(c, 0.25)
		_pose(right, p, _toward(_play(c) - p))
		await _step(AIM)
		var want: bool = d < Hands.PULL_RANGE
		U.check("a ball %.0f m off along a straight line: %s" % [d, "aimed at" if want else "not aimed at (PULL_RANGE)"],
				(h.aimed == far) == want, "aimed %s" % [h.aimed == far])


# 12
## Pillars stand between the hand and the ball: one like universe A's, then two that touch.
func _in_the_way() -> void:
	_away(left)
	var world := main.toys.world
	var p := Vector3(0.2, 1.3, -0.3)
	var hand := Vector2(Main.START_POS.x + p.z, p.x)
	var to := Vector2(0.3, 1.0).normalized()
	var from := hand + to * 7.0
	for both in [false, true]:
		_clear()
		world.scene = main.scene.duplicate()
		var mid := hand + to * 4.0
		var aside := to.orthogonal()
		world.scene.pillars_A = [mid + 1.5 * aside, mid - 1.5 * aside].map(func(x: Vector2) -> Array: return [x.x, x.y, 1.6, 8.0]) \
				if both else [[mid.x + 0.1 * aside.x, mid.y + 0.1 * aside.y, 0.45, 8.0]]
		var ball := _ball_at(Vector3(from.x, from.y, 0.25), 0.25)
		var b0 := _toward(_play(Vector3(from.x, from.y, 0.25)) - p)
		_pose(right, p, b0)
		await _step(AIM)
		var res: Array = await _pull(1, right, p, b0, 10.0, Vector3.ZERO)
		var pull: Hands.Pull = res[1]
		var took: float = (res[2] - res[0]) / 60.0
		var came: float = (from - hand).length() / (Hands.PULL_TIME + Hands.PULL_TIME_PER_M * (from - hand).length())
		var fast := ball.U.length()
		if not both:
			U.check("a pillar in the pulled ball's way: it gets round it and is caught, no faster than thrown", pull != null
					and ball.held == &"right_hand" and pull.t > took - 0.1 and fast <= pull.fast + 1.0, "after %.2f s, at %.1f m/s" % [took, fast])
		else:
			await _step(FALL)
			# off them as off a wall
			U.check("two it can't get round: stopped by them, let be and not flung off", pull != null and res[2] < 0
					and _hand(1).pull == null and ball.held == &"" and fast < BallWorld.RESTITUTION_FLOOR * came
					and _on_floor(ball), "came at %.1f m/s, let go at %.1f m/s" % [came, fast])
		right.set_input(&"grip", 0.0)
		await _step(1)
	world.scene = main.scene


## Live, with the menu's stick held.
func _held_stick(delta: float) -> void:
	if stick != 0:
		U.length_row(main).slide(stick, delta)    # before the step, as Menu.handle_input does
	if sinking != 0.0:
		main.lift_to(main.space.lift - sinking * delta)
	main.live_frame(delta)


## The right hand pulls a ball that is in the air at AIR (thrown up, it comes back there meanwhile):
## in the frame of the flick.
func _pulled() -> BallWorld.Ball:
	main.drive = _held_stick
	_clear()
	_away(left)
	left.set_input(&"grip", 0.0)
	right.set_input(&"grip", 0.0)
	var b0 := _toward(_play(AIR) - HAND)
	_pose(right, HAND, b0)
	await _step(1)
	var ball := _ball_at(AIR, 0.2)
	ball.U = WormholeSpace.vector_from_chart(1.0, ball.n, Vector3(0.0, 0.0, 0.9))
	await _step(AIM)
	right.set_input(&"grip", 1.0)
	await _step(1)
	var h := _hand(1)
	for k in 40:
		_pose(right, HAND, b0 * Basis(Vector3.RIGHT, minf(k + 1, 8) * 10.0 / 60.0))
		await _step(1)
		if h.pull:
			return ball
	U.check("a ball in the air is pulled", false, "locked %s, pull %s" % [h.locked, h.pull])
	return ball


func _on_floor(b: BallWorld.Ball) -> bool:
	return main.space.height(b.l, b.n) < b.radius + 0.02


## Broken off: the ball is no hand's at once, and it falls to the floor.
func _check_free(what: String, ball: BallWorld.Ball) -> void:
	await _step(1)
	var free := ball.held == &"" and _hand(0).pull == null and _hand(1).pull == null
	var from: float = main.space.height(ball.l, ball.n)
	await _step(FALL)
	U.check(what + ": the ball is free and falls", free and ball.held == &"" and _on_floor(ball),
			"free at once %s, held by '%s', %.2f m up, %.2f m up %d frames later"
			% [free, ball.held, from, main.space.height(ball.l, ball.n), FALL])


## The hand that pulled it pulls it again from where it lies, and catches it.
func _check_again(what: String, ball: BallWorld.Ball) -> void:
	right.set_input(&"grip", 0.0)
	var at: Vector3 = _play(main.space.chart_position(ball.l, ball.n))
	var b0 := _toward(at - HAND)
	_pose(right, HAND, b0)
	await _step(AIM)
	var res: Array = await _pull(1, right, HAND, b0, 10.0, Vector3.ZERO)
	U.check(what + ": the same hand pulls it again and catches it", res[2] > 0 and _hand(1).held == ball
			and ball.held == &"right_hand", "the ball at %s in the room, held by '%s'" % [at, ball.held])
	right.set_input(&"grip", 0.0)
	await _step(1)


## The pull goes on: the hand, closed all the while, catches the ball.
func _check_caught(what: String, ball: BallWorld.Ball) -> void:
	var h := _hand(1)
	var n := 0
	while n < 200 and h.held == null and h.pull != null:
		await _step(1)
		n += 1
	U.check(what + ": the ball comes and is caught", h.held == ball and ball.held == &"right_hand",
			"held by '%s' after %d frames, %.2f m from the hand" % [ball.held, n, _gap(ball)])
	right.set_input(&"grip", 0.0)
	await _step(1)


# 13
func _length_changed() -> void:
	for lengths: Array in [[8.0, 10.0], [8.0, 0.0], [8.0, 80.0], [80.0, 8.0]]:
		U.set_length(main, lengths[0])
		var ball: BallWorld.Ball = await _pulled()
		U.set_length(main, lengths[1])
		await _check_caught("the throat from %.0f to %.0f m" % lengths, ball)
	U.set_length(main, Main.LENGTH)


# 13
func _height_changed() -> void:
	for lifts: Array in [[Main.LIFT, 3.0], [3.0, 1.0], [1.0, -1.5], [-1.5, Main.LIFT]]:
		main.set_lift(lifts[0])
		var ball: BallWorld.Ball = await _pulled()
		main.set_lift(lifts[1])
		await _check_caught("the throat's centre from %.1f to %.1f m over the floor" % lifts, ball)
	main.set_lift(Main.LIFT)


# 13
## The stick held from before the hand aims until it has the ball.
func _stretching() -> void:
	for dir in [1, -1]:
		U.set_length(main, 20.0)
		stick = dir
		var ball: BallWorld.Ball = await _pulled()
		await _check_caught("the throat %s all along" % ("stretched" if dir > 0 else "shortened"), ball)
		stick = 0
	U.set_length(main, Main.LENGTH)


# 13
## The way leads through the throat itself, which changes as the ball comes.
func _stretching_through() -> void:
	for c: Array in [["has grown by 4 m", Main.LIFT, U.set_length.bind(main, Main.LENGTH + 4.0)],
			["goes on stretching", Main.LIFT, set.bind("stick", 1)],
			["has sunk by 3 m, the floor in it since", Main.LIFT, main.set_lift.bind(2.0)],
			["has risen off the floor", 1.0, main.set_lift.bind(Main.LIFT)],
			["goes on sinking", 4.5, set.bind("sinking", 1.0)], ["goes on rising", 0.5, set.bind("sinking", -1.0)]]:
		var ball: BallWorld.Ball = await _pulled_through(c[1])
		(c[2] as Callable).call()
		await _check_caught("pulled through a throat that %s" % c[0], ball)
		stick = 0
		sinking = 0.0
		U.set_length(main, Main.LENGTH)
	var ball: BallWorld.Ball = await _pulled_through(Main.LIFT)
	main.set_lift(-main.space.Rout - 0.5)
	for k in FALL:
		await _step(1)
	U.check("the throat all under the floor: the ball is let be on the side where it was", _hand(1).pull == null and _hand(1).held == null
			and ball.held == &"" and ball.l < 0.0 and _on_floor(ball), "held by '%s', pull %s, l %.2f, %.2f m up"
			% [ball.held, _hand(1).pull, ball.l, main.space.height(ball.l, ball.n)])
	main.set_lift(Main.LIFT)


## The right hand pulls a ball from universe B's floor, the throat's centre lift over it: in the frame of the flick.
func _pulled_through(lift: float) -> BallWorld.Ball:
	var sp: WormholeSpace = main.space
	main.drive = _held_stick
	main.set_lift(lift)
	main.place(Main.START_POS, Main.START_FORWARD)
	_clear()
	_pose(right, HAND, Basis.IDENTITY)
	right.set_input(&"grip", 0.0)
	await _step(2)
	var q: Array = sp.point_from_chart(-1.0, Vector3(-13.0, 2.0, 0.3))
	var ball := main.toys.world.add(q[0], q[1], Vector4.ZERO, 0.3, Color(0.75, 0.35, 0.9))
	var b0 := _toward(_toward_geodesic(_hand(1), sp.embed(ball.l, ball.n))[0])
	_pose(right, HAND, b0)
	await _step(AIM)
	right.set_input(&"grip", 1.0)
	await _step(1)
	for k in 20:
		_pose(right, HAND, b0 * Basis(Vector3.RIGHT, minf(k + 1, 8) * 10.0 / 60.0))
		await _step(1)
		if _hand(1).pull:
			return ball
	U.check("a ball seen through the throat is pulled", false, "aimed %s, locked %s" % [_hand(1).aimed, _hand(1).locked])
	return ball


# 13
## The check's own flow, on from its last warm-up to the long throat: it takes the toys away, changes
## the length and gives both back.
func _speed_check() -> void:
	var ball: BallWorld.Ball = await _pulled()
	var b := main.bench
	b.start()
	await _step(2)
	b.preparing = b.preparing.slice(-2)
	b.phase_t = Bench.PREPARE
	await _step(2)
	var long := is_equal_approx(2.0 * main.space.Lc, Bench.LONG) and not main.toys.world.balls.has(ball)
	b._finish("")
	U.check("the speed check went to the long throat and gave the length and the ball back", long
			and is_equal_approx(2.0 * main.space.Lc, Main.LENGTH) and main.toys.world.balls == [ball] and not main.hold)
	await _check_caught("the speed check run", ball)


# 13
func _tracking_lost() -> void:
	var what := "the hand's tracking lost"
	var ball: BallWorld.Ball = await _pulled()
	for pose in [&"grip", &"aim"]:
		right.invalidate_pose(pose)
	await _step(1)
	var lost := not _hand(1).on
	await _step(FALL)
	U.check(what + ": the ball flies by, free, to the floor", lost and ball.held == &"" and _hand(1).pull == null
			and _on_floor(ball), "off %s, held by '%s', pull %s, %.2f m up" % [lost, ball.held, _hand(1).pull,
			main.space.height(ball.l, ball.n)])
	await _check_again(what, ball)


# 13
func _taken_over() -> void:
	var what := "the other hand takes the ball"
	var ball: BallWorld.Ball = await _pulled()
	# the hand's centre at the ball's: in flight it moves on less than its radius a frame
	_pose(left, _play(main.space.chart_position(ball.l, ball.n)))
	left.set_input(&"grip", 1.0)
	await _step(1)
	var took := _hand(0).held == ball and ball.held == &"left_hand" and _hand(1).pull == null and _hand(1).held == null
	right.set_input(&"grip", 0.0)
	await _step(30)
	U.check(what + ": the pull ends, and it stays in that hand", took and _hand(0).held == ball
			and ball.held == &"left_hand", "took %s, held by '%s'" % [took, ball.held])
	left.set_input(&"grip", 0.0)
	await _check_free(what + " and lets it go", ball)


# 13
func _put_back() -> void:
	var ball: BallWorld.Ball = await _pulled()
	right.set_input(&"ax_button", true)
	await _step(1)
	right.set_input(&"ax_button", false)
	await _step(FALL)
	var world := main.toys.world
	var h := _hand(1)
	U.check("everything put back: every toy new and free, the hand empty",
			world.balls.size() == Toys.BALLS_A.size() + 1 and not world.balls.has(ball) and h.pull == null and h.held == null
			and (world.balls + world.cubes).all(func(b: BallWorld.Body) -> bool: return b.held == &""),
			"%d balls, pull %s" % [world.balls.size(), h.pull])


# 13
## More balls than there is room for: the pulled one is the oldest, and goes.
func _room_made() -> void:
	var ball: BallWorld.Ball = await _pulled()
	for i in BallWorld.MAX_BALLS:
		main.toys.ball_on_floor(1.0, Vector2(18.0, i), 0.2, Color.WHITE)
	var kept := main.toys.world.balls.has(ball)
	await _step(1)
	var h := _hand(1)
	U.check("the oldest toy goes in its flight: the pull ends", not kept and h.pull == null and h.held == null,
			"in the world %s, pull %s" % [kept, h.pull])
	right.set_input(&"grip", 0.0)


# 13
func _both_pull() -> void:
	_clear()
	main.drive = _held_stick
	var p := [Vector3(-HAND.x, HAND.y, HAND.z), HAND]
	var ts := [left, right]
	var ball := _ball_at(AT, 0.25)
	for i in 2:
		ts[i].set_input(&"grip", 0.0)
		_pose(ts[i], p[i], _toward(_play(AT) - p[i]))
	await _step(2 * AIM)
	for t: XRControllerTracker in ts:
		t.set_input(&"grip", 1.0)
	await _step(1)
	var both := _hand(0).locked and _hand(0).aimed == ball and _hand(1).locked and _hand(1).aimed == ball
	var twice := false
	for k in 120:
		for i in 2:
			_pose(ts[i], p[i], _toward(_play(AT) - p[i]) * Basis(Vector3.RIGHT, minf(k + 1, 8) * 10.0 / 60.0))
		await _step(1)
		twice = twice or (_hand(0).pull != null and _hand(1).pull != null)
		if _hand(0).held or _hand(1).held:
			break
	var by := 0 if _hand(0).held else 1
	U.check("both hands locked on one ball flick: one of them pulls and catches it, the other stays empty",
			both and not twice and _hand(by).held == ball and ball.held == _hand(by).ball.held
			and _hand(1 - by).held == null and _hand(1 - by).pull == null and not _hand(1 - by).locked,
			"both locked %s, both pulled %s, held by '%s'" % [both, twice, ball.held])
	left.set_input(&"grip", 0.0)
	right.set_input(&"grip", 0.0)
	await _check_free("... and let go", ball)
	_away(left)


## The right hand, pulling, opens and closes on a small ball beside it.
func _take_beside() -> BallWorld.Ball:
	right.set_input(&"grip", 0.0)
	await _step(1)
	var h := _hand(1)
	var near := _ball_at(main.space.chart_position(h.ball.l, h.ball.n) - Vector3(0.0, 0.0, 0.16), 0.1)
	right.set_input(&"grip", 1.0)
	await _step(1)
	return near


## From a ball's surface to the hand's centre.
func _gap(b: BallWorld.Ball) -> float:
	var h := _hand(1)
	return main.toys.world.distance_to(b, main.space.embed(h.ball.l, h.ball.n))


# 14
func _hand_busy() -> void:
	var ball: BallWorld.Ball = await _pulled()
	var near: BallWorld.Ball = await _take_beside()
	var h := _hand(1)
	var took := h.held == near and h.pull != null
	var kept := took
	var closest := INF
	var came := 0.0                          # m/s along chart x: toward the hand less than 0,
	var back := 0.0                          # and off it
	for k in FALL:
		await _step(1)
		kept = kept and h.held == near and near.held == &"right_hand"
		closest = minf(closest, _gap(ball))
		var vx := WormholeSpace.vector_to_chart(1.0, ball.n, ball.U).x
		came = minf(came, vx)
		back = U.worst(back, vx)
	U.check("a toy taken from beside: the pulled one arrives, and the hand keeps what it took",
			kept and closest < Hands.CATCH_REACH, "took it %s, held by '%s', the pulled one %.2f m from the hand at the nearest"
			% [took, near.held, closest])
	# off a full hand it comes back softer than off a wall (BallWorld.RESTITUTION_KINEMATIC, 0.3)
	U.check("... the pulled one bounces off softly and falls", ball.held == &"" and h.pull == null and _on_floor(ball)
			and came < -3.0 and back > 0.0 and back < -0.5 * came,
			"held by '%s', came at %.2f m/s, went off at %.2f, now %.2f m up" % [ball.held, -came, back, main.space.height(ball.l, ball.n)])
	right.set_input(&"grip", 0.0)
	await _step(1)


# 14
func _hand_freed() -> void:
	var ball: BallWorld.Ball = await _pulled()
	var near: BallWorld.Ball = await _take_beside()
	var h := _hand(1)
	var took := h.held == near
	right.set_input(&"grip", 0.0)
	for k in FALL:
		await _step(1)
		if _gap(ball) < Hands.CATCH_REACH:
			right.set_input(&"grip", 1.0)
			await _step(1)
			break
	U.check("... let go of in time, the hand catches the pulled one after all", took and h.held == ball
			and ball.held == &"right_hand" and near.held == &"", "took the near one %s, now holds the pulled one %s" % [took, h.held == ball])
	right.set_input(&"grip", 0.0)
	await _step(1)
	main.drive = main.live_frame
