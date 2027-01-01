class_name WormholeSpace
extends RefCounted
## CPU geometry. See docs/geometry.md, «Пространство» for (l, n), the profile and charts,
## «Пол» for the cut that is the floor, and docs/gravity.md for the field. Store tangent
## vectors as Vector4(U_l, u.x, u.y, u.z) with u perpendicular to n, so Vector4.dot gives the metric.
## GDScript vectors use single precision. Keep the gravity ODE and its table in double
## precision with scalar floats and PackedFloat64Array.
##
## A chart forgets w. Use it to place things from outside, never to recover where a body
## stands inside the cylinder. floor_point places a point from a chart, to_floor projects
## from the space, floor_distance measures an R⁴ chord as the ball and box definitions do.

const STEP := 0.1  # the longest RK4 step geodesic takes on a fillet, in units of min(fillet, rho0) (it takes none elsewhere)
const GRAV_NODES := 256  # spans of the gravity table on the fillet (GRAV_NODES + 1 nodes, (L - Lc) / GRAV_NODES apart)
const GRAV_SUB := 2      # RK4 steps between nodes

var rho0: float
var h: float
var fillet: float
var lift: float                 # m: the throat's centre above the floor
var Lc: float
var th0: float
var L: float
var Rout: float
var ka: float                   # w of the fillet's centre on the side l > 0: past it the space bends
# gravity (see gravity_f): the coefficients of docs/gravity.md's f on the cylinder (grav_end = a e^(grav_k Lc) / 2,
# grav_k) and in the flat universes (grav_beta); on the fillet a table, the sum of two solutions, grav_two of each
var grav_end := 1.0
var grav_k := 1.0
var grav_beta := 0.0
var grav_two := PackedFloat64Array([1.0, 0.0])
# What _profile, _pull and along have found last: whoever asks takes it at once. To make a packed array of it and read that
# takes GDScript about as long as to work it out, and a Vector4 would round it. So a space is for one thread.
var _r: float
var _dr: float
var _w: float
var _dw: float
var _f: float
var _df: float
var reach: float


func _init(throat_radius: float, half_length: float, fillet_radius: float, p_lift: float) -> void:
	set_profile(throat_radius, half_length, fillet_radius)
	lift = p_lift


## The intrinsic geometry. A new profile invalidates the sweep table (Renderer.upload_space)
## and field lines. Translating the floor changes only lift. For the menu's cylinder
## adjustment alone, use set_length.
func set_profile(throat_radius: float, half_length: float, fillet_radius: float) -> void:
	rho0 = throat_radius
	h = half_length
	fillet = fillet_radius
	Lc = maxf(h - fillet, 0.0)
	th0 = asin(maxf(1.0 - h / fillet, 0.0))
	L = Lc + fillet * (PI / 2.0 - th0)
	Rout = rho0 + fillet
	ka = Lc - fillet * sin(th0)
	_build_gravity()


# the throat's cylinder's longest length set_length takes, m: ref/test_gpu.py checks the method on
# a throat nearly this long (its PROFILES' «long»)
const LENGTH_MAX := 80.0


## Cylinder length in metres. Only smooth profiles allow this change. The fillets
## keep their shape, so the sweep table stays valid and gravity needs only _grav_sum.
func set_length(cylinder: float) -> void:
	assert(h >= fillet, "a length is a throat's without a crease")
	Lc = clampf(cylinder, 0.0, LENGTH_MAX) * 0.5
	h = Lc + fillet
	L = Lc + fillet * PI / 2.0
	ka = Lc
	_grav_sum()


## Where a point at l before a change of the cylinder's length (it was 2 Lc0) is now, n the same: in
## a universe or its fillet it goes with its mouth, in the cylinder with its length (at the same
## share of the way from its middle): the floor's places stay, and so do a vector's parts (U_l, u).
func carried_l(l: float, Lc0: float) -> float:
	var al := absf(l)
	if al >= Lc0:
		return signf(l) * (al - Lc0 + Lc)
	return l * Lc / Lc0


func _theta(al: float) -> float:
	return th0 + (clampf(al, Lc, L) - Lc) / fillet


func r(l: float) -> float:
	var al := absf(l)
	if al >= L:
		return al - L + Rout
	return rho0 + fillet * (1.0 - cos(th0 + (maxf(al, Lc) - Lc) / fillet))


func dr(l: float) -> float:
	var al := absf(l)
	if al >= L:
		return signf(l)
	return signf(l) * sin(th0 + (maxf(al, Lc) - Lc) / fillet)


## r''(l): cos(theta) / fillet on a fillet, 0 on the cylinder and in the flat universes.
func ddr(l: float) -> float:
	var al := absf(l)
	if al >= L or al < Lc:
		return 0.0
	return cos(_theta(al)) / fillet


## |l| where the sphere's radius is rr, in a universe or on its fillet: r's inverse there (rr below
## r_min: the cylinder's end, Lc).
func l_of_r(rr: float) -> float:
	if rr >= Rout:
		return rr - Rout + L
	return Lc + fillet * (acos(clampf(1.0 - (rr - rho0) / fillet, 0.0, cos(th0))) - th0)


## The plane through the centre that holds the geodesic from n along dir: [e, the unit vector across n in
## it, dir's part along e and its part along l, of a unit vector]. Worked out in float64 (Vector3 math is
## single precision): the impact b = r un decides paths that pass close to r_min.
static func _plane(n: Vector3, dir: Vector4) -> Array:
	var nn := n.x * n.x + n.y * n.y + n.z * n.z
	var un := (dir.y * n.x + dir.z * n.y + dir.w * n.z) / nn
	var ux := dir.y - un * n.x
	var uy := dir.z - un * n.y
	var uz := dir.w - un * n.z
	var ul := sqrt(ux * ux + uy * uy + uz * uz)
	var size := sqrt(dir.x * dir.x + ul * ul)
	# a radial direction has no plane of its own: any one through it
	return [Vector3(ux, uy, uz) / ul if ul > 1e-9 * size else _normal_to(n), ul / size, dir.x / size]


## Follow the geodesic from (l, n) with initial direction dir (a unit vector) for length dist,
## transporting frame (Array of Vector4). Returns [l, n, frame].
## The geodesic lies in the plane through the centre spanned by n and dir's tangential part e
## (docs/geometry.md, «Луч и линза»): n = cos psi n0 + sin psi e, with
## b = r |u| kept. Only l, its rate vl and psi change: along a straight line in a flat chart and on
## the cylinder (closed forms, exact), in RK4 steps of l'' = r' b^2 / r^3, psi' = b / r^2 on a
## fillet (a step that leaves it is cut where it first does). The surface the plane cuts out is totally
## geodesic (the space's mirror image in the plane leaves it in place), so a transported vector keeps
## its part along the plane's normal, and its part in the plane, (U_l, the part toward growing psi),
## keeps its angle to the geodesic's direction, which is (vl, b / r) there.
func geodesic(l: float, n: Vector3, dir: Vector4, dist: float, frame: Array) -> Array:
	if dist <= 0.0:
		return [l, n, frame.duplicate()]
	var plane := _plane(n, dir)
	var e: Vector3 = plane[0]
	var un: float = plane[1]
	var vl: float = plane[2]
	var b := r(l) * un
	var chi0 := atan2(un, vl)
	var psi := 0.0
	var left := dist
	for _pass in 100000:           # each pass uses up length or moves to the next piece: a bound against a hang
		if left <= 0.0:
			break
		var al := absf(l)
		var sg := signf(l)
		if al > L or (al == L and sg * vl >= 0.0):
			# a flat chart: in the plane the straight line from (rr, 0) along (rd, b / rr), until it
			# meets the shell (r = Rout, only coming in with b < Rout)
			var rr := al - L + Rout
			var rd := sg * vl              # dr/ds
			var bt := b / rr
			var s_in := INF
			if rd < 0.0 and b < Rout:
				s_in = maxf(-rr * rd - sqrt(Rout * Rout - b * b), 0.0)
			var s := minf(left, s_in)
			var x := rr + rd * s
			var y := bt * s
			var r1 := sqrt(x * x + y * y)
			psi += atan2(y, x)
			vl = sg * (x * rd + y * bt) / r1
			l = sg * L if s == s_in else sg * (r1 - Rout + L)
			left -= s
		elif Lc > 0.0 and (al < Lc or (al == Lc and sg * vl <= 0.0)):
			# the cylinder: l and psi at constant rates until an end
			var s_out := INF
			if vl > 0.0:
				s_out = (Lc - l) / vl
			elif vl < 0.0:
				s_out = (Lc + l) / -vl
			var s := minf(left, s_out)
			l = (Lc if vl > 0.0 else -Lc) if s == s_out else l + vl * s
			psi += b / (rho0 * rho0) * s
			left -= s
		else:
			# a fillet, on side sg (at l = 0, where fillets meet with no cylinder: the side it goes to)
			if sg == 0.0:
				sg = signf(vl)
			var hs := minf(left, STEP * minf(fillet, rho0))
			var y1 := _fillet_step(l, vl, psi, b, hs, sg)
			# Past a crease (h < fillet: the fillets meet at l = 0 at an angle) the circle's
			# continuation narrows below r_min, down to rho0: a path with rho0 < b < r_min, which
			# passes the throat, can turn back there within the step. On this fillet r only grows
			# away from the throat, so a path coming in with b < r_min does not turn on it: a step
			# that turns it has crossed l = 0.
			var bounced := th0 > 0.0 and sg * vl < 0.0 and sg * y1[1] > 0.0 and b < r(0.0)
			if bounced or sg * y1[0] > L or sg * y1[0] < Lc:
				# where l first crosses the fillet's end: on the step's cubic in l (its values and
				# slopes at both ends), then the step again up to there, its end put there with the
				# rate that keeps the direction a unit vector, vl^2 + (b / r)^2 = 1 (a path that
				# crosses at a grazing angle is sensitive to the rate)
				var out := sg * y1[0] > L and not bounced
				var target := sg * L if out else sg * Lc
				hs *= _cross(l, vl * hs, y1[0], y1[1] * hs, target, (sg > 0.0) == out)
				y1 = _fillet_step(l, vl, psi, b, hs, sg)
				var bt := b / r(target)
				y1[0] = target
				y1[1] = (sg if out else -sg) * sqrt(maxf(1.0 - bt * bt, 0.0))
			l = y1[0]
			vl = y1[1]
			psi = y1[2]
			left -= hs
	var d := atan2(b / r(l), vl) - chi0       # the in-plane turn of the direction
	var c := cos(d)
	var s := sin(d)
	var cp := cos(psi)
	var sp := sin(psi)
	# Replace the components in the ray plane, keeping the component
	# normal to it. Accumulate in double precision like the impact above:
	# a roll should leave the direction of sight unchanged.
	var out_frame := []
	for U: Vector4 in frame:
		var ct := U.y * e.x + U.z * e.y + U.w * e.z
		var cn := U.y * n.x + U.z * n.y + U.w * n.z
		var end := U.x * s + ct * c
		var dn := -end * sp - cn
		var de := end * cp - ct
		out_frame.append(Vector4(U.x * c - ct * s, U.y + dn * n.x + de * e.x,
				U.z + dn * n.y + de * e.y, U.w + dn * n.z + de * e.z))
	var at := Vector3(cp * n.x + sp * e.x, cp * n.y + sp * e.y, cp * n.z + sp * e.z)
	return [l, at.normalized(), out_frame]


