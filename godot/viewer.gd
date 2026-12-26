class_name Viewer
extends RefCounted
## The feet are the point on the play-space floor under the head. Store the room axes
## there as an orthonormal tangent frame [right, up, back]. On foot this gives a stable
## floor reference. In flight move the head and derive the feet (_set_head) so that
## turning or tilting the room keeps the head in place.
##
## Parallel transport can leave the room tilted relative to the destination floor.
## See docs/geometry.md, «Движение наблюдателя и предметов» and tests/flight_test.gd.
##
## Standing, up is the floor's normal. Over a bent floor a walk goes in short pieces along the
## space's geodesic, each dropped back to the nearest point of the cut (_walk, docs/geometry.md,
## «Пол»). In a passage lower than the body the head stops where it clears the floor overhead
## (head). Where the eyes have no room at all nobody stands: a walk stops before such a place,
## a landing there is none (_fits). tests/floor_test.gd walks, lands and stands at every kind
## of lift.

const GRAVITY := BallWorld.GRAVITY
const HEAD_MIN := 0.05          # m: the head at least this far above the feet along up (the room's floor)
const HEAD_CLEAR := 0.04        # m: chord distance to the nearest point of the floor
const CLEAR_EPS := 1e-6         # m: the precision of the head and the floor's points in R^4
const FIT_EVERY := 0.1          # m: a walk over a bent floor looks for the head's room this often (_walk)
const PIECE := 0.02             # m: a walk's longest piece where the floor bends by 1 m or more, shorter
const PIECE_MIN := 0.0015       # on a sharper bend, down to this (_walk)
const FALL_DT := 1.0 / 120.0    # s: a free fall's longest RK4 step
const RIGHT_TIME := 0.35        # s: turning upright with gravity (right_up)
const RIGHT_MAX := deg_to_rad(120.0)    # per second
const RIGHT_G := 0.15           # g: weaker gravity turns it slower, in proportion

var space: WormholeSpace
var l := 0.0                    # the feet (l, n)
var n := Vector3.RIGHT
var frame: Array = []           # the room's axes at the feet [x, up, z]
var V := Vector4.ZERO           # flying: the head's velocity (a tangent vector there), m/s
var standing := true
var gravity := true             # flying with nothing pushed: falls (else hovers), and turns upright
var _head_of := []              # head's last [l, n, frame, height, standing, space.Lc, space.rho0, space.fillet, space.lift] and what it gave: the
var _head_was := []             # steps of a frame ask for the same head
var _head_up := 0.0             # m: how far up from the feet that head is
var _height := 1.6              # m: the head's height in the room head was last asked for


func _init(p_space: WormholeSpace) -> void:
	space = p_space


## Stand on the floor of universe side (+1 A, -1 B) at chart point (xy, 0) (WormholeSpace.
## floor_point: in the curved zone the bent floor's point there; inside the floor's hole, where the
## throat is, its rim), up the floor's normal, the room's x and z along the chart directions fx and
## fz made level with the floor there (their parts along it). Where the head has no room there
## (_fits), at the nearest place straight out from the axis that has, bracketed by the flat floor.
func stand_at(side: float, xy: Vector2, fx: Vector3, fz: Vector3) -> void:
	_stand(side, xy, fx, fz)
	if _fits():
		return
	var lo := maxf(xy.length(), space.floor_hole())
	var hi := space.Rout
	var out := xy.normalized() if xy.length_squared() > 0.0 else Vector2.RIGHT
	while hi - lo > CLEAR_EPS:
		var mid := 0.5 * (lo + hi)
		_stand(side, out * mid, fx, fz)
		if _fits():
			hi = mid
		else:
			lo = mid
	_stand(side, out * hi, fx, fz)


func _stand(side: float, xy: Vector2, fx: Vector3, fz: Vector3) -> void:
	var p := space.floor_point(side, xy)
	l = p[0]
	n = p[1]
	var axes := space.floor_frame(side, l, n)
	frame = WormholeSpace.orthonormalize([fx.x * axes[0] + fx.y * axes[1], axes[2],
			fz.x * axes[0] + fz.y * axes[1]])
	V = Vector4.ZERO
	standing = true


