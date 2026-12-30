extends SceneTree
## Ball and cube physics checks (desktop, run with --fixed-fps 60 in a small window: the checks look
## at no picture, and a frame costs by its pixels; shot.png, the window at the end, as big as
## --resolution gives), exit status 1 on any failure:
##   godot --path . --resolution 160x90 --fixed-fps 60 -s res://tests/physics_test.gd [-- shot.png]
## 1. the demo's balls and cubes at rest on the floors of universes A and B stay at rest
## 2. energy 1/2|U|^2 + g phi is conserved in free flight into the mouth, through the throat
## 3. a ball rolled along universe A's floor passes under the mouth and stays on the floor in A
## 4. two balls collide and conserve momentum along the line of centres (flat region); two held
##    ones that touch do not
## 5. cubes: the body axes are parallel-transported, a tumbling cube keeps its energy in free
##    flight through the throat, a sliding cube stops after v^2 / (2 mu g) without tipping or
##    rolling, a thrown cube comes to rest flat on a face, a cube thrown into the mouth comes out of
##    universe B's and comes to rest flat on B's floor, a ball pushes a cube, a cube pushes a cube,
##    a pillar stops a cube
## 6. gravity through the wormhole (the field itself: tests/gravity_test.gd): a ball let go right
##    over the throat's centre falls into it as that field says (it prints how long a uniform field
##    takes over the same length), through it into universe B and up to the height it fell from, n
##    staying +z; under the mouth the floor pushes a ball away from the point under the throat's
##    centre as that field says, and one right on that point rests; a ball set down 1 m off it rolls
##    away by itself and comes to rest where the push no longer beats rolling friction (2-6 without
##    air drag but that one: they check the motion itself)
## 7. the demo as the headset shows it: the thrown ball goes through to universe B and comes to
##    rest on its floor, the thrown cube in front of the mouth; the ball dropped into the throat's top
##    goes through to B once, falls past B's mouth onto B's floor and comes to rest; the toys at rest
##    stay
## 8. nothing hangs in the air. Each way a support can go from under sleeping cubes (stacks of 2, 3 and
##    5): removed as the oldest toy, taken by a hand, pulled, hit by a ball; a cube or a ball in a hand
##    lowered slower than cubes that fall asleep move; a cube pushed as slowly; a hand that props a cube
##    and loses its tracking; a counterweight taken off; the toys put back; the throat's length changed,
##    with a cube floating in it, a ball asleep near the mouth, a cube over another's edge. Held from
##    end to end it wakes nothing that stays where it is, on the floor inside a lowered throat too; nor does the height of the throat's centre. After each, and in random piles,
##    whatever is asleep stays where it is when woken (_hanging). A cube whose support stays sleeps on, a
##    hit goes through sleeping cubes, stacks and piles fall asleep whole (it prints what their frames
##    cost awake and asleep)
## Then, with a screenshot path given, saves one with a ball inside the throat.

const U := preload("res://tests/util.gd")

var main: Main
var frames := 0
var flier: BallWorld.Ball
var roller: BallWorld.Ball
var e0 := 0.0
var emax := 0.0
var flier_lmin := INF
var roller_low := 0.0
var roller_lmin := INF
var cubes_at_start: Array[Vector4] = []
var hands: Hands                         # 8: the game's own, with poses and grips set by the test
var input := Controls.new()
# a throw into the mouth that goes through the throat without touching the floor (2, 5b): chart A
const FLIGHT_FROM := Vector3(9.0, 0.3, 2.2)
const FLIGHT_V := Vector3(-9.0, -0.3, 7.7)


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.toys.demo = false         # only the toys at rest
	root.add_child(main)


func _energy(b: BallWorld.Ball) -> float:
	var U: Vector4 = b.U
	return 0.5 * U.dot(U) + BallWorld.GRAVITY * main.space.potential(b.l, b.n)


func _process(_delta: float) -> bool:
	frames += 1
	var sp: WormholeSpace = main.space
	var w: BallWorld = main.toys.world
	if frames == 2:
		# universe A's, and a ball and a cube in B
		U.check("the demo's toys are there", w.balls.size() == Toys.BALLS_A.size() + 1 and w.cubes.size() == Toys.CUBES_A.size() + 1,
				"%d balls, %d cubes" % [w.balls.size(), w.cubes.size()])
		for c in w.cubes:
			cubes_at_start.append(sp.embed(c.l, c.n))
	if frames == 150:
		# 1: the initial balls are still at rest on the floor after 2.5 s
		var worst_v := 0.0
		var worst_h := 0.0
		for b in w.balls:
			worst_v = U.worst(worst_v, b.U.length())
			worst_h = U.worst(worst_h, absf(sp.height(b.l, b.n) - b.radius))
		U.check("balls at rest stay at rest", worst_v < 0.05 and worst_h < 0.01, "max speed %.4f m/s, max |H - radius| %.4f m" % [worst_v, worst_h])
		var cube_moved := 0.0
		var cube_tilt := 0.0
		var cube_floor := 0.0
		for i in w.cubes.size():
			var c := w.cubes[i]
			cube_moved = U.worst(cube_moved, (sp.embed(c.l, c.n) - cubes_at_start[i]).length())
			cube_tilt = U.worst(cube_tilt, _tilt(c))
			cube_floor = U.worst(cube_floor, absf(_lowest(c)))
		U.check("cubes at rest stay at rest (under the mouth too)", w.cubes.size() == cubes_at_start.size() and cube_moved < 0.002 and cube_tilt < 0.01 and cube_floor < 0.003,
				"%d cubes, moved %.5f m, tilt %.5f rad, lowest corner %.5f m from the floor" % [w.cubes.size(), cube_moved, cube_tilt, cube_floor])
		w.balls.clear()
		w.cubes.clear()
		w.air = false          # 2-6b check the motion itself: no air drag (6c turns it on)
		# 2: a ball thrown into the mouth, through the throat, without touching anything: in free
		# flight until it comes within 10 cm of the floor (more than a substep's way: a contact leaves
		# it just at its radius over the floor), seen one physics substep at a time
		var p := sp.point_from_chart(1.0, FLIGHT_FROM)
		flier = w.add(p[0], p[1], WormholeSpace.vector_from_chart(1.0, p[1], FLIGHT_V), 0.2, Color.WHITE)
		e0 = _energy(flier)
		var t := 0.0
		while t < 3.0:
			w.step(BallWorld.DT, [])
			t += BallWorld.DT
			if sp.height(flier.l, flier.n) < flier.radius + 0.1:
				break
			emax = U.worst(emax, absf(_energy(flier) - e0))
			flier_lmin = minf(flier_lmin, flier.l)
		U.check("energy conserved in free flight through the throat", emax < 1e-4 * absf(e0) and flier_lmin < -sp.L,
				"max |dE| %.7f of E %.3f, the flier down to l = %.2f in free flight for %.2f s (universe B below %.2f)" % [emax, e0, flier_lmin, t, -sp.L])
		w.balls.clear()
		# 3: a ball rolling along the floor under the mouth
		var q := sp.point_from_chart(1.0, Vector3(9.0, -0.6, 0.3))
		roller = w.add(q[0], q[1], 7.0 * WormholeSpace.vector_from_chart(1.0, q[1], Vector3(-1.0, 0.0, 0.0)), 0.3, Color.WHITE)
		for i in 180:
			w.step(1.0 / 60.0, [])
			roller_low = U.worst(roller_low, absf(sp.height(roller.l, roller.n) - roller.radius))
			roller_lmin = minf(roller_lmin, roller.l)
		var rx := sp.chart_position(roller.l, roller.n)
		U.check("a ball rolled under the mouth stays on the floor in universe A", roller_lmin > sp.L and rx.x < -2.0 and roller_low < 0.02,
				"now at chart A %s, l at least %.2f (A above %.2f), |H - radius| at most %.4f" % [rx, roller_lmin, sp.L, roller_low])
		# 4: head-on collision in mid-air (flat A): horizontal momentum conserved, RESTITUTION_BALL (and two
		# held balls do not collide); far from
		# the wormhole, where gravity is uniform (nearer, it pulls a little toward the throat)
		w.balls.clear()
		var a := sp.point_from_chart(1.0, Vector3(28.0, 4.0, 2.0))
		var c := sp.point_from_chart(1.0, Vector3(29.0, 4.0, 2.0))
		var ba := w.add(a[0], a[1], 3.0 * WormholeSpace.vector_from_chart(1.0, a[1], Vector3(1, 0, 0)), 0.25, Color.WHITE)
		var bc := w.add(c[0], c[1], Vector4.ZERO, 0.25, Color.WHITE)
		for i in 18:
			w.step(1.0 / 60.0, [])
		var va: Vector3 = _chart_vel(ba)
		var vc: Vector3 = _chart_vel(bc)
		var e := BallWorld.RESTITUTION_BALL
		U.check("collision: momentum and restitution", absf(va.x + vc.x - 3.0) < 1e-3 and absf(vc.x - va.x - 3.0 * e) < 1e-2,
				"p %.4f (3.0), separation speed %.4f (%.4f)" % [va.x + vc.x, vc.x - va.x, 3.0 * e])
		# two held balls that touch, moving at each other: the hands place both, neither pushes the other
		w.balls.clear()
		var c2 := sp.point_from_chart(1.0, Vector3(28.45, 4.0, 2.0))
		var h1 := w.add(a[0], a[1], WormholeSpace.vector_from_chart(1.0, a[1], Vector3(1, 0, 0)), 0.25, Color.WHITE)
		var h2 := w.add(c2[0], c2[1], WormholeSpace.vector_from_chart(1.0, c2[1], Vector3(-1, 0, 0)), 0.25, Color.WHITE)
		h1.held = &"left_hand"
		h2.held = &"right_hand"
		var u1: Vector4 = h1.U
		var u2: Vector4 = h2.U
		w.step(1.0 / 60.0, [])
		U.check("two held balls that touch don't push each other", h1.U == u1 and h2.U == u2,
				"velocities %s, %s" % [_chart_vel(h1), _chart_vel(h2)])
		_cube_checks(sp, w)
		_gravity_checks(sp, w)
		_support_checks(sp, w)
		_length_checks(sp, w)
		_lift_checks(sp, w)
		_low_checks(sp, w)
		_sleep_checks(sp, w)
		# a ball inside the throat for the screenshot
		w.balls.clear()
		main.toys.spawn()
		main.toys.launch_in = -1.0
		main.toys.drop_in = -1.0
		var tb := w.add(1.0, Vector3(1.0, 0.13, -0.5).normalized(), Vector4.ZERO, 0.3, Color(0.2, 0.9, 0.9))
		tb.held = &"test"
	if frames == 156:
		if OS.get_cmdline_user_args().size() > 0:
			root.get_texture().get_image().save_png(OS.get_cmdline_user_args()[0])
		U.finish(self)
		return false
	return false


func _chart_vel(b: BallWorld.Body) -> Vector3:
	var U: Vector4 = b.U
	var n: Vector3 = b.n
	return U.x * n + Vector3(U.y, U.z, U.w)   # flat A chart