## One RK4 step of (l, vl, psi) on the fillet of side sg: l'' = r' b^2 / r^3, psi' = b / r^2, with
## that fillet's circle, continued smoothly past its ends (where a step that is cut there looks).
func _fillet_step(l: float, vl: float, psi: float, b: float, hs: float, sg: float) -> PackedFloat64Array:
	var a1 := _fillet_rate(l, b, sg)
	var l2 := l + 0.5 * hs * vl
	var v2 := vl + 0.5 * hs * a1[0]
	var a2 := _fillet_rate(l2, b, sg)
	var l3 := l + 0.5 * hs * v2
	var v3 := vl + 0.5 * hs * a2[0]
	var a3 := _fillet_rate(l3, b, sg)
	var l4 := l + hs * v3
	var v4 := vl + hs * a3[0]
	var a4 := _fillet_rate(l4, b, sg)
	return PackedFloat64Array([l + hs / 6.0 * (vl + 2.0 * v2 + 2.0 * v3 + v4),
			vl + hs / 6.0 * (a1[0] + 2.0 * a2[0] + 2.0 * a3[0] + a4[0]),
			psi + hs / 6.0 * (a1[1] + 2.0 * a2[1] + 2.0 * a3[1] + a4[1])])


## [l'', psi'] at l on the fillet of side sg (its circle, continued smoothly), for impact parameter b.
func _fillet_rate(l: float, b: float, sg: float) -> PackedFloat64Array:
	var th := th0 + (sg * l - Lc) / fillet
	var p := rho0 + fillet * (1.0 - cos(th))
	var ip2 := 1.0 / (p * p)
	return PackedFloat64Array([sg * sin(th) * b * b * ip2 / p, b * ip2])


## Where on a step the cubic with values y0, y1 and slopes d0, d1 (per step) at its ends first
## crosses target, going up (up) or down: the step's fraction (y0 may lie on target: a path that
## has just come in there). Its first sample past target of 32, then 30 bisections; where none is, the
## sample nearest to target (a dip the samples miss).
static func _cross(y0: float, d0: float, y1: float, d1: float, target: float, up: bool) -> float:
	var a := 0.0
	var z := 1.0
	var nearest := 1.0
	var gap := INF
	for k in range(1, 33):
		var t := k / 32.0
		var y := _cubic(y0, d0, y1, d1, t)
		if (y > target) == up and y != target:
			z = t
			break
		a = t
		if absf(y - target) < gap:
			gap = absf(y - target)
			nearest = t
	if a == 1.0:
		return nearest
	for _it in 30:
		var t := 0.5 * (a + z)
		var y := _cubic(y0, d0, y1, d1, t)
		if (y > target) == up and y != target:
			z = t
		else:
			a = t
	return z


static func _cubic(y0: float, d0: float, y1: float, d1: float, t: float) -> float:
	var t2 := t * t
	var t3 := t2 * t
	return (2.0 * t3 - 3.0 * t2 + 1.0) * y0 + (t3 - 2.0 * t2 + t) * d0 + (-2.0 * t3 + 3.0 * t2) * y1 + (t3 - t2) * d1


## A unit vector orthogonal to n.
static func _normal_to(n: Vector3) -> Vector3:
	return (Vector3(0.0, 0.0, 1.0) if absf(n.z) < 0.9 else Vector3(1.0, 0.0, 0.0)).cross(n).normalized()


## A short move by the tangent displacement D: a step of the geodesic equation, right to the second order in |D|, on a
## throat 3 m in radius with a fillet of 1 m to 0.02 mm at 5 cm (BallWorld._move takes it for no longer). vecs are transported, to the
## second order too but for their lengths, by 1e-4 there. Returns [l, n, vecs].
func nudge(l: float, n: Vector3, D: Vector4, vecs: Array) -> Array:
	_profile(l)
	var rr := _r
	var k := _dr / rr
	var v := Vector3(D.y, D.z, D.w)
	var nn := (n + (1.0 - k * D.x) / rr * v).normalized()
	var out := []
	for A: Vector4 in vecs:
		var turn := v.dot(Vector3(A.y, A.z, A.w))
		var d := -k * A.x * v - (turn / rr) * n
		var B := A + Vector4(k * turn, d.x, d.y, d.z)
		var u := Vector3(B.y, B.z, B.w)      # tangent, without the call
		u -= u.dot(nn) * nn
		out.append(Vector4(B.x, u.x, u.y, u.z))
	return [l + D.x + 0.5 * k * v.length_squared(), nn, out]


## Drop the component along n (keeps a vector tangent after a numerical step).
static func tangent(n: Vector3, U: Vector4) -> Vector4:
	var u := Vector3(U.y, U.z, U.w)
	u -= u.dot(n) * n
	return Vector4(U.x, u.x, u.y, u.z)


## The vector of R^4 orthogonal to a, b and c (their 4D cross product).
static func cross4(a: Vector4, b: Vector4, c: Vector4) -> Vector4:
	var out := Vector4.ZERO
	for i in 4:
		var u: Array[Vector3] = []
		for v: Vector4 in [a, b, c]:
			u.append([Vector3(v.y, v.z, v.w), Vector3(v.x, v.z, v.w), Vector3(v.x, v.y, v.w), Vector3(v.x, v.y, v.z)][i])
		out[i] = (1.0 if i % 2 == 0 else -1.0) * u[0].dot(u[1].cross(u[2]))
	return out


## Gram-Schmidt on a right-handed frame [ex, ey, ez].
static func orthonormalize(f: Array) -> Array:
	var ey: Vector4 = f[1].normalized()
	var ez: Vector4 = f[2] - f[2].dot(ey) * ey
	ez = ez.normalized()
	var ex: Vector4 = f[0] - f[0].dot(ey) * ey - f[0].dot(ez) * ez
	return [ex.normalized(), ey, ez]


static func combine(f: Array, c: Vector3) -> Vector4:
	return c.x * f[0] + c.y * f[1] + c.z * f[2]


## The tangent vector at (l, n) whose geodesic, followed for its length, reaches (tl, tn): the
## inverse of geodesic, for points within a hand's reach. The chord of R^4 seen from (l, n) is a
## first guess (on the fillet it misses, the more the farther); two corrections by where its
## geodesic lands (tests/grab_test.gd checks the hands with it).
func toward(l: float, n: Vector3, tl: float, tn: Vector3) -> Vector4:
	var E := embed(l, n)
	var T := embed(tl, tn)
	var D := project(l, n, T - E)
	if D.length() < 1e-7:
		return Vector4.ZERO
	D = D.normalized() * (T - E).length()
	for _it in 2:
		var res := geodesic(l, n, D.normalized(), D.length(), [])
		D += project(l, n, T - embed(res[0], res[1]))
	return D


## The geodesic from (l, n) to (tl, tn), however far, the inverse of geodesic through the throat too:
## [its direction at (l, n), a unit vector; its length; turn; side; y (_way)]. Many join the two points: each
## stays in the plane of n and tn (docs/geometry.md, «Луч и линза») and turns round the throat's centre
## by the angle between them, or by a full turn less it the other way round, or by either and more full
## turns. This is the one nearest to turning by turn, setting off to side (a vector along the sphere,
## zero: either way), as the last one returned did: followed from step to step it stays the same image
## while the points move, and is found from the last y at once. tol: how near psi the turn is, of 1 + psi.
func sight(l: float, n: Vector3, tl: float, tn: Vector3, turn: float, side := Vector3.ZERO, y := 0.5,
		tol := 1e-6) -> Array:
	var between := n.angle_to(tn)
	var e := tn - tn.dot(n) * n
	e = e.normalized() if e.length() > 1e-6 else (side if side != Vector3.ZERO else _normal_to(n))
	var psi := between
	var to := e
	var least := INF
	for k in range(maxi(floori(turn / TAU) - 1, 0), floori(turn / TAU) + 2):
		for s: float in [1.0, -1.0]:
			var by := TAU * k + s * between
			var off := pow(by - turn, 2.0) + ((s * e - side).length_squared() if side != Vector3.ZERO else 0.0)
			if by >= 0.0 and off < least:
				least = off
				psi = by
				to = s * e
	var w := _way(l, tl, psi, y, tol)
	return [Vector4(w[0], w[1] * to.x, w[1] * to.y, w[1] * to.z), w[2], psi, to, w[3]]


