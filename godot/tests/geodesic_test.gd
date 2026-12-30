extends SceneTree
## WormholeSpace.geodesic (the head above the feet, the hands from the head, walking, the toys'
## moves) against the full equations of docs/geometry.md («Движение наблюдателя и предметов»), exit
## status 1 on any failure:
##   godot --path . --headless -s res://tests/geodesic_test.gd
## The reference: RK4 in float64 of (l, n) and four transported vectors, no plane taken, in steps of
## REF_STEP; with no cylinder a step is cut where l crosses 0 (with h < R, r' jumps there; the
## crossing on the step's cubic in l) and the profile there is taken from the side the step is on.
## For each entry in PROFILES (rho0, h, R in metres, docs/geometry.md, «Пространство»)
## 1. from points in and around the curved zone, in random directions (radial and tangential among
##    them), 0 to 12 m;
## 2. toward the throat's narrowest circle, r_min: from a fillet with impact parameter b within 1%
##    of r_min, just below (paths that, far enough, pass the throat) and just above (paths that turn
##    back before it), 1 to 6 m: on some throats they are still on their way when they end;
## 3. past the shell's edge: from a flat universe with b just below Rout (10^-7 to 10^-3 of it),
##    paths that only graze the fillet, many in less than one of its steps, and go on 0.1 to 2 m
##    beyond where they meet it.
## 4. WormholeSpace.sight, geodesic's inverse, from where random paths start to where they end, up to 60 m
##    away and some turns round the throat, on throats from far narrower than their bend to far wider
##    (SIGHTS): given how far the path turned and to which side, it finds that one of all the geodesics
##    between the two points, its length and direction, within SIGHT_TOL of the way (of 1 m if it is shorter).
##    WormholeSpace.ray's points lie on those paths, as near, and its chords stray CHORD from them at most.
## 5. SpaceEyes.row, an eye up to 0.12 m from the head, the camera turned any way: the eye and the camera's axes
##    there, within EYE_TOL, and what goes with r there. An eye at the last float32 before the zone's edge, on it and after it has
##    r on the same side of Rout, as the shaders tell the sides by (geo.gdshaderinc: el >= g_prof.w, b >= Rout).
## 6. WormholeSpace.nudge, the toys' short moves, against geodesic, on the smooth throats: up to 5 cm, as BallWorld._move takes it.
## Each of 1 to 3: where the path ends (in the same universe as the reference's, 2 and 3) and where three
## transported vectors point, within TOL (the vectors' own single precision is about 1e-6 at these
## distances). Near r_min a path is so sensitive to its direction that a change in its last stored
## digit can move its end by more than TOL: 2 is judged beyond the spread of the reference itself,
## run again with the direction's tangential part 2.4e-7 longer (two to four steps of each
## component's last stored digit); 3 the same way, though nearly straight there it hardly spreads.

const U := preload("res://tests/util.gd")
const PROFILES := [[3.0, 5.0, 1.0], [3.0, 1.0, 1.0], [3.0, 0.4, 1.0], [3.0, 0.1, 0.2], [3.0, 3.0, 2.5]]
const SIGHTS := PROFILES + [[0.6, 1.3, 0.3], [8.0, 7.0, 4.0], [3.0, 41.0, 1.0], [0.1, 10.0, 10.0], [50.0, 0.02, 0.01], [0.1, 0.1, 0.1]]
const SIGHT_TOL := 1e-4         # 3 mm at 27 m
const CHORD := 2.0 * WormholeSpace.RAY_TOL     # m: 1 cm where a chord starts, more where the bend tightens along it
const CASES := 60               # per profile: 1
const GRAZING := 20             # per profile: 2, and 3
const REF_STEP := 0.002         # m
const TOL := 2e-5               # m, and for unit vectors
const SHORT := 0.05             # m: 6
const SHORT_TOL := 2e-5         # m: far under what the physics leaves of an overlap (BallWorld.SLOP)
const SHORT_TURN := 3e-4        # rad: 0.1 mm at a cube's corner
const EYES := 60                # per profile: 5
const EYE_TOL := 2e-6           # m, and for unit vectors: a few of float32's last digits, which the shaders get them in

var sp: WormholeSpace