## Flying, at rest, with the head at (hl, hn), the room's axes fh there, height (m, the head's in the
## room) above the feet.
func fly_at(hl: float, hn: Vector3, fh: Array, height: float) -> void:
	standing = false
	V = Vector4.ZERO
	_set_head(hl, hn, fh, height)


## Off the floor (standing: else nothing changes), at rest. With height (the head's in the room)
## not where the floor over the feet leaves the body no room (head): flying, its feet would be under
## the floor at once. True if it took off.
func take_off(height := -1.0) -> bool:
	if not standing:
		return false
	if height >= 0.0:
		head(height)
		if _head_up < maxf(height, HEAD_MIN) - 1e-6:
			return false
	standing = false
	V = Vector4.ZERO
	return true


## The head's step in the room (x, z; its height: height) taken along: standing, the feet's along
## the floor; flying, the head's.
func step_room(step: Vector2, height: float) -> void:
	if standing:
		move(step.x * frame[0] + step.y * frame[2])
		return
	var hp := head(height)
	_move_head(hp, WormholeSpace.combine(hp[2], Vector3(step.x, 0.0, step.y)), height)


## Pushed at velocity v (in the room, m/s) for dt s: standing, the feet along the floor (v's part
## along up is dropped); flying, the head along v's geodesic, and v is the velocity a fall starts
## from (coast). height: the head's in the room.
func push(v: Vector3, dt: float, height: float) -> void:
	if standing:
		V = Vector4.ZERO
		move(WormholeSpace.combine(frame, Vector3(v.x, 0.0, v.z)) * dt)
		return
	var hp := head(height)
	V = WormholeSpace.combine(hp[2], v)
	_move_head(hp, V * dt, height)


## Nothing pushed for dt s: flying, a free fall of the head with gravity, else at rest. True if it
## moved.
func coast(dt: float, height: float) -> bool:
	if standing or dt <= 0.0:
		return false
	if not gravity:
		V = Vector4.ZERO
		return false
	var hp := head(height)
	var hl: float = hp[0]
	var hn: Vector3 = hp[1]
	var fh: Array = hp[2]
	var steps := maxi(ceili(dt / FALL_DT - 1e-9), 1)
	var h := dt / steps
	for _i in steps:
		var s := space.dynamics_step(hl, hn, V, h, GRAVITY, fh)
		hl = s[0]
		hn = s[1]
		V = s[2]
		fh = WormholeSpace.orthonormalize(s[3])
	_set_head(hl, hn, fh, height)
	return true


## Move the feet by the tangent displacement T there along its geodesic, the frame carried along;
## standing, along the floor (T's part across it dropped), by the floor's geodesic (_walk).
func move(T: Vector4) -> void:
	var dist := T.length()
	if dist < 1e-7:
		return
	if standing:
		_walk(T)
		return
	var res := space.geodesic(l, n, T / dist, dist, frame)
	l = res[0]
	n = res[1]
	frame = WormholeSpace.orthonormalize(res[2])
	_keep_in()


## Standing: the feet moved along the floor by T's part along it (this file's top). Where the floor
## is flat (a flat universe, out of the curved zone's ball) a straight line of the chart, up to the
## zone's ball or the wall; where it bends, pieces up to PIECE long (_piece), back to the last place where the
## head had room if it has none (_fits).
func _walk(T: Vector4) -> void:
	var c := Vector2(T.dot(frame[0]), T.dot(frame[2]))      # the way in the room's x and z: kept as the axes turn
	var left := c.length()
	if left < 1e-7:
		return
	c /= left
	var first := true
	var ok := []                    # the last place on a bent floor where the head had room, and how
	var since := 0.0                # far the walk went since
	var piece := clampf(PIECE * minf(space.fillet, space.rho0), PIECE_MIN, PIECE)
	while left > 1e-9:
		if absf(l) >= space.L:
			var side := signf(l)
			var x := space.chart_position(l, n)
			var d := WormholeSpace.vector_to_chart(side, n, T if first else (c.x * frame[0] + c.y * frame[2]) * left)
			var at := Vector2(x.x, x.y)
			var d2 := Vector2(d.x, d.y)
			var s_in := _to_zone(at, d2)
			var fx := WormholeSpace.vector_to_chart(side, n, frame[0])
			var fz := WormholeSpace.vector_to_chart(side, n, frame[2])
			if s_in >= 1.0:
				stand_at(side, (at + d2).limit_length(space.wall()), fx, fz)
				return
			if s_in * left > 1e-6:
				stand_at(side, at + d2 * s_in, fx, fz)
				left -= s_in * left
		first = false
		if ok.is_empty():
			ok = [l, n, frame]
		var ds := minf(left, piece)
		_piece(c, ds)
		left -= ds
		since += ds
		if since >= FIT_EVERY or left <= 1e-9:
			if not _fits():
				l = ok[0]
				n = ok[1]
				frame = ok[2]
				return
			ok = [l, n, frame]
			since = 0.0