## In a plane through the centre, the geodesic from l to tl that turns by psi on its way: [the radial and
## the tangential part of its direction at l, its length, y]. It has b = r |u| all along. One that goes
## through the throat has b < r_min, and turns the more the nearer b is to it. One between two places of
## one side goes straight out from the inner of them (r = a) with b < a, or past that turns in first, as
## far as r = b > r_min, again the more the nearer to r_min. So the turn only grows with y: b = r_min th y,
## or a cos y below y = 0 and r_min + (a - r_min) / ch^2 y above. It is looked for from the y given on.
func _way(l: float, tl: float, psi: float, y: float, tol: float) -> Array:
	var inner := minf(absf(l), absf(tl))
	var outer := maxf(absf(l), absf(tl))
	if outer <= Lc and (l != tl or psi > 0.0):
		var s := sqrt(pow(tl - l, 2.0) + pow(rho0 * psi, 2.0))      # the cylinder unrolled
		return [(tl - l) / s, rho0 * psi / s, s, y]
	if l * tl > 0.0 and inner >= L and psi < PI:
		var x := r(tl) * cos(psi) - r(l)                # a straight line, if it keeps out of the shell
		var across := r(tl) * sin(psi)
		var s := sqrt(x * x + across * across)
		if s > 0.0 and (x >= 0.0 or -r(l) * x >= s * s or r(l) * across >= Rout * s):
			return [signf(l) * x / s, across / s, s, y]
	var low := r(0.0)
	var one := l * tl > 0.0 and inner > Lc
	var a := r(inner) if one else low
	var got := PackedFloat64Array([0.0, 0.0])
	var at := func(v: float) -> float:       # the impact b at y = v; got: the turn and the length with it
		var impact := low * tanh(v) if not one else (a * cos(v) if v < 0.0 else low + (a - low) / pow(cosh(v), 2.0))
		got[0] = 0.0
		got[1] = 0.0
		_between(impact, l, tl, one and v > 0.0, got)
		return impact
	# a root of psi' / (psi' + psi) = 1/2, which stays between 0 and 1: from y in growing steps until it is
	# passed, then regula falsi (Anderson and Björck's)
	var least := -PI / 2.0 if one else 0.0
	y = clampf(y, least, WAY_Y)
	var b: float = at.call(y)
	var y0 := y
	var y1 := y
	var f0 := got[0] / maxf(got[0] + psi, 1e-12) - 0.5
	var f1 := f0
	var up := f0 < 0.0
	var step := 0.1
	tol *= 1.0 + psi
	while absf(got[0] - psi) > tol and ((f1 < 0.0 and y1 < WAY_Y) if up else (f0 > 0.0 and y0 > least)):
		y = clampf(y + (step if up else -step), least, WAY_Y)
		b = at.call(y)
		var f := got[0] / maxf(got[0] + psi, 1e-12) - 0.5
		if up:
			y0 = y1
			f0 = f1
			y1 = y
			f1 = f
		else:
			y1 = y0
			f1 = f0
			y0 = y
			f0 = f
		step *= 4.0
	for _i in 20:
		if absf(got[0] - psi) <= tol or y1 - y0 < 1e-12:
			break
		y = (y0 * f1 - y1 * f0) / (f1 - f0)
		b = at.call(y)
		var f := got[0] / maxf(got[0] + psi, 1e-12) - 0.5
		if f < 0.0:
			f1 *= 1.0 - f / f0 if f > f0 else 0.5
			y0 = y
			f0 = f
		else:
			f0 *= 1.0 - f / f1 if f < f1 else 0.5
			y1 = y
			f1 = f
	var un := minf(b / r(l), 1.0)
	# it sets off along l to the other point, or in first
	var to := signf(tl - l) if not one or y <= 0.0 else -signf(l)
	return [to * sqrt(1.0 - un * un), un, got[1], y]


const WAY_Y := 17.0             # beyond it b is r_min to the last digit


## _way's y of a path from l to tl with impact b: where to look from for one that turns about as much.
func way_y(l: float, tl: float, b: float) -> float:
	var low := r(0.0)
	var inner := minf(absf(l), absf(tl))
	if l * tl > 0.0 and inner > Lc:
		return acosh(sqrt(maxf((r(inner) - low) / maxf(b - low, 1e-15 * low), 1.0)))
	return atanh(minf(b / low, 1.0 - 1e-15))


## How far the geodesic from l with impact b, setting off along l at the rate vl, has turned round the
## throat's centre where it comes to tl for the last time, and how far it is there; INF: it never does.
func turn_at(l: float, vl: float, b: float, tl: float) -> PackedFloat64Array:
	var back := l * vl < 0.0 and b > r(0.0)
	var got := PackedFloat64Array([0.0, 0.0])
	if (l * tl <= 0.0 or b > r(tl)) if back else ((tl - l) * vl <= 0.0 or (l * tl <= 0.0 and b >= r(0.0))):
		return PackedFloat64Array([INF, INF])
	_between(b, l, tl, back, got)
	return got


## Adds to got the turn and the length of a geodesic with impact b between l and tl: straight from the one
## to the other on one side of the throat, or by way of where it turns back (back, r = b), or through the
## throat.
func _between(b: float, l: float, tl: float, back: bool, got: PackedFloat64Array) -> void:
	var inner := minf(absf(l), absf(tl))
	var outer := maxf(absf(l), absf(tl))
	if l * tl > 0.0 and not back:
		_leg(b, inner, outer, got)
		return
	var from := Lc if back else 0.0
	_leg(b, from, minf(inner, L), got)
	if inner >= L:                       # through the curved zone the same way twice
		got[0] *= 2.0
		got[1] *= 2.0
	else:
		_leg(b, from, minf(outer, L), got)
	_leg(b, L, inner, got)
	_leg(b, L, outer, got)


## Adds to got the turn and the length of a geodesic with impact b from |l| = x0 out to x1 on one side
## (from where it turns, r = b, if that is farther out): docs/geometry.md, «Интеграл без шагов». On a
## fillet q = sin(theta / 2) is sqrt(c) ch u, or sqrt(-c) sh u, c = sigma, u = W / 2: along u what is
## integrated is smooth, also where the path turns or lingers.
func _leg(b: float, x0: float, x1: float, got: PackedFloat64Array) -> void:
	if x0 < Lc:
		var s := (minf(x1, Lc) - x0) / sqrt(1.0 - b * b / (rho0 * rho0))
		got[0] += s * b / (rho0 * rho0)
		got[1] += s
	if x1 > Lc and x0 < L:
		var c := (b - rho0) / (2.0 * fillet)
		var m := sqrt(maxf(absf(c), 1e-18))
		var q0 := sin(0.5 * _theta(x0)) / m
		var q1 := sin(0.5 * _theta(x1)) / m
		var u0 := acosh(maxf(q0, 1.0)) if c > 0.0 else asinh(q0)
		var u1 := acosh(maxf(q1, 1.0)) if c > 0.0 else asinh(q1)
		var parts := ceili((u1 - u0) / LEG_PART)
		for k in parts:
			var part := _part(b, c, m, u0 + (u1 - u0) * k / parts, (u1 - u0) / parts, GAUSS_X, GAUSS_W)
			got[0] += part[0]
			got[1] += part[1]
	if x1 > L:
		var r0 := maxf(x0, L) - L + Rout
		var r1 := x1 - L + Rout
		got[0] += acos(b / r1) - acos(minf(b / r0, 1.0))
		got[1] += sqrt(r1 * r1 - b * b) - sqrt(maxf(r0 * r0 - b * b, 0.0))


const LEG_PART := 1.5           # in u: Gauss's five points on each part of a fillet's way
const GAUSS_X: Array[float] = [0.0469100770306680, 0.2307653449471584, 0.5000000000000000, 0.7692346550528415, 0.9530899229693319]
const GAUSS_W: Array[float] = [0.1184634425280946, 0.2393143352496833, 0.2844444444444444, 0.2393143352496833, 0.1184634425280946]


## The geodesic from (l, n) along the unit vector dir, for up to dist: as points of R^4 and their lengths
## along it, [Array of Vector4, Array of float], the first at (l, n). With to_floor cut where it first
## reaches the floor (height 0), wherever the throat's height puts that (this file's top), in the curved
## zone too. What a hand points at (hands.gd).
## It is geodesic's path, in its plane and with its b, but nothing is stepped: in a flat universe a
## straight line of R^4, given by its ends, on the cylinder a helix, and on a fillet the integrals of _leg
## taken from point to point along its u, below zero on the way in: where the path turns back it goes
## through zero. The points are so far apart that their chords stray about tol from the path.
func ray(l: float, n: Vector3, dir: Vector4, dist: float, to_floor := true, tol := RAY_TOL) -> Array:
	var pts := [embed(l, n)]
	var lens := [0.0]
	if to_floor and pts[0].z <= -lift:
		return [pts, lens]
	var plane := _plane(n, dir)
	var e: Vector3 = plane[0]
	var vl: float = plane[2]
	var b: float = r(l) * plane[1]
	var stop := RayFloor.new(self, n, e, b) if to_floor else null
	var X := Vector4(n.x, n.y, n.z, 0.0)
	var Y := Vector4(e.x, e.y, e.z, 0.0)
	var psi := 0.0
	var s := 0.0
	while s < dist:
		var al := absf(l)
		var sg := 1.0 if l > 0.0 or (l == 0.0 and vl >= 0.0) else -1.0
		var rd := sg * vl              # dr/ds in a flat universe, its sign on a fillet
		if al > L or (al == L and rd >= 0.0):
			var r0 := al - L + Rout
			var to := dist - s
			var inside := -r0 * rd - sqrt(Rout * Rout - b * b) if rd < 0.0 and b < Rout else INF
			var enters := inside < to
			if enters:
				to = maxf(inside, 0.0)
			psi += atan2(b / r0 * to, r0 + rd * to)
			s += to
			var r1 := Rout if enters else sqrt(pow(r0 + rd * to, 2.0) + pow(b / r0 * to, 2.0))
			l = sg * (r1 - Rout + L)
			vl = -sg * sqrt(1.0 - pow(b / Rout, 2.0)) if enters else vl
			var P: Vector4 = pts[-1]
			var Q := r1 * (cos(psi) * X + sin(psi) * Y)
			Q.w = sg * h
			if to_floor and Q.z < -lift:
				var f := (P.z + lift) / (P.z - Q.z)
				pts.append(P.lerp(Q, f))
				lens.append(s - to * (1.0 - f))
				break
			pts.append(Q)
			lens.append(s)
		elif Lc > 0.0 and (al < Lc or (al == Lc and rd <= 0.0)):
			var rate := b / (rho0 * rho0)
			var end := (signf(vl) * Lc - l) / vl if vl != 0.0 else INF
			var touch := stop.cylinder(psi, rate) if to_floor else INF
			var to := minf(minf(dist - s, end), touch)
			var parts := maxi(ceili(to * b / sqrt(8.0 * tol * rho0 * rho0 * rho0) - 1e-9), 1)
			for k in range(1, parts + 1):
				var ds := to * k / parts
				var Q := rho0 * (cos(psi + rate * ds) * X + sin(psi + rate * ds) * Y)
				Q.w = l + vl * ds
				pts.append(Q)
				lens.append(s + ds)
			l = signf(vl) * Lc if to == end else l + vl * to
			psi += rate * to
			s += to
			if to == touch:
				break
		else:
			var c := (b - rho0) / (2.0 * fillet)
			var m := sqrt(maxf(absf(c), 1e-18))
			var rr := r(l)
			# u where it is, and at the fillet's ends; one that turns back on it (r = b) has no inner end
			var u := asinh(rd * rr / (m * sqrt(2.0 * fillet * (rr + b)))) if c > 0.0 \
					else signf(rd) * asinh(sin(0.5 * _theta(al)) / m)
			var low := sin(0.5 * th0) / m
			var ends := acosh(sqrt(0.5) / m) if c > 0.0 else asinh(sqrt(0.5) / m)
			if u < 0.0 and (c <= 0.0 or low >= 1.0):
				ends = -acosh(low) if c > 0.0 else -asinh(low)
			var done := false
			while u < ends and not done:
				var du := minf(ends - u, minf(RAY_PART, sqrt(8.0 * tol * minf(fillet, rr) * (rr + b) / (2.0 * fillet)) / rr))
				var got := _part(b, c, m, u, du)
				done = s + got[1] >= dist
				if done:
					for _i in 6:       # the last part only up to dist
						du *= (dist - s) / got[1]
						got = _part(b, c, m, u, du)
				# |grad H| <= 1: a floor farther off than the part is long is out of its reach
				if to_floor and pts[-1].z + lift <= got[1]:
					var touch := stop.fillet(c, m, u, du, psi)
					if touch < INF:
						done = true
						du = touch
						got = _part(b, c, m, u, du)
				u = ends if du == ends - u else u + du
				psi += got[0]
				s = dist if done and s + got[1] > dist - 1e-6 else s + got[1]
				var q := m * (cosh(u) if c > 0.0 else sinh(absf(u)))
				rr = rho0 + 2.0 * fillet * q * q
				var Q := rr * (cos(psi) * X + sin(psi) * Y)
				Q.w = sg * (h - fillet + 2.0 * fillet * q * sqrt(1.0 - q * q))
				pts.append(Q)
				lens.append(s)
			if done:
				break
			l = sg * (L if ends > 0.0 else Lc)
			vl = (sg if ends > 0.0 else -sg) * sqrt(maxf(1.0 - pow(b / r(l), 2.0), 0.0))
	return [pts, lens]