func _initialize() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	for pr in PROFILES:
		sp = WormholeSpace.new(pr[0], pr[1], pr[2], pr[2] + pr[0] + 1.0)
		var worst_p := 0.0
		var worst_f := 0.0
		for i in CASES:
			var l := rng.randf_range(-sp.L - 3.0, sp.L + 3.0)
			if i % 3 == 0:
				l = rng.randf_range(-sp.L - 0.3, sp.L + 0.3)
			var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
			var dir := _random_tangent(rng, n)
			if i % 10 == 1:
				dir = Vector4(signf(rng.randf() - 0.5), 0.0, 0.0, 0.0)
			elif i % 10 == 2:
				var t := _random_tangent(rng, n)
				dir = Vector4(0.0, t.y, t.z, t.w).normalized()
			var dist := rng.randf_range(0.0, 3.0) if i % 7 != 0 else rng.randf_range(3.0, 12.0)
			var fr := [_random_tangent(rng, n), _random_tangent(rng, n), dir]
			var a := sp.geodesic(l, n, dir, dist, fr)
			var b := _reference(l, n, dir, dist, fr)
			worst_p = U.worst(worst_p, (sp.embed(a[0], a[1]) - sp.embed(b[0], b[1])).length())
			for k in 3:
				worst_f = U.worst(worst_f, (sp.embed_vector(a[0], a[1], a[2][k]) - sp.embed_vector(b[0], b[1], b[2][k])).length())
		U.check("geodesic, throat %s" % [pr], worst_p < TOL and worst_f < TOL,
				"%d paths: end point off by %s m at most, transported vectors by %s" % [CASES,
				String.num_scientific(worst_p), String.num_scientific(worst_f)])
		if sp.h >= sp.fillet:
			_check_short(rng, "short moves, throat %s" % [pr])
		# 2
		var rmin: float = sp.r(0.0)
		var paths := []
		for i in GRAZING:
			var sg := 1.0 if i % 4 < 2 else -1.0
			var l := sg * rng.randf_range(sp.Lc + 0.5 * (sp.L - sp.Lc), sp.L)
			var b := rmin * (1.0 + (1.0 if i % 2 == 0 else -1.0) * pow(10.0, rng.randf_range(-6.0, -2.0)))
			paths.append(_inward(rng, l, b, rng.randf_range(1.0, 6.0)))
		_check_sensitive("geodesic near r_min, throat %s" % [pr], paths)
		# 3
		paths = []
		for i in GRAZING:
			var sg := 1.0 if i % 2 == 0 else -1.0
			var rr := sp.Rout + rng.randf_range(0.05, 1.0)
			var b := sp.Rout * (1.0 - pow(10.0, rng.randf_range(-7.0, -3.0)))
			# straight in the flat chart up to the shell, r = Rout
			var s_in := sqrt(rr * rr - b * b) - sqrt(sp.Rout * sp.Rout - b * b)
			paths.append(_inward(rng, sg * (rr - sp.Rout + sp.L), b, s_in + rng.randf_range(0.1, 2.0)))
		_check_sensitive("geodesic grazing the shell, throat %s" % [pr], paths)
		_eyes(rng, pr)
	for pr in SIGHTS:
		_sight(rng, pr)
	U.finish(self)


