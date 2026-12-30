extends SceneTree
## The floor at any height of the throat over it (WormholeSpace's top, viewer.gd, ball_world.gd,
## toys.gd, Renderer's field lines): no picture, exit status 1 on any failure:
##   godot --path . --headless --xr-mode off -s res://tests/floor_test.gd
## On the video's throat with its cylinder 8, 0 and 80 m long, at each of LIFTS' heights: over the
## curved zone (today's), through the fillets only, through the throat (twice), with the throat's
## centre under the floor (the floor still through the throat; only a cap of the zone over the
## floor), and the zone wholly under the floor.
## 1. the floor's geometry: floor_point is on the floor and at its chart place (inside the floor's
##    hole: on the rim, the same way from the axis); the charts' points come back from
##    chart_position; to_floor brings a point off the floor back to its foot; height_hess is the
##    height's second difference along geodesics; floor_distance is the signed chord to the nearest point
## 2. standing anywhere: the feet on the floor, up the floor's normal, the axes orthonormal, the
##    head over the floor
## 3. walking: on the floor all the way, upright; the path is the floor's geodesic: it keeps the
##    angular momentum about the vertical axis through the throat's centre (the floor is a surface of
##    revolution about it: Clairaut), a walk in one move ends where the same in centimetre steps
##    does, and one straight at the axis goes as far as the floor's meridian is long, by an
##    independent quadrature: through the throat into universe B (lift below r_min), over the pit or
##    the bump and on in A (else); at lift 0 the floor is the space's own mirror plane, and the walk
##    is the space's geodesic (WormholeSpace.geodesic); the head stays over the floor and moves
##    little for a step; the world's limit holds
## 4. flying: with the feet under a bent floor the body lands on it, upright; a head at the floor
##    is pushed out of it; off the floor, up and let go, the fall with gravity lands on the floor
##    (in the throat too, under its roof; deep in the 80 m throat, where the field has faded, it
##    hangs), the head never in it
## 5. a ball and a cube dropped onto the floor where it bends (on a flat one too, to compare):
##    neither goes into it, the ball is held its radius from it by the chord of R^4 to the floor's
##    nearest point, the cube can rest on an edge between its corners
##    and its supports are the deepest places of its faces, found in a few looks at the space
## 6. the toys: nothing starts under the floor, in another toy or in one of the scene's objects;
##    with the throw and the drop, 12 s on, nothing is under the floor or gone
## 7. a pointing ray stops at the floor where it bends
## 8. floor_gravity is the field on the floor; the field lines end on the floor or in zero field
## 9. a cube the menu's row moves the floor into is put back on it in a few searches of its box
## And where the floor leaves less room over the feet than the body is tall (the throat's top 9 cm
## over the floor), the head stays under the floor's other side and there is no taking off; at the
## lifts where the floor changes its kind (+-r_min, +-Rout, 0) and a millimetre to each side, walks
## from anywhere keep to the floor with the head HEAD_CLEAR over it (where it has no room, nobody
## stands: viewer.gd's top), and the toys stay over it. Vary all three
## quantities at the same tangencies. At the two cones and the pinched
## cylinder, check every eye direction after crouching and standing. Check the projection against a search
## over the whole floor meridian, also from inside a buried cylinder.

const U := preload("res://tests/util.gd")
const THROAT := [3.0, 5.0, 1.0]         # main.gd's
const LENGTHS := [8.0, 0.0, 80.0]
const HEAD := 1.6

var sp: WormholeSpace
var tag := ""
var scene: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://scene.json"))


## The lifts of this file's top for the throat sp.
static func lifts(s: WormholeSpace) -> Array:
	return [s.Rout + 1.0, s.rho0 + 0.5 * s.fillet, 0.6 * s.rho0, 0.0, -0.5 * s.rho0,
			-(s.rho0 + 0.4 * s.fillet), -(s.Rout + 1.0)]


func _initialize() -> void:
	_cuts()
	_edge_support()
	_settling()
	_riding()
	_jumping()
	_pushed_together()
	_raised()
	_creased()
	_supports()
	_pinched_clearance()
	_moving_floor()
	_grazing()
	for cyl: float in LENGTHS:
		var probe := WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], 0.0)
		for lift: float in lifts(probe):
			sp = WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], lift)
			sp.set_length(cyl)
			tag = "lift %+.1f, cylinder %d m: " % [lift, roundi(cyl)]
			_geometry()
			_standing()
			_walking()
			_flying()
			_bodies()
			_toys()
			_rays()
			_gravity()
	# The whole field below the floor, then the field stretching far
	# enough to need more than a single row of texture on the GPU.
	for lift: float in [-10.0, 40.0, 70.0]:
		sp = WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], lift)
		tag = "lift %+.1f: " % lift
		_gravity()
	_low_room()
	_eyes()
	_odd_lifts()
	U.finish(self)


## Sweep both ways through the cuts with occupied worlds, including
## a cylinder longer than the visible parts of both universes combined.
func _moving_floor() -> void:
	var pose := 0.0
	var clearance := INF
	var gap := INF
	var support := true
	var drift := 0.0
	var detail := ""
	for cyl: float in LENGTHS:
		for side: float in [-1.0, 1.0]:
			sp = WormholeSpace.new(3.0, cyl / 2.0 + 1.0, 1.0, 0.0)
			var far := Viewer.new(sp)
			far.stand_at(side, Vector2(18, 24), Vector3.RIGHT, Vector3.UP)
			var anchor := sp.chart_position(far.l, far.n)
			for k in range(-250, 251):
				var old := sp.lift
				sp.lift = k / 5.0
				far.shifted(old)
				drift = maxf(drift, anchor.distance_to(sp.chart_position(far.l, far.n)))
				pose = maxf(pose, _upright(far))
			for dir: float in [-1.0, 1.0]:
				sp.lift = 0.0
				var v := Viewer.new(sp)
				v.stand_at(side, Vector2(3.0, 0), Vector3.RIGHT, Vector3.UP)
				v.move(-0.5 * sp.Lc * (v.frame[0] as Vector4))
				var start := v.l
				var world := BallWorld.new(sp, scene)
				var ball := world.add(v.l, v.n, Vector4.ZERO, 0.12, Color.WHITE)
				# on the throat's other side: in the shortest it would lie in the ball
				var round_ := func(u: Vector4) -> Vector4: return Vector4(u.x, -u.y, -u.z, u.w)
				var cube := world.add_cube(-v.l, Vector3(-v.n.x, -v.n.y, v.n.z), Vector4.ZERO, v.frame.map(round_), Vector3.ZERO, 0.1, Color.WHITE)
				world.settle(ball)
				world.settle(cube)
				for k in range(1, 251):
					var old := sp.lift
					sp.lift = dir * k / 50.0
					v.shifted(old)
					world.shifted(old)
					world.step(1.0 / 144.0, [])         # as in every frame drawn
					clearance = minf(clearance, _head_clearance(v))
					if v.standing:
						pose = maxf(pose, _upright(v))
					if absf(sp.lift) < 2.9:
						support = support and v.standing and absf(v.l - start) < 1e-5
					if sp.lift > 3.0 and cyl > 0.0:
						support = support and not v.standing and absf(v.l - start) < 1e-4
					var b := sp.floor_distance(ball.l, ball.n) - ball.radius
					var c := _lowest_corner(world, cube)
					if minf(b, c) < gap:
						gap = minf(b, c)
						detail = "at lift %.2f, length %d, ball %.6f m, cube %.6f m" % [sp.lift, cyl, b, c]
	U.check("moving the throat leaves flat ground in place", drift < 1e-5, "drift %s m" % _e(drift))
	U.check("feet follow their support until it disappears", support and pose < 1e-5, "pose %s" % _e(pose))
	U.check("the moving floor keeps out of the head", clearance >= Viewer.HEAD_CLEAR - 1e-5, "%.6f m" % clearance)
	# after the physics, as they are drawn (Main._drawn). A millimetre is less than a pixel of the headset's (110 degrees over 2160)
	# from 0.76 m on, and a toy on the floor is farther from the eyes of who stands. The physics lets a cube so deep where the floor
	# does not move, too
	U.check("the moving floor gets no deeper into a ball and a box than one at rest", gap >= -BallWorld.DEEP, detail)