const RAY_TOL := 0.01           # m: near enough for a ray to be drawn
const RAY_PART := 0.2           # in u: a ray's points are no farther apart on a fillet (_part)


## The turn and the length of a geodesic with impact b along a part du of a fillet, from u: _leg's
## integrals, c and m as there, by Gauss's points X with weights W, of the whole part: these three are good
## to 1e-8 of them for a part of RAY_PART.
func _part(b: float, c: float, m: float, u: float, du: float, X := PART_X, W := PART_W) -> PackedFloat64Array:
	var turn := 0.0
	var way := 0.0
	for j in X.size():
		var v := u + X[j] * du
		var q := m * (cosh(v) if c > 0.0 else sinh(v))
		var rr := rho0 + 2.0 * fillet * q * q
		var f := W[j] * sqrt(2.0 * fillet / ((1.0 - q * q) * (rr + b))) / rr
		turn += f
		way += f * rr * rr
	return PackedFloat64Array([turn * b * du, way * du])


const PART_X: Array[float] = [0.1127016653792583, 0.5, 0.8872983346207417]
const PART_W: Array[float] = [0.2777777777777778, 0.4444444444444444, 0.2777777777777778]


## The floor in a ray plane. Above it the unwrapped angle from the
## highest direction stays between -acos(d/r) and acos(d/r). See
## docs/geometry.md and geo.gdshaderinc for the two margins' extrema.
class RayFloor:
	# The axes of the ray plane are float32. At a stationary contact
	# one ulp in the input can change the number of roots by two.
	const EPS := 1.1920928955078125e-7
	var space: WormholeSpace
	var b: float
	var d: float
	var phi: float
	var extremum := INF

	func _init(sp: WormholeSpace, n: Vector3, e: Vector3, p_b: float) -> void:
		space = sp
		b = p_b
		# Normalise the vertical in the ray frame. In a vertical plane
		# A is exactly one, also when the float32 axes are a bit long.
		var a2 := n.z * n.z + e.z * e.z
		var m := n.x * e.y - n.y * e.x
		var A := sqrt(a2 / (a2 + m * m))
		phi = atan2(e.z, n.z)
		d = -sp.lift / A if A > 0.0 else -INF
		var r0 := maxf(b, sp.r(0.0))
		if absf(absf(d) - r0) <= EPS * r0:
			d = signf(d) * r0
		if b >= absf(d) or absf(d) >= sp.Rout:
			return
		# Equality of the rates of turn of the ray and of the boundary:
		# (Rout-r)² (1-b²/r²) = R² (1-b²/d²). The left side peaks at rc.
		var rc := pow(b * b * sp.Rout, 1.0 / 3.0)
		var k := sp.fillet * sp.fillet * (1.0 - b * b / (d * d))
		if (d < 0.0 and rc <= absf(d)) or pow(sp.Rout - rc, 3) <= k * sp.Rout:
			return
		var a := rc
		var z := absf(d) if d < 0.0 else sp.Rout
		for _i in 28:
			var r := 0.5 * (a + z)
			if (sp.Rout - r) * (sp.Rout - r) * (1.0 - b * b / (r * r)) > k:
				a = r
			else:
				z = r
		extremum = 0.5 * (a + z)

	func cylinder(psi: float, rate: float) -> float:
		if absf(d) > space.rho0 or rate == 0.0:
			return INF
		var delta := wrapf(psi - phi, -PI, PI)
		return maxf(acos(d / space.rho0) - delta, 0.0) / rate

	## How far along a part du of a fillet from u (_part's), where the path has turned by psi, it first
	## touches the floor; INF: nowhere. Divide the part at the radial turn, u = 0, at the first possible
	## contact radius |d| and at the one possible interior minimum.
	func fillet(c: float, m: float, u: float, du: float, psi: float) -> float:
		if absf(d) > space.Rout:
			return INF
		var cuts := [0.0, du]
		if c > 0.0 and -u > 0.0 and -u < du:
			cuts.append(-u)
		for radius: float in [absf(d), extremum]:
			var q := sqrt(maxf(radius - space.rho0, 0.0) / (2.0 * space.fillet)) / m
			if radius < space.rho0 or radius > space.Rout or (c > 0.0 and q < 1.0):
				continue
			var v := acosh(q) if c > 0.0 else asinh(q)
			for at: float in [-v - u, v - u]:
				if at > 0.0 and at < du:
					cuts.append(at)
		cuts.sort()
		for i in range(1, cuts.size()):
			var a: float = cuts[i - 1]
			var z: float = cuts[i]
			var from := psi
			psi += space._part(b, c, m, u + a, z - a)[0]
			if _radius(c, m, u + 0.5 * (a + z)) < absf(d):
				continue
			var phase: float = phi + TAU * roundf((from - phi) / TAU)
			var r := _radius(c, m, u + z)
			var margin := _margin(r, psi - phase)
			var q := sqrt(maxf((r - d) * (r + d), 0.0))
			var da := absf(margin)
			if da * (q + 0.5 * r * da) <= EPS * r:
				return z
			if margin > 0.0:
				continue
			var start := a
			for _i in 24:
				var mid := 0.5 * (a + z)
				if _margin(_radius(c, m, u + mid), from + space._part(b, c, m, u + start, mid - start)[0] - phase) > 0.0:
					a = mid
				else:
					z = mid
			return z
		return INF

	func _radius(c: float, m: float, u: float) -> float:
		var q := m * (cosh(u) if c > 0.0 else sinh(u))
		return space.rho0 + 2.0 * space.fillet * q * q

	func _margin(r: float, turn: float) -> float:
		return acos(clampf(d / r, -1.0, 1.0)) - absf(turn)


## A chart position on one side (+1: chart A, -1: chart B) to the point of the space there. A chart
## is R^4's xyz in that side's half of the space (l > 0 or l < 0) raised by lift (the floor at
## z = 0), chart B's mirrored in x (a frame right-handed in either chart has the same orientation in
## the space): the point at x is the one on that side whose sphere has the radius of x from the
## throat's centre (0, 0, lift), in x's direction from it: in the flat universe from Rout on, on the
## fillet below it. Nearer the centre than r_min no point is: there it gives the cylinder's end in
## that direction.
func point_from_chart(side: float, x: Vector3) -> Array:
	var c := Vector3(x.x, x.y, x.z - lift)
	var rr := c.length()
	var n := c / rr if rr > 1e-9 else Vector3(0.0, 0.0, -1.0)
	if side < 0.0:
		n.x = -n.x
	if rr >= Rout:
		return [side * (rr - Rout + L), n]
	return [side * l_of_r(rr), n]


## Chart direction d at the point (l, n) of that side as a tangent vector: the chart's radial
## direction is the space's l, away from the throat. In a flat universe that is the vector itself;
## on a fillet and the cylinder it is the one of the same length and angles to n's sphere and to l (not
## R^4's xyz of it, which is shorter along l there).
static func vector_from_chart(side: float, n: Vector3, d: Vector3) -> Vector4:
	var md := d
	if side < 0.0:
		md.x = -md.x
	var rad := md.dot(n)
	var u := md - rad * n
	return Vector4(side * rad, u.x, u.y, u.z)


## 4th coordinate of the embedding in R^4 (odd in l): the world is the hypersurface (r n, w(l)).
func w(l: float) -> float:
	var al := absf(l)
	if al >= L:
		return signf(l) * h
	if al <= Lc:
		return l
	return signf(l) * (h - fillet + fillet * sin(_theta(al)))


## dw/dl (even in l); together with dr/dl it is the unit tangent of the profile curve.
func dw(l: float) -> float:
	var al := absf(l)
	if al >= L:
		return 0.0
	if al <= Lc:
		return 1.0
	return cos(_theta(al))


## r, dr/dl, w and dw/dl at l, the fillet's angle worked out once: in the fields _r, _dr, _w, _dw.
func _profile(l: float) -> void:
	var al := absf(l)
	var sg := signf(l)
	if al >= L:
		_r = al - L + Rout
		_dr = sg
		_w = sg * h
		_dw = 0.0
		return
	var th := th0 + (maxf(al, Lc) - Lc) / fillet
	_r = rho0 + fillet * (1.0 - cos(th))
	_dr = sg * sin(th)
	_w = l if al <= Lc else sg * (h - fillet) + fillet * _dr
	_dw = 1.0 if al <= Lc else cos(th)


func embed(l: float, n: Vector3) -> Vector4:
	_profile(l)
	var p := _r * n
	return Vector4(p.x, p.y, p.z, _w)


## The closest point on the profile in the (radius, |w|) plane.
## Beyond both straight segments' ends, compare their distances.
func _profile_l(rho: float, a: float) -> float:
	var ka := h - fillet
	if rho >= Rout and (a >= ka or h - a <= rho - rho0):
		return L + rho - Rout
	if a <= ka:
		return a
	return Lc + fillet * (atan2(a - ka, Rout - rho) - th0)