# ---------------------------------------------------------------- cubes

## A cube at chart point x of universe A, turned by yaw, with chart velocity v and
## angular velocity w (body coordinates).
func _cube(x: Vector3, yaw: float, v: Vector3, w: Vector3, half: float, tilt := Vector3.ZERO) -> BallWorld.Cube:
	var sp: WormholeSpace = main.space
	var p := sp.point_from_chart(1.0, x)
	var b := Basis(Vector3(0, 0, 1), yaw) * Basis.from_euler(tilt)
	var F := []
	for ax in [b.x, b.y, b.z]:
		F.append(WormholeSpace.vector_from_chart(1.0, p[1], ax))
	return main.toys.world.add_cube(p[0], p[1], WormholeSpace.vector_from_chart(1.0, p[1], v), F, w, half, Color.WHITE)


## Angle between the cube's nearest body axis and the floor normal (0: resting flat on a face).
func _tilt(c: BallWorld.Cube) -> float:
	var up: Vector4 = main.space.height_grad(c.l, c.n).normalized()
	var best := 0.0
	for A: Vector4 in c.F:
		best = maxf(best, absf(A.dot(up)))
	return acos(minf(best, 1.0))


## Height of the cube's lowest corner above the floor (first order at the centre, as the solver).
func _lowest(c: BallWorld.Cube) -> float:
	var sp: WormholeSpace = main.space
	var g := BallWorld.to_body(c.F, sp.height_grad(c.l, c.n))
	return sp.height(c.l, c.n) - c.half * (absf(g.x) + absf(g.y) + absf(g.z))


func _cube_energy(c: BallWorld.Cube) -> float:
	var U: Vector4 = c.U
	var wb: Vector3 = c.w
	return BallWorld.cube_mass(c) * (0.5 * U.dot(U) + BallWorld.GRAVITY * main.space.potential(c.l, c.n)) \
			+ 0.5 * BallWorld.cube_inertia(c) * wb.dot(wb)


func _run(w: BallWorld, seconds: float) -> void:
	for i in int(seconds * 60.0):
		w.step(1.0 / 60.0, [])


func _cube_checks(sp: WormholeSpace, w: BallWorld) -> void:
	w.balls.clear()
	w.cubes.clear()

	# 5a: without gravity the free step transports the body axes like a geodesic does
	var p := sp.point_from_chart(1.0, Vector3(7.0, 1.2, 4.0))
	var V := WormholeSpace.vector_from_chart(1.0, p[1], Vector3(-1.0, -0.1, 0.05).normalized())
	var F0 := [WormholeSpace.vector_from_chart(1.0, p[1], Vector3(0.6, 0.8, 0.0)),
			WormholeSpace.vector_from_chart(1.0, p[1], Vector3(-0.8, 0.6, 0.0)),
			WormholeSpace.vector_from_chart(1.0, p[1], Vector3(0.0, 0.0, 1.0))]
	var st := [p[0], p[1], V, F0]
	for i in 1800:                     # 10 m through the throat at 1 m/s
		st = sp.dynamics_step(st[0], st[1], st[2], 1.0 / 180.0, 0.0, st[3])
	var g := sp.geodesic(p[0], p[1], V, 10.0, F0)
	var err: float = absf(st[0] - g[0])
	for i in 3:
		err = U.worst(err, (st[3][i] - g[2][i]).length())
	U.check("cube axes parallel-transported", err < 1e-4, "free step vs geodesic after 10 m into the throat (l %.2f): %.7f" % [g[0], err])

	# 5b: a tumbling cube flies through the throat without touching anything
	var flier := _cube(FLIGHT_FROM, 0.3, FLIGHT_V, Vector3(3.0, -2.0, 5.0), 0.2)
	var e0 := _cube_energy(flier)
	var emax_c := 0.0
	var ortho := 0.0
	for i in 180:
		w.step(1.0 / 60.0, [])
		if _lowest(flier) < 0.02:
			break
		emax_c = U.worst(emax_c, absf(_cube_energy(flier) - e0))
		for a in 3:
			for b in 3:
				ortho = U.worst(ortho, absf(flier.F[a].dot(flier.F[b]) - (1.0 if a == b else 0.0)))
	U.check("tumbling cube: energy conserved in free flight", emax_c < 1e-4 * absf(e0) and ortho < 1e-5 and flier.l < -sp.L,
			"max |dE| %.7f of E %.3f, axes orthonormal to %.7f, reached l = %.2f" % [emax_c, e0, ortho, flier.l])
	w.cubes.clear()

	# 5c: a cube sliding on the floor stops after v^2 / (2 mu g), flat, without rolling
	var slider := _cube(Vector3(12.0, 4.0, 0.25), 0.4, Vector3(0.0, 3.0, 0.0), Vector3.ZERO, 0.25)
	var x0 := sp.chart_position(slider.l, slider.n)
	var tilt := 0.0
	var spin := 0.0
	var t := 0.0
	var usec := 0
	var steps := 0
	while t < 3.0:
		var t0 := Time.get_ticks_usec()
		w.step(1.0 / 60.0, [])
		usec += Time.get_ticks_usec() - t0
		steps += 1
		t += 1.0 / 60.0
		tilt = U.worst(tilt, _tilt(slider))
		spin = U.worst(spin, slider.w.length())
	var cost := usec / 1000.0 / steps
	var dist := (sp.chart_position(slider.l, slider.n) - x0).length()
	var expect := 9.0 / (2.0 * BallWorld.FRICTION_CUBE * BallWorld.GRAVITY)
	U.check("sliding cube stops after v^2 / (2 mu g), without tipping or rolling",
			absf(dist - expect) < 0.05 * expect and tilt < 0.01 and spin < 0.05 and slider.U.length() < 1e-3,
			"%.3f m (%.3f), tilt %.4f rad, spin %.4f rad/s, %.2f ms per 60 Hz frame for one cube" % [dist, expect, tilt, spin, cost])
	w.cubes.clear()

	# 5d: a thrown, spinning cube comes to rest flat on a face and falls asleep
	var thrown := _cube(Vector3(12.0, -4.0, 1.5), 0.2, Vector3(-2.5, 0.8, 1.5), Vector3(4.0, -3.0, 2.0), 0.25, Vector3(0.5, 0.3, 0.0))
	_run(w, 5.0)
	U.check("thrown cube comes to rest flat on a face", _tilt(thrown) < 0.01 and absf(_lowest(thrown)) < 0.002 and thrown.still > BallWorld.SLEEP_TIME,
			"tilt %.4f rad, lowest corner %.4f m, still for %.2f s" % [_tilt(thrown), _lowest(thrown), thrown.still])
	w.cubes.clear()

	# 5e: a cube thrown into the mouth comes out of universe B's, lands on B's floor and comes to rest
	# flat there
	var through := _cube(FLIGHT_FROM, 0.2, Vector3(-8.0, -0.3, 7.0), Vector3(4.0, -3.0, 2.0), 0.2)
	var lmin := INF
	for i in 600:
		w.step(1.0 / 60.0, [])
		lmin = minf(lmin, through.l)
	var bx := sp.chart_position(through.l, through.n)
	U.check("a cube thrown into the mouth comes to rest flat on universe B's floor", lmin < -sp.L and through.l < -sp.L
			and _tilt(through) < 0.01 and absf(_lowest(through)) < 0.002 and through.still > BallWorld.SLEEP_TIME,
			"down to l %.2f, rests at chart B %s, tilt %.4f rad, lowest corner %.4f m, still for %.2f s" % [lmin, bx, _tilt(through), _lowest(through), through.still])
	w.cubes.clear()

	# 5f: a ball rolls into a cube resting on the floor and pushes it
	var target := _cube(Vector3(10.0, -6.0, 0.25), 0.0, Vector3.ZERO, Vector3.ZERO, 0.25)
	var bp := sp.point_from_chart(1.0, Vector3(12.0, -6.0, 0.3))
	var ball := w.add(bp[0], bp[1], WormholeSpace.vector_from_chart(1.0, bp[1], Vector3(-4.0, 0.0, 0.0)), 0.3, Color.WHITE)
	var c0 := sp.chart_position(target.l, target.n)
	var gap_min := 1e9
	for i in 180:
		w.step(1.0 / 60.0, [])
		var d := (sp.embed(ball.l, ball.n) - sp.embed(target.l, target.n)).length()
		gap_min = minf(gap_min, d)
	var pushed := sp.chart_position(target.l, target.n) - c0
	var bv := WormholeSpace.vector_to_chart(1.0, ball.n, ball.U)
	U.check("ball pushes a cube", pushed.x < -0.1 and absf(pushed.y) < 0.05 and gap_min > 0.25 + 0.3 - 0.02 and _tilt(target) < 0.01,
			"cube moved %s m, ball now at %.2f m/s, closest centres %.3f m (touching %.2f)" % [str(pushed), bv.x, gap_min, 0.55])
	w.balls.clear()
	w.cubes.clear()

	# 5g: a cube slides into another one and pushes it, without passing into it
	var hitter := _cube(Vector3(13.0, 7.0, 0.25), 0.0, Vector3(-4.0, 0.0, 0.0), Vector3.ZERO, 0.25)
	var resting := _cube(Vector3(11.5, 7.05, 0.25), 0.3, Vector3.ZERO, Vector3.ZERO, 0.25)
	var r0 := sp.chart_position(resting.l, resting.n)
	var inside := 0.0
	for i in 180:
		w.step(1.0 / 60.0, [])
		inside = U.worst(inside, _depth_in(hitter, resting))
		inside = U.worst(inside, _depth_in(resting, hitter))
	var moved := (sp.chart_position(resting.l, resting.n) - r0).length()
	U.check("cube pushes a cube, no passing through", moved > 0.1 and inside < 0.02 and resting.U.length() < 1e-3 and hitter.U.length() < 1e-3,
			"pushed %.3f m, deepest overlap %.4f m" % [moved, inside])
	w.cubes.clear()

	# 5h: a pillar of universe A stops a cube
	var pil: Array = main.scene["pillars_A"][0]
	var runner := _cube(Vector3(pil[0], pil[1] - 2.0, 0.25), 0.5, Vector3(0.0, 5.0, 0.0), Vector3.ZERO, 0.25)
	var closest := 1e9
	for i in 180:
		w.step(1.0 / 60.0, [])
		var x := sp.chart_position(runner.l, runner.n)
		closest = minf(closest, Vector2(x.x - pil[0], x.y - pil[1]).length())
	# it touches: no farther than with a corner toward the pillar
	U.check("a pillar stops a cube", closest > pil[2] + 0.25 - 0.02 and closest < pil[2] + 0.25 * sqrt(2.0) + 0.02,
			"closest approach of the centre to the axis %.3f m (pillar %.2f + half 0.25)" % [closest, pil[2]])
	w.cubes.clear()

	# 5i: a cube hits another or a ball, any way round and turning: what one gains the other loses, friction too
	var rng := RandomNumberGenerator.new()
	rng.seed = 336
	var hits := 0
	var lost := Vector2.ZERO             # of the momentum that changed hands, and of its moment
	for k in 300:
		w.balls.clear()
		w.cubes.clear()
		w.pushes = {}
		var any := func() -> Vector3: return Vector3(rng.randfn(), rng.randfn(), rng.randfn())
		var x := Vector3(14.0, 4.0, 12.0)
		var way: Vector3 = any.call().normalized()
		_cube(x, rng.randf_range(-PI, PI), 2.0 * way + 0.5 * any.call(), 2.0 * any.call(), 0.25, any.call())
		if k % 3 == 0:
			_ball(x + 0.42 * way, 0.25, 0.5 * any.call())
		else:
			_cube(x + 0.42 * way, rng.randf_range(-PI, PI), 0.5 * any.call(), 2.0 * any.call(), 0.2, any.call())
		var contacts := w._find_contacts([] as Array[BallWorld.Ball], w._centres())
		if contacts.is_empty():
			continue
		var bodies: Array = w.cubes + w.balls
		var from := bodies.map(func(b: BallWorld.Body) -> Vector3: return sp.chart_position(b.l, b.n) - x)
		var before := bodies.map(_momentum)
		w._solve(contacts)
		var gained := bodies.map(_momentum)
		for i in 2:
			for j in 2:
				gained[i][j] -= before[i][j]
			gained[i][1] += (from[i] as Vector3).cross(gained[i][0])
		var passed: float = gained[0][0].length()
		if passed > 1e-3:
			hits += 1
			lost = Vector2(maxf(lost.x, (gained[0][0] + gained[1][0]).length() / passed), maxf(lost.y, (gained[0][1] + gained[1][1]).length() / passed))
	U.check("a cube that hits a cube or a ball passes on what it loses, turning too", hits > 150 and lost.x < 1e-3 and lost.y < 1e-3,
			"%d hits, %s of the momentum lost, %s m of its moment" % [hits, lost.x, lost.y])
	w.balls.clear()
	w.cubes.clear()

	# 5j: a cube that falls flat bounces a little
	var fallen := _cube(Vector3(12.0, -3.0, 0.201), 0.3, Vector3(0.0, 0.0, -2.0), Vector3.ZERO, 0.2)
	var up := 0.0
	for i in 12:
		w.step(BallWorld.DT, [])
		up = maxf(up, _chart_vel(fallen).z)
	U.check("a cube that falls flat bounces a little", absf(up - 2.0 * BallWorld.RESTITUTION_CUBE) < 0.05, "%.3f m/s up after 2 m/s down" % up)
	w.cubes.clear()