func _cuts() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 214
	var err := 0.0
	var chord := 0.0
	var regular := true
	# Different radii, widths and lengths; crossing the inner or outer radius
	# by changing any one of the three dimensions that define the cut.
	for rad: float in [0.8, 3.0, 7.5]:
		for fil: float in [0.3, 1.0, 3.5]:
			for side: float in [-1.0, 1.0]:
				for d: float in [-0.001, 0.0, 0.001]:
					for pr in [[rad, fil, rad + d], [rad + d, fil, rad], [rad, fil, rad + fil + d],
							[rad + d, fil, rad + fil], [rad, fil + d, rad + fil]]:
						sp = WormholeSpace.new(pr[0], pr[1] + 4.0, pr[1], side * pr[2])
						regular = regular and sp.floor_through() == (pr[2] < pr[0]) and sp.floor_in_zone() == (pr[2] < pr[0] + pr[1])
						var l := rng.randf_range(-sp.L - 0.5, sp.L + 0.5)
						var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
						var p := sp.to_floor(l, n)
						err = maxf(err, absf(sp.height(p[0], p[1])))
						var dist := sp.embed(l, n).distance_to(sp.embed(p[0], p[1]))
						var az := Vector2(n.x, n.y).normalized()
						for j in 321:
							var al := (sp.L + sp.Rout) * j / 320.0
							if sp.r(al) < absf(sp.lift):
								continue
							var h := -sp.lift / sp.r(al)
							var q := az * sqrt(1.0 - h * h)
							var at := sp.embed(signf(l) * al, Vector3(q.x, q.y, h))
							chord = maxf(chord, dist - sp.embed(l, n).distance_to(at))
	U.check("varying radius, fillet and lift across both tangencies gives the same cuts", regular and err < 2e-6,
			"height off by %.8f m" % err)
	U.check("the projection is at least as close as any sampled point on the meridian", chord < 3e-6, "excess %.8f m" % chord)


func _random_tangent(rng: RandomNumberGenerator, n: Vector3) -> Vector4:
	return WormholeSpace.tangent(n, Vector4(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn())).normalized()


## A random place of the floor's chart of side: half of them where the floor bends, if it does.
func _random_xy(rng: RandomNumberGenerator, i: int) -> Vector2:
	var e := sp.floor_edge()
	var rho := rng.randf_range(0.0, e + 0.5) if (i % 2 == 0 and e > 0.0) else rng.randf_range(0.0, 15.0)
	var a := rng.randf_range(0.0, TAU)
	return rho * Vector2(cos(a), sin(a))


func _geometry() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var hole := sp.floor_hole()
	var off := 0.0
	var place := 0.0
	for i in 300:
		var side := 1.0 if i % 3 > 0 else -1.0
		var xy := _random_xy(rng, i)
		var p := sp.floor_point(side, xy)
		off = maxf(off, absf(sp.height(p[0], p[1])))
		var x := sp.chart_position(p[0], p[1])
		if p[0] == 0.0 and side < 0.0:
			x.x = -x.x                      # the middle of a throat without a cylinder: side B's chart
		if xy.length() >= hole:
			place = maxf(place, (Vector2(x.x, x.y) - xy).length())
		else:
			# the rim, the same way from the axis
			place = maxf(place, absf(absf(p[0]) - sp.Lc) + absf(Vector2(x.x, x.y).length() - hole))
			if xy.length() > 1e-3:
				place = maxf(place, hole * absf(Vector2(x.x, x.y).angle_to(xy)))
	U.check(tag + "floor_point is on the floor, at its chart place", off < 2e-6 and place < 2e-5,
			"height within %s m, place within %s m" % [_e(off), _e(place)])
	var back := 0.0
	for i in 200:
		var side := 1.0 if i % 2 == 0 else -1.0
		var d := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized() * rng.randf_range(sp.r(0.0) + 1e-3, 12.0)
		var x := d + Vector3(0.0, 0.0, sp.lift)
		var p := sp.point_from_chart(side, x)
		back = maxf(back, (sp.chart_position(p[0], p[1]) - x).length() if p[0] != 0.0 else 0.0)
		back = maxf(back, absf(sp.height(p[0], p[1]) - x.z))
	U.check(tag + "a chart's point comes back from chart_position, its height the chart's z", back < 2e-5, "within %s m" % _e(back))
	# off the floor along its normal and back
	var foot := 0.0
	var landed := 0.0
	var dist3 := 0.0
	var dist5 := 0.0
	for i in 200:
		var side := 1.0 if i % 2 == 0 else -1.0
		var p := sp.floor_point(side, _random_xy(rng, i))
		var N := sp.floor_normal(p[0], p[1])
		if N == Vector4.ZERO:
			continue
		var t := rng.randf_range(0.03, 0.5) * (1.0 if i % 4 < 3 else -1.0)
		var q := sp.geodesic(p[0], p[1], N * signf(t), absf(t), [])
		var f := sp.to_floor(q[0], q[1])
		landed = maxf(landed, absf(sp.height(f[0], f[1])))
		foot = maxf(foot, (sp.embed(f[0], f[1]) - sp.embed(p[0], p[1])).length() / absf(t))
		var d := sp.floor_distance(q[0], q[1])
		if absf(t) <= 0.3:
			dist3 = maxf(dist3, absf(d - t))
		dist5 = maxf(dist5, absf(d - t))
	U.check(tag + "to_floor lands on the floor, at the foot", landed < 2e-6 and foot < 0.2,
			"height within %s m, off the foot by %.3f of the way at most" % [_e(landed), foot])
	U.check(tag + "floor_distance is the way up the floor's normal", dist3 < 0.005 and dist5 < 0.025,
			"within %.4f m up to 0.3 m, %.4f m up to 0.5 m" % [dist3, dist5])
	# the Hessian: the height's second difference along a geodesic
	var hess := 0.0
	var t := 0.05
	for i in 200:
		var l := rng.randf_range(-sp.L, sp.L)
		if absf(absf(l) - sp.Lc) < 1.5 * t or absf(absf(l) - sp.L) < 1.5 * t:
			continue
		var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var X := _random_tangent(rng, n)
		var a := sp.geodesic(l, n, X, t, [])
		var b := sp.geodesic(l, n, -X, t, [])
		var second := (sp.height(a[0], a[1]) - 2.0 * sp.height(l, n) + sp.height(b[0], b[1])) / (t * t)
		hess = maxf(hess, absf(second - sp.height_hess(l, n, X).dot(X)))
	U.check(tag + "height_hess is the height's second difference", hess < 5e-3, "within %s per m" % _e(hess))


## How far the viewer's axes are from orthonormal with up the floor's normal, and the feet from the floor.
func _upright(v: Viewer) -> float:
	var N := sp.floor_normal(v.l, v.n)
	var e := absf(sp.height(v.l, v.n))
	if N != Vector4.ZERO:
		e = maxf(e, ((v.frame[1] as Vector4) - N).length())
	for i in 3:
		for j in 3:
			e = maxf(e, absf((v.frame[i] as Vector4).dot(v.frame[j]) - (1.0 if i == j else 0.0)))
		var F: Vector4 = v.frame[i]
		e = maxf(e, absf(Vector3(F.y, F.z, F.w).dot(v.n)))
	return e


## H is the signed separation from the ambient plane. Prove the full
## HEAD_CLEAR margin by it when possible. Closer to the plane, measure
## against the actual cut by an independent search on the meridian.
func _clearance(hp: Array) -> float:
	var H := sp.height(hp[0], hp[1])
	if H <= 0.0 or H >= Viewer.HEAD_CLEAR:
		return H
	return minf(_to_floor_chord(hp[0], hp[1]), sp.floor_distance(hp[0], hp[1]))


func _head_clearance(v: Viewer) -> float:
	return _clearance(v.head(HEAD))


func _standing() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 12
	var v := Viewer.new(sp)
	var worst := 0.0
	var low := INF
	for i in 300:
		var side := 1.0 if i % 3 > 0 else -1.0
		var a := rng.randf_range(0.0, TAU)
		v.stand_at(side, _random_xy(rng, i), Vector3(cos(a), sin(a), 0.0), Vector3(-sin(a), cos(a), 0.0))
		worst = maxf(worst, _upright(v))
		low = minf(low, _head_clearance(v))
	U.check(tag + "standing anywhere: on the floor, up its normal", worst < 5e-6, "within %s" % _e(worst))
	U.check(tag + "... the head over the floor", low >= Viewer.HEAD_CLEAR - 1e-5, "%.3f m over it at the least" % low)


## The floor's angular momentum about the vertical axis through the throat's centre of a walk the
## way c (in the room's x, z) from where v stands.
func _clairaut(v: Viewer, c: Vector2) -> float:
	var P := sp.embed(v.l, v.n)
	var D := sp.embed_vector(v.l, v.n, c.x * v.frame[0] + c.y * v.frame[2])
	return P.x * D.y - P.y * D.x