## Inverse of embed for a point P on the hypersurface.
func point_of(P: Vector4) -> Array:
	var x := Vector3(P.x, P.y, P.z)
	var side := -1.0 if P.w < 0.0 else 1.0
	return [side * _profile_l(x.length(), absf(P.w)), x.normalized()]


## How far the point P of R^4 is from the space, along the space's normal there (normal4; 0 on it):
## in the plane of (distance from the w axis, |w|) the profile is the line w = h from Rout on, the
## line of radius rho0 up to the fillet's start, and the fillet's circle between them.
func off_surface(P: Vector4) -> float:
	var rho := sqrt(P.x * P.x + P.y * P.y + P.z * P.z)
	var a := absf(P.w)
	if rho >= Rout:
		return a - h
	if a <= ka:
		return rho0 - rho
	return sqrt((Rout - rho) * (Rout - rho) + (a - ka) * (a - ka)) - fillet


## Where the line P + t N meets the space, P near it and N near its normal there: t in the field reach, and the columns
## the normal M there, the unit tangent along the profile, (how fast the space bends toward M across the profile, how much
## faster along it, 0, 0), 1/m.
## Newton's steps on the distance (off_surface), its gradient the normal. Each squares the error, so a step
## from within 1 mm ends within a micrometre, and M turns by less than 1 / 1000 on it. A cube on a bent floor asks
## for this a dozen times in a step of the physics: hence no calls. t: where to look first.
func along(P: Vector4, N: Vector4, t := 0.0) -> Projection:
	# M is (-c x / rho, s): in a flat universe, on the fillet and on the cylinder
	var c: float
	var s: float
	var off: float
	for _it in 6:
		var X := P + t * N
		var rho := sqrt(X.x * X.x + X.y * X.y + X.z * X.z)
		var a := absf(X.w)
		if rho >= Rout:
			c = 0.0
			s = signf(X.w)
			off = a - h
		elif a > ka:
			off = sqrt((Rout - rho) * (Rout - rho) + (a - ka) * (a - ka))
			c = (Rout - rho) / off
			s = signf(X.w) * (a - ka) / off
			off -= fillet
		else:
			c = 1.0
			s = 0.0
			off = rho0 - rho
		var k := -c / rho
		var M := Vector4(k * X.x, k * X.y, k * X.z, s)
		t -= off / N.dot(M)
		if absf(off) < 1e-3:
			k = s / rho
			reach = t
			var across := c / rho
			return Projection(M, Vector4(k * X.x, k * X.y, k * X.z, c),
					Vector4(across, (-1.0 / fillet if rho < Rout and a > ka else 0.0) - across, 0.0, 0.0), Vector4.ZERO)
	reach = t
	return Projection(N, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO)


## A vector of R^4 projected onto the tangent space at (l, n), in the (U_l, u) representation.
func project(l: float, n: Vector3, D: Vector4) -> Vector4:
	_profile(l)
	return _project(n, D)


## The same where _profile was last asked.
func _project(n: Vector3, D: Vector4) -> Vector4:
	var dx := Vector3(D.x, D.y, D.z)
	var rad := dx.dot(n)
	var u := dx - rad * n
	return Vector4(_dr * rad + _dw * D.w, u.x, u.y, u.z)


## A tangent vector (U_l, u) at (l, n) as a vector of R^4 (the inverse of project).
func embed_vector(l: float, n: Vector3, U: Vector4) -> Vector4:
	_profile(l)
	var p := _dr * U.x * n + Vector3(U.y, U.z, U.w)
	return Vector4(p.x, p.y, p.z, _dw * U.x)


## Unit normal of the hypersurface in R^4 at (l, n): orthogonal to every embedded tangent vector.
func normal4(l: float, n: Vector3) -> Vector4:
	_profile(l)
	var p := -_dw * n
	return Vector4(p.x, p.y, p.z, _dr)


## All of these at one point: [embed, embed_vector of each of three vectors, normal4].
func embed_frame(l: float, n: Vector3, frame: Array) -> Array[Vector4]:
	_profile(l)
	var p := _r * n
	var N := -_dw * n
	var A: Vector4 = frame[0]
	var B: Vector4 = frame[1]
	var C: Vector4 = frame[2]
	var a := _dr * A.x * n + Vector3(A.y, A.z, A.w)
	var b := _dr * B.x * n + Vector3(B.y, B.z, B.w)
	var c := _dr * C.x * n + Vector3(C.y, C.z, C.w)
	return [Vector4(p.x, p.y, p.z, _w), Vector4(a.x, a.y, a.z, _dw * A.x), Vector4(b.x, b.y, b.z, _dw * B.x),
			Vector4(c.x, c.y, c.z, _dw * C.x), Vector4(N.x, N.y, N.z, _dr)]


## Height above the floor, H = r(l) n_z + lift: R^4's z from the floor's hyperplane, the chart
## height z in either chart. Its gradient (r' n_z, e_z - n_z n) is no longer than 1 (the floor is no
## nearer than H), 1 in the flat universes and shorter in the curved zone; it is zero on the
## cylinder's top and bottom lines (n = +-z).
func height(l: float, n: Vector3) -> float:
	return r(l) * n.z + lift


func height_grad(l: float, n: Vector3) -> Vector4:
	var u := Vector3(0.0, 0.0, 1.0) - n.z * n
	return Vector4(dr(l) * n.z, u.x, u.y, u.z)


## The height's second derivative (its Hessian) at (l, n) applied to the tangent vector X: the
## gradient changes by this along X, per metre. Hess(X, Y) = n_z (r'' X_l Y_l - (1 - r'^2) / r x . y):
## zero in the flat universes.
func height_hess(l: float, n: Vector3, X: Vector4) -> Vector4:
	if absf(l) >= L:
		return Vector4.ZERO
	var rp := dr(l)
	var k := -n.z * (1.0 - rp * rp) / r(l)
	return Vector4(n.z * ddr(l) * X.x, k * X.y, k * X.z, k * X.w)


# ---------------------------------------------------------------- the floor

## The floor runs through the curved zone (bent there); else it is the charts' planes alone.
func floor_in_zone() -> bool:
	return absf(lift) < Rout


## The floor runs through the throat: one surface from universe A to B.
func floor_through() -> bool:
	return absf(lift) < r(0.0)


## The chart radius (from the point under or over the throat's centre) from which the floor is the
## chart's flat plane: inside it the floor is in the curved zone. 0: flat everywhere.
func floor_edge() -> float:
	return sqrt(maxf(Rout * Rout - lift * lift, 0.0))


## The chart radius of the floor's hole, the circle where it meets the throat's cylinder
## (floor_through); 0: no hole.
func floor_hole() -> float:
	var rm := r(0.0)
	return sqrt(maxf(rm * rm - lift * lift, 0.0))


## The floor's point at chart (x, y) of universe side: [l, n]. In the charts the floor is the plane
## z = 0 down to its hole (point_from_chart); a place inside the hole, where no floor is, gives the
## hole's rim in the same direction from the axis (toward +x from the axis itself): the floor's
## circle on the cylinder's end of that side.
func floor_point(side: float, xy: Vector2) -> Array:
	var rho := xy.length()
	if rho >= floor_hole():
		return point_from_chart(side, Vector3(xy.x, xy.y, 0.0))
	var nz := clampf(-lift / r(0.0), -1.0, 1.0)
	var d := xy / rho if rho > 1e-9 else Vector2(1.0, 0.0)
	var s := sqrt(1.0 - nz * nz)
	return [side * Lc, Vector3(side * s * d.x, s * d.y, nz)]


## Up on the floor at (l, n): the height's unit gradient (a tangent vector); zero where the height
## has none (height's comment), which the floor reaches only at lift = +-r_min.
func floor_normal(l: float, n: Vector3) -> Vector4:
	var g := height_grad(l, n)
	var gl := g.length()
	return g / gl if gl > 1e-6 else Vector4.ZERO


## An orthonormal frame on the cut, in the order chart x, chart y, up.
## The azimuth is unchanged. Rotate the meridian and its normal together:
## projecting chart axes individually would lose one axis at a vertical rim.
func floor_frame(side: float, l: float, n: Vector3) -> Array:
	var xy := Vector2(side * n.x, n.y)
	var p := xy.length()
	var d := xy / p if p > 0.0 else Vector2.RIGHT
	var g := Vector2(dr(l) * n.z, p)
	if g == Vector2.ZERO:
		# At a tangency only one principal direction has increasing
		# height: round the bottom of the tube or out over its top.
		g = Vector2(side * maxf(n.z, 0.0), maxf(-n.z, 0.0))
	g = g.normalized()
	var along := Vector4(1, 0, 0, 0)
	var mer := Vector4(0.0, -side * n.z * d.x, -n.z * d.y, p)
	var az := Vector4(0.0, -side * d.y, d.x, 0.0)
	var radial := side * (g.y * along - g.x * mer)
	return [d.x * radial - d.y * az, d.y * radial + d.x * az, g.x * along + g.y * mer]


## Which way the cut comes nearer at that angle of the arc: _cut_l's g, times q and y (it stays finite at the axis
## and at the cylinder), and the derivative of that by the angle.
func _foot_slope(angle: float, p: float, U: float, z2: float) -> PackedFloat64Array:
	var y := fillet * sin(angle)
	var x := fillet * cos(angle)
	var rr := Rout - x
	var q := sqrt(maxf(rr * rr - z2, 1e-18))
	var e := Rout * q - p * rr
	var dq := rr * y / q
	return PackedFloat64Array([e * y - U * x * q, (Rout * dq - p * y) * y + e * x + U * (y * q - x * dq)])