## A toy's momentum and the moment of its turning, in chart A.
func _momentum(b: BallWorld.Body) -> Array:
	var c := b as BallWorld.Cube
	if not c:
		return [pow((b as BallWorld.Ball).radius, 3.0) * _chart_vel(b), Vector3.ZERO]
	return [BallWorld.cube_mass(c) * _chart_vel(c),
			BallWorld.cube_inertia(c) * WormholeSpace.vector_to_chart(1.0, c.n, BallWorld.from_body(c.F, c.w))]


## How deep the corners and edge midpoints of cube P are inside cube Q's box (0: not at all).
func _depth_in(P: BallWorld.Cube, Q: BallWorld.Cube) -> float:
	var w: BallWorld = main.toys.world
	var bp := w.box4(P)
	var bq := w.box4(Q)
	var deepest := 0.0
	for s: Vector3 in BallWorld.SAMPLES:
		var d: Vector4 = bp[0] + P.half * (s.x * bp[1] + s.y * bp[2] + s.z * bp[3]) - bq[0]
		var o := Vector3(Q.half - absf(d.dot(bq[1])), Q.half - absf(d.dot(bq[2])), Q.half - absf(d.dot(bq[3])))
		if o.x > 0.0 and o.y > 0.0 and o.z > 0.0:
			deepest = maxf(deepest, minf(o.x, minf(o.y, o.z)))
	return deepest


# ---------------------------------------------------------------- gravity

## First moment a ball touches the floor (s), or -1.
func _first_touch(w: BallWorld, b: BallWorld.Ball, seconds: float) -> float:
	var sp: WormholeSpace = main.space
	var t := 0.0
	while t < seconds:
		for k in 3:                           # one physics substep at a time
			w.step(BallWorld.DT, [])
			t += BallWorld.DT
			if sp.height(b.l, b.n) < b.radius + 1e-3 or b.U.dot(sp.height_grad(b.l, b.n)) > 0.0:
				return t
	return -1.0


func _gravity_checks(sp: WormholeSpace, w: BallWorld) -> void:
	w.balls.clear()
	w.cubes.clear()

	# 6a: a ball of the demo's size let go right over the throat's centre, 1.5 m over the curved zone:
	# along n = +z the potential is f(l) + lift, so l'' = -g f'(l); it falls into the throat, through
	# it into universe B and up to the l it fell from, and back
	var rad: float = Toys.DROP_RADIUS
	var top := sp.point_from_chart(1.0, Vector3(0.0, 0.0, sp.lift + sp.Rout + 1.5))
	var l0: float = top[0]
	var bt := w.add(l0, top[1], Vector4.ZERO, rad, Color.WHITE)
	var t := 0.0
	var t_mid := -1.0
	var l_low := INF
	var off := 0.0
	var prev: float = bt.l
	while t < 8.0:
		w.step(BallWorld.DT, [])
		t += BallWorld.DT
		off = U.worst(off, bt.n.distance_to(Vector3(0.0, 0.0, 1.0)))
		if t_mid < 0.0 and bt.l <= 0.0:
			t_mid = t - BallWorld.DT * bt.l / (bt.l - prev)     # where l crossed 0, linearly
		if t_mid > 0.0 and bt.l > prev:
			break                               # past its lowest l: on its way back
		l_low = minf(l_low, bt.l)
		prev = bt.l
	w.balls.clear()
	# the same in small RK4 steps of l'' = -g f'(l); and a uniform field over the same length, to compare
	var tm := _fall_along_axis(sp, l0)
	var tu := sqrt(2.0 * l0 / BallWorld.GRAVITY)
	U.check("let go over the throat's centre: into the throat as the field says, through it to B and up as high",
			absf(t_mid - tm) < 0.01 and absf(l_low + l0) < 1e-3 and off < 1e-9,
			"to the middle %.3f s (%.3f; uniform %.3f s), up to l %.4f in B (%.4f), n off +z by %s" % [t_mid, tm, tu, l_low, -l0, String.num_scientific(off)])

	# 6b: on the floor under the mouth: 2.5 m off the point under the throat's centre the floor pushes
	# a ball away from that point, at what the field there leaves over rolling friction; right on the
	# point it rests
	var pa := sp.point_from_chart(1.0, Vector3(2.5, 0.0, 0.25))
	var pushed := w.add(pa[0], pa[1], Vector4.ZERO, 0.25, Color.WHITE)
	var pc := sp.point_from_chart(1.0, Vector3(0.0, 0.0, 0.25))
	var middle := w.add(pc[0], pc[1], Vector4.ZERO, 0.25, Color.WHITE)
	var G := sp.potential_grad(pushed.l, pushed.n)
	var N := sp.height_grad(pushed.l, pushed.n).normalized()
	var up := G.dot(N)
	var along := (G - up * N).length()
	var a := BallWorld.GRAVITY * (along - BallWorld.ROLLING_RESISTANCE * up)
	_run(w, 0.5)
	var v_want := a / BallWorld.ROLLING_DRAG * (1.0 - exp(-BallWorld.ROLLING_DRAG * 0.5))
	var vp := WormholeSpace.vector_to_chart(1.0, pushed.n, pushed.U)
	U.check("under the mouth the floor pushes a ball away from the point under the throat's centre, as the field says",
			absf(vp.x - v_want) < 0.03 * v_want and absf(vp.y) < 1e-6 and middle.U.length() < 1e-9,
			"2.5 m off it: %.4f m/s outward after 0.5 s (%.4f: %.4f g along the floor against %.4f g of rolling friction); right on it %.6f m/s"
			% [vp.x, v_want, along, BallWorld.ROLLING_RESISTANCE * up, middle.U.length()])
	w.balls.clear()

	# 6c (with air, as in the headset): a ball set down at rest 1 m off the point under the throat's
	# centre rolls away by itself and comes to rest beyond where the push gives way to rolling
	# friction (found here on the floor along chart A's x)
	w.air = true
	var pe := sp.point_from_chart(1.0, Vector3(1.0, 0.0, 0.25))
	var away := w.add(pe[0], pe[1], Vector4.ZERO, 0.25, Color.WHITE)
	_run(w, 10.0)
	var x10 := sp.chart_position(away.l, away.n)
	_run(w, 50.0)
	var x60 := sp.chart_position(away.l, away.n)
	var holds := _held_from(sp, 0.25)
	U.check("set down 1 m off the point under the throat's centre, a ball rolls away by itself and rests where friction holds it",
			away.l > sp.L and x60.x > holds and absf(x60.y) < 1e-3 and away.U.length() < 0.02,
			"chart A x 1 -> %.2f after 10 s -> %.2f after 60 s, %.4f m/s; friction holds it beyond x %.2f" % [x10.x, x60.x, away.U.length(), holds])
	w.balls.clear()

	# 7: the scene as the headset shows it: the throw, then the drop
	main.toys.spawn()
	main.toys.launch_in = -1.0
	main.toys.drop_in = -1.0
	var resting := []
	for b in w.balls + w.cubes:
		resting.append([b, sp.embed(b.l, b.n)])
	_run(w, Toys.LAUNCH_DELAY)
	var thrown: Array[BallWorld.Body] = main.toys.throw()
	var orange := thrown[1] as BallWorld.Ball
	var orange_low := INF
	for i in roundi((Toys.DROP_DELAY - Toys.LAUNCH_DELAY) * 60.0):
		w.step(1.0 / 60.0, [])
		orange_low = minf(orange_low, orange.l)
	var dropped: BallWorld.Ball = main.toys.drop()
	var crossings := 0
	var was := signf(dropped.l)
	for i in 40 * 60:
		w.step(1.0 / 60.0, [])
		orange_low = minf(orange_low, orange.l)
		if signf(dropped.l) != was:
			crossings += 1
			was = signf(dropped.l)
	var at_rest := []
	for b in w.balls + w.cubes:
		at_rest.append(sp.embed(b.l, b.n))
	_run(w, 2.0)
	var creep := 0.0
	var speed := 0.0
	var all := w.balls + w.cubes
	for i in all.size():
		creep = U.worst(creep, (sp.embed(all[i].l, all[i].n) - at_rest[i]).length())
		speed = U.worst(speed, all[i].U.length())
	var moved := 0.0
	for r in resting:
		moved = U.worst(moved, (sp.embed(r[0].l, r[0].n) - r[1]).length())
	var cube_at := sp.chart_position(thrown[0].l, thrown[0].n)
	var drop_at := sp.chart_position(dropped.l, dropped.n)
	U.check("the demo: the thrown ball through to universe B, at rest on its floor; the thrown cube in front of the mouth",
			orange.l < -sp.L and absf(sp.height(orange.l, orange.n) - orange.radius) < 1e-3 and thrown[0].l > sp.L and cube_at.x > 4.0,
			"the ball down to l %.2f, now at chart B %s; the cube at chart A %s" % [orange_low, sp.chart_position(orange.l, orange.n), cube_at])
	U.check("... the ball dropped into the throat's top goes through to B once and comes to rest on B's floor",
			crossings == 1 and dropped.l < -sp.L and absf(sp.height(dropped.l, dropped.n) - dropped.radius) < 1e-3,
			"%d crossings of the throat's middle, at chart %s %s" % [crossings, "B" if dropped.l < 0.0 else "A", drop_at])
	U.check("... the toys at rest stay, all at rest at the end", moved < 2e-3 and speed < 0.05 and creep < 1e-5 and all.size() == resting.size() + 3,
			"the resting ones moved %.4f m at most; all now at %.3f m/s at most, %.7f m in the last 2 s; %d toys" % [moved, speed, creep, all.size()])
	w.balls.clear()
	w.cubes.clear()