# 5
func _eyes(rng: RandomNumberGenerator, pr: Array) -> void:
	var worst_p := 0.0
	var worst_f := 0.0
	var worst_r := 0.0
	for i in EYES:
		# at the zone's edge, the fillet's other end, the middle, and anywhere
		var l: float = [sp.L, sp.Lc, 0.0, rng.randf_range(0.0, sp.L + 3.0)][i % 4] * (1.0 if i % 8 < 4 else -1.0) + rng.randf_range(-0.1, 0.1)
		var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var e := WormholeSpace._normal_to(n)
		var f := n.cross(e)
		var turn := Basis.from_euler(TAU * Vector3(rng.randf(), rng.randf(), rng.randf()))
		var axes := [turn.x, turn.y, turn.z].map(func(a: Vector3) -> Vector4:
			var u := a.y * e + a.z * f
			return Vector4(a.x, u.x, u.y, u.z))
		var room := Vector3(rng.randf_range(-2.0, 2.0), rng.randf_range(0.5, 2.0), rng.randf_range(-2.0, 2.0))
		var cam := Transform3D(Basis.from_euler(TAU * Vector3(rng.randf(), rng.randf(), rng.randf())), room + 0.05 * _random_tangent(rng, n).x * Vector3.ONE)
		var off := cam.affine_inverse() * (room + rng.randf_range(0.0, 0.12) * Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized())
		var got := SpaceEyes.row(sp, [l, n, axes, room], cam, off)
		var way := cam * off - room
		var T: Vector4 = way.x * axes[0] + way.y * axes[1] + way.z * axes[2]
		var want := _reference(l, n, T.normalized(), T.length(), axes)
		var en := Vector3(got[1], got[2], got[3])
		worst_p = U.worst(worst_p, (sp.embed(got[0], en) - sp.embed(want[0], want[1])).length())
		# r, r - rho0, and the root of u = (r - rho0) / 2R, which stops at the fillet's end
		var far := _prof(want[0], signf(want[0]))[0] - sp.rho0
		worst_r = U.worst(worst_r, maxf(absf(got[16] - sp.rho0 - far), maxf(absf(got[18] - far), absf(got[17] - sqrt(minf(far / sp.fillet, 1.0) / 2.0)))))
		for k in 3:
			var axis: Vector3 = cam.basis[k]
			var A := Vector4(got[4 + 4 * k], got[5 + 4 * k], got[6 + 4 * k], got[7 + 4 * k])
			worst_f = U.worst(worst_f, (sp.embed_vector(got[0], en, A)
					- sp.embed_vector(want[0], want[1], axis.x * want[2][0] + axis.y * want[2][1] + axis.z * want[2][2])).length())
	U.check("the eyes, throat %s" % [pr], worst_p < EYE_TOL and worst_f < EYE_TOL and worst_r < EYE_TOL,
			"%d: place off by %s m at most, r there by %s, the camera's axes by %s" % [EYES,
			String.num_scientific(worst_p), String.num_scientific(worst_r), String.num_scientific(worst_f)])
	# float32's numbers next to the edge, by their bits
	var edge := PackedFloat32Array([sp.L, sp.Rout]).to_byte_array().to_int32_array()
	var wrong := []
	for by in range(-3, 4):
		var at := PackedInt32Array([edge[0] + by, edge[1]]).to_byte_array().to_float32_array()
		var r_eye := SpaceEyes.row(sp, [at[0], Vector3.RIGHT, [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO], Vector3.ZERO], Transform3D.IDENTITY, Vector3.ZERO)[16]
		if (by >= 0 and r_eye < at[1]) or (by < 0 and r_eye > at[1]):
			wrong.append(by)
	U.check("an eye next to the zone's edge has r on its side, throat %s" % [pr], wrong.is_empty(), "wrong %s last digits off it" % [wrong] if wrong else "")


# 4
func _sight(rng: RandomNumberGenerator, pr: Array) -> void:
	sp = WormholeSpace.new(pr[0], pr[1], pr[2], 1e6)        # no floor for ray to stop at
	var off := 0.0
	var most := 0.0
	var ray_off := 0.0
	var chord := 0.0
	for i in 150:
		var span := sp.L + 12.0
		var l := rng.randf_range(-span, span)
		# half of them toward the throat, b up to a little more than r_min
		var b := rng.randf() * sp.r(l) if i % 2 else minf(rng.randf_range(0.0, 1.2) * sp.r(0.0), sp.r(l))
		if absf(b - sp.r(0.0)) < 1e-4 * b:
			continue                       # the last digit of its direction moves its end farther than that
		var q := _inward(rng, l, b, minf(rng.randf_range(0.0, 2.0 * span), 60.0))
		if i % 4 == 1:
			q[2].x *= -1.0                 # and a quarter away from it
		var end := sp.geodesic(l, q[1], q[2], q[3], [])
		var turn := 0.0
		var path := sp.ray(l, q[1], q[2], q[3])
		var pts: Array = path[0]
		for k in pts.size() - 1:
			turn += _xyz(pts[k]).angle_to(_xyz(pts[k + 1]))
		for k: int in [pts.size() - 1, rng.randi_range(1, pts.size() - 1), rng.randi_range(1, pts.size() - 1)]:
			var s: float = path[1][k]
			var p := sp.geodesic(l, q[1], q[2], s, [])
			ray_off = U.worst(ray_off, (sp.embed(p[0], p[1]) - pts[k]).length() / maxf(s, 1.0))
			p = sp.geodesic(l, q[1], q[2], 0.5 * (s + path[1][k - 1]), [])
			chord = U.worst(chord, (sp.embed(p[0], p[1]) - 0.5 * (pts[k] + pts[k - 1])).length())
		var got := sp.sight(l, q[1], end[0], end[1], turn, Vector3(q[2].y, q[2].z, q[2].w).normalized())
		var there := sp.geodesic(l, q[1], got[0], got[1], [])
		off = U.worst(off, U.worst((sp.embed(there[0], there[1]) - sp.embed(end[0], end[1])).length(), absf(got[1] - q[3])) / maxf(q[3], 1.0))
		most = maxf(most, turn)
	U.check("ray's points lie on the geodesic, throat %s" % [pr], ray_off < SIGHT_TOL and chord < CHORD,
			"by %.6f of the way off it at most, its chords by %.4f m" % [ray_off, chord])
	U.check("sight goes back along a geodesic's own way, throat %s" % [pr], off < SIGHT_TOL and most > 0.3,
			"by %.6f of the way off it at most; up to %.1f turns" % [off, most / TAU])