## Nearest point of the cut z = constant, in a meridian. p and u are the
## point's horizontal radius and |w|. The opposite meridian and the opposite
## sheet cannot be closer. On the sheet and the cylinder just project onto
## their straight parts. On the arc minimise (q-p)² + (y-U)² over r, where
## q² = r²-z², y² = R²-(Rout-r)² and U is u from the arc's centre.
## near: an angle on the arc that may be near its own, NAN: not known.
func _cut_l(p: float, u: float, z: float, near := NAN) -> float:
	var z2 := z * z
	var edge := sqrt(maxf(Rout * Rout - z2, 0.0))
	var U := u - (h - fillet)
	var outer := maxf(edge, p)
	var best := L + sqrt(outer * outer + z2) - Rout
	if absf(z) >= Rout or (U >= 0.0 and p >= edge):
		return best
	var d2 := (outer - p) * (outer - p) + (h - u) * (h - u)
	var least := rho0 + fillet * (1.0 - cos(th0))
	var low := maxf(absf(z), least)
	var inner := minf(u, Lc) if absf(z) <= least else l_of_r(low)
	var q0 := sqrt(maxf(low * low - z2, 0.0))
	var dw0 := w(inner) - u
	var d0 := (q0 - p) * (q0 - p) + dw0 * dw0
	if d0 < d2:
		d2 = d0
		best = inner
	# The arc has one minimum at most (_foot_between). So where Newton's steps from near come to one, that is it. Two or three do as a
	# rule, and looking for it between the arc's ends takes six.
	var angle := NAN
	if not is_nan(near):
		var at := clampf(near, acos(clampf((Rout - low) / fillet, 0.0, 1.0)) + 1e-3, 0.5 * PI - 1e-3)
		for _it in 5:
			var g := _foot_slope(at, p, U, z2)
			var step := g[0] / g[1]
			at -= step
			if g[1] <= 0.0 or at >= 0.5 * PI or at <= 0.0 or Rout - fillet * cos(at) <= low * (1.0 + 1e-6):
				break
			if absf(step) < 1e-5:        # the next step would be its square
				angle = at
				break
	if is_nan(angle):
		angle = _foot_between(p, U, z2, low, q0)
		if is_nan(angle):
			return best
	var rr := Rout - fillet * cos(angle)
	var dq := sqrt(maxf(rr * rr - z2, 0.0)) - p
	var dy := fillet * sin(angle) - U
	return Lc + fillet * (angle - th0) if dq * dq + dy * dy < d2 else best


## The angle of _cut_l's minimum on the arc from r = low on, where q is q0, to its end, NAN if none is nearer than the arc's ends.
func _foot_between(p: float, U: float, z2: float, low: float, q0: float) -> float:
	var high := Rout
	# Half the derivative is g = Rout - p*r/q - U*(Rout-r)/y.
	# A minimum can only lie where g increases. For U >= 0 this is
	# the entire arc. Otherwise g' >= 0 iff y² >= k*q², a single interval.
	if U < 0.0:
		if p * z2 == 0.0 or p * low <= Rout * q0:
			return NAN
		var k := pow(-U * fillet * fillet / (p * z2), 2.0 / 3.0)
		var a := fillet - k * rho0
		var disc := a * a - (1.0 + k) * k * (rho0 * rho0 - z2)
		if disc <= 0.0:
			return NAN
		low = maxf(low, rho0 + (a - sqrt(disc)) / (1.0 + k))
		high = minf(high, rho0 + (a + sqrt(disc)) / (1.0 + k))
		if high <= low:
			return NAN
	# Newton's steps in angle, which resolves both ends, including the cylinder's tangent. One that
	# leaves the bracket halves it instead.
	var lo := acos(clampf((Rout - low) / fillet, 0.0, 1.0))
	var hi := acos(clampf((Rout - high) / fillet, 0.0, 1.0))
	if U < 0.0 and _foot_slope(hi, p, U, z2)[0] <= 0.0:
		return NAN                       # the arc only comes nearer up to its outer end
	var angle := 0.5 * (lo + hi)
	# Where the cut touches the arc's start instead of crossing it, q = 0 there and its sign is the rounding's.
	if low * low - z2 > 1e-6 * z2:
		var end := _foot_slope(lo, p, U, z2)
		# (level right at the end, where the arc starts along the cylinder: a minimum or a maximum there)
		if end[0] > 0.0 or end[0] == 0.0 and end[1] >= 0.0:
			return NAN                   # or only goes away from the inner one
		angle = lo                       # a body by the cylinder's end has its foot by it too
	for _it in 40:
		var g := _foot_slope(angle, p, U, z2)
		if g[0] > 0.0:
			hi = angle
		else:
			lo = angle
		var was := angle
		angle -= g[0] / g[1] if g[1] > 0.0 else INF
		if angle <= lo or angle >= hi:
			angle = 0.5 * (lo + hi)
		if absf(angle - was) < 1e-5:
			break
	return angle


## Project onto a height level, preserving the azimuth.
func to_floor(l: float, n: Vector3, vecs: Array = [], level := 0.0) -> Array:
	_profile(l)
	return _on_cut(l, n, vecs, _r * Vector2(n.x, n.y).length(), level - lift)


## In fixed world coordinates a change of lift translates the hypersurface
## vertically. Keep the old point as close as possible: with the floor, on the cut at its old height over it (a foot's 0,
## a toy's, which so lies on as it lay), or on the whole hypersurface (who flies). On the cylinder w,
## not the (many-to-one) chart, says how far through the throat we are.
func with_floor(l: float, n: Vector3, vecs: Array, old_lift: float, over: float) -> Array:
	_profile(l)
	var z := over - old_lift
	return _on_cut(l, n, vecs, sqrt(maxf((_r - z) * (_r + z), 0.0)), over - lift)


func shifted(l: float, n: Vector3, vecs: Array, old_lift: float) -> Array:
	var rr := r(l)
	var dz := old_lift - lift
	var rho := sqrt(maxf(rr * rr + dz * (2.0 * rr * n.z + dz), 0.0))
	var nz := (rr * n.z + dz) / rho if rho > 0.0 else n.z
	return _meridian(l, n, vecs, _profile_l(rho, absf(w(l))), nz)


## The nearest place on the level z in the meridian of (l, n), where _profile was last asked, p from the vertical axis.
func _on_cut(l: float, n: Vector3, vecs: Array, p: float, z: float) -> Array:
	var al := _cut_near(l, n, p, z)
	return _meridian(l, n, vecs, al, z / r(al))


## _cut_l for the point at (l, n), where _profile was last asked.
func _cut_near(l: float, n: Vector3, p: float, z: float) -> float:
	var al := absf(l)
	if al >= L or al <= Lc:
		# (where the cylinder has no such level any more, the nearest is by its end)
		return _cut_l(p, absf(_w), z, 0.0 if al <= Lc and absf(z) > _r else NAN)
	# down or up the height's slope to that level, as if it went on so
	var slope := absf(_dr) * n.z
	return _cut_l(p, absf(_w), z, _theta(al) - (_r * n.z - z) * slope / (slope * slope + 1.0 - n.z * n.z) / fillet)


## Along a meridian the frame rotates by -integral r'(l) d(latitude).
## The trapezoidal rule is exact on a sheet and on the cylinder.
func _meridian(l: float, n: Vector3, vecs: Array, al: float, z: float) -> Array:
	var p := sqrt(n.x * n.x + n.y * n.y)
	var foot := -al if l < 0.0 else al
	var nz := clampf(z, -1.0, 1.0)
	var radial := sqrt(maxf((1.0 - nz) * (1.0 + nz), 0.0))
	var d := Vector2(n.x / p, n.y / p) if p > 0.0 else Vector2.RIGHT
	var xy := radial * d
	var nn := Vector3(xy.x, xy.y, nz)
	var out := []
	if not vecs.is_empty():
		var a := 0.5 * (dr(l) + dr(foot)) * (atan2(nz, radial) - atan2(n.z, p))
		var mer := Vector3(-n.z * d.x, -n.z * d.y, p)
		var end := Vector3(-nz * d.x, -nz * d.y, radial)
		var az := Vector3(-d.y, d.x, 0.0)
		for v: Vector4 in vecs:
			var u := Vector3(v.y, v.z, v.w)
			var m := u.dot(mer)
			var t := az * u.dot(az) + end * (m * cos(a) - v.x * sin(a))
			out.append(Vector4(v.x * cos(a) + m * sin(a), t.x, t.y, t.z))
	return [foot, nn, out]


## Signed chord distance from a point to the floor.
func floor_distance(l: float, n: Vector3) -> float:
	return floor_contact(l, n)[0]


## Centre of a round body, e.g. the head. H is only a lower bound when
## positive. Every chord is at most as long as a path on the hypersurface,
## so a clear chord ball contains a clear geodesic ball of the same radius.
func sphere_depth(l: float, n: Vector3, radius: float) -> float:
	return 0.0 if height(l, n) >= radius else maxf(radius - floor_distance(l, n), 0.0)


## Signed chord and its gradient. The closest point's motion is
## perpendicular to the chord. At the surface take the limit from above.
func floor_contact(l: float, n: Vector3) -> Array:
	_profile(l)
	var a := _dr
	var c := _dw
	var P := _r * n
	var p := sqrt(P.x * P.x + P.y * P.y)
	var up := P.z + lift
	var from := absf(_w)
	# its foot, on the same side and in the same meridian (to_floor, in R^4)
	_profile(_cut_near(l, n, p, -lift))
	var x := p - sqrt(maxf(_r * _r - lift * lift, 0.0))
	var out := Vector2(P.x, P.y) / p if p > 0.0 else Vector2.RIGHT
	var d := Vector3(x * out.x, x * out.y, up)
	var dw_ := (from - _w) * (-1.0 if l < 0.0 else 1.0)
	var gap := signf(up) * sqrt(x * x + up * up + dw_ * dw_)
	if absf(gap) <= 1e-5:
		return [gap, floor_normal(l, n)]
	d /= gap
	var along_n := d.dot(n)
	d -= along_n * n
	return [gap, Vector4(a * along_n + c * dw_ / gap, d.x, d.y, d.z)]


## Project a whole body onto the accessible region: raise it, the same transported pose at each level of its centre, until
## its lowest place is no deeper in the floor than leave, and no higher than that by more than tol. gap: how far over the
## floor that is at a pose, negative in it, INF or -INF: not near it. bound: a level clear of the floor for certain, the body's
## bounding radius, even when a closing cap swallows the centre and the height gradient vanishes. chord: the gap is a
## distance, not a height.
## The levels come by regula falsi, the Illinois way (the end kept twice counts for half): few, for a cube's gap searches
## its whole box.
func above_floor(l: float, n: Vector3, vecs: Array, bound: float, gap: Callable, tol := 1e-7, leave := 0.0, chord := false) -> Array:
	var at := [l, n, vecs]
	var level := height(l, n)
	if level >= bound:
		return at
	var off: float = gap.call(at) + leave
	if off >= 0.0:
		return at
	var aim := 0.5 * tol
	off -= aim
	# The way to a level goes as x, the root of how far it is from the top of the cylinder, on either side of that: up the
	# tube's wall to its top, or out along the fillet. So does the gap, and its chords are taken over x.
	var top := rho0 + lift
	var x := _root(level - top)
	var lo := x
	var hi := _root(bound - top)
	var under := off
	var over := NAN                 # as under, how far off the aim: at hi, once looked at
	var side := 0
	# over a flat floor the gap grows as the level; a chord, as the way there
	x = _root(level - off * (height_grad(l, n).length() if chord else 1.0) - top)
	if absf(l) < Lc and x > 0.0 and lo < 0.0:
		x = 0.0                     # nowhere in the cylinder is higher
	while hi - lo > 0.1 * tol:
		x = clampf(x, lo, hi)
		at = to_floor(l, n, vecs, top + x * absf(x))
		off = gap.call(at) + leave - aim
		if absf(off) <= aim:
			return at
		if off < 0.0:
			if is_nan(over):
				# till one is over the floor, on along the chord of the last two, if it gets nearer
				var next := x - off * (x - lo) / (off - under) if off > under else _root(x * absf(x) - off)
				if x == 0.0:
					next = bound / sqrt(2.0 * fillet)      # no room at the top either: to the mouth, as far out as it is big
				lo = x
				under = off
				x = next
				continue
			lo = x
			under = off
			over *= 0.5 if side < 0 else 1.0
			side = -1
		else:
			hi = x
			over = off
			under *= 0.5 if side > 0 else 1.0
			side = 1
		# (nothing of it near the floor there: no chord to go by)
		x = 0.5 * (lo + hi) if is_inf(over) or is_inf(under) else (lo * over - hi * under) / (over - under)
	return to_floor(l, n, vecs, top + hi * absf(hi))