## The share of the chart step d2 from at (a flat floor's (x, y)) that reaches the circle inside
## which the floor is in the curved zone (WormholeSpace.floor_edge); 1 or more: the whole step keeps
## out of it.
func _to_zone(at: Vector2, d2: Vector2) -> float:
	var e := space.floor_edge()
	var dd := d2.length_squared()
	var b := at.dot(d2)
	if e <= 0.0 or b >= 0.0 or dd < 1e-18:
		return INF                  # no such circle, or going away from it
	var cc := at.length_squared() - e * e
	if cc <= 0.0:
		return 0.0                  # on it, going in
	var disc := b * b - dd * cc
	return (-b - sqrt(disc)) / dd if disc > 0.0 else INF


## A piece of a walk where the floor bends: ds along the space's geodesic the way c (in the room's x
## and z), back onto the floor, the axes carried and stood up on it.
func _piece(c: Vector2, ds: float) -> void:
	var res := space.geodesic(l, n, c.x * frame[0] + c.y * frame[2], ds, frame)
	res = space.to_floor(res[0], res[1], res[2])
	l = res[0]
	n = res[1]
	frame = _stood(res[2])


## Standing here the eyes fit, even where the normal coordinate H
## hardly varies with distance from the floor.
func _fits() -> bool:
	var hp := head(_height)
	return space.sphere_depth(hp[0], hp[1], HEAD_CLEAR - CLEAR_EPS) == 0.0


## The axes f at the feet turned the least way that makes up the floor's normal there.
func _stood(f: Array) -> Array:
	var N := space.floor_normal(l, n)
	if N == Vector4.ZERO:
		return WormholeSpace.orthonormalize(f)
	var out := turn_up(f, N)
	out[1] = N
	return WormholeSpace.orthonormalize(out)


## The head (hp, as head gives it) moved by the tangent displacement T there, its axes and its
## velocity carried along.
func _move_head(hp: Array, T: Vector4, height: float) -> void:
	var dist := T.length()
	if dist < 1e-7:
		return
	var res := space.geodesic(hp[0], hp[1], T / dist, dist, hp[2] + [V])
	V = res[2][3]
	_set_head(res[0], res[1], res[2].slice(0, 3), height)


## Turn the frame about up; a positive angle turns the view to the right.
func turn(angle: float) -> void:
	var c := cos(angle)
	var s := sin(angle)
	var fx: Vector4 = frame[0]
	var fz: Vector4 = frame[2]
	# a smooth turn rotates a little every frame: keep round-off from adding up
	frame = WormholeSpace.orthonormalize([c * fx + s * fz, frame[1], c * fz - s * fx])


## Flying: pitch and roll the room about the head (at height in the room) as tilt turns axes: a head
## looking along fwd (the room's x, z) looks pitch higher and is rolled roll about its line of sight
## (right side up).
func tilt_at_head(height: float, pitch: float, roll: float, fwd: Vector2) -> void:
	if standing:
		return
	var hp := head(height)
	_set_head(hp[0], hp[1], tilt(hp[2], pitch, roll, fwd), height)