## The time a body let go at l0 > L on n = +z takes to reach the throat's middle: l'' = -g f'(l),
## RK4 in small steps.
func _fall_along_axis(sp: WormholeSpace, l0: float) -> float:
	var g := BallWorld.GRAVITY
	var l := l0
	var v := 0.0
	var h := 1e-4
	var t := 0.0
	while true:
		var a1: float = -g * sp.gravity_f(l)[1]
		var a2: float = -g * sp.gravity_f(l + 0.5 * h * v)[1]
		var a3: float = -g * sp.gravity_f(l + 0.5 * h * v + 0.25 * h * h * a1)[1]
		var a4: float = -g * sp.gravity_f(l + h * v + 0.5 * h * h * a2)[1]
		var nl := l + h * v + h * h / 6.0 * (a1 + a2 + a3)
		v += h / 6.0 * (a1 + 2.0 * a2 + 2.0 * a3 + a4)
		if nl <= 0.0:
			return t + l / (l - nl) * h
		l = nl
		t += h
	return 0.0


## How far along chart A's x from the point under the throat's centre rolling friction starts to hold
## a ball of radius rad against the floor's push (the farther of the two such places), by bisection
## of the push against its share of the weight at the ball's centre.
func _held_from(sp: WormholeSpace, rad: float) -> float:
	var lo := 3.0              # pushed here
	var hi := 30.0             # held here
	for _it in 40:
		var x := 0.5 * (lo + hi)
		var p := sp.point_from_chart(1.0, Vector3(x, 0.0, rad))
		var G := sp.potential_grad(p[0], p[1])
		var N := sp.height_grad(p[0], p[1]).normalized()
		var up := G.dot(N)
		if (G - up * N).length() > BallWorld.ROLLING_RESISTANCE * up:
			lo = x
		else:
			hi = x
	return hi


# ---------------------------------------------------------------- sleep and support

const NEW := Hands.NEW_CUBE_HALF         # 8 stacks what the left hand makes
const SITE := Vector2(13.0, 0.4)         # chart A: behind the start, clear of the obstacles, in front of the hands


## A crooked stack of cubes at chart A's at, from the floor (or z) up.
func _stack(at: Vector2, halves: Array, z := 0.0) -> Array[BallWorld.Cube]:
	var out: Array[BallWorld.Cube] = []
	for i in halves.size():
		var h: float = halves[i]
		out.append(_cube(Vector3(at.x + 0.02 * (i % 3), at.y - 0.015 * (i % 2), z + h), 0.3 * i, Vector3.ZERO, Vector3.ZERO, h))
		z += 2.0 * h
	return out


## A random pile at chart A's where: three cubes below, two over the gaps between them, one on top, all
## awry, and two balls against them.
func _pile(rng: RandomNumberGenerator, where: Vector2) -> void:
	for i in 6:
		var level := 0 if i < 3 else (1 if i < 5 else 2)
		var at: Vector2 = [Vector2(0.18, 0.0).rotated(TAU * i / 3.0), Vector2(0.17, 0.0).rotated(PI * i), Vector2.ZERO][level]
		at += where + Vector2(rng.randf_range(-0.03, 0.03), rng.randf_range(-0.03, 0.03))
		_cube(Vector3(at.x, at.y, (2 * level + 1) * NEW + 0.01 * level), rng.randf_range(-PI, PI), Vector3.ZERO, Vector3.ZERO, NEW)
	for i in 2:
		var out := Vector2(1.0, 0.0).rotated(rng.randf_range(0.0, TAU))
		_ball(Vector3(where.x + out.x, where.y + out.y, 0.25), 0.25, Vector3(-out.x, -out.y, 0.0))


func _ball(x: Vector3, radius: float, v := Vector3.ZERO) -> BallWorld.Ball:
	var p := main.space.point_from_chart(1.0, x)
	return main.toys.world.add(p[0], p[1], WormholeSpace.vector_from_chart(1.0, p[1], v), radius, Color.WHITE)


func _height(b: BallWorld.Body) -> float:
	return main.space.height(b.l, b.n)


func _empty(w: BallWorld) -> void:
	w.balls.clear()
	w.cubes.clear()
	hands.empty()
	for i in 2:
		_hand(i, Vector3(8.0, -3.0 + 6.0 * i, 1.0))
		input.hands[i].squeeze = 0.0
	_frames(w, 2)


## Hand i at chart A's x, pointing along dir.
func _hand(i: int, x: Vector3, dir := Vector3(-1.0, 0.0, 0.0), turn := 0.0) -> void:
	var room := func(v: Vector3) -> Vector3: return Vector3(v.y, v.z, v.x)
	input.hands[i].grip = Transform3D(Basis.looking_at(room.call(dir)) * Basis(Vector3.RIGHT, turn),
			room.call(x - Main.START_POS))
	input.hands[i].aim = input.hands[i].grip
	input.hands[i].tracked = true
	input.hands[i].pointed = true


## n frames at 60 Hz as Main.advance runs them, or until done.
func _frames(w: BallWorld, n: int, done := Callable()) -> bool:
	for k in n:
		if done.is_valid() and done.call():
			return true
		w.step(1.0 / 60.0, hands.balls())
		hands.update(1.0 / 60.0, main.viewer.head(1.6), Transform3D(Basis.IDENTITY, Vector3(0.0, 1.6, 0.0)), input, true, false, false)
	return done.is_valid() and done.call()


func _all_asleep(w: BallWorld) -> bool:
	return w.cubes.all(BallWorld.asleep)


## The toys as they are, in a world of their own.
func _copy(w: BallWorld) -> BallWorld:
	var out := BallWorld.new(w.space, w.scene)
	for list: Array in [w.balls, w.cubes]:
		for b: BallWorld.Body in list:
			var c: BallWorld.Body = b.get_script().new()
			for p in b.get_script().get_script_property_list():
				if p.usage & PROPERTY_USAGE_SCRIPT_VARIABLE:
					c.set(p.name, b.get(p.name))
			if c is BallWorld.Cube:
				out.cubes.append(c)
			else:
				out.balls.append(c)
	return out


## How far any one sleeping toy would get in so many frames if it woke with those round it held where
## they are: nothing while something holds it. Asks the physics itself, with no notion of a support.
func _hanging(w: BallWorld, frames := 30) -> float:
	var far := 0.0
	var all := w.balls + w.cubes
	for i in all.size():
		if not BallWorld.asleep(all[i]):
			continue
		var alone := _copy(w)
		var others := alone.balls + alone.cubes
		var b: BallWorld.Body = others.pop_at(i)
		b.still = 0.0
		for o: BallWorld.Body in others:
			o.held = &"test"
			o.U = Vector4.ZERO
			if o is BallWorld.Cube:
				(o as BallWorld.Cube).w = Vector3.ZERO
			if (w.space.embed(o.l, o.n) - w.space.embed(b.l, b.n)).length() > 1.2:      # out of its reach
				if o is BallWorld.Cube:
					alone.cubes.erase(o)
				else:
					alone.balls.erase(o)
		for k in frames:
			alone.step(1.0 / 60.0, hands.balls())
		far = maxf(far, (w.space.embed(b.l, b.n) - w.space.embed(all[i].l, all[i].n)).length())
	return far