static func _xyz(P: Vector4) -> Vector3:
	return Vector3(P.x, P.y, P.z)


## A path from l toward the throat with impact parameter b (b < r(l)), in a random plane, of length
## dist, and the vectors to transport, two random ones and dir: [l, n, dir, dist, frame].
func _inward(rng: RandomNumberGenerator, l: float, b: float, dist: float) -> Array:
	var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
	var t := _random_tangent(rng, n)
	var e := Vector3(t.y, t.z, t.w).normalized()
	var ut := b / sp.r(l)
	var dir := Vector4(-signf(l) * sqrt(1.0 - ut * ut), ut * e.x, ut * e.y, ut * e.z)
	return [l, n, dir, dist, [_random_tangent(rng, n), _random_tangent(rng, n), dir]]


## Each path where the reference ends, in the same universe, and its transported vectors where the
## reference's point, within TOL beyond the reference's own spread (the header: paths whose ends may
## be sensitive to their direction).
func _check_sensitive(label: String, paths: Array) -> void:
	var worst_p := 0.0
	var worst_f := 0.0
	var wrong := 0
	var spread := 0.0
	for q in paths:
		var dir: Vector4 = q[2]
		var a := sp.geodesic(q[0], q[1], dir, q[3], q[4])
		var r := _reference(q[0], q[1], dir, q[3], q[4])
		var wider := Vector4(dir.x, (1.0 + 2.4e-7) * dir.y, (1.0 + 2.4e-7) * dir.z, (1.0 + 2.4e-7) * dir.w)
		var r2 := _reference(q[0], q[1], wider, q[3], q[4])
		if signf(a[0]) != signf(r[0]):
			wrong += 1
		var sp_p := (sp.embed(r2[0], r2[1]) - sp.embed(r[0], r[1])).length()
		var sp_f := 0.0
		var off_f := 0.0
		for k in 3:
			sp_f = U.worst(sp_f, (sp.embed_vector(r2[0], r2[1], r2[2][k]) - sp.embed_vector(r[0], r[1], r[2][k])).length())
			off_f = U.worst(off_f, (sp.embed_vector(a[0], a[1], a[2][k]) - sp.embed_vector(r[0], r[1], r[2][k])).length())
		spread = U.worst(spread, sp_p)
		worst_p = U.worst(worst_p, (sp.embed(a[0], a[1]) - sp.embed(r[0], r[1])).length() - sp_p)
		worst_f = U.worst(worst_f, off_f - sp_f)
	U.check(label, wrong == 0 and worst_p < TOL and worst_f < TOL,
			"%d paths, %d in the other universe than the reference's; beyond the reference's spread (up to %s m), end point off by %s m at most, transported vectors by %s"
			% [paths.size(), wrong, String.num_scientific(spread), String.num_scientific(worst_p), String.num_scientific(worst_f)])


func _check_short(rng: RandomNumberGenerator, tag: String) -> void:
	var off := 0.0
	var turned := 0.0
	for i in 40 * CASES:
		var l := rng.randf_range(-sp.L - SHORT, sp.L + SHORT)
		var n := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
		var dir := _random_tangent(rng, n)
		var A := _random_tangent(rng, n)
		var dist := rng.randf_range(0.0, SHORT)
		var a := sp.nudge(l, n, dist * dir, [A])
		var b := sp.geodesic(l, n, dir, dist, [A])
		off = U.worst(off, sp.embed(a[0], a[1]).distance_to(sp.embed(b[0], b[1])))
		turned = U.worst(turned, (a[2][0] as Vector4).normalized().distance_to((b[2][0] as Vector4).normalized()))
	U.check(tag, off < SHORT_TOL and turned < SHORT_TURN, "end point off by %s m at most, a transported vector by %s rad"
			% [String.num_scientific(off), String.num_scientific(turned)])