## The length of the floor's meridian from the chart radius e (the bend's edge) in to the floor's
## hole (the cylinder's end) or, with none, to the axis: Simpson's rule, by l (ds^2 = (1 + lift^2
## r'^2 / (r^2 - lift^2)) dl^2) or by the chart radius (ds^2 = (1 + (1 / r'^2 - 1) rho^2 / r^2)
## drho^2), whichever is regular there.
func _meridian() -> float:
	var m := 2000
	var sum := 0.0
	var e := sp.floor_edge()
	if sp.floor_through():
		for k in m + 1:
			var l := sp.Lc + (sp.L - sp.Lc) * k / m
			var rr := sp.r(l)
			var f := sqrt(1.0 + sp.lift * sp.lift * sp.dr(l) * sp.dr(l) / (rr * rr - sp.lift * sp.lift))
			sum += f * (1.0 if k == 0 or k == m else (4.0 if k % 2 == 1 else 2.0))
		return sum * (sp.L - sp.Lc) / m / 3.0
	for k in m + 1:
		var rho := e * k / m
		var rr := sqrt(rho * rho + sp.lift * sp.lift)
		var rp := sp.dr(sp.l_of_r(rr))
		var f := sqrt(1.0 + (1.0 / (rp * rp) - 1.0) * rho * rho / (rr * rr))
		sum += f * (1.0 if k == 0 or k == m else (4.0 if k % 2 == 1 else 2.0))
	return sum * e / m / 3.0