static func _root(y: float) -> float:
	return signf(y) * sqrt(absf(y))


func above_floor_sphere(l: float, n: Vector3, vecs: Array, radius: float, tol := 1e-7) -> Array:
	return above_floor(l, n, vecs, radius, func(at: Array) -> float: return floor_distance(at[0], at[1]) - radius, tol, 0.0, true)



# ---------------------------------------------------------------- gravity
# Gravity through the wormhole: docs/gravity.md.

## Solve the ODE for the current profile: closed form on the cylinder, RK4 over the fillet into
## a table, then scale so that f = r + beta / r^2 outside. The ODE is linear: over the fillet its
## solutions from (f, p) = (1, 0) and (0, 1) at its start (p = r^2 f' the flux, continuous even across
## the crease of h < fillet), kept (_grav_one), are summed with the cylinder's f and p there (_grav_sum, _pull).
func _build_gravity() -> void:
	grav_k = sqrt(2.0) / rho0
	var d := (L - Lc) / GRAV_NODES
	var hs := d / GRAV_SUB
	_grav_one = []
	for k in 2:
		var f := 1.0 if k == 0 else 0.0
		var p := 1.0 - f
		var raw := PackedFloat64Array()
		for i in GRAV_NODES + 1:
			var x := i * d                  # from the fillet's start: its shape there is the same at any Lc
			var ri := r(Lc + x)
			raw.append(f)
			raw.append(p / (ri * ri))
			if i == GRAV_NODES:
				break
			for _s in GRAV_SUB:               # RK4 for f' = p / r^2, p' = 2 f
				var r0 := r(Lc + x)
				var rm := r(Lc + x + 0.5 * hs)
				var r1 := r(Lc + x + hs)
				var f1 := p / (r0 * r0)
				var p1 := 2.0 * f
				var f2 := (p + 0.5 * hs * p1) / (rm * rm)
				var p2 := 2.0 * (f + 0.5 * hs * f1)
				var f3 := (p + 0.5 * hs * p2) / (rm * rm)
				var p3 := 2.0 * (f + 0.5 * hs * f2)
				var f4 := (p + hs * p3) / (r1 * r1)
				var p4 := 2.0 * (f + hs * f3)
				f += hs / 6.0 * (f1 + 2.0 * f2 + 2.0 * f3 + f4)
				p += hs / 6.0 * (p1 + 2.0 * p2 + 2.0 * p3 + p4)
				x += hs
		_grav_one.append(raw)
	_grav_sum()


# the fillet's two solutions (_build_gravity): f, f' at |l| = Lc + i (L - Lc) / GRAV_NODES, interleaved
var _grav_one: Array[PackedFloat64Array] = []


## The shares of the fillet's two solutions for the cylinder's f and p at its end (cosh and its flux: 1, 0
## without one), and the numbers outside.
func _grav_sum() -> void:
	_spans = {}
	# (over the cosh: that itself has no number in a long and narrow throat)
	var p := rho0 * rho0 * grav_k * tanh(grav_k * Lc)
	var out := _grav_out(1.0, p)
	var f := 1.0 / out[0]
	grav_end = f / (1.0 + exp(-2.0 * grav_k * Lc))
	grav_beta = out[1]
	grav_two = PackedFloat64Array([f, p * f])


## What the solution with f and p at the fillet's start is outside: a (r + beta / r^2), [a, beta].
func _grav_out(f: float, p: float) -> PackedFloat64Array:
	var s0 := _grav_one[0]
	var s1 := _grav_one[1]
	var fe := f * s0[2 * GRAV_NODES] + p * s1[2 * GRAV_NODES]           # at l = L, where r = Rout
	var fpe := f * s0[2 * GRAV_NODES + 1] + p * s1[2 * GRAV_NODES + 1]
	var a := (2.0 * fe + Rout * fpe) / (3.0 * Rout)
	return PackedFloat64Array([a, Rout * Rout * (fe - Rout * fpe) / (3.0 * a)])


## grav_beta of an endless cylinder, that of any long one to the last digits: there f goes as e^(grav_k l), p = rho0^2 f'.
func _beta_endless() -> float:
	return _grav_out(1.0, rho0 * rho0 * grav_k)[1]


## The fillet's table as the shaders take it (look.gdshaderinc, look_grav_floor), at its GRAV_NODES + 1 nodes from its start to its end, single
## precision, the same at any length. On the fillet too f is A + grav_beta B, where A goes on outside as r and B as 1 / r^2. By the zone's end what
## A differs from r by goes as y^3, y = 1 - (r - rho0) / fillet, and has to keep its digits: the line of 1 g is there when grav_beta is little. By the
## fillet's start of a narrow throat B is large and so steep that the mix of two nodes is off by more than f itself, and only f less the endless cylinder's
## is a small share of it. So w = 1 - (1 - y^3)^4 goes over from the one to the other (docs/gravity.md, «Линии уровня»): the first two
## are (A' - 1) / w + e B' and (A / r - 1) / w + e B / r, e = _beta_endless, the others B' and B / r.
func gravity_table() -> Image:
	var s0 := _grav_one[0]
	var s1 := _grav_one[1]
	var end := 2 * GRAV_NODES
	var det := s0[end] * s1[end + 1] - s0[end + 1] * s1[end]
	var shares := PackedFloat64Array()      # of _grav_one's two in A and in B, by what each is at the end
	for at: Array in [[Rout, 1.0], [1.0 / (Rout * Rout), -2.0 / (Rout * Rout * Rout)]]:
		shares.append_array([(at[0] * s1[end + 1] - at[1] * s1[end]) / det, (at[1] * s0[end] - at[0] * s0[end + 1]) / det])
	var e := _beta_endless()
	var out := PackedFloat32Array()
	for i in GRAV_NODES + 1:
		var th := _theta(Lc + i * (L - Lc) / GRAV_NODES)
		var rr := rho0 + fillet * (1.0 - cos(th))
		var w := 1.0 - pow(1.0 - pow(cos(th), 3.0), 4.0)
		# at the end itself, what they go to
		var a1 := -fillet / (12.0 * Rout)
		var a0 := -fillet / (24.0 * Rout)
		if i < GRAV_NODES:
			a1 = (shares[0] * s0[2 * i + 1] + shares[1] * s1[2 * i + 1] - 1.0) / w
			a0 = ((shares[0] * s0[2 * i] + shares[1] * s1[2 * i]) / rr - 1.0) / w
		var b1 := shares[2] * s0[2 * i + 1] + shares[3] * s1[2 * i + 1]
		var b0 := (shares[2] * s0[2 * i] + shares[3] * s1[2 * i]) / rr
		out.append_array([a1 + e * b1, a0 + e * b0, b1, b0])
	return Image.create_from_data(GRAV_NODES + 1, 1, false, Image.FORMAT_RGBAF, out.to_byte_array())


## All the shaders know of the throat but its tables (sweep_table, gravity_table), which stay the same at any length
## and height: the materials' g_space (geo_uniforms.gdshaderinc) and the first rows of our passes' parameters.
func numbers() -> PackedVector4Array:
	var u0 := sin(0.5 * th0) * sin(0.5 * th0)
	return PackedVector4Array([Vector4(rho0, fillet, Lc, L), Vector4(Rout, u0, rho0 + 2.0 * fillet * u0, th0),
			Vector4(lift, grav_beta, 0.0, 0.0), Vector4(grav_end, grav_k, grav_beta - _beta_endless(), 0.0)])


## [f, df/dl] at l (docs/gravity.md's f). f is even, f' odd. On the fillet a cubic Hermite
## interpolant of the table, and f' is its derivative, so the force is exactly minus the
## gradient of the potential (energy is conserved). Plain floats, not a Vector2.
func gravity_f(l: float) -> PackedFloat64Array:
	_pull(l)
	return PackedFloat64Array([_f, _df])


## f, df/dl, r and dr/dl at l, all that moves a body there depends on: in the fields _f, _df, _r, _dr (dynamics_step
## asks for it four times a step).
func _pull(l: float) -> void:
	var al := absf(l)
	var sg := -1.0 if l < 0.0 else 1.0
	if al >= L:
		var out := al - L + Rout
		_f = out + grav_beta / (out * out)
		_df = sg * (1.0 - 2.0 * grav_beta / (out * out * out))
		_r = out
		_dr = sg
		return
	var th := th0 + (maxf(al, Lc) - Lc) / fillet
	_r = rho0 + fillet * (1.0 - cos(th))
	_dr = signf(l) * sin(th)
	if al <= Lc:
		var near := grav_end * exp(grav_k * (al - Lc))
		var back := exp(-2.0 * grav_k * al)
		_f = near * (1.0 + back)
		_df = sg * near * grav_k * (1.0 - back)
		return
	var x := (al - Lc) * GRAV_NODES / (L - Lc)
	var i := mini(int(x), GRAV_NODES - 1)
	var c: PackedFloat64Array = _spans.get(i, NONE)
	if c.is_empty():
		c = _find_span(i)
	var t := x - i
	_f = c[0] + t * (c[1] + t * (0.5 * c[2] + t * c[3]))
	_df = sg * (c[1] + t * (c[2] + 3.0 * t * c[3])) * GRAV_NODES / (L - Lc)


# The table's spans that _pull has been in since the length changed, by number (_find_span): the toys stay in a few.
var _spans := {}
const NONE: PackedFloat64Array = []