## Ease toward local up at the head. Near a zero of gravity the direction can change
## abruptly, so weaken both the correction and its speed limit with the field.
func right_up(dt: float, height: float) -> void:
	if standing or not gravity:
		return
	var hp := head(height)
	var G := space.potential_grad(hp[0], hp[1])    # up, its length in g
	var g := G.length()
	if g < 1e-9:
		return
	var a := acos(clampf((hp[2][1] as Vector4).dot(G / g), -1.0, 1.0))
	if a < 1e-7:
		return
	var w := minf(g / RIGHT_G, 1.0)
	var b := minf(a * (1.0 - exp(-dt * w / RIGHT_TIME)), RIGHT_MAX * w * dt)
	_set_head(hp[0], hp[1], turn_up(hp[2], G / g, b), height)


## The renderer assumes both eyes are above the floor, even in inverted flight. Leave the
## head the clearance of a ball of HEAD_CLEAR, wherever the floor is under or over it, and
## cancel only the inward velocity.
func keep_head_up(height: float) -> bool:
	if standing:
		return false
	var hp := head(height)
	if space.sphere_depth(hp[0], hp[1], HEAD_CLEAR - CLEAR_EPS) == 0.0:
		return false
	var q := space.above_floor_sphere(hp[0], hp[1], hp[2] + [V], HEAD_CLEAR)
	var up := (space.floor_contact(q[0], q[1])[1] as Vector4).normalized()
	V = q[2][3]
	V -= minf(V.dot(up), 0.0) * up
	_set_head(q[0], q[1], q[2].slice(0, 3), height)
	return true


## The head at height (m, the head's in the room) above the feet along up: [l, n, frame] (not to be
## changed: the same Array comes back while nothing moved). Standing, the nearest placement
## along up that leaves HEAD_CLEAR for the eyes, where there is room (_fits).
func head(height: float) -> Array:
	_height = height
	var key := [l, n, frame, height, standing, space.Lc, space.rho0, space.fillet, space.lift]
	if key != _head_of:
		_head_of = [l, n, frame.duplicate(), height, standing, space.Lc, space.rho0, space.fillet, space.lift]
		_head_up = maxf(height, HEAD_MIN)
		# A ball around the head must clear the floor by the feet
		# and the floor curving overhead. The distance derivative
		# along up says which side we touch. Distance is 1-Lipschitz:
		# the shortfall excludes that much of the geodesic either way.
		var lo := HEAD_MIN
		var hi := INF
		while true:
			_head_was = space.geodesic(l, n, frame[1], _head_up, frame)
			if not standing or space.height(_head_was[0], _head_was[1]) >= HEAD_CLEAR:
				break
			var contact := space.floor_contact(_head_was[0], _head_was[1])
			var shortfall: float = HEAD_CLEAR - contact[0]
			if shortfall <= CLEAR_EPS:
				break
			if (contact[1] as Vector4).dot(_head_was[2][1]) > 0.0:
				lo = _head_up + shortfall
			else:
				hi = _head_up - shortfall
			if lo > hi:
				break
			_head_up = clampf(height, lo, hi)
	return _head_was


## The head put at (hl, hn) with the room's axes fh there: the feet height (in the room) down along
## up from it, the axes carried back; the head kept for head.
func _set_head(hl: float, hn: Vector3, fh: Array, height: float) -> void:
	var fo := WormholeSpace.orthonormalize(fh)
	_head_up = maxf(height, HEAD_MIN)
	var res := space.geodesic(hl, hn, -(fo[1] as Vector4), _head_up, fo)
	l = res[0]
	n = res[1]
	frame = WormholeSpace.orthonormalize(res[2])
	_head_of = [l, n, frame.duplicate(), height, standing, space.Lc, space.rho0, space.fillet, space.lift]
	_head_was = [hl, hn, fo]
	_keep_in()


## The feet's height above the floor (WormholeSpace.height).
func height() -> float:
	return space.height(l, n)


## A landing always occurs in a flat chart. Stand upright at the feet with the least
## rotation. Signal the landing to Main because the sudden tilt can move both hands.
func touch_down() -> bool:
	if standing or space.height(l, n) > 0.0:
		return false
	var was := [l, n, frame]
	var res := space.to_floor(l, n, frame)
	l = res[0]
	n = res[1]
	frame = _stood(res[2])
	standing = true
	if not _fits():
		# no room to stand there: it flies on, the head kept out of the floor (keep_head_up)
		l = was[0]
		n = was[1]
		frame = was[2]
		standing = false
		return false
	V = Vector4.ZERO
	return true