func _support_checks(sp: WormholeSpace, w: BallWorld) -> void:
	hands = Hands.new(sp, w)
	hands.add(&"left_hand")
	hands.add(&"right_hand")
	for way: String in ["removed as the oldest", "taken by a hand", "pulled", "hit by a ball"]:
		var bad := []
		var low := INF
		for n in [2, 3, 5]:
			_empty(w)
			var halves := []
			halves.resize(n)
			halves.fill(NEW)
			var up := _stack(SITE, halves)
			var under: BallWorld.Cube = up.pop_front()
			var name := "a stack of %d" % n
			if not _frames(w, 600, _all_asleep.bind(w)):
				bad.append(name + ": never asleep")
				continue
			var top := up[-1]
			var top0 := _height(top)
			var side := Vector3(SITE.x - NEW - 0.06, SITE.y, NEW)
			match way:
				"removed as the oldest":
					for k in BallWorld.MAX_CUBES + 1 - n:
						_cube(Vector3(16.0, -4.0 + k, NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW)
					if w.cubes.has(under):
						bad.append(name + ": not removed")
				"taken by a hand":
					_hand(1, side)
					_frames(w, 3)
					input.right.squeeze = 1.0
					_frames(w, 2)
					if under.held != &"right_hand":
						bad.append(name + ": not taken")
					for k in 40:
						_hand(1, side - Vector3(0.025 * k, 0.0, 0.0))
						_frames(w, 1)
				"pulled":
					var from := Vector3(9.7, 0.2, 1.2)
					var to := Vector3(SITE.x, SITE.y, 0.5 * NEW) - from
					_hand(1, from, to)
					_frames(w, Hands.AIM_EVERY + 1)
					input.right.squeeze = 1.0
					_frames(w, 1)
					for k in 60:
						_hand(1, from, to, minf(k, 8) / 6.0)
						_frames(w, 1)
						if under.held == &"" and not BallWorld.asleep(under) and under.U.length() > 1.0:
							break
					if _height(under) < NEW + 0.01 and under.U.length() < 1.0:
						bad.append(name + ": not pulled")
				"hit by a ball":
					_ball(Vector3(SITE.x - 1.0, SITE.y, 0.3), 0.3, Vector3(9.0, 0.0, 0.0))
			# together, not from below up: no gap opens between those that were on it
			var gaps := 0.0
			if way == "removed as the oldest":
				for k in 6:
					_frames(w, 1)
					for i in range(1, up.size()):
						gaps = maxf(gaps, absf(_height(up[i]) - _height(up[i - 1]) - 2.0 * NEW))
			_frames(w, 240)
			var fell := top0 - _height(top)
			low = minf(low, fell)
			if fell < NEW:
				bad.append("%s: the top one %.3f m down" % [name, fell])
			if gaps > 0.01:
				bad.append("%s: %.3f m apart while they fall" % [name, gaps])
			var hang := _hanging(w)
			if hang > 0.01:
				bad.append("%s: something asleep would move %.3f m" % [name, hang])
		U.check("what slept on a support comes down when it is " + way, bad.is_empty(),
				", ".join(bad) if bad else "the top ones by %.2f m at least" % low)

	# slower than a cube at rest may move: a hand lowers the cube or the ball it holds, with a cube
	# asleep on it, and then takes it away. (On a ball no hand holds a cube does not balance.)
	for on_ball in [false, true]:
		_empty(w)
		var size: float = Toys.DROP_RADIUS if on_ball else NEW
		var at := Vector3(12.0, 0.4, 1.2)
		var grip := at - Vector3(size + 0.06, 0.0, 0.0)
		var held: BallWorld.Body = _ball(at, size) if on_ball else _cube(at, 0.0, Vector3.ZERO, Vector3.ZERO, size)
		_hand(1, grip)
		_frames(w, 5)
		held.l = sp.point_from_chart(1.0, at)[0]
		held.n = sp.point_from_chart(1.0, at)[1]
		input.right.squeeze = 1.0
		_frames(w, 5)
		var awry := 0.0 if on_ball else 0.02
		var rider := _cube(at + Vector3(awry, 0.0, size + NEW), 10.0 * awry, Vector3.ZERO, Vector3.ZERO, NEW)
		var slept := _frames(w, 300, func() -> bool: return BallWorld.asleep(rider))
		var gap := 0.0
		var hang := 0.0
		for k in 300:
			grip.z -= 0.02 / 60.0
			_hand(1, grip)
			_frames(w, 1)
			if BallWorld.asleep(rider) and _height(rider) > NEW + 0.01:      # not slid off a ball
				gap = maxf(gap, absf(w.distance_to(held, sp.embed(rider.l, rider.n)) - NEW))
			if k % 60 == 0:
				hang = maxf(hang, _hanging(w))
		for k in 60:
			grip.y -= 0.025
			_hand(1, grip)
			_frames(w, 1)
		_frames(w, 120)
		hang = maxf(hang, _hanging(w))
		U.check("a cube asleep on a held %s goes down with it at 2 cm/s and falls once it is taken away" % ("ball" if on_ball else "cube"),
				held.held == &"right_hand" and slept and gap < 0.005 and hang < 0.01 and _height(rider) < NEW + 0.01,
				"slept %s, %.4f m above it at most, now %.2f m up" % [slept, gap, _height(rider)])

	# an open hand moves into a sleeping cube as slowly
	_empty(w)
	var shoved := _stack(SITE, [NEW, NEW, NEW])
	var slept := _frames(w, 600, _all_asleep.bind(w))
	var x0 := sp.chart_position(shoved[0].l, shoved[0].n).x
	for k in 600:
		_hand(1, Vector3(SITE.x - NEW - Hands.RADIUS - 0.02 + 0.02 * k / 60.0, SITE.y, NEW))
		_frames(w, 1)
	var pushed := sp.chart_position(shoved[0].l, shoved[0].n).x - x0
	var hang := _hanging(w)
	U.check("a hand pushing at 2 cm/s moves the bottom of a sleeping stack, not into it", slept and absf(pushed - 0.18) < 0.02 and hang < 0.01,
			"slept %s, pushed %.3f m (0.18), asleep it would move %.4f m" % [slept, pushed, hang])

	# a cube tilted on its edge against a hand, which then loses its tracking
	_empty(w)
	var tilt := 0.4
	var z := NEW * (sin(tilt) + cos(tilt))
	# the hand under the raised part of its lower face, there and still before the cube
	var down := Vector3(-sin(tilt), 0.0, -cos(tilt))
	var along := Vector3(-cos(tilt), 0.0, sin(tilt))
	var prop := Vector3(SITE.x, SITE.y, z) + (NEW + Hands.RADIUS - 0.0004) * down + 0.6 * NEW * along
	_hand(1, prop)
	_frames(w, 10)
	var lean := _cube(Vector3(SITE.x, SITE.y, z), 0.0, Vector3.ZERO, Vector3.ZERO, NEW, Vector3(0.0, tilt, 0.0))
	slept = _frames(w, 600, func() -> bool: return BallWorld.asleep(lean)) and _tilt(lean) > 0.3
	var tilt0 := _tilt(lean)
	input.right.tracked = false
	_frames(w, 120)
	U.check("a cube propped by a hand falls flat when the hand loses its tracking", slept and _tilt(lean) < 0.01 and _hanging(w) < 0.01,
			"slept %s, tilt %.2f -> %.4f rad" % [slept, tilt0, _tilt(lean)])

	# hanging over an edge, held by the cube on its other half
	_empty(w)
	var base := _cube(Vector3(SITE.x, SITE.y, 0.3), 0.0, Vector3.ZERO, Vector3.ZERO, 0.3)
	var over := _cube(Vector3(SITE.x + 0.33, SITE.y, 0.6 + NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW)
	var weight := _cube(Vector3(SITE.x + 0.22, SITE.y, 0.6 + 3.0 * NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW)
	slept = _frames(w, 600, _all_asleep.bind(w)) and _height(over) > 0.7
	w.cubes.erase(weight)
	_frames(w, 180)
	U.check("a cube over an edge falls when its counterweight goes", slept and _height(over) < 0.6 and _hanging(w) < 0.01,
			"slept %s, now %.2f m up; the one under it %.3f m" % [slept, _height(over), _height(base)])

	# the toys put back: none of the old ones, asleep or held, is left
	_empty(w)
	var old := _stack(SITE, [NEW, NEW, NEW])
	_frames(w, 300)
	hands.empty()
	main.toys.spawn()
	main.toys.launch_in = -1.0
	main.toys.drop_in = -1.0
	_frames(w, 120)
	var left := old.filter(w.cubes.has)
	U.check("the toys put back: nothing of the old stack stays, nothing hangs", left.is_empty() and _hanging(w) < 0.01,
			"%d left, asleep it would move %.4f m" % [left.size(), _hanging(w)])

	# random piles, and each of them without any one of its toys
	var rng := RandomNumberGenerator.new()
	rng.seed = 255
	var worst := 0.0
	var sound := 0.0
	var dozing := 0
	var tried := 0
	var held_up := 0
	var piles := 12
	for k in piles:
		_empty(w)
		_pile(rng, SITE)
		dozing += 1 if _frames(w, 480, _all_asleep.bind(w)) else 0
		sound = maxf(sound, _hanging(w))
		for i in w.balls.size() + w.cubes.size():
			var less := _copy(w)
			var gone: BallWorld.Body = (less.balls + less.cubes)[i]
			if gone is BallWorld.Cube:
				less.cubes.erase(gone)
			else:
				less.balls.erase(gone)
			tried += 1
			var up := less.cubes.map(_height)
			for m in 30:
				less.step(1.0 / 60.0, hands.balls())
				if m == 0 or m == 29:
					worst = maxf(worst, _hanging(less, 12))
			for m in up.size():
				if up[m] - _height(less.cubes[m]) > 0.02:
					held_up += 1
					break
	U.check("random piles, whole and without any one toy: nothing asleep hangs", worst < 0.01 and sound < 0.01 and dozing == piles and held_up > piles,
			"%d of %d piles asleep within 8 s; asleep they would move %.4f m, without one toy %.4f m at most (%d toys taken, %d held others up)"
			% [dozing, piles, sound, worst, tried, held_up])
	_empty(w)


func _length_checks(sp: WormholeSpace, w: BallWorld) -> void:
	# nearly weightless in the middle of a long throat, a cube drifts on
	main.set_length(WormholeSpace.LENGTH_MAX)
	_empty(w)
	var n := Vector3(0.6, 0.0, 0.8)
	var drift := w.add_cube(2.0, n, Vector4(0.02, 0.0, 0.0, 0.0), [Vector4(1, 0, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0.8, 0, -0.6)],
			Vector3.ZERO, NEW, Color.WHITE)
	_frames(w, 300)
	var went := drift.l - 2.0
	U.check("weightless in a long throat, a slow cube floats on", absf(went - 0.1) < 0.01, "%.3f m in 5 s at 2 cm/s" % went)
	drift.U = Vector4.ZERO
	_frames(w, 120)
	main.set_length(Main.LENGTH)
	var was := sp.embed(drift.l, drift.n)
	_frames(w, 60)
	var fell := (sp.embed(drift.l, drift.n) - was).length()
	U.check("... and falls once the throat is short again", fell > 0.5 and _hanging(w) < 0.01, "%.2f m in 1 s" % fell)

	# a ball friction holds near the mouth until the shorter throat pulls it harder; a stack stays
	_empty(w)
	var ball := _ball(Vector3(9.0, 0.0, 0.25), 0.25)
	var stack := _stack(SITE, [NEW, NEW, NEW])
	var slept := _frames(w, 600, _all_asleep.bind(w)) and BallWorld.asleep(ball)
	var top := _height(stack[-1])
	main.set_length(0.0)
	_frames(w, 180)
	var rolled := sp.chart_position(ball.l, ball.n).x - 9.0
	U.check("a ball asleep near the mouth rolls when the throat's new length pulls it harder", slept and absf(rolled) > 0.02 and _hanging(w) < 0.01,
			"slept %s, %.3f m in 3 s" % [slept, rolled])
	U.check("... and a stack outside stays asleep", _all_asleep(w) and absf(_height(stack[-1]) - top) < 0.002,
			"the top one moved %.4f m" % absf(_height(stack[-1]) - top))
	main.set_length(Main.LENGTH)

	# the menu's row held from end to end. Beyond the cylinder nothing moves against the floor, and
	# gravity turns too little to move these: a cube in either world, under the mouth where it turns
	# most, and a ball. Whether a stack stays only the solver can tell, asked again now and then
	_empty(w)
	stack = _stack(SITE, [NEW, NEW, NEW])
	var calm := [_cube(Vector3(2.5, 0.0, 0.3), 0.4, Vector3.ZERO, Vector3.ZERO, 0.3), _ball(Vector3(14.0, 2.0, 0.2), 0.2),
			main.toys.cube_on_floor(-1.0, Vector2(3.0, 1.0), 0.25, 0.3, Color.WHITE)]
	slept = _frames(w, 600, func() -> bool: return _all_asleep(w) and calm.all(BallWorld.asleep))
	var places := calm.map(func(b: BallWorld.Body) -> Vector4: return _seat(b))
	var woke := {}
	var unsure := [0]
	var changes := 0
	top = _height(stack[-1])
	for end: float in [WormholeSpace.LENGTH_MAX, 0.0, Main.LENGTH]:
		changes += _slide(w, end, func() -> void:
			unsure[0] += int(not stack.all(BallWorld.asleep))
			for i in calm.size():
				if not BallWorld.asleep(calm[i]):
					woke[i] = snappedf(2.0 * sp.Lc, 0.1))
	var off := 0.0
	for i in calm.size():
		off = maxf(off, (_seat(calm[i]) - places[i]).length())
	U.check("the length held from end to end wakes no cube or ball at rest outside the throat", slept and woke.is_empty() and off < 1e-5,
			"slept %s, %d changes, woken (at m): %s, moved %.6f m" % [slept, changes, woke, off])
	U.check("... and a stack there seldom", 10 * unsure[0] < changes and absf(_height(stack[-1]) - top) < 0.002 and _hanging(w) < 0.01,
			"awake after %d of %d changes, the top one moved %.4f m" % [unsure[0], changes, absf(_height(stack[-1]) - top)])

	# under the mouth a short throat pulls inward, a long one outward: a cube out over the edge of
	# another as far as the long one lets it
	_empty(w)
	main.set_length(WormholeSpace.LENGTH_MAX)
	var base := _cube(Vector3(2.5, 0.0, 0.3), 0.0, Vector3.ZERO, Vector3.ZERO, 0.3)
	var over := _cube(Vector3(2.206, 0.0, 0.9), 0.0, Vector3.ZERO, Vector3.ZERO, 0.3)
	slept = _frames(w, 600, _all_asleep.bind(w)) and _height(over) > 0.89
	var worst := [0.0, 0]
	_slide(w, 0.0, func() -> void:
		worst[1] += 1
		if worst[1] % 20 == 0:
			worst[0] = maxf(worst[0], _hanging(w, 12)))
	_frames(w, 120)
	U.check("a cube on the edge of another falls once gravity leans over that edge", slept and _height(over) < 0.6 and worst[0] < 0.01,
			"slept %s, now %.2f m up, asleep it would have moved %.4f m; the one under it %.3f m" % [slept, _height(over), worst[0], _height(base)])

	# cubes at rest against each other in the weightless middle, over its centre, where up stays the same
	# at any length: a shorter cylinder brings them into each other, a longer one parts them. (Three have
	# one right in the centre, where no way is up: that one wakes anyway, and the others with it)
	var bad := []
	var row := func(count: int, apart: float, at := 0.0) -> void:
		main.set_length(70.0)
		_empty(w)
		for k in count:
			var x := Vector2.from_angle(0.1 * k)
			w.add_cube(at + (k - 0.5 * (count - 1)) * (2.0 * NEW + apart), Vector3(0.0, 0.0, 1.0), Vector4.ZERO,
					[Vector4(1, 0, 0, 0), Vector4(0, x.x, x.y, 0), Vector4(0, -x.y, x.x, 0)], Vector3.ZERO, NEW, Color.WHITE)
	for end: float in [69.0, 71.0, Main.LENGTH]:
		row.call(2, -0.0002)
		slept = _frames(w, 120, _all_asleep.bind(w))
		main.set_length(end)
		_frames(w, 1)
		if not slept or w.cubes.any(BallWorld.asleep):
			bad.append("to %.0f m: slept %s" % [end, slept])
	U.check("cubes asleep against each other in the cylinder wake when its length parts them", bad.is_empty(), ", ".join(bad))

	# parted, they float at rest until a much shorter one puts them halfway into each other. (Beside the centre too,
	# where up stays the same for all three and nothing but their way out of each other says that they move)
	var idle := true
	var gap := INF
	for at: float in [0.0, 1.0]:
		row.call(3, 0.04, at)
		_frames(w, 120)
		idle = idle and not w.cubes.any(BallWorld.asleep) and w.cubes.all(func(c: BallWorld.Cube) -> bool: return c.U.length() < BallWorld.SLEEP_SPEED)
		main.set_length(35.0)
		_frames(w, 60)
		gap = minf(gap, minf(w.cubes[1].l - w.cubes[0].l, w.cubes[2].l - w.cubes[1].l) - 2.0 * NEW)
	U.check("... and do not fall asleep one inside another", idle and gap > -0.002, "floated at rest %s, now %.4f m between them" % [idle, gap])

	# the random piles near the mouth, the length changed under them again and again
	var rng := RandomNumberGenerator.new()
	rng.seed = 325
	var far := 0.0
	var dozing := 0
	for k in 6:
		_empty(w)
		main.set_length(rng.randf_range(0.0, 20.0))
		_pile(rng, Vector2(rng.randf_range(1.0, 8.0), rng.randf_range(-2.0, 2.0)))
		for m in 3:
			dozing += int(_frames(w, 480, _all_asleep.bind(w)))
			main.set_length([0.0, WormholeSpace.LENGTH_MAX, rng.randf_range(0.0, 20.0)][m])
			_frames(w, 1)
			far = maxf(far, _hanging(w, 12))
	U.check("random piles under the mouth, the length changed: nothing asleep hangs", far < 0.01 and dozing >= 15,
			"asleep before %d of 18 changes; asleep they would move %.4f m at most" % [dozing, far])
	main.set_length(Main.LENGTH)
	_empty(w)


## The height of the throat's centre held from the menu's down under the floor and back (Menu.LiftRow: 0.02 m at a time).
func _lift_checks(sp: WormholeSpace, w: BallWorld) -> void:
	_empty(w)
	var stack := _stack(SITE, [NEW, NEW, NEW])
	var calm := [_cube(Vector3(12.0, 3.0, 0.3), 0.4, Vector3.ZERO, Vector3.ZERO, 0.3), _ball(Vector3(14.0, 2.0, 0.2), 0.2),
			main.toys.cube_on_floor(-1.0, Vector2(12.0, 1.0), 0.25, 0.3, Color.WHITE)]
	var slept := _frames(w, 600, func() -> bool: return _all_asleep(w) and calm.all(BallWorld.asleep))
	var seat := func(b: BallWorld.Body) -> Vector3: return sp.chart_position(b.l, b.n)
	var places := calm.map(seat)
	var top := _height(stack[-1])
	var woke := {}
	var unsure := 0
	var changes := 0
	for end: float in [-1.5, Main.LIFT]:
		while not is_equal_approx(sp.lift, end):
			main.set_lift(move_toward(sp.lift, end, 0.02))
			changes += 1
			_frames(w, 1)
			unsure += int(not stack.all(BallWorld.asleep))
			for i in calm.size():
				if not BallWorld.asleep(calm[i]):
					woke[i] = snappedf(sp.lift, 0.1)
	var off := 0.0
	for i in calm.size():
		off = maxf(off, seat.call(calm[i]).distance_to(places[i]))
	U.check("the throat's centre taken under the floor and back wakes no cube or ball at rest away from it", slept and woke.is_empty() and off < 1e-5,
			"slept %s, %d changes, woken (at m): %s, moved %.6f m" % [slept, changes, woke, off])
	U.check("... and a stack there seldom", 10 * unsure < changes and absf(_height(stack[-1]) - top) < 0.002 and _hanging(w) < 0.01,
			"awake after %d of %d changes, the top one moved %.4f m" % [unsure, changes, absf(_height(stack[-1]) - top)])

	# the random piles round it, the height changed under them again and again
	var rng := RandomNumberGenerator.new()
	rng.seed = 326
	var far := 0.0
	var deep := 0.0
	var dozing := 0
	for k in 6:
		_empty(w)
		main.set_lift(rng.randf_range(-3.0, 5.0))
		_pile(rng, Vector2(rng.randf_range(4.0, 9.0), rng.randf_range(-2.0, 2.0)))
		for m in 3:
			dozing += int(_frames(w, 480, _all_asleep.bind(w)))
			main.set_lift(sp.lift + [0.02, -0.3, rng.randf_range(-2.0, 2.0)][m])
			_frames(w, 1)
			far = maxf(far, _hanging(w, 12))
			for b: BallWorld.Body in w.balls + w.cubes:
				deep = maxf(deep, -sp.height(b.l, b.n))
	U.check("random piles round the throat, its height changed: nothing asleep hangs, nothing is under the floor", far < 0.01 and deep <= 0.0 and dozing >= 15,
			"asleep before %d of 18 changes; asleep they would move %.4f m at most; %.3f m deep" % [dozing, far, deep])

	# asleep on the floor inside the throat, a stack and a cube and a ball that touch nothing else: as the centre rises that
	# floor goes away from them
	far = 0.0
	var naps := 0
	for level: float in [0.0, -1.5, -2.5]:
		_empty(w)
		main.set_lift(level)
		var up := sqrt(1.0 - pow(level / sp.rho0, 2.0))
		for i in 3:
			_inside(w, 0.5, Vector3(up, 0.0, (0.15 + 0.3 * i - level) / sp.rho0), 0.15, 0.3)
		_inside(w, -1.0, Vector3(up, 0.0, -level / sp.rho0), 0.15, 0.3)
		_inside(w, -2.0, Vector3(up, 0.0, -level / sp.rho0), 0.15, 0.0, true)
		for m in 6:
			naps += int(_frames(w, 480, _all_asleep.bind(w)))
			main.set_lift(sp.lift + 0.1)
			_frames(w, 1)
			far = maxf(far, _hanging(w, 12))
	U.check("a stack, a cube and a ball asleep on the floor in the throat, its centre raised: none hangs", far < 0.01 and naps >= 15,
			"asleep before %d of 18 changes; asleep they would move %.4f m at most" % [naps, far])

	# as the floor closes the throat, all the toys on it come to one place
	var stuck := []
	naps = 0
	for k in 6:
		_empty(w)
		main.set_lift(0.0)
		for i in 6:
			var n := Vector3(1.0 if rng.randf() < 0.5 else -1.0, rng.randf_range(-0.2, 0.2), 0.1)
			_inside(w, rng.randf_range(-0.8, 0.8) * sp.Lc, n, rng.randf_range(0.1, 0.15), rng.randf_range(-PI, PI), i % 2 == 1)
		_frames(w, 240)
		while sp.lift > -4.6:
			main.set_lift(maxf(sp.lift - 0.02, -4.6))
			_frames(w, 1)
		naps += int(_frames(w, 600, _all_asleep.bind(w)))
		for ball in w.balls:
			for c in w.cubes:
				var box := w.box4(c)
				var d := sp.embed(ball.l, ball.n) - (box[0] as Vector4)
				if range(1, 5).all(func(i: int) -> bool: return absf(d.dot(box[i])) < c.half):
					stuck.append(k)
	U.check("toys on the floor of a throat that closes: no ball ends inside a cube, and they come to rest", stuck.is_empty() and naps == 6,
			"rounds with one: %s, at rest in %d of 6" % [stuck, naps])
	main.set_lift(Main.LIFT)
	_empty(w)


## The throat low enough for the floor to go through it, its length held with toys on that floor. The floor
## under them stays as it is, only gravity turns. (Awake there, they left the headset at half its frames.)
func _low_checks(sp: WormholeSpace, w: BallWorld) -> void:
	hands.empty()
	var rng := RandomNumberGenerator.new()
	rng.seed = 336
	# cubes set down anywhere on the bent floor where friction holds them
	var restless := []
	var crept := 0.0
	for k in 48:
		main.set_lift([1.0, -1.5, 0.3, 2.5][k % 4])
		main.set_length([8.0, 0.0, 20.0][k % 3])
		_empty(w)
		var l := rng.randf_range(-1.0, 1.0) * (sp.L if k % 2 == 0 else sp.Lc)
		var n := _on_floor(sp, l, rng.randf_range(-PI, PI))
		var g := sp.potential_grad(l, n)
		var N := sp.height_grad(l, n).normalized()
		_inside(w, l, n, rng.randf_range(0.15, 0.3), rng.randf_range(-PI, PI))
		if (g - g.dot(N) * N).length() > 0.3 * g.dot(N):
			continue
		var c := w.cubes[0]
		var at := sp.embed(c.l, c.n)
		if not _frames(w, 180, _all_asleep.bind(w)):
			restless.append("lift %.1f, length %.0f m, l %.2f" % [sp.lift, 2.0 * sp.Lc, l])
		crept = maxf(crept, (sp.embed(c.l, c.n) - at).length())
	U.check("a cube set down on the bent floor comes to rest there", restless.is_empty() and crept < 0.1,
			"awake after 3 s: %s; went %.3f m at most" % [", ".join(restless) if restless else "none", crept])

	# held from end to end, just after they were set down and again asleep
	for level: float in [1.0, 0.0]:
		main.set_lift(level)
		main.set_length(Main.LENGTH)
		_empty(w)
		var share := [-0.6, -0.1, 0.4]
		for i in 3:
			_inside(w, share[i] * sp.Lc, _on_floor(sp, 0.0, 0.35 * i), 0.25, 0.3 * i)
		var awake := 0
		var changes := 0
		var hang := [0.0]
		for end: float in [WormholeSpace.LENGTH_MAX, 2.0, WormholeSpace.LENGTH_MAX]:
			var count := [0, 0]
			changes += _slide(w, end, func() -> void:
				count[0] += 1
				count[1] += w.cubes.filter(func(c: BallWorld.Cube) -> bool: return not BallWorld.asleep(c)).size()
				if count[0] % 60 == 0:
					hang[0] = maxf(hang[0], _hanging(w, 12)))
			awake += count[1]
		var off := 0.0
		for i in 3:
			off = maxf(off, absf(w.cubes[i].l / sp.Lc - share[i]))
		U.check("centre at %.0f m: cubes on the floor inside the throat sleep while its length is held" % level, 10 * awake < 3 * changes and off < 0.01,
				"awake %.1f%% of the time over %d changes, %.4f of the way off their places" % [100.0 * awake / (3.0 * changes), changes, off])
		U.check("... and none hangs", hang[0] < 0.01, "asleep they would move %.4f m at most" % hang[0])

	# asleep across an end of the cylinder, which moves under them as the length is held: another floor
	var sunk := 0.0
	var where := ""
	var hung := [0.0]
	var naps := 0
	for k in 20:
		main.set_lift(1.0 if k % 2 == 0 else 0.3)
		main.set_length([8.0, 2.0][k / 2 % 2])
		_empty(w)
		var l := (sp.Lc + rng.randf_range(-0.45, 0.45)) * (1.0 if rng.randf() < 0.5 else -1.0)
		_inside(w, l, _on_floor(sp, l, rng.randf_range(-PI, PI)), rng.randf_range(0.2, 0.3), rng.randf_range(-PI, PI))
		naps += int(_frames(w, 240, _all_asleep.bind(w)))
		var most := [0.0, 0]
		for end: float in [12.0, 1.0]:
			_slide(w, end, func() -> void:
				most[1] += 1
				var c := w.cubes[0]
				if BallWorld.asleep(c):
					for at: Array in w._floor_support(c.half, w.box4(c)):
						most[0] = maxf(most[0], -at[1])
					if most[1] % 30 == 0:
						hung[0] = maxf(hung[0], _hanging(w, 12)))
		if most[0] > sunk:
			sunk = most[0]
			where = "lift %.1f, l %.2f, half %.2f" % [sp.lift, l, w.cubes[0].half]
	U.check("cubes asleep across an end of the cylinder, its length held: the floor gets into none and leaves none in the air",
			naps >= 18 and sunk < 2.1 * BallWorld.SLOP and hung[0] < 0.003,
			"%d of 20 slept; asleep the floor is %.4f m in one at most (%s), they would move %.4f m" % [naps, sunk, where, hung[0]])

	# a longer cylinder takes one along to where gravity pulls it harder than friction holds
	main.set_lift(-1.5)
	main.set_length(Main.LENGTH)
	_empty(w)
	_inside(w, 1.0, _on_floor(sp, 0.0, 0.0), 0.25, 0.3)
	var slept := _frames(w, 300, _all_asleep.bind(w))
	var worst := [0.0, 0]
	_slide(w, WormholeSpace.LENGTH_MAX, func() -> void:
		worst[1] += 1
		if worst[1] % 10 == 0:
			worst[0] = maxf(worst[0], _hanging(w, 12)))
	U.check("a cube asleep in the throat slides down once its length makes the floor's slope too steep",
			slept and w.cubes[0].l < 0.25 * sp.Lc - 0.5 and worst[0] < 0.01,
			"slept %s, %.2f m behind its place; asleep it would move %.4f m at most" % [slept, 0.25 * sp.Lc - w.cubes[0].l, worst[0]])

	# a shorter cylinder brings those asleep in it to each other
	main.set_lift(-1.0)
	main.set_length(Main.LENGTH)
	_empty(w)
	for i in 3:
		_inside(w, [-0.9, 0.0, 0.9][i], _on_floor(sp, 0.0, 0.02 * i), 0.2, 0.4 * i, i == 1)
	slept = _frames(w, 300, _all_asleep.bind(w)) and BallWorld.asleep(w.balls[0])
	var deep := [0.0]
	_slide(w, 0.0, func() -> void:
		deep[0] = maxf(deep[0], maxf(_depth_in(w.cubes[0], w.cubes[1]), _depth_in(w.cubes[1], w.cubes[0])))
		for c in w.cubes:
			deep[0] = maxf(deep[0], w.balls[0].radius - w.distance_to(c, sp.embed(w.balls[0].l, w.balls[0].n))))
	U.check("two cubes and a ball asleep in the throat, brought together by its length, push each other away", slept and deep[0] < 0.01,
			"slept %s, %.4f m into each other at most after a frame" % [slept, deep[0]])

	# random heaps there, the length changed under them again and again
	var far := 0.0
	naps = 0
	for k in 6:
		_empty(w)
		main.set_lift([1.0, -1.0, 0.3][k % 3])
		main.set_length(rng.randf_range(4.0, 20.0))
		var az := rng.randf_range(-PI, PI)
		for i in 5:
			_inside(w, rng.randf_range(-0.4, 0.4), _on_floor(sp, 0.0, az + rng.randf_range(-0.12, 0.12)), 0.15, rng.randf_range(-PI, PI), i > 2)
		for m in 3:
			naps += int(_frames(w, 480, _all_asleep.bind(w)))
			main.set_length([2.0 * sp.Lc + 0.3, rng.randf_range(0.0, 20.0), WormholeSpace.LENGTH_MAX][m])
			_frames(w, 1)
			far = maxf(far, _hanging(w, 12))
	U.check("random heaps on the floor inside the throat, its length changed: nothing asleep hangs", far < 0.01 and naps >= 15,
			"asleep before %d of 18 changes; asleep they would move %.4f m at most" % [naps, far])
	main.set_length(Main.LENGTH)
	main.set_lift(Main.LIFT)
	_empty(w)


## The floor's point at l and this azimuth, or the nearest way to it from the throat's axis.
func _on_floor(sp: WormholeSpace, l: float, az: float) -> Vector3:
	var z := clampf(-sp.lift / sp.r(l), -0.99, 0.99)
	var side := Vector2.from_angle(az) * sqrt(1.0 - z * z)
	return Vector3(side.x, side.y, z)


## A new cube, or ball, on the floor inside the curved zone at (l, n).
func _inside(w: BallWorld, l: float, n: Vector3, size: float, yaw: float, ball := false) -> void:
	n = n.normalized()
	if ball:
		w.settle(w.add(l, n, Vector4.ZERO, size, Color.WHITE))
		return
	var up := w.space.height_grad(l, n).normalized()
	var side := Vector3(0.0, 0.0, 1.0).cross(n).normalized()
	var across := Vector4(0.0, side.x, side.y, side.z)
	var along := Vector4(1.0, 0.0, 0.0, 0.0)
	var F := WormholeSpace.orthonormalize([cos(yaw) * along + sin(yaw) * across, up, cos(yaw) * across - sin(yaw) * along])
	w.settle(w.add_cube(l, n, Vector4.ZERO, F, Vector3.ZERO, size, Color.WHITE))


## Where a toy is against its mouth, the same at every length outside the throat.
func _seat(b: BallWorld.Body) -> Vector4:
	return Vector4(absf(b.l) - main.space.L, b.n.x, b.n.y, b.n.z)


## The menu's row «длина горла» held (Menu.LENGTH_RATE) until the length is end, a frame of the toys
## and each after every change. How many changes.
func _slide(w: BallWorld, end: float, each: Callable) -> int:
	var changes := 0
	while 2.0 * main.space.Lc != end:
		var now := 2.0 * main.space.Lc
		var next := (now + Menu.LENGTH_PAD) * exp(signf(end - now) * Menu.LENGTH_RATE / 60.0) - Menu.LENGTH_PAD
		main.set_length(minf(next, end) if end > now else maxf(next, end))
		changes += 1
		_frames(w, 1)
		each.call()
	return changes


func _sleep_checks(sp: WormholeSpace, w: BallWorld) -> void:
	# what goes on beside, above and around sleeping cubes does not wake those that keep their support
	_empty(w)
	var stack := _stack(SITE, [NEW, NEW, NEW])
	var row := [_cube(Vector3(15.0, 3.0, NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW), _cube(Vector3(15.0 + 2.0 * NEW - 0.0003, 3.02, NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW)]
	var slept := _frames(w, 600, _all_asleep.bind(w))
	var woken := []
	var watch := func(what: String, whom: Array, frames: int) -> void:
		for k in frames:
			_frames(w, 1)
			if not whom.all(BallWorld.asleep):
				if not woken.has(what):
					woken.append(what)
				return
	watch.call("nothing at all", stack + row, 300)
	w.cubes.erase(row[1])
	watch.call("its neighbour gone", stack + [row[0]], 60)
	w.cubes.erase(stack[2])
	watch.call("the one on top gone", [stack[0], stack[1], row[0]], 60)
	_ball(Vector3(SITE.x + 1.0, -2.0, 0.2), 0.2, Vector3(0.0, 3.0, 0.0))
	_cube(Vector3(SITE.x - 1.2, SITE.y, 1.0), 0.4, Vector3.ZERO, Vector3.ZERO, NEW)
	watch.call("a ball and a cube beside", [stack[0], stack[1], row[0]], 60)
	var lifted := stack[1]
	_hand(1, Vector3(SITE.x + 0.02, SITE.y - 0.015, 4.0 * NEW + 0.05))
	_frames(w, 3)
	input.right.squeeze = 1.0
	for k in 60:
		_hand(1, Vector3(SITE.x + 0.02, SITE.y - 0.015, 4.0 * NEW + 0.05 + 0.5 * k / 60.0))
		watch.call("the one on it lifted off", [stack[0], row[0]], 1)
	U.check("a cube that keeps its support sleeps on", slept and woken.is_empty() and lifted.held == &"right_hand", "slept %s, woken by: %s" % [slept, ", ".join(woken) if woken else "none"])

	# a hit goes through sleeping cubes that touch as through waking ones
	var way := []
	for asleep in [false, true]:
		_empty(w)
		var pair := [_cube(Vector3(SITE.x, SITE.y, NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW),
				_cube(Vector3(SITE.x + 2.0 * NEW - 0.0003, SITE.y, NEW), 0.0, Vector3.ZERO, Vector3.ZERO, NEW)]
		slept = _frames(w, 120, _all_asleep.bind(w)) and slept
		_ball(Vector3(SITE.x - 0.6, SITE.y, 0.2), 0.2, Vector3(5.0, 0.0, 0.0))
		for k in 60:
			for c: BallWorld.Cube in pair:
				c.still = c.still if asleep else 0.0
			_frames(w, 1)
		way.append(sp.chart_position(pair[1].l, pair[1].n).x - SITE.x - 2.0 * NEW)
	U.check("a ball hits two sleeping cubes that touch as hard as waking ones", slept and way[0] > 0.3 and absf(way[1] - way[0]) < 0.1 * way[0],
			"slept %s, the far one pushed %.3f m awake, %.3f m asleep" % [slept, way[0], way[1]])

	# and what falls on a sleeping cube does not drive it into the floor
	var driven := 0.0
	for ball: bool in [true, false]:
		_empty(w)
		var under := _cube(Vector3(SITE.x, SITE.y, 0.2), 0.0, Vector3.ZERO, Vector3.ZERO, 0.2)
		slept = _frames(w, 60, _all_asleep.bind(w)) and slept
		var over := Vector3(SITE.x + 0.02, SITE.y + 0.01, 0.72)
		if ball:
			_ball(over, 0.3, Vector3(0.0, 0.0, -5.0))
		else:
			_cube(over, 0.4, Vector3(0.0, 0.0, -5.0), Vector3.ZERO, 0.3)
		for i in 30:
			w.step(1.0 / 144.0, [])
			driven = maxf(driven, -_lowest(under))
	U.check("what falls on a sleeping cube does not drive it into the floor", slept and driven < 0.003, "%.4f m at most, at 5 m/s" % driven)

	_held_all_over(w)
	_neat_stacks(w)

	# stacks fall asleep whole and stay up
	var bad := []
	for halves: Array in [[NEW, NEW, NEW], [0.3, 0.25, NEW], [NEW, NEW, NEW, NEW, NEW, NEW], [0.3, 0.3, 0.25, 0.25, NEW, NEW]]:
		_empty(w)
		var cubes := _stack(SITE, halves)
		var top := _height(cubes[-1])
		var usec := Time.get_ticks_usec()
		_frames(w, 20)
		var awake := (Time.get_ticks_usec() - usec) / 20000.0
		slept = _frames(w, 180, _all_asleep.bind(w))
		usec = Time.get_ticks_usec()
		_frames(w, 60)
		var asleep := (Time.get_ticks_usec() - usec) / 60000.0
		print("  %s: %.2f ms per 60 Hz frame while it settles, %.2f ms after" % [halves, awake, asleep])
		if not slept or not _all_asleep(w) or top - _height(cubes[-1]) > 0.01:
			bad.append("%s: slept %s, the top one %.3f m down" % [halves, slept, top - _height(cubes[-1])])
	U.check("stacks of 3 and 6 stay up and fall asleep whole", bad.is_empty(), ", ".join(bad))

	# So they do by the substeps of the headset's rates, longer than those of the frames here. A solver short of
	# rounds lets a stack rock itself, the more the longer a substep is: heavy on light is the hardest.
	bad = []
	for one: Array in [[144.0, [NEW, NEW, NEW, NEW, NEW, NEW]], [144.0, [0.25, 0.25, 0.25, 0.25, 0.25, 0.25]], [144.0, [NEW, 0.3, NEW, 0.3]],
			[120.0, [NEW, NEW, NEW, NEW, NEW, NEW]], [120.0, [0.25, 0.25, 0.25, 0.25, 0.25, 0.25]], [120.0, [NEW, 0.3, NEW, 0.3]]]:
		_empty(w)
		var cubes := _stack(SITE, one[1])
		var top := _height(cubes[-1])
		var after := 0.0
		while after < 10.0 and not _all_asleep(w):
			w.step(1.0 / one[0], [])
			after += 1.0 / one[0]
		if after >= 10.0 or top - _height(cubes[-1]) > 0.01:
			bad.append("%s at %.0f Hz: %.1f s, the top one %.3f m down" % [one[1], one[0], after, top - _height(cubes[-1])])
	U.check("so they do in frames of 144 and 120 Hz", bad.is_empty(), ", ".join(bad))
	_empty(w)


## Two cubes, any face of one on any face of the other: they are held as far out as any corner of theirs, or middle of an edge, that
## touches the other. (Not where an edge crosses an edge: issue #396.) Most pairs are of one size and set on each other exactly,
## but for rounding or as neatly as hands do it. Set at random they are never so, and what loses a corner only where corners of
## both are at one place, or in one line, is not seen (issue #321).
func _held_all_over(w: BallWorld) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 321
	var lost := 0.0                      # m: how far a place where they touch is outside of those that hold them
	var worst := ""
	var pairs := 0
	for i in 1200:
		_empty(w)
		var low := rng.randf_range(0.12, 0.3)
		var high := low if i % 4 else rng.randf_range(0.12, 0.3)
		var loose: float = [0.0, 1e-7, 0.002, 0.9 * (low + high)][i / 4 % 4]
		var yaw := rng.randf_range(-1.0, 1.0) * float([0.0, 1e-7, 0.02, PI][i / 4 % 4])
		var P := _cube(Vector3(SITE.x, SITE.y, 1.0), 0.3, Vector3.ZERO, Vector3.ZERO, low, _face(rng))
		var Q := _cube(Vector3(SITE.x + rng.randf_range(-loose, loose), SITE.y + rng.randf_range(-loose, loose), 1.0 + low + high - 0.0002), 0.3 + yaw,
				Vector3.ZERO, Vector3.ZERO, high, _face(rng))
		var held := PackedVector2Array()
		var contacts: Array[BallWorld.Contact] = []
		w._cube_contacts(P, w.box4(P), Q, w.box4(Q), "", contacts)
		for ct in contacts:
			held.append(_flat(w, ct.a, ct.ra))
		var touch := PackedVector2Array()
		for pair: Array in [[P, Q], [Q, P]]:
			var c: BallWorld.Cube = pair[0]
			var box := w.box4(c)
			for s: Vector3 in BallWorld.SAMPLES:
				if w.distance_to(pair[1], box[0] + c.half * (s.x * box[1] + s.y * box[2] + s.z * box[3])) < 1e-6:
					touch.append(_flat(w, c, c.half * s))
		pairs += int(not touch.is_empty())
		for x in touch:
			var out := _outside(x, held)
			if out > lost:
				lost = out
				worst = "halves %.3f and %.3f, off by %s, turned %.4f" % [low, high, _flat(w, Q, Vector3.ZERO) - _flat(w, P, Vector3.ZERO), yaw]
	U.check("two cubes face to face are held at the outermost of their corners and edges' middles that touch", pairs > 900 and lost < 0.001, "%d pairs, %.1f mm of it outside at most %s" % [pairs, 1000.0 * lost, worst])
	_empty(w)


## Any of a cube's faces down.
func _face(rng: RandomNumberGenerator) -> Vector3:
	return PI / 2.0 * Vector3(rng.randi_range(0, 3), rng.randi_range(0, 3), rng.randi_range(0, 3))


## How far x is outside of the figure these places span.
func _outside(x: Vector2, places: PackedVector2Array) -> float:
	if places.size() < 3:
		return INF if places.is_empty() else x.distance_to(Geometry2D.get_closest_point_to_segment(x, places[0], places[-1]))
	var hull := Geometry2D.convex_hull(places)
	if Geometry2D.is_point_in_polygon(x, hull):
		return 0.0
	var out := INF
	for k in hull.size() - 1:
		out = minf(out, x.distance_to(Geometry2D.get_closest_point_to_segment(x, hull[k], hull[k + 1])))
	return out


## Cubes of one size set on each other as neatly as hands can, off by parts of a millimetre and of a degree: they do not tremble but are
## asleep at once, where they were set. The other stacks here are crooked by centimetres, and stood well while in neat ones
## three cubes crept 5 cm (tried in issue #321). Five and six do tremble now and then: issue #395.
func _neat_stacks(w: BallWorld) -> void:
	var bad := []
	var longest := 0.0
	var stacks := 0
	for n: int in [2, 3, 4]:
		for off: float in [0.0, 1e-5, 0.0001, 0.0003, 0.0007, 0.0013, 0.0029]:
			for turned: float in [0.0, 0.001, 0.05, 0.1, 0.2, 0.3, 0.5, 0.8, 1.2]:      # degrees
				for half: float in [NEW, 0.25]:
					_empty(w)
					var yaw := deg_to_rad(turned)
					var cubes: Array[BallWorld.Cube] = []
					for i in n:
						cubes.append(_cube(Vector3(SITE.x + off * (i % 2), SITE.y + 0.4 * off * (i % 3), (2 * i + 1) * half), 0.3 + yaw * (i % 2) - 0.6 * yaw * (i % 3),
								Vector3.ZERO, Vector3.ZERO, half))
					var set_at := cubes.map(func(c: BallWorld.Cube) -> Vector2: return _flat(w, c, Vector3.ZERO))
					var after := 0.0
					while after < 1.0 and not _all_asleep(w):
						w.step(1.0 / 144.0, [])
						after += 1.0 / 144.0
					stacks += 1
					longest = maxf(longest, after)
					var aside: float = range(n).map(func(i: int) -> float: return set_at[i].distance_to(_flat(w, cubes[i], Vector3.ZERO))).max()
					if after >= 1.0 or aside > 0.001:
						bad.append("%d cubes of %.2f m, off by %.2f mm, turned %.3f degrees: %.2f s, %.1f mm aside" % [n, 2.0 * half, 1000.0 * off, turned, after, 1000.0 * aside])
	U.check("neat stacks are asleep within a second where they were set", bad.is_empty(), "%d stacks, the last after %.2f s; %d not: %s" % [stacks, longest, bad.size(), "; ".join(bad.slice(0, 4))])
	_empty(w)


## Where p of cube c is on the map, its body coordinates given.
func _flat(w: BallWorld, c: BallWorld.Cube, p: Vector3) -> Vector2:
	var x := w.space.chart_position(c.l, c.n)
	for i in 3:
		x += p[i] * WormholeSpace.vector_to_chart(1.0, c.n, c.F[i])
	return Vector2(x.x, x.y)