## [f0, m0, a, b]: there f = f0 + t (m0 + t (a / 2 + t b)), from f and its slope per span at both ends.
func _find_span(i: int) -> PackedFloat64Array:
	var d := (L - Lc) / GRAV_NODES
	var s0 := _grav_one[0]
	var s1 := _grav_one[1]
	var u := grav_two[0]
	var v := grav_two[1]
	var j := 2 * i
	var f0 := u * s0[j] + v * s1[j]
	var m0 := (u * s0[j + 1] + v * s1[j + 1]) * d
	var m1 := (u * s0[j + 3] + v * s1[j + 3]) * d
	var b := 2.0 * (f0 - u * s0[j + 2] - v * s1[j + 2]) + m0 + m1
	_spans[i] = PackedFloat64Array([f0, m0, m1 - m0 - 3.0 * b, b])
	return _spans[i]


## The potential divided by g, in metres: the chart height z far from the wormhole (lift added:
## the harmonic f n_z is measured from the throat's centre).
func potential(l: float, n: Vector3) -> float:
	_pull(l)
	return _f * n.z + lift


## Its gradient; gravity is -g times this.
func potential_grad(l: float, n: Vector3) -> Vector4:
	_pull(l)
	return _grad(n)


## The same where _pull was last asked.
func _grad(n: Vector3) -> Vector4:
	var u := (Vector3(0.0, 0.0, 1.0) - n.z * n) * (_f / _r)
	return Vector4(_df * n.z, u.x, u.y, u.z)


## Field strength in units of g at chart radius rho (metres, docs/gravity.md, «Уравнение»).
## On the flat floor keep it in sync with look_grav_floor. In the curved zone take the
## field at the floor's point there. Inside the floor's hole use its rim.
func floor_gravity(rho: float) -> float:
	var r2 := rho * rho + lift * lift
	if r2 < Rout * Rout:
		var p := floor_point(1.0, Vector2(rho, 0.0))
		return potential_grad(p[0], p[1]).length()
	var r1 := sqrt(r2)
	var r5 := r2 * r2 * r1
	var along := 3.0 * grav_beta * lift * rho / r5
	var up := 1.0 + grav_beta / (r2 * r1) - 3.0 * grav_beta * lift * lift / r5
	return sqrt(along * along + up * up)


## One RK4 step of free motion under gravity, -grav * potential_grad (geodesic + force).
## The vectors in frame (a body's axes) are parallel-transported along the step.
## Returns [l, n, U, frame]. The stages written out (no lambdas or calls: GDScript is slow at them).
func dynamics_step(l: float, n: Vector3, U: Vector4, dt: float, grav: float, frame: Array = []) -> Array:
	var h2 := 0.5 * dt
	_pull(l)
	var r1 := _r
	var k1 := _dr / r1
	var v1 := Vector3(U.y, U.z, U.w)
	var a1 := _accel(n, U.x, v1, grav)
	var m1 := v1 / r1
	var n2 := n + h2 * m1
	var U2 := U + h2 * a1
	_pull(l + h2 * U.x)
	var r2 := _r
	var k2 := _dr / r2
	var v2 := Vector3(U2.y, U2.z, U2.w)
	var a2 := _accel(n2, U2.x, v2, grav)
	var m2 := v2 / r2
	var n3 := n + h2 * m2
	var U3 := U + h2 * a2
	_pull(l + h2 * U2.x)
	var r3 := _r
	var k3 := _dr / r3
	var v3 := Vector3(U3.y, U3.z, U3.w)
	var a3 := _accel(n3, U3.x, v3, grav)
	var m3 := v3 / r3
	var n4 := n + dt * m3
	var U4 := U + dt * a3
	_pull(l + dt * U3.x)
	var r4 := _r
	var k4 := _dr / r4
	var v4 := Vector3(U4.y, U4.z, U4.w)
	var a4 := _accel(n4, U4.x, v4, grav)
	var m4 := v4 / r4
	var nl := l + dt / 6.0 * (U.x + 2.0 * U2.x + 2.0 * U3.x + U4.x)
	var nn := (n + dt / 6.0 * (m1 + 2.0 * m2 + 2.0 * m3 + m4)).normalized()
	var nU := U + dt / 6.0 * (a1 + 2.0 * a2 + 2.0 * a3 + a4)
	var nF := []
	for A: Vector4 in frame:
		# at a stage a vector B changes by (k v.u, -k B_l v - (v.u / r) n), u its part along the sphere
		var turn := v1.dot(Vector3(A.y, A.z, A.w))
		var d := -k1 * A.x * v1 - (turn / r1) * n
		var b1 := Vector4(k1 * turn, d.x, d.y, d.z)
		var B := A + h2 * b1
		turn = v2.dot(Vector3(B.y, B.z, B.w))
		d = -k2 * B.x * v2 - (turn / r2) * n2
		var b2 := Vector4(k2 * turn, d.x, d.y, d.z)
		B = A + h2 * b2
		turn = v3.dot(Vector3(B.y, B.z, B.w))
		d = -k3 * B.x * v3 - (turn / r3) * n3
		var b3 := Vector4(k3 * turn, d.x, d.y, d.z)
		B = A + dt * b3
		turn = v4.dot(Vector3(B.y, B.z, B.w))
		d = -k4 * B.x * v4 - (turn / r4) * n4
		var b4 := Vector4(k4 * turn, d.x, d.y, d.z)
		nF.append(tangent(nn, A + dt / 6.0 * (b1 + 2.0 * b2 + 2.0 * b3 + b4)))
	return [nl, nn, tangent(nn, nU), nF]


## dynamics_step's U' at a stage at n, of velocity (Ul, v), where _pull was last asked: the geodesic's terms
## and gravity (_grad, without the call).
func _accel(n: Vector3, Ul: float, v: Vector3, grav: float) -> Vector4:
	var k := _dr / _r
	var vv := v.dot(v)
	var du := -k * Ul * v - (vv / _r) * n
	var up := (Vector3(0.0, 0.0, 1.0) - n.z * n) * (_f / _r)
	return Vector4(k * vv, du.x, du.y, du.z) - grav * Vector4(_df * n.z, up.x, up.y, up.z)


## Chart direction of a tangent vector at (l, n) of that side (the inverse of vector_from_chart).
static func vector_to_chart(side: float, n: Vector3, U: Vector4) -> Vector3:
	# Accumulate the radial and tangential parts before rounding to Vector3.
	var rad := side * U.x
	return Vector3(side * (rad * n.x + U.y), rad * n.y + U.z, rad * n.z + U.w)


## The chart position of a point (its side: the sign of l; point_from_chart's inverse off the
## cylinder, whose every point is r = rho0 from the centre in both charts).
func chart_position(l: float, n: Vector3) -> Vector3:
	var x := r(l) * n
	if l < 0.0:
		x.x = -x.x
	return Vector3(x.x, x.y, x.z + lift)


## Displacement from the segment joining the floor's centre to the throat's.
## A wall at a fixed distance from this segment leaves room around both.
func wall_offset(x: Vector3) -> Vector3:
	return Vector3(x.x, x.y, x.z - clampf(x.z, minf(0.0, lift), maxf(0.0, lift)))


# ---------------------------------------------------------------- the sweep table
## The renderer's table (shaders/geo.gdshaderinc, ref/geo.py builds it the same way):
## G = ∫ (F(u) − F(u_lo)) dW, accumulated in double precision by Gauss–Legendre, four
## points a span (docs/geometry.md, «Интеграл без шагов»). Both axes run from a
## square-root singularity to the edge of the fillet. Sample the square roots by
## q(t) = 1 − (1 − t²)², so G has zero slope at both ends, including the shared column
## b = r_min. The two other channels hold its angular slopes per texel (geo_G).
const SWEEP_STEPS := int(preload("res://inputs.json").data.sweep_steps)
const _GAUSS_X := [-0.8611363115940526, -0.33998104358485626, 0.33998104358485626, 0.8611363115940526]
const _GAUSS_W := [0.34785484513745385, 0.6521451548625461, 0.6521451548625461, 0.34785484513745385]


static func _sweep_axis(t: float) -> float:
	return t * t * (2.0 - t * t)


func sweep_table() -> Dictionary:
	var u0 := sin(0.5 * th0) ** 2
	var rm := r(0.0)
	var n := ceili(SWEEP_STEPS * sqrt(Rout / rm))
	var width := 2 * n + 1
	var data := PackedFloat32Array()
	data.resize(width * (n + 1) * 4)
	for i in width:
		var x := _sweep_axis(float(i - n) / n)
		var b := rm + (-rm if i < n else Rout - rm) * x * x
		_sweep_column(data, i, width, n, b, u0)
	var row := 4 * width
	for j in n + 1:
		for i in width:
			var k := j * row + i * 4
			if i > 0 and i < 2 * n and i != n:
				data[k + 2] = 0.5 * (data[k + 4] - data[k - 4])
			if j > 0 and j < n:
				data[k + 3] = 0.5 * (data[k + row] - data[k - row])
	var img := Image.create_from_data(width, n + 1, false, Image.FORMAT_RGBAF, data.to_byte_array())
	return {"image": img, "axes": Vector4(2.0 * fillet / rm, 1.0 / (0.5 - u0), n, n)}


## Cumulative Gauss-Legendre on the square root of (u - u_lo) / span.
func _sweep_column(data: PackedFloat32Array, i: int, width: int, n: int, b: float, u0: float) -> void:
	var sig := (b - rho0) / (2.0 * fillet)
	var ul := maxf(sig, u0)
	var span := 0.5 - ul
	if span <= 0.0:
		return
	var r0 := rho0 + 2.0 * fillet * ul
	var c0 := sqrt(0.5 * fillet / ((1.0 - ul) * (r0 + b)))
	var f0 := b / r0 * c0
	var g0 := r0 * c0
	var angle := 0.0
	var way := 0.0
	var va := 0.0
	for j in range(1, n + 1):
		var vb := _sweep_axis(float(j) / n)
		for k in 4:
			var v: float = 0.5 * (va + vb + (vb - va) * _GAUSS_X[k])
			var du := span * v * v
			var u := ul + du
			var rr := rho0 + 2.0 * fillet * u
			var c := sqrt(0.5 * fillet / ((1.0 - u) * (rr + b)))
			var wgt: float = _GAUSS_W[k] * (vb - va) * span * v / sqrt(u * (ul - sig + du))
			angle += wgt * (b / rr * c - f0)
			way += wgt * (rr * c - g0)
		var at := 4 * (j * width + i)
		data[at] = angle
		data[at + 1] = way
		va = vb