func _walking() -> void:
	var v := Viewer.new(sp)
	var fwd := Vector2(0.0, -1.0)       # the room's -z: forward
	var e := sp.floor_edge()
	# straight at the axis from chart A (10, 0), 16 m and the cylinder's length, in steps of a frame's run
	var far := 16.0 + (2.0 * sp.Lc if sp.floor_through() else 0.0)
	v.stand_at(1.0, Vector2(10.0, 0.0), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
	var worst := 0.0
	var low := INF
	var jump := 0.0
	var was := sp.embed(v.head(HEAD)[0], v.head(HEAD)[1])
	for i in roundi(far / 0.05):
		v.move(0.05 * -(v.frame[2] as Vector4))
		worst = maxf(worst, _upright(v))
		low = minf(low, _head_clearance(v))
		var now := sp.embed(v.head(HEAD)[0], v.head(HEAD)[1])
		jump = maxf(jump, (now - was).length())
		was = now
	var x := sp.chart_position(v.l, v.n)
	var across := 2.0 * _meridian() + (2.0 * sp.Lc if sp.floor_through() else 0.0)
	var want := -(e + far - (10.0 - e) - across) if e > 0.0 else 10.0 - far
	var side := -1.0 if sp.floor_through() else 1.0
	U.check(tag + "%d m straight at the axis: " % roundi(far) + ("through the throat into universe B" if side < 0.0 else "on in universe A"),
			signf(v.l) == side and absf(x.x - want) < 3e-3 and absf(x.y) < 1e-3 and absf(x.z) < 1e-5,
			"side %+d, chart (%.4f, %.4f), expected (%.4f, 0): the floor's meridian by quadrature" % [signf(v.l), x.x, x.y, want])
	U.check(tag + "... on the floor and upright all the way", worst < 1e-5, "within %s" % _e(worst))
	U.check(tag + "... the head over the floor, and never far from where it was", low >= Viewer.HEAD_CLEAR - 1e-5 and jump < 0.15,
			"%.3f m over it at the least, %.3f m a 5 cm step at the most" % [low, jump])
	# past the axis, 1.2 m off it: the floor's geodesic keeps its angular momentum
	var ends := []
	for step: float in [0.011, 0.05, 30.0]:
		v.stand_at(1.0, Vector2(9.0, 1.2), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
		var j0 := _clairaut(v, fwd)
		var drift := 0.0
		worst = 0.0
		var gone := 0.0
		while gone < 30.0 - 1e-9:
			var s := minf(step, 30.0 - gone)
			v.move(s * -(v.frame[2] as Vector4))
			gone += s
			drift = maxf(drift, absf(_clairaut(v, fwd) - j0))
			worst = maxf(worst, _upright(v))
		ends.append([v.l, v.n, v.frame.duplicate()])
		if step == 0.05:
			U.check(tag + "30 m past the axis, 1.2 m off it: the floor's geodesic (Clairaut)", drift < 2e-3 and worst < 1e-5,
					"its angular momentum about the axis within %s m of %.2f, on the floor within %s" % [_e(drift), j0, _e(worst)])
	var apart := 0.0
	var turned := 0.0
	for k in [0, 2]:
		apart = maxf(apart, (sp.embed(ends[k][0], ends[k][1]) - sp.embed(ends[1][0], ends[1][1])).length())
		for i in 3:
			turned = maxf(turned, (sp.embed_vector(ends[k][0], ends[k][1], ends[k][2][i])
					- sp.embed_vector(ends[1][0], ends[1][1], ends[1][2][i])).length())
	U.check(tag + "... in steps of 1.1 cm, of 5 cm and in one move: the same end", apart < 3e-3 and turned < 3e-3,
			"within %s m, the axes within %s" % [_e(apart), _e(turned)])
	if sp.lift == 0.0:
		# the floor is the space's mirror plane n_z = 0: its geodesics are the space's
		v.stand_at(1.0, Vector2(9.0, 1.2), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
		var g := sp.geodesic(v.l, v.n, -(v.frame[2] as Vector4), 30.0, v.frame)
		var d: float = (sp.embed(g[0], g[1]) - sp.embed(ends[1][0], ends[1][1])).length()
		var f := 0.0
		for i in 3:
			f = maxf(f, (sp.embed_vector(g[0], g[1], g[2][i]) - sp.embed_vector(ends[1][0], ends[1][1], ends[1][2][i])).length())
		U.check(tag + "... and where the space's geodesic ends, the axes as it carries them", d < 1e-3 and f < 1e-3,
				"within %s m, the axes within %s; in universe %s" % [_e(d), _e(f), "B" if g[0] < 0.0 else "A"])
	# the world's limit
	v.stand_at(1.0, Vector2(38.0, 3.0), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
	v.move(6.0 * (v.frame[2] as Vector4))
	var out := sp.chart_position(v.l, v.n)
	var lim := Viewer.LIMIT
	U.check(tag + "the feet stay within the world", absf(Vector2(out.x, out.y).length() - lim) < 1e-4 and absf(out.z) < 1e-5,
			"%.4f m from the axis, the limit %.4f" % [Vector2(out.x, out.y).length(), lim])


func _flying() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 14
	var v := Viewer.new(sp)
	var worst := 0.0
	var away := 0.0
	var pushed := INF
	var count := 0
	for i in 60:
		var side := 1.0 if i % 3 > 0 else -1.0
		var a := rng.randf_range(0.0, TAU)
		var xy := _random_xy(rng, 0)
		v.stand_at(side, xy, Vector3(cos(a), sin(a), 0.0), Vector3(-sin(a), cos(a), 0.0))
		var standing_head := v.head(HEAD)
		if sp.height(standing_head[0], standing_head[1]) < 1.0:
			continue                        # no room to fly here
		count += 1
		var feet := sp.embed(v.l, v.n)
		# the head 1 m over the floor, the body tilted: the feet under the floor
		var hp := sp.geodesic(v.l, v.n, v.frame[1], 1.0, v.frame)
		v.fly_at(hp[0], hp[1], Viewer.tilt(hp[2], 0.2, 0.1, Vector2(0.0, -1.0)), HEAD)
		var landed := v.touch_down()
		worst = maxf(worst, _upright(v) if landed and v.standing else 1.0)
		away = maxf(away, (sp.embed(v.l, v.n) - feet).length())
		# upside down, the head 1 cm over the floor: pushed out, the feet over it
		v.stand_at(side, xy, Vector3(cos(a), sin(a), 0.0), Vector3(-sin(a), cos(a), 0.0))
		hp = sp.geodesic(v.l, v.n, v.frame[1], 0.01, v.frame)
		v.fly_at(hp[0], hp[1], [hp[2][0], -hp[2][1], -hp[2][2]], HEAD)
		v.V = -3.0 * (hp[2][1] as Vector4)
		var was := v.keep_head_up(HEAD)
		var h2 := v.head(HEAD)
		pushed = minf(pushed, _clearance(h2) if was else -1.0)
		worst = maxf(worst, maxf(-v.V.dot(sp.floor_normal(h2[0], h2[1])), 0.0))
	U.check(tag + "flying with the feet under the floor: lands on it, upright", worst < 1e-5 and away < 0.7,
			"within %s, %.2f m from under the head at most (%d places)" % [_e(worst), away, count])
	U.check(tag + "a head at the floor is pushed out of it", pushed >= Viewer.HEAD_CLEAR - 1e-4, "%.4f m over it" % pushed)
	# as main._locomotion does it: off the floor 6, 8 m and (to the throat's middle, with the floor
	# through it) 6 m + L on from chart A (10, 0.3), half a second up and aside, then let go
	var landed := 0
	var adrift := 0
	var slow := 0.0
	var low := INF
	worst = 0.0
	for far: float in [6.0, 8.0, 10.0 - sp.Rout + sp.L]:
		v.stand_at(1.0, Vector2(10.0, 0.3), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
		v.move(far * -(v.frame[2] as Vector4))
		if not v.take_off(HEAD):
			continue
		for i in 30:
			v.push(Vector3(0.5, 4.0, -1.0), 1.0 / 60.0, HEAD)
			v.keep_head_up(HEAD)
		var t := 0.0
		while t < 30.0 and not v.standing:
			v.coast(1.0 / 60.0, HEAD)
			v.right_up(1.0 / 60.0, HEAD)
			v.keep_head_up(HEAD)
			low = minf(low, _head_clearance(v))
			v.touch_down()
			t += 1.0 / 60.0
		low = minf(low, _head_clearance(v))
		if v.standing:
			landed += 1
			slow = maxf(slow, t)
			worst = maxf(worst, _upright(v))
		elif sp.Lc > 10.0 and absf(v.l) < sp.Lc:
			adrift += 1                 # in a long throat the field has faded (docs/gravity.md): it drifts on
	U.check(tag + "off the floor, half a second up and let go: the fall lands on the floor, upright, the head never in it",
			landed + adrift == 3 and worst < 1e-5 and low >= Viewer.HEAD_CLEAR - 1e-4,
			"%d of 3 landed, the last after %.2f s, within %s, %d still adrift in the long throat after 30 s; the head %.3f m over the floor at the least"
			% [landed, slow, _e(worst), adrift, low])


## The chord of R^4 from (l, n) to the nearest floor of its own azimuth about the vertical axis (the
## floor is a surface of revolution about it): by search along the floor's meridian there, both
## ways from the axis.
func _to_floor_chord(l: float, n: Vector3) -> float:
	var P := sp.embed(l, n)
	var az := Vector2(n.x, n.y)
	az = az.normalized() if az.length() > 1e-6 else Vector2(1.0, 0.0)
	var best := INF
	var lo := 0.0 if absf(sp.lift) <= sp.r(0.0) else sp.l_of_r(absf(sp.lift))   # the floor is from there on
	for way: float in [1.0, -1.0]:
		for sg: float in [1.0, -1.0]:
			var a: float = maxf(absf(l) - 1.5, lo)
			var b: float = maxf(absf(l) + 1.5, lo + 1e-3)
			if sg != signf(l) and absf(l) > 1.5:
				continue
			for _pass in 4:
				var at := a
				var m := 60
				var step := (b - a) / m
				for k in m + 1:
					var ll: float = a + step * k
					var rr := sp.r(ll)
					var nz := clampf(-sp.lift / rr, -1.0, 1.0)
					var s := sqrt(1.0 - nz * nz)
					var d := (sp.embed(sg * ll, Vector3(way * s * az.x, way * s * az.y, nz)) - P).length()
					if d < best:
						best = d
						at = ll
				if at < a or at > b:
					break                   # this branch holds nothing nearer
				a = maxf(at - step, lo)
				b = at + step
	return best


## The lowest of a cube's corners over the floor: where the space cuts the box's edges along E4,
## by bisection along each.
func _lowest_corner(world: BallWorld, cube: BallWorld.Cube) -> float:
	var box := world.box4(cube)
	var low := INF
	for s: Vector3 in BallWorld.CORNERS:
		var P: Vector4 = box[0] + cube.half * (s.x * box[1] + s.y * box[2] + s.z * box[3])
		var a := -cube.half
		var z := cube.half
		if sp.off_surface(P + a * box[4]) * sp.off_surface(P + z * box[4]) > 0.0:
			continue                        # this edge the space does not cut
		var up := sp.off_surface(P + z * box[4]) > 0.0
		for _it in 40:
			var m := 0.5 * (a + z)
			if (sp.off_surface(P + m * box[4]) > 0.0) == up:
				z = m
			else:
				a = m
		low = minf(low, (P + a * box[4]).z + sp.lift)
	return low


## On the cylinder tilt the cube by b about the meridian, so its
## lowest edge runs across parallels. Writing t for the angle of the
## centre from the bottom and v for the position on that edge gives
## z = -sqrt(r²-a²-v²) cos(t) - (a cos b + v sin b) sin(t).
## Its interior minimum is at v = sqrt(r²-a²) sin b tan(t) /
## sqrt(1 + sin²(b) tan²(t)). Test the whole edge, including contacts
## well away from its midpoint, independently of the contact search.
func _edge_support() -> void:
	var err := 0.0
	for a: float in [0.2, 0.3]:
		for b: float in [0.0, 0.08, -0.13]:
			var s := WormholeSpace.new(3.0, 5.0, 1.0, 2.8)
			var world := BallWorld.new(s, scene)
			var t := acos(s.lift / s.rho0)
			var n := Vector3(sin(t), 0.0, -cos(t))
			var up := Vector4(0.0, cos(t), 0.0, sin(t))
			var across := Vector4(0.0, 0.0, 1.0, 0.0)
			var F := [cos(b) * up + sin(b) * across, -sin(b) * up + cos(b) * across, Vector4(1, 0, 0, 0)]
			var c := world.add_cube(0.0, n, Vector4.ZERO, F, Vector3.ZERO, a, Color.WHITE)
			world.settle(c)
			t = acos(-c.n.z)
			var u := sin(b) * tan(t)
			var v := sqrt((s.rho0 * s.rho0 - a * a) / (1.0 + u * u)) * u
			var h := s.lift - sqrt(s.rho0 * s.rho0 - a * a - v * v) * cos(t) - (a * cos(b) + v * sin(b)) * sin(t)
			err = maxf(err, absf(h))
			assert(absf(v) < a)
	U.check("a cube touches between its corners", err < 2e-5, "lowest point of the edge within %s m" % _e(err))


## A toy that is in the floor is put on it (WormholeSpace.above_floor). A test of a cube's pose searches its whole box: half a
## millisecond in the headset. So count the tests a cube takes after the floor has moved by 2 cm, and see that it ends clear of
## it and no higher than told.
func _settling() -> void:
	var most := 0
	var tests := 0
	var moves := 0
	var into := 0.0
	var over := 0.0
	var tol := 0.02 * BallWorld.SLOP
	for cyl: float in [0.0, 10.0, 80.0]:
		for lift: float in [1.0, 0.0, -1.0, -2.04]:
			var s := WormholeSpace.new(3.0, 0.5 * cyl + 1.0, 1.0, lift)
			var world := BallWorld.new(s, scene)
			for i in 6:
				var f := s.to_floor((s.Lc + 1.2) * (i - 2.5) / 3.0, Vector3(0.95, 0.35 * (i - 2.5), 0.0).normalized())
				var F := []
				for v: Vector4 in [Vector4(1, 0, 0, 0), Vector4(0, 0, 0, 1), Vector4(0, 0, 1, 0)]:
					F.append(WormholeSpace.tangent(f[1], v))
				var c := world.add_cube(f[0], f[1], Vector4.ZERO, WormholeSpace.orthonormalize(F), Vector3.ZERO, 0.15 + 0.03 * i, Color.WHITE)
				world.settle(c)
				for dir: float in [-0.02, 0.02]:
					var l := c.l
					var n := c.n
					s.lift = lift + dir
					var at := s.shifted(l, n, BallWorld._carried(c), lift)
					var count := [0]
					var gap := func(q: Array) -> float:
						count[0] += 1
						return world._gap(q, c)
					if world._gap(at, c) < -BallWorld.SLOP:
						var end := s.above_floor(at[0], at[1], at[2], 2.0 * c.half, gap, tol)
						into = maxf(into, -world._gap(end, c))
						var under := s.to_floor(at[0], at[1], at[2], s.height(end[0], end[1]) - 2.0 * tol)
						if world._gap(under, c) >= 0.0:
							over = maxf(over, 2.0 * tol)
						most = maxi(most, count[0])
						tests += count[0]
						moves += 1
					s.lift = lift
	U.check("a cube the floor rises into ends on it", moves > 40 and into <= 1e-6 and over == 0.0,
			"%d moves, at most %s m in it, %s m too high" % [moves, _e(into), _e(over)])
	# halving the bracket took 15 for each
	U.check("... after a few searches of its box", most <= 5 and tests <= 4 * moves, "%.1f on average, at most %d" % [tests / float(maxi(moves, 1)), most])


## How high over the floor the cube's cut is at p of its box (BallWorld.box4).
func _height(world: BallWorld, box: Array[Vector4], p: Vector3) -> float:
	world._on_box(Projection(box[0], box[1], box[2], box[3]), box[4], p)
	return world._on_h


## A space that counts how often the physics has looked for the floor under a place of a cube.
class Counted extends WormholeSpace:
	var looks := 0

	func along(P: Vector4, N: Vector4, t := 0.0) -> Projection:
		looks += 1
		return super(P, N, t)


## Cubes any way round against the bent floor: no place of their faces, sampled, is deeper in it than the
## supports found, and those are as deep as they say. The headset has the time for some ten looks a cube in a substep.
## By steps down the slope it took hundreds where a cube lay across a joint of the floor.
func _supports() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 336
	var missed := 0.0
	var wrong := 0.0
	var most := 0
	var looks := 0
	var touching := 0
	var where := ""
	for k in 600:
		var s := Counted.new(THROAT[0], THROAT[1], THROAT[2], [1.0, -1.5, 0.0, 2.9, -2.9, 3.5, -3.5, 0.3, -0.3][k % 9])
		s.set_length([8.0, 0.0, 0.3, 80.0][k % 4])
		var world := BallWorld.new(s, scene)
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		# half of them at a joint of the profile
		var f := s.floor_point(side, Vector2(rng.randf_range(s.floor_hole(), s.floor_edge() + 0.4), 0.0).rotated(rng.randf_range(0.0, TAU)))
		if k % 2 == 0 and s.floor_through():
			f[0] = side * maxf(s.Lc + rng.randf_range(-0.5, 0.5), 0.0)
			var z := -s.lift / s.r(f[0])
			f[1] = Vector3(sqrt(1.0 - z * z), 0.0, z).rotated(Vector3(0.0, 0.0, 1.0), rng.randf_range(0.0, TAU))
		var axes := s.floor_frame(side, f[0], f[1])
		var a := rng.randf_range(0.1, 0.3)
		# flat on it, leaning a little, any way round
		var turn := Basis(Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized(), rng.randf_range(0.0, [0.0, 0.05, PI][k / 12 % 3])) \
				* Basis(Vector3(0.0, 0.0, 1.0), rng.randf_range(-PI, PI))
		var F := []
		for i in 3:
			F.append(turn[i].x * axes[0] + turn[i].y * axes[1] + turn[i].z * axes[2])
		var up := a * (absf(turn.x.z) + absf(turn.y.z) + absf(turn.z.z))
		var at := s.geodesic(f[0], f[1], axes[2], maxf(up + rng.randf_range(-0.02, 0.005), 0.01), F)
		var box := world._box_at(at[0], at[1], WormholeSpace.orthonormalize(at[2]))
		s.looks = 0
		var found := world._floor_support(a, box)
		most = maxi(most, s.looks)
		if not found.is_empty():
			looks += s.looks
			touching += 1
		var deep := 0.0
		for support: Array in found:
			deep = minf(deep, support[1])
			wrong = maxf(wrong, absf(_height(world, box, support[0]) - support[1]))
		for i in 3:
			for end: float in [-a, a]:
				for u in 9:
					for v in 9:
						var p := Vector3.ZERO
						p[i] = end
						p[(i + 1) % 3] = a * (u / 4.0 - 1.0)
						p[(i + 2) % 3] = a * (v / 4.0 - 1.0)
						var off := deep - _height(world, box, p)
						if off > missed:
							missed = off
							where = "lift %.1f, length %.1f m, l %.2f" % [s.lift, 2.0 * s.Lc, at[0]]
	U.check("the supports of a cube on the bent floor are its deepest places", missed < 5e-5 and wrong < 1e-5 and touching > 300,
			"%d cubes in it, up to %s m deeper elsewhere (%s), a support up to %s m from its height" % [touching, _e(missed), where, _e(wrong)])
	U.check("... found in a few looks", most <= 32 and looks > 0 and looks <= 10 * touching, "%.1f a cube, %d at most" % [float(looks) / touching, most])


## The game's full set of toys asleep on the floor of a lowered throat, and the menu's row held. Every toy takes its time of
## every frame, so count the looks at a toy's floor (_floor_support, by _gap and _stands). Lying ones have to go with the
## floor: neither sink into it nor hang over it, and sleep on till gravity would move them.
func _riding() -> void:
	var looks := 0
	var frames := 0
	var off := 0.0
	var early := []
	var slept := 0
	for cyl: float in [0.0, 10.0, 20.0]:
		var s := WormholeSpace.new(3.0, 0.5 * cyl + 1.0, 1.0, 0.8)
		var world := Looked.new(s, scene)
		for i in BallWorld.MAX_CUBES:
			var f := s.to_floor((s.Lc + 0.8) * (i - 2.5) / 2.5, Vector3(cos(i), sin(i), 0.0))        # none by another
			var F := []
			for v: Vector4 in [Vector4(1, 0, 0, 0), Vector4(0, 0, 0, 1), Vector4(0, 0, 1, 0)]:
				F.append(WormholeSpace.tangent(f[1], v))
			world.settle(world.add_cube(f[0], f[1], Vector4.ZERO, WormholeSpace.orthonormalize(F), Vector3.ZERO, 0.1 + 0.02 * i, Color.WHITE))
		for i in 400:
			world.step(1.0 / 144.0, [])
		slept += world.cubes.filter(BallWorld.asleep).size()
		var held := world.cubes.map(func(c: BallWorld.Cube) -> float: return c.slack)
		for k in 140:
			var old := s.lift
			s.lift = old - 0.02
			var was := world.cubes.filter(BallWorld.asleep)
			world.looks = 0
			world.shifted(old)
			looks = maxi(looks, world.looks)
			frames += 1
			for c: BallWorld.Cube in was:
				var gap := world._gap([c.l, c.n, BallWorld._carried(c)], c)
				off = maxf(off, absf(gap))
				# (_holds puts another up and slack in place of these while the cube stands)
				if not BallWorld.asleep(c) and world._stands(c, [], {}) > (world._up(c) - c.up).length():
					early.append(snappedf(s.lift, 0.01))
			world.step(1.0 / 144.0, [])
	U.check("the toys lie on the floor of a lowered throat, asleep, to begin with", slept == 3 * BallWorld.MAX_CUBES, "%d cubes" % slept)
	U.check("the menu's height held: they go with the floor", off <= 1.01 * BallWorld.SLOP, "%d steps, at most %s m off it" % [frames, _e(off)])
	U.check("... and sleep on as long as they would stand", early.is_empty(), "woken for nothing at %s m" % [early])
	# a search for the place of each took four, and a cube awake after it as many a substep
	U.check("... for two looks at a cube's floor a step at the most", looks <= 2 * BallWorld.MAX_CUBES, "%d for %d cubes" % [looks, BallWorld.MAX_CUBES])


## The height changed at a stroke, as the menu's A does: one step of the physics later no toy is in the floor, neither those just
## put down nor those asleep before.
func _jumping() -> void:
	var deep := 0.0
	var where := ""
	var slept := 0
	for cyl: float in [8.0, 30.0]:
		for rest: bool in [false, true]:
			var s := WormholeSpace.new(3.0, 0.5 * cyl + 1.0, 1.0, 5.0)
			for from: float in [5.0, 3.5, 1.6, -1.5]:
				s.lift = from
				var toys := Toys.new(s, scene)
				toys.spawn()
				var world := toys.world
				for i in (400 if rest else 0):
					world.step(1.0 / 144.0, [])
				var bodies: Array = world.balls + world.cubes
				slept += bodies.filter(BallWorld.asleep).size()
				for to: float in [5.0, 3.5, 1.6, -1.5, -2.04, 5.0]:
					var old := s.lift
					s.lift = to
					world.shifted(old)
					world.step(1.0 / 144.0, [])
					for b: BallWorld.Body in bodies:
						var d := -world._gap([b.l, b.n, BallWorld._carried(b)], b)
						if d > deep:
							deep = d
							where = "%.2f to %.2f m, cylinder %d m, %s" % [old, to, roundi(cyl), "lying" if rest else "just put down"]
	U.check("the height at a stroke: a step later no toy is left in the floor", slept > 0 and deep <= 1.01 * BallWorld.SLOP,
			"%s m at the most: %s; %d asleep before it" % [_e(deep), where, slept])


## Two cubes asleep side by side under the throat, touching or a little apart, and the row held. The floor it leaves them pushes both
## outwards, to one ring: they may not sleep through that, nor be left in each other.
func _pushed_together() -> void:
	var slept := 0
	var deep := 0.0
	var left := 0.0
	var where := ""
	for apart: float in [0.0, 0.03]:
		for to: float in [2.6, 1.0]:
			for put: Array in [[Vector2(0.5, 0.0), 0.0], [Vector2(0.5, 0.0), 0.4], [Vector2(0.8, 0.3), 1.2]]:
				var s := WormholeSpace.new(3.0, 5.0, 1.0, 5.0)
				var toys := Toys.new(s, scene)
				var world := toys.world
				var on := Vector2.from_angle(put[1]) * (0.4 + apart)
				var a := toys.cube_on_floor(1.0, put[0], 0.2, put[1], Color.RED)
				var b := toys.cube_on_floor(1.0, put[0] + on, 0.2, put[1], Color.RED)
				for i in 200:
					world.step(1.0 / 144.0, [])
				slept += int(BallWorld.asleep(a) and BallWorld.asleep(b))
				while s.lift > to + 1e-6:
					var old := s.lift
					s.lift = maxf(old - 0.02, to)
					world.shifted(old)
					var d := _into(world, a, b)
					if BallWorld.asleep(a) and BallWorld.asleep(b) and d > deep:
						deep = d
						where = "%.2f m, put %.2f m apart at %s" % [s.lift, apart, put]
					for i in 3:
						world.step(1.0 / 144.0, [])
				for i in 288:
					world.step(1.0 / 144.0, [])
				left = maxf(left, _into(world, a, b))
	U.check("the floor pushes two cubes asleep together: they wake", slept == 12 and deep <= 2.0 * BallWorld.SLOP,
			"%.1f mm in each other and asleep: %s" % [1e3 * deep, where])
	# the solver sees a cube's corners and the middles of its edges: two edges across each other it may leave a centimetre or two so,
	# and did when all in the zone were woken by every step of the row
	U.check("... and are out of each other 2 s after the row is let go", left <= 0.03, "%.1f mm" % (1e3 * left))


## All the game's toys on the floor round a throat closed below, and the row held up to where it is an opening over a flat floor. As
## the centre passes the throat's radius over the floor, what lay in it comes out under the mouth, through one narrow place: the
## toys push each other there, and none may be pushed into the floor.
func _raised() -> void:
	var deep := 0.0
	var where := ""
	for turn: float in [0.0, 1.0, 2.0]:
		var s := WormholeSpace.new(3.0, 5.0, 1.0, -1.0)
		var toys := Toys.new(s, scene)
		var world := toys.world
		for i in BallWorld.MAX_BALLS + BallWorld.MAX_CUBES:
			var xy := Vector2(1.5 + 3.5 * (i + 0.5) / 14.0, 0.0).rotated(2.4 * i + turn)
			if i % 7 < 4:
				toys.ball_on_floor(1.0, xy, 0.2, Color.RED)
			else:
				toys.cube_on_floor(1.0, xy, 0.25, i, Color.RED)
		for i in 300:
			world.step(1.0 / 144.0, [])
		while s.lift < 5.0 - 1e-6:
			var old := s.lift
			s.lift = minf(old + 0.02, 5.0)
			world.shifted(old)
			for i in 3:
				world.step(1.0 / 144.0, [])
				for b: BallWorld.Body in world.balls + world.cubes:
					var d := -world._gap([b.l, b.n, BallWorld._carried(b)], b)
					if d > deep:
						deep = d
						where = "%s, the centre at %.2f m" % ["a cube" if b is BallWorld.Cube else "a ball", s.lift]
	U.check("the throat raised from under all the toys: none is pushed into the floor", deep <= BallWorld.DEEP + 2e-4, "%.2f mm: %s" % [1e3 * deep, where])


## A throat whose fillets meet at an angle: over the edge a corner of a cube has no floor along its normal, and a cube lifted out of the
## floor may find none near it (BallWorld._gap). It has to end somewhere all the same: once it is nowhere, it stays so.
func _creased() -> void:
	var lost := 0
	var none := 0
	for seed_: int in [386, 3]:          # in the second one the gap is once -INF as well
		var rng := RandomNumberGenerator.new()
		rng.seed = seed_
		for lift: float in [1.0, 0.0]:
			var s := WormholeSpace.new(1.0, 0.25, 0.5, lift)
			var world := BallWorld.new(s, scene)
			var c := world.add_cube(0.0, Vector3.RIGHT, Vector4.ZERO, [Vector4(1, 0, 0, 0), Vector4(0, 0, 1, 0), Vector4(0, 0, 0, 1)], Vector3.ZERO, 0.2, Color.WHITE)
			for i in 400:
				var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
				var F := []
				for k in 3:
					F.append(WormholeSpace.tangent(n, Vector4(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn())))
				var at := s.to_floor(rng.randf_range(-0.2, 0.2), n, [Vector4.ZERO] + WormholeSpace.orthonormalize(F), rng.randf_range(0.0, 0.3))
				world._place(c, at)
				none += int(is_inf(world._gap(at, c)))
				world.settle(c, 0.1 * BallWorld.SLOP, BallWorld.DEEP)
				lost += int(not (is_finite(c.l) and c.n.is_finite() and (c.F[0] as Vector4).is_finite()))
	U.check("a cube put on the floor at a throat's edge is still somewhere", none > 0 and lost == 0, "%d of 1600 are nowhere, %d were not near the floor" % [lost, none])


## How deep two cubes are in each other: the least way out along an axis of theirs.
static func _into(world: BallWorld, a: BallWorld.Cube, b: BallWorld.Cube) -> float:
	var A := world.box4(a)
	var B := world.box4(b)
	var least := INF
	for i in 6:
		var X: Vector4 = (A if i < 3 else B)[1 + i % 3]
		var deep := -absf(X.dot(A[0] - B[0]))
		for k in [1, 2, 3]:
			deep += a.half * absf(X.dot(A[k])) + b.half * absf(X.dot(B[k]))
		least = minf(least, deep)
	return maxf(least, 0.0)


class Looked extends BallWorld:
	var looks := 0

	func _floor_support(a: float, box: Array[Vector4], near := 0.0) -> Array:
		looks += 1
		return super(a, box, near)


## A ball well clear of the line of tangency despite its small H,
## and a ball intersecting it. Compare WormholeSpace.sphere_depth with
## the exact chords on the cross section, after a short fall.
func _pinched_clearance() -> void:
	var s := WormholeSpace.new(3.0, 5.0, 1.0, 3.0)
	var worst := 0.0
	for angle: float in [0.1, 0.02]:
		var n := Vector3(sin(angle), 0.0, -cos(angle))
		var end := s.dynamics_step(0.0, n, Vector4.ZERO, 0.04, BallWorld.GRAVITY)
		var dist := s.rho0 * (end[1] as Vector3).distance_to(Vector3.FORWARD)
		worst = U.worst(worst, absf(maxf(0.0, 0.2 - dist) - s.sphere_depth(end[0], end[1], 0.2)))
	U.check("a ball's depth in the pinched floor is measured by the chord to it", worst < 1e-5, "within %s m" % _e(worst))


func _bodies() -> void:
	var world := BallWorld.new(sp, scene)
	var e := maxf(sp.floor_edge(), 3.0)     # a flat floor: as tests/physics_test.gd has it, to compare
	var hole := sp.floor_hole()
	var sunk := 0.0
	var gap := 0.0
	var corner := 0.0
	var lost := false
	var rested := 0
	var hover := 0.0
	for share: float in [0.15, 0.5, 0.85]:
		world.balls.clear()
		world.cubes.clear()
		var xy := Vector2(hole + share * (e - hole), 0.0).rotated(1.0 + share)
		var p := sp.floor_point(1.0, xy)
		var N := sp.floor_normal(p[0], p[1])
		var q := sp.geodesic(p[0], p[1], N, 0.6, [])
		var ball := world.add(q[0], q[1], Vector4.ZERO, 0.25, Color.WHITE)
		var p2 := sp.floor_point(-1.0, xy.rotated(2.0))
		var N2 := sp.floor_normal(p2[0], p2[1])
		var A := WormholeSpace._normal_to(p2[1])
		var q2 := sp.geodesic(p2[0], p2[1], N2, 0.6, [N2, Vector4(0.0, A.x, A.y, A.z), Vector4(1.0, 0.0, 0.0, 0.0)])
		var cube := world.add_cube(q2[0], q2[1], Vector4.ZERO, q2[2], Vector3(0.7, -0.4, 0.3), 0.2, Color.WHITE)
		var touched := INF
		for i in 720:
			world.step(BallWorld.DT, [])
			if is_nan(ball.l) or is_nan(cube.l) or is_nan(ball.U.x) or is_nan(cube.U.x):
				lost = true
				break
			if i % 4 == 0:
				var d := _to_floor_chord(ball.l, ball.n) * signf(sp.height(ball.l, ball.n))
				sunk = maxf(sunk, ball.radius - d)
				touched = minf(touched, d - ball.radius)
				corner = maxf(corner, -_lowest_corner(world, cube))
		gap = maxf(gap, touched)
		if cube.still > BallWorld.SLEEP_TIME:
			rested += 1
			hover = maxf(hover, absf(_lowest_place(world, cube)))
	var where := "where the floor bends" if sp.floor_in_zone() else "on a flat floor"
	U.check(tag + "a ball dropped %s is held its radius from it" % where, not lost and sunk < 0.008 and gap < 0.008,
			"%.4f m into it at the most, %.4f m short of it" % [sunk, gap])
	U.check(tag + "a cube dropped there keeps its corners over it, and comes to rest on it", not lost and corner < 0.003 and hover < 0.001,
			"%.4f m under it at the most; at rest after 4 s in %d places of 3, its lowest place within %.4f m of the floor" % [corner, rested, hover])


## How high over the floor the lowest place of a cube's faces is, of a grid on them: where the floor bulges that is
## between the corners. (One the grid misses is 0.1 mm lower at most.)
func _lowest_place(world: BallWorld, c: BallWorld.Cube) -> float:
	var box := world.box4(c)
	var low := INF
	for i in 3:
		for side: float in [-c.half, c.half]:
			for u in 17:
				for v in 17:
					var p := Vector3.ZERO
					p[i] = side
					p[(i + 1) % 3] = c.half * (u / 8.0 - 1.0)
					p[(i + 2) % 3] = c.half * (v / 8.0 - 1.0)
					low = minf(low, _height(world, box, p))
	return low


func _toys() -> void:
	var toys := Toys.new(sp, scene)
	toys.spawn()
	var world := toys.world
	var bodies: Array = world.balls + world.cubes
	var low := INF
	var corner := 0.0
	var near := INF
	var objects := INF
	for i in bodies.size():
		var b: BallWorld.Body = bodies[i]
		var cube := b as BallWorld.Cube
		var size: float = cube.half if cube else (b as BallWorld.Ball).radius
		var reach := 1.7321 * size if cube else size
		low = minf(low, _to_floor_chord(b.l, b.n) * signf(sp.height(b.l, b.n)) - size)
		var x := sp.chart_position(b.l, b.n)
		if cube:
			corner = minf(corner, _lowest_corner(world, cube))
		for j in range(i + 1, bodies.size()):
			var o: BallWorld.Body = bodies[j]
			var oc := o as BallWorld.Cube
			near = minf(near, (sp.embed(b.l, b.n) - sp.embed(o.l, o.n)).length() - reach
					- (1.7321 * oc.half if oc else (o as BallWorld.Ball).radius))
		for s: Array in scene["spheres_A" if b.l > 0.0 else "spheres_B"]:
			objects = minf(objects, (x - Vector3(s[0], s[1], s[2])).length() - s[3] - reach)
		for q: Array in (scene["pillars_A"] if b.l > 0.0 else []):
			objects = minf(objects, Vector2(x.x - q[0], x.y - q[1]).length() - q[2] - reach)
		for q: Array in (scene["boxes_B"] if b.l < 0.0 else []):
			objects = minf(objects, (x - Vector3(q[0], q[1], q[2])).length() - 1.7321 * q[3] - reach)
	U.check(tag + "the toys start on the floor including its curved part", absf(low) < 2e-3 and corner >= -2e-3,
			"the lowest clearance %.6f m, corner %.6f m" % [low, corner])
	U.check(tag + "... clear of each other and of the scene's objects", near > 0.05 and objects > 0.05,
			"%.2f m between two at the least, %.2f m from an object" % [near, objects])
	var d := toys.drop_at()
	var t := sp.point_from_chart(1.0, Vector3(9.0, -1.9, 1.4))
	U.check(tag + "the throw and the drop start over the floor, clear of it", d.z >= Toys.DROP_RADIUS + 1.0
			and sp.height(t[0], t[1]) > 1.0 and t[0] > sp.L, "the drop from %.2f m, the throw from %.2f m" % [d.z, sp.height(t[0], t[1])])
	var under := INF
	var fast := 0.0
	var lost := false
	for i in 2160:
		toys.step(BallWorld.DT, [])
		if i % 30 == 29 or i == 2159:
			for b: BallWorld.Body in world.balls + world.cubes:
				if is_nan(b.l) or is_nan(b.U.x) or is_nan(b.n.x):
					lost = true
					continue
				under = minf(under, sp.height(b.l, b.n))
				fast = maxf(fast, b.U.length())
	U.check(tag + "12 s on, with the throw and the drop: every toy over the floor, none gone",
			not lost and under > 0.02 and fast < 40.0 and world.balls.size() == 6 and world.cubes.size() == 5,
			"the lowest centre %.3f m over it, the fastest %.1f m/s" % [under, fast])


## Shoot backwards from a known minimum of height. Forward again,
## the ray must stop even if it just touches between samples.
func _tangent(l: float, n: Vector3, dir: Vector4) -> void:
	var eye := sp.geodesic(l, n, -dir, 0.573, [-dir])
	for delta: float in [-0.001, 0.0, 0.001]:
		sp.lift = -sp.r(l) * n.z + delta
		var path := sp.ray(eye[0], eye[1], -(eye[2][0] as Vector4), 1.0)
		var distance: float = path[1].back()
		var end: Vector4 = path[0].back()
		var ok := absf(distance - 0.573) < 0.002
		if delta > 0.0:
			ok = is_equal_approx(distance, 1.0)
		if delta < 0.0:
			ok = distance < 0.573
		U.check("grazing at r %.2f, l' %.2f and lift %.3f" % [sp.r(l), dir.x, sp.lift],
				ok and (delta > 0.0 or absf(end.z + sp.lift) < 1e-5), "ray stopped at %.6f m" % distance)


func _grazing() -> void:
	sp = WormholeSpace.new(3.0, 5.0, 1.0, 3.0)
	for l: float in [0.0, sp.l_of_r(3.5)]:
		_tangent(l, Vector3.FORWARD, Vector4(0, 1, 0, 0))

	# A stationary height need not be a radial turn. On the upper
	# half it is a minimum when r³ > b² Rout, on the lower half
	# when r³ < b² Rout. Set dr/ds n_z + sin(alpha) e_z = 0.
	for bend in [[3.0, 1.0], [3.0, 0.8], [1.0, 3.5], [6.0, 1.0], [2.0, 2.0]]:
		sp = WormholeSpace.new(bend[0], bend[1] + 4.0, bend[1], 0.0)
		var l := 0.5 * (sp.Lc + sp.L)
		for vl: float in [-0.82, -0.18, 0.0, 0.18, 0.82]:
			var sa := sqrt(1.0 - vl * vl)
			var dr := sp.dr(l) * vl
			var s := signf(sa * sa * sp.Rout - sp.r(l)) / sqrt(sa * sa + dr * dr)
			for up in [Vector3.BACK, Vector3(0, 0.6, 0.8)]:
				var n: Vector3 = -s * (sa * up + dr * Vector3.RIGHT)
				var u: Vector3 = s * sa * (dr * up - sa * Vector3.RIGHT)
				_tangent(l, n, Vector4(vl, u.x, u.y, u.z))


func _rays() -> void:
	if not sp.floor_in_zone():
		return                              # flat floors: tests/pull_test.gd
	var rng := RandomNumberGenerator.new()
	rng.seed = 17
	var ends := 0.0
	var long := 0.0
	var up := INF
	for i in 40:
		var side := 1.0 if i % 2 == 0 else -1.0
		var p := sp.floor_point(side, _random_xy(rng, 0))
		var N := sp.floor_normal(p[0], p[1])
		var a := sp.geodesic(p[0], p[1], N, 1.0, [N])
		if sp.height(a[0], a[1]) < 0.3:
			continue                        # the floor again on the other side
		var ray := sp.ray(a[0], a[1], -(a[2][0] as Vector4), 5.0)
		var pts: Array = ray[0]
		var lens: Array = ray[1]
		ends = maxf(ends, absf((pts[pts.size() - 1] as Vector4).z + sp.lift))
		long = maxf(long, absf(lens[lens.size() - 1] - 1.0))
		ray = sp.ray(a[0], a[1], a[2][0], 0.3)
		for P: Vector4 in ray[0]:
			up = minf(up, P.z + sp.lift)
	U.check(tag + "a ray pointed at the bent floor from 1 m stops on it", ends < 1e-4 and long < 0.01 and up > 0.3,
			"its end within %s m of the floor's height, %.4f m off 1 m long" % [_e(ends), long])


func _gravity() -> void:
	var worst := 0.0
	var e := sp.floor_edge()
	for i in 60:
		var rho := 0.5 * i
		var a := 0.7 * i
		for side: float in [1.0, -1.0]:
			var p := sp.floor_point(side, Vector2(rho * cos(a), rho * sin(a)))
			worst = maxf(worst, absf(sp.potential_grad(p[0], p[1]).length() - sp.floor_gravity(rho)))
	var seam := absf(sp.floor_gravity(e + 1e-4) - sp.floor_gravity(maxf(e - 1e-4, 0.0)))
	U.check(tag + "floor_gravity is the field on the floor", worst < 1e-5 and seam < 1e-3,
			"within %s g, 0 to 29.5 m from the axis in A and B; across the bend's edge within %s g" % [_e(worst), _e(seam)])
	# the field lines, as Renderer.line_chunks starts them
	var top := sp.Rout + Renderer.LINE_TOP
	var k := int((sp.Rout + Renderer.LINE_REACH) / Renderer.LINE_STEP)
	var lines := 0
	var expected := 0
	var low := INF
	var end := 0.0
	var loose := 0
	var drift := 0.0
	for side: float in [1.0, -1.0]:
		for i in range(-k, k + 1):
			var y := i * Renderer.LINE_STEP
			var pts := Renderer._field_line(sp, side, y)
			if pts.size() < 2:
				continue
			lines += 1
			expected += ceili(float(pts.size() - 1) / Renderer.LINE_STEPS)
			# (r² f')' = 2 f makes r² f' sin² a constant along a field
			# line. Its signed square root is the line's offset at infinity.
			var rr := Vector2(y, top).length()
			var offset := y * sqrt(1.0 - 2.0 * sp.grav_beta / (rr * rr * rr))
			for q: Array in pts:
				low = minf(low, sp.height(q[0], Vector3(0.0, sin(q[1]), cos(q[1]))))
				var label := sp.r(q[0]) * sqrt(absf(sp.gravity_f(q[0])[1])) * sin(q[1])
				drift = maxf(drift, absf(label - offset))
			var last: Array = pts[-1]
			var n := Vector3(0.0, sin(last[1]), cos(last[1]))
			if i == 0 and sp.lift > -sp.rho0:
				if last[0] != 0.0 or last[1] != 0.0 or sp.potential_grad(last[0], n).length() != 0.0:
					loose += 1
			else:
				end = maxf(end, absf(sp.height(last[0], n)))
	var chunks := Renderer.line_chunks(sp)
	var finite := true
	for x: float in chunks["in"]:
		finite = finite and is_finite(x)
	var seeds := 2 * (2 * k + 1) if top + sp.lift > 0.0 else 0
	U.check(tag + "the field lines end on the floor or in zero field", lines == seeds and low > -1e-5 and end < 1e-4
			and loose == 0 and finite and chunks.n == expected and drift < 0.002,
			"%d lines in %d chunks, ends within %s m of the floor, %d missed zeros, offset drift %s m" %
			[lines, chunks.n, _e(end), loose, _e(drift)])


## The throat's top 9 cm over the floor: the floor runs round the throat's cylinder 0.74 m to each
## side of its top line, less than a body is tall.
func _low_room() -> void:
	sp = WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], -0.97 * THROAT[0])
	var v := Viewer.new(sp)
	v.stand_at(1.0, Vector2(0.2, 0.1), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
	var rim := absf(v.l - sp.Lc) < 1e-9 and _upright(v) < 5e-6
	# along the throat, toward its middle
	var along := Vector4(-1.0, 0.0, 0.0, 0.0)
	along -= along.dot(v.frame[1]) * (v.frame[1] as Vector4)
	var low := INF
	var worst := 0.0
	for i in 40:
		v.move(0.05 * Vector4(-1.0, 0.0, 0.0, 0.0))
		low = minf(low, _head_clearance(v))
		worst = maxf(worst, _upright(v))
	U.check("the throat's top 9 cm over the floor: standing in the floor's hole is on its rim, and a walk into the throat keeps to the floor",
			rim and worst < 1e-5 and absf(v.l) < sp.Lc - 1.9, "within %s, l %.2f (the cylinder's end %.2f)" % [_e(worst), v.l, sp.Lc])
	# The whole arc from the floor to its opposite edge, less the arc
	# subtended by the clear chord. There is no flat part to this path.
	var room := 2.0 * sp.rho0 * (acos(-sp.lift / sp.rho0) - asin(Viewer.HEAD_CLEAR / (2.0 * sp.rho0)))
	U.check("... the head under the floor's other side", low >= Viewer.HEAD_CLEAR - 1e-4 and absf(v._head_up - room) < 1e-5,
			"%.5f m clear at the least, %.5f m up from the feet, expected %.5f" % [low, v._head_up, room])
	U.check("... and no taking off there", not v.take_off(HEAD) and v.standing)
	sp = WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], -0.5 * THROAT[0])
	v = Viewer.new(sp)
	v.stand_at(1.0, Vector2(0.2, 0.1), Vector3(0.0, -1.0, 0.0), Vector3(1.0, 0.0, 0.0))
	U.check("the throat's top 1.5 m over the floor: room to take off", v.take_off(HEAD) and not v.standing and absf(v._head_up - HEAD) < 1e-9)


## Ignore neither the line of tangency nor its neighbouring cone.
## Check separation at the actual eyes, seated and standing, with the
## headset turned every way relative to the transported room frame.
func _eyes() -> void:
	var low := INF
	var eye := INF
	var moved := 0.0
	for lift: float in [3.02, 3.001, 3.0, 2.999, -2.91, -2.999, -3.0, -3.001]:
		sp = WormholeSpace.new(3.0, 5.0, 1.0, lift)
		for side: float in [-1.0, 1.0]:
			var v := Viewer.new(sp)
			v.stand_at(side, Vector2.ZERO, Vector3(0, -1, 0), Vector3.RIGHT)
			var foot := sp.floor_point(side, Vector2.ZERO)
			for height: float in [HEAD, 0.3, Viewer.HEAD_MIN, 0.0, HEAD]:
				var hp := v.head(height)
				moved = maxf(moved, sp.embed(v.l, v.n).distance_to(sp.embed(foot[0], foot[1])))
				low = minf(low, _clearance(hp))
				for ax: Vector4 in hp[2]:
					for sign_: float in [-1.0, 1.0]:
						var q := sp.geodesic(hp[0], hp[1], sign_ * ax, U.IPD / 2.0, [])
						eye = minf(eye, sp.height(q[0], q[1]))
	U.check("at tangencies: both eyes clear when crouching without moving the feet",
			eye > 0.0 and low >= Viewer.HEAD_CLEAR - 1e-5 and moved < 1e-5,
			"least eye H %.7f m, head clearance %.7f m, feet moved %.7f m" % [eye, low, moved])


## The lifts at which the floor changes its kind, and a millimetre to each side: at +-r_min the
## floor only touches the throat's cylinder along its bottom or top line, where the height has no
## gradient. Nothing may be lost there: standing and walking stay on the floor, the toys over it.
func _odd_lifts() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 19
	for cyl: float in [8.0, 0.0]:
		for base: float in [THROAT[0], -THROAT[0], THROAT[0] + THROAT[2], -THROAT[0] - THROAT[2], 0.0]:
			for d: float in [0.0, 1e-3, -1e-3]:
				sp = WormholeSpace.new(THROAT[0], THROAT[1], THROAT[2], base + d)
				sp.set_length(cyl)
				var worst := 0.0
				var head := INF
				var clearance := INF
				var under := INF
				var lost := false
				var v := Viewer.new(sp)
				for i in 24:
					var a := rng.randf_range(0.0, TAU)
					var xy := Vector2(rng.randf_range(0.0, 5.0), 0.0).rotated(rng.randf_range(0.0, TAU)) if i > 0 else Vector2.ZERO
					v.stand_at(1.0 if i % 2 == 0 else -1.0, xy, Vector3(cos(a), sin(a), 0.0), Vector3(-sin(a), cos(a), 0.0))
					for k in 80:
						v.move(0.05 * -(v.frame[2] as Vector4))
						var hp := v.head(HEAD)
						if is_nan(v.l) or is_nan(v.n.x) or is_nan((v.frame[0] as Vector4).x) or is_nan(hp[0]):
							lost = true
							break
						worst = maxf(worst, absf(sp.height(v.l, v.n)))
						head = minf(head, _clearance(hp))
					if lost:
						break
				var toys := Toys.new(sp, scene)
				toys.spawn()
				for i in 1440:
					toys.step(BallWorld.DT, [])
				for b: BallWorld.Body in toys.world.balls + toys.world.cubes:
					if is_nan(b.l) or is_nan(b.U.x) or is_nan(b.n.x):
						lost = true
					else:
						under = minf(under, sp.height(b.l, b.n))
						var c := b as BallWorld.Cube
						# H alone is only a lower bound. On a tube 1 mm above
						# the cut an entire ball can fit at H = 1 mm.
						var gap := _lowest_corner(toys.world, c) if c else _to_floor_chord(b.l, b.n) - (b as BallWorld.Ball).radius
						clearance = minf(clearance, gap)
				U.check("lift %+.3f, cylinder %d m, where the floor changes its kind: walks keep to the floor, the toys over it" % [base + d, roundi(cyl)],
						not lost and worst < 1e-4 and head >= Viewer.HEAD_CLEAR - 1e-5 and under >= 0.0 and clearance >= -1e-3,
						"the feet within %s m of the floor, the head %.4f m over it at the least, the lowest toy's centre %.3f m, clearance %.6f m" % [_e(worst), head, under, clearance])


## x as "1.5e-5"
static func _e(x: float) -> String:
	if x == 0.0 or not is_finite(x):
		return str(x)
	var ex := floori(log(absf(x)) / log(10.0))
	return "%.1fe%d" % [x / pow(10.0, ex), ex]