func _random_tangent(rng: RandomNumberGenerator, n: Vector3) -> Vector4:
	return WormholeSpace.tangent(n, Vector4(rng.randfn(), rng.randfn(), rng.randfn(), rng.randfn())).normalized()


## The profile of side sg, [r, r'] (float64): WormholeSpace's r, dr on that side; past l = 0 (where
## a step looks before it is cut there) that side's goes on: its fillet's circle, or the cylinder.
func _prof(l: float, sg: float) -> PackedFloat64Array:
	var al := sg * l
	if al >= sp.L:
		return PackedFloat64Array([al - sp.L + sp.Rout, sg])
	if sp.Lc > 0.0 and al <= sp.Lc:
		return PackedFloat64Array([sp.rho0, 0.0])
	var th := sp.th0 + (al - sp.Lc) / sp.fillet
	return PackedFloat64Array([sp.rho0 + sp.fillet * (1.0 - cos(th)), sg * sin(th)])


## d/ds of [l, n, then (U_l, u) per vector, the first the velocity], on side sg.
func _deriv(y: PackedFloat64Array, sg: float) -> PackedFloat64Array:
	var p := _prof(y[0], sg)
	var rr := p[0]
	var k := p[1] / rr
	var d := PackedFloat64Array()
	d.resize(y.size())
	d[0] = y[4]
	for j in 3:
		d[1 + j] = y[5 + j] / rr
	for o in range(4, y.size(), 4):
		var uv := y[o + 1] * y[5] + y[o + 2] * y[6] + y[o + 3] * y[7]
		d[o] = k * uv
		for j in 3:
			d[o + 1 + j] = -k * y[o] * y[5 + j] - uv / rr * y[1 + j]
	return d


func _rk4(y: PackedFloat64Array, h: float, sg: float) -> PackedFloat64Array:
	var k1 := _deriv(y, sg)
	var k2 := _deriv(_plus(y, k1, 0.5 * h), sg)
	var k3 := _deriv(_plus(y, k2, 0.5 * h), sg)
	var k4 := _deriv(_plus(y, k3, h), sg)
	var out := y.duplicate()
	for i in out.size():
		out[i] += h / 6.0 * (k1[i] + 2.0 * k2[i] + 2.0 * k3[i] + k4[i])
	return out


static func _plus(y: PackedFloat64Array, d: PackedFloat64Array, h: float) -> PackedFloat64Array:
	var out := y.duplicate()
	for i in out.size():
		out[i] += h * d[i]
	return out


func _reference(l: float, n: Vector3, dir: Vector4, dist: float, frame: Array) -> Array:
	var y := PackedFloat64Array([l, n.x, n.y, n.z])
	for v: Vector4 in [dir] + frame:
		y.append_array([v.x, v.y, v.z, v.w])
	var left := dist
	while left > 0.0:
		var h := minf(REF_STEP, left)
		var sg := signf(y[0]) if y[0] != 0.0 else signf(y[4])
		var y1 := _rk4(y, h, sg)
		if sp.Lc == 0.0 and y1[0] * sg < 0.0:
			# across l = 0: the step up to it (where the cubic of l, its values and slopes at the
			# step's ends, crosses 0), then on the other side
			h *= _zero(y[0], y[4] * h, y1[0], y1[4] * h)
			y1 = _rk4(y, h, sg)
			y1[0] = 0.0
		y = y1
		left -= h
	var out := []
	for o in range(8, y.size(), 4):
		out.append(Vector4(y[o], y[o + 1], y[o + 2], y[o + 3]))
	return [y[0], Vector3(y[1], y[2], y[3]).normalized(), out]


## Where the cubic with values y0, y1 (of opposite signs) and slopes d0, d1 (per step) at a step's
## ends is 0: the step's fraction, by bisection.
static func _zero(y0: float, d0: float, y1: float, d1: float) -> float:
	var a := 0.0
	var z := 1.0
	for _it in 50:
		var t := 0.5 * (a + z)
		var t2 := t * t
		var t3 := t2 * t
		var y := (2.0 * t3 - 3.0 * t2 + 1.0) * y0 + (t3 - 2.0 * t2 + t) * d0 + (-2.0 * t3 + 3.0 * t2) * y1 + (t3 - t2) * d1
		if (y > 0.0) == (y0 > 0.0):
			a = t
		else:
			z = t
	return z