## The frame f turned by angle (at most all the way) the least way that takes its up to N (a unit
## tangent vector); up opposite N: about the frame's z (a roll for a head looking along -z).
static func turn_up(f: Array, N: Vector4, angle := INF) -> Array:
	var a: Vector4 = f[1]
	var c := clampf(a.dot(N), -1.0, 1.0)
	var p := N - c * a
	var s := p.length()
	if s < 1e-6:
		if c > 0.0:
			return f.duplicate()
		p = f[0]
	p = p.normalized()
	var t := minf(angle, atan2(s, c))
	var ct := cos(t)
	var st := sin(t)
	var out := []
	for X: Vector4 in f:
		var xa := X.dot(a)
		var xp := X.dot(p)
		out.append(X + (xa * (ct - 1.0) - xp * st) * a + (xa * st + xp * (ct - 1.0)) * p)
	return out


## The room's axes in the curved space, f = [x, up, z], turned so that a head looking along fwd
## (the room's x, z) looks pitch higher and is rolled about its line of sight (right side up):
## about the head's own right and back, not the room's x and z.
static func tilt(f: Array, pitch: float, roll: float, fwd: Vector2) -> Array:
	var r := Vector2(-fwd.y, fwd.x)                  # the head's right in the room (x, z)
	var right: Vector4 = r.x * f[0] + r.y * f[2]
	var back: Vector4 = -fwd.x * f[0] - fwd.y * f[2]
	var c := cos(pitch)
	var s := sin(pitch)
	var up: Vector4 = c * f[1] + s * back
	back = c * back - s * f[1]
	var cr := cos(roll)
	var sr := sin(roll)
	var right2: Vector4 = cr * right + sr * up
	up = cr * up - sr * right
	# back from the head's axes to the room's: x = r.x right - fwd.x back, z = r.y right - fwd.y back
	return [r.x * right2 - fwd.x * back, up, r.y * right2 - fwd.y * back]


## In flight the head determines the feet. Integration back up from the feet loses
## precision at the next step. Keep both ends. The axes and the two head arrays are
## replaced as a whole on a move, so a saved pose may share them.
func get_state() -> Array:
	return [l, n, frame, standing, V, _head_of, _head_was, _head_up, _height]


func set_state(p: Array) -> void:
	l = p[0]
	n = p[1]
	frame = p[2]
	standing = p[3]
	V = p[4]
	_head_of = p[5]
	_head_was = p[6]
	_head_up = p[7]
	_height = p[8]


## The surface has moved. A foot follows its support. In the interior of
## the cylinder that support can disappear altogether when the bottom lifts
## off the floor. Then the body is in free flight, just as on losing room
## to stand. Keep the head above the floor even as the passage closes.
func shifted(old: WormholeSpace) -> void:
	if standing:
		if absf(l) >= old.Lc or space.lift <= space.rho0:
			var foot := space.moved_foot(l, n, frame, old)
			l = foot[0]
			n = foot[1]
			frame = _stood(foot[2])
			if _fits():
				return
		standing = false
	else:
		# where the head was in the old shape, not over these feet in the new one
		var now := space
		space = old
		var hp := head(_height)
		space = now
		var q := space.moved(hp[0], hp[1], hp[2] + [V], old)
		V = q[2][3]
		_set_head(q[0], q[1], q[2].slice(0, 3), _height)
	keep_head_up(_height)
	touch_down()


## Sliding against the wall in flight. Its normal is a chart direction.
func _keep_in() -> void:
	if absf(l) <= space.L:
		return
	var x := space.chart_position(l, n)
	var off := space.wall_offset(x)
	if off.length() <= space.wall():
		return
	var side := signf(l)
	var p := space.point_from_chart(side, x - off + off.limit_length(space.wall()))
	var normal := off.normalized()
	var u := WormholeSpace.vector_to_chart(side, n, V)
	V = WormholeSpace.vector_from_chart(side, p[1], u - maxf(u.dot(normal), 0.0) * normal)
	frame = frame.duplicate()
	for i in 3:
		var d := WormholeSpace.vector_to_chart(side, n, frame[i])
		frame[i] = WormholeSpace.vector_from_chart(side, p[1], d)
	l = p[0]
	n = p[1]
