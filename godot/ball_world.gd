class_name BallWorld
extends RefCounted
## Balls and cubes moving through the wormhole space.
##
## Gravity comes from the field in docs/gravity.md. WormholeSpace.potential returns
## the potential divided by GRAVITY, so its gradient needs that factor in dynamics_step.
## Collisions use chord distances in R^4, the same definition of a
## ball the shader renders: the points within `radius` of the centre, measured in R^4.
##
## A cube is a 4D box of R^4 cut by the hypersurface, as a box would be in a 4D SDF scene:
## centre C = embed(l, n), axes E1..E3 = its body axes F (tangent vectors, embedded) and
## E4 = the hypersurface normal at C, half size `half` along each. In a flat universe this is
## an ordinary cube. The body axes are parallel-transported with the centre and turn with the
## angular velocity w (body coordinates). Contacts are solved in the tangent space at the
## cube's centre: the exposed part of its cut against the floor, with sliding friction, so a cube slides and stops
## instead of rolling; boxes against balls, other cubes and the static objects.
##
## The floor (WormholeSpace's top: the points of height 0, bent where it runs through the curved
## zone) holds a ball where its centre is its radius from it (WormholeSpace.floor_distance: the
## chord to the nearest point of the cut), and pushes it along that distance's gradient.
## A cube can touch at a corner or between corners. Use the same height function on its
## whole cut for placement and contact impulses. tests/floor_test.gd checks both.

const GRAVITY := 9.81                # m/s²
const DT := 1.0 / 180.0              # s per physics substep
# Limit catch-up work. Dropping excess time lets a single slow frame delay the
# toys without making the following frame late as well.
const MAX_SUBSTEPS := 6
const RESTITUTION_FLOOR := 0.55
const RESTITUTION_BALL := 0.85
# The load-dependent term lets a ball roll out from under the mouth where gravity
# overcomes static resistance (docs/gravity.md, «Под устьем»). Increasing it would
# hide that effect. Use speed-dependent drag to stop a fast roll in a shorter distance.
const ROLLING_RESISTANCE: float = preload("res://inputs.json").data.rolling_resistance
const ROLLING_DRAG := 0.1            # 1/s: the deceleration per m/s of rolling speed
const AIR_DENSITY := 1.2             # kg/m^3
const TOY_DENSITY := 25.0            # kg/m^3: big rubber toys (a 50 cm ball 1.6 kg); masses go as size^3
const DRAG_BALL := 0.47              # drag coefficients of a sphere and of a cube
const DRAG_CUBE := 1.05
# Lifetime rules for toys only. Hands and temporary benchmark geometry never
# evict a toy. Main checks that a full world and both hands can be drawn.
const MAX_BALLS := 8
const MAX_CUBES := 6
const WORLD_RADIUS := 40.0           # m: an invisible wall that keeps balls and cubes nearby (WormholeSpace.wall_offset)
const RESTITUTION_CUBE := 0.15       # cubes land with a small bounce
const FRICTION_CUBE := 0.5           # sliding friction: a sliding cube decelerates by this times the floor's push
const BOUNCE_SPEED := 0.4            # m/s: slower cube impacts do not bounce (no endless micro-bounces)
const ITERATIONS := 6                # velocity iterations of the contact solver at most, fewer once
const SOLVED := 1e-4                 # none changes a contact's speed by this much (m/s): one at rest takes one
const SAME_POINT := 0.01             # of a cube's half size: a contact this near one of the last substep is the same
const FLIGHT_DT := 0.05              # s: flight's longest step
const FLIGHT_STEP := 0.3             # and its longest in lengths the space bends over
const KINEMATIC := 1e9               # a held ball's mass against a free one (_pair; hands push without one: _push)
# a hand or a held ball against a free ball (_push, _pair): it moves on regardless, so with
# RESTITUTION_BALL a ball it meets would fly off at 1 + RESTITUTION_BALL times the hand's speed, and one
# pressed against the floor or another ball would gain speed from nothing; this is a soft hand's
const RESTITUTION_KINEMATIC := 0.3
const PARTED := 0.08                 # s without touching till a hand pushes what it let go (_part): a ball tossed 2 cm up is back later

var space: WormholeSpace
var scene: Dictionary
var air := true                      # air drag (tests of the motion itself turn it off)
var balls: Array[Ball] = []
var cubes: Array[Cube] = []
var _acc := 0.0
# Creation order belongs to a simulation branch, unlike Godot instance IDs.
var births := 0
var events := []
# The impulses between the cubes and what they touched in the last substep, by contact group:
# [a's id, the contact's ra, jn, jt] each. Made anew each time: scene/frame.gd keeps it as it is.
var pushes := {}
var _woke := false                   # something touched a sleeping cube in this substep (_wake)


## A ball, a cube or a hand at (l, n), with velocity U = (U_l, u).
class Body:
	var id := ""
	var l := 0.0
	var n := Vector3.RIGHT
	var U := Vector4.ZERO
	var color := Color.WHITE
	# the tracker of the hand that places it: a toy it holds, or the hand's own ball. Such a body is
	# kinematic: it pushes the others and is not pushed back.
	var held := &""
	var ghost := &""                 # the hand that let it go and does not push it yet (_part)
	var apart := 0.0                 # s since that hand last touched it
	# s at rest (a ball held by friction, a cube hardly moving): asleep past SLEEP_TIME (asleep)
	var still := 0.0


class Ball extends Body:
	var radius := 0.0


class Cube extends Body:
	var F: Array = []                # 3 body axes (tangent vectors)
	var w := Vector3.ZERO            # angular velocity, body coordinates (rad/s)
	var half := 0.0                  # half the edge length
	# what touched it when it fell asleep (_fall_asleep), a _spot each: names and values, as
	# scene/episode.gd stores a body's fields as plain data
	var rest: Array = []
	var up := Vector4.ZERO           # which way was up when it came to rest (_up)


func _init(p_space: WormholeSpace, p_scene: Dictionary) -> void:
	space = p_space
	scene = p_scene


func event(b: Body, action: String, reason: String) -> void:
	events.append({"id": b.id, "kind": "cube" if b is Cube else "ball", "action": action, "reason": reason})


func _created(b: Body, reason: String) -> void:
	births += 1
	b.id = str(births)
	event(b, "created", reason)


func reset() -> void:
	for b in balls + cubes:
		event(b, "removed", "reset")
	balls.clear()
	cubes.clear()


func add(l: float, n: Vector3, U: Vector4, radius: float, color: Color, reason := "spawn") -> Ball:
	if balls.size() >= MAX_BALLS and not _drop_oldest(balls):
		return null
	var b := Ball.new()
	b.l = l
	b.n = n
	b.U = U
	b.radius = radius
	b.color = color
	balls.append(b)
	_created(b, reason)
	return b


## A cube centred at (l, n): body axes F (tangent vectors, made orthonormal), angular velocity
## w in body coordinates (rad/s), half the edge length.
func add_cube(l: float, n: Vector3, U: Vector4, F: Array, w: Vector3, half: float, color: Color, reason := "spawn") -> Cube:
	if cubes.size() >= MAX_CUBES and not _drop_oldest(cubes):
		return null
	var axes := []
	for A: Vector4 in F:
		axes.append(WormholeSpace.tangent(n, A))
	var c := Cube.new()
	c.l = l
	c.n = n
	c.U = U
	c.F = WormholeSpace.orthonormalize(axes)
	c.w = w
	c.half = half
	c.color = color
	cubes.append(c)
	_created(c, reason)
	return c


## Makes room for a new ball or cube: the oldest one goes, unless a hand holds it.
func _drop_oldest(list: Array) -> bool:
	var i := list.find_custom(func(b: Body) -> bool: return b.held == &"")
	if i < 0:
		# Unreachable with two hands today. Never invalidate a hand's reference.
		push_warning("Cannot create toy: all toys of this kind are held")
		return false
	event(list[i], "removed", "capacity")
	Journal.line("toys: removed oldest free %s #%s to make room for a new one" % [events[-1].kind, list[i].id])
	list.remove_at(i)
	return true


## The throat's length changed, it was 2 Lc0 (main.set_length). Each toy goes with its part of the
## throat (WormholeSpace.carried_l). Distances change only in the curved zone, and no toy outside it reaches one
## that gets nearer or farther. So those in it, on a floor that goes through it too, start to
## rest anew, the waking too: some float ready to sleep, and a shorter cylinder can put one inside
## another. Outside only gravity is new, and what it leaves in place (_holds) sleeps on. The menu's row
## held changes the length in every frame, and waking them all each time doubled the physics' time.
func carry(Lc0: float) -> void:
	var zone := Lc0 + space.L - space.Lc
	var bent := {}
	var here := {}
	for b: Body in balls + cubes:
		here[_name(b)] = b
		if absf(b.l) < zone:
			bent[b] = true
		b.l = space.carried_l(b.l, Lc0)
		if b is Cube:
			# the spots go along, or each support would seem to have left (_moved)
			(b as Cube).rest = (b as Cube).rest.map(func(r: Array) -> Array: return [r[0], space.carried_l(r[1], Lc0), r[2], r[3]])
	_disturb(bent, here)


## Wakes those of the toys at rest that are among bent, or that gravity would move now (_holds). here: all by name.
func _disturb(bent: Dictionary, here: Dictionary) -> void:
	for b: Body in balls + cubes:
		if b.still > 0.0 and (bent.has(b) or not _holds(b, here)):
			_rouse(b)


## Whether b, at rest outside the zone, stays where it is in the gravity of a new length. Friction
## holds a ball as in _floor. A cube that only the solver can tell about (_stands) stays until up has
## turned so far that its weight presses SLOP beside where it did.
func _holds(b: Body, here: Dictionary) -> bool:
	var c := b as Cube
	if not c:
		var g := space.potential_grad(b.l, b.n)
		var N := space.height_grad(b.l, b.n).normalized()
		var weight := g.dot(N)
		return (g - weight * N).length() <= ROLLING_RESISTANCE * weight
	var up := _up(c)
	if (up - c.up).length() * c.half <= SLOP:
		return true
	if not asleep(c) or not _stands(c, c.rest, here):
		return false
	c.up = up
	return true


## How far the point P of R^4 is from the surface of a ball or a cube (chord distance; a ball's
## inside is negative, a cube's 0): what a hand reaches.
func distance_to(b: Body, P: Vector4) -> float:
	if b is Ball:
		return (P - space.embed(b.l, b.n)).length() - (b as Ball).radius
	var c := b as Cube
	var box := box4(c)
	var d: Vector4 = P - box[0]
	var a := c.half
	var q := Vector4(clampf(d.dot(box[1]), -a, a), clampf(d.dot(box[2]), -a, a),
			clampf(d.dot(box[3]), -a, a), clampf(d.dot(box[4]), -a, a))
	return (d - q.x * box[1] - q.y * box[2] - q.z * box[3] - q.w * box[4]).length()


## Advance by delta seconds with fixed substeps. hands: the hands' balls (Hands.balls). A held
## ball or cube is kinematic too. Use the last hand sample throughout all substeps (Main.advance).
## A ball the floor's friction has held for SLEEP_TIME, or a cube that has hardly moved for as
## long, is asleep (asleep): not moved until something wakes it (_wake_unsupported, _wake).
func step(delta: float, hands: Array[Ball]) -> void:
	# counted with a little room: subtracting DT while _acc >= DT would in floating point now and
	# then leave a whole DT to the next frame
	_acc += delta
	var count := floori(_acc / DT + 1e-6)
	if count > MAX_SUBSTEPS:
		count = MAX_SUBSTEPS
		_acc = 0.0
	else:
		_acc = maxf(_acc - count * DT, 0.0)
	var here := {}
	for _sub in count:
		_part(hands)
		_wake_unsupported(hands, here)
		for b in balls:
			if b.held != &"":
				b.still = 0.0                 # let go, it falls at once
				continue
			if asleep(b):
				continue
			var before: Array = [b.l, b.n, b.U, b.still]
			var k := drag(b)
			var s := space.dynamics_step(b.l, b.n, _air(b.U, k, 0.5 * DT), DT, GRAVITY)
			b.l = s[0]
			b.n = s[1]
			b.U = _air(s[2], k, 0.5 * DT)
			_floor(b, before)
			_statics(b)
		for c in cubes:
			if c.held == &"" and not asleep(c):
				_integrate_cube(c)
		for i in balls.size():
			for j in range(i + 1, balls.size()):
				if not (asleep(balls[i]) and asleep(balls[j])):
					_pair(balls[i], balls[j], RESTITUTION_BALL)
		for hand in hands:
			for b in balls:
				if b.held == &"":
					_push(b, hand)
		if not cubes.is_empty():
			_solve_cubes(hands)


## Asleep: not held and at rest past SLEEP_TIME, so step does not move it. A ball's count is kept
## by its floor contact (_floor) and ended by a push (_move) or by a velocity it is given (another
## body's impulse, a hand's throw; a held toy's count is 0). A cube's is kept by the contacts'
## solver, which gives a sleeping cube no impulse, and ended when what holds it goes
## (_wake_unsupported) or something else comes to touch it (_wake).
static func asleep(b: Body) -> bool:
	return b.held == &"" and b.still > SLEEP_TIME and b.U == Vector4.ZERO


## A step of air drag, -k |U| U (k: drag / mass per metre, drag), integrated implicitly: stable at
## any speed (and exact for drag alone along a line). step and flight take it in half steps on
## either side of the motion's (second order).
static func _air(U: Vector4, k: float, dt := DT) -> Vector4:
	return U / (1.0 + k * U.length() * dt)


## The air's k for b (_air): its drag over its mass, per metre; 0 without air.
func drag(b: Body) -> float:
	if not air:
		return 0.0
	if b is Cube:
		return AIR_DENSITY * DRAG_CUBE / (4.0 * TOY_DENSITY * (b as Cube).half)
	return 3.0 * AIR_DENSITY * DRAG_BALL / (8.0 * TOY_DENSITY * (b as Ball).radius)


## Predict a pull in free flight with gravity and drag, without resolving contacts.
## Return [l, n, velocity, transported vectors, depth] after T seconds. depth in metres is
## how far the inscribed ball went into the floor at the end of any step. For a cube it is
## a lower bound whatever its spin. A positive depth penalizes throws through the floor.
##
## Longer steps than step() allow several trials per frame. Limit their length where
## the space bends, and use RK4 between half steps of drag. In a flat chart the axes
## stay fixed and the field has a closed form (docs/gravity.md, «Уравнение»).
## tests/pull_test.gd compares the prediction with the full simulation.
func flight(b: Body, l: float, n: Vector3, U: Vector4, T: float, vecs: Array) -> Array:
	var k := drag(b)
	var t := 0.0
	var size: float = (b as Cube).half if b is Cube else (b as Ball).radius
	var depth := space.sphere_depth(l, n, size)
	for _k in 100000:              # a bound against a hang
		if t >= T - 1e-9:
			break
		var al := absf(l)
		if al > space.L:
			# a flat universe: on in its chart while the steps keep out of the shell
			var side := signf(l)
			var x := space.chart_position(l, n)
			var centre := Vector3(0.0, 0.0, space.lift)
			var v := WormholeSpace.vector_to_chart(side, n, U)
			var cv := []
			for A: Vector4 in vecs:
				cv.append(WormholeSpace.vector_to_chart(side, n, A))
			var went := false
			for _j in 100000:
				var r := (x - centre).length()          # from the throat's centre
				var h := minf(minf(FLIGHT_DT, FLIGHT_STEP * r / maxf(v.length(), 0.1)), T - t)
				if t >= T - 1e-9 or r - v.length() * h - GRAVITY * h * h <= space.Rout:
					break
				v /= 1.0 + k * v.length() * 0.5 * h
				var a1 := _chart_gravity(x)
				var a2 := _chart_gravity(x + 0.5 * h * v)
				var a3 := _chart_gravity(x + 0.5 * h * v + 0.25 * h * h * a1)
				var a4 := _chart_gravity(x + h * v + 0.5 * h * h * a2)
				x += h * v + h * h / 6.0 * (a1 + a2 + a3)
				v += h / 6.0 * (a1 + 2.0 * a2 + 2.0 * a3 + a4)
				v /= 1.0 + k * v.length() * 0.5 * h
				t += h
				went = true
				if x.z < size:
					var q := space.point_from_chart(side, x)
					depth = maxf(depth, space.sphere_depth(q[0], q[1], size))
			if went:
				var p := space.point_from_chart(side, x)
				l = p[0]
				n = p[1]
				U = WormholeSpace.vector_from_chart(side, n, v)
				vecs = []
				for c: Vector3 in cv:
					vecs.append(WormholeSpace.vector_from_chart(side, n, c))
				continue
		var h := minf(minf(FLIGHT_DT, FLIGHT_STEP * space.bend(l) / maxf(U.length(), 0.1)), T - t)
		U = _air(U, k, 0.5 * h)
		var s := space.dynamics_step(l, n, U, h, GRAVITY, vecs)
		l = s[0]
		n = s[1]
		vecs = s[3]
		U = _air(s[2], k, 0.5 * h)
		t += h
		depth = maxf(depth, space.sphere_depth(l, n, size))
	return [l, n, U, vecs, depth]


## Acceleration in a flat chart, m/s². The dipole term uses coordinates relative
## to the throat centre even though the chart measures height from the floor.
func _chart_gravity(x: Vector3) -> Vector3:
	var d := x - Vector3(0.0, 0.0, space.lift)
	var r := d.length()
	var nn := d / r
	var beta := space.grav_beta
	var f := r + beta / (r * r)
	var fp := 1.0 - 2.0 * beta / (r * r * r)
	return -GRAVITY * (fp * nn.z * nn + f / r * (Vector3(0.0, 0.0, 1.0) - nn.z * nn))


## The throat's centre moved vertically, it was old_lift over the floor (main.set_lift). Each toy keeps its place in the room as
## near as the space allows. Away from the curved zone it does not move at all, and sleeps on if gravity lets it
## (_holds), as in carry: the menu's row held calls this many times a second. In the zone, its floor too, all that
## is new, and the whole toy has to be over it.
func shifted(old_lift: float) -> void:
	var bent := {}
	var here := {}
	for b: Body in balls + cubes:
		here[_name(b)] = b
		var least := absf(b.l)
		# (which way was up goes along: by the radius and across it, which turn, it is not the same numbers)
		var vecs := _carried(b) + ([(b as Cube).up] if b is Cube else [])
		var at := space.shifted(b.l, b.n, vecs, old_lift)
		if b is Cube:
			(b as Cube).up = at[2].pop_back()
		_place(b, at)
		least = minf(least, absf(b.l))
		if least < space.L + 2.0 * _size(b):
			bent[b] = true
			if _sunk(b):
				settle(b, 0.02 * SLOP)
		elif b is Cube:
			(b as Cube).rest = (b as Cube).rest.map(func(r: Array) -> Array:
				return [r[0]] + space.shifted(r[1], r[2], r[3], old_lift))
	_disturb(bent, here)


## Whether b is deeper in the floor than resting contacts leave it.
func _sunk(b: Body) -> bool:
	if b is Ball:
		return space.sphere_depth(b.l, b.n, b.radius) > SLOP
	return _floor_support(b.half, box4(b)).any(func(at: Array) -> bool: return at[1] < -SLOP)


## Bring the entire toy above the floor, carrying its velocity and axes, no higher than it has to be by more than tol.
func settle(b: Body, tol := 1e-7) -> void:
	if b is Ball:
		_place(b, space.above_floor_sphere(b.l, b.n, _carried(b), b.radius, tol))
	else:
		var fits := func(at: Array) -> bool:
			var box := _box_at(at[0], at[1], at[2].slice(1))
			return _floor_support(b.half, box).is_empty()
		_place(b, space.above_floor(b.l, b.n, _carried(b), 2.0 * b.half, fits, tol))


## Contact after a free step from before = [l, n, U, still]. Friction
## holds a resting ball along the floor. In that case project the start
## of the step onto the contact surface, otherwise project the end.
func _floor(b: Ball, before: Array) -> void:
	b.still = 0.0
	if space.height(b.l, b.n) >= b.radius:
		return
	var contact := space.floor_contact(b.l, b.n)
	if contact[0] >= b.radius:
		return
	var N: Vector4 = contact[1].normalized()
	var vn := b.U.dot(N)
	var tangent := b.U - vn * N
	var speed := tangent.length()
	var weight := GRAVITY * maxf(space.potential_grad(b.l, b.n).dot(N), 0.0)
	var stop := (ROLLING_RESISTANCE * weight + ROLLING_DRAG * speed) * DT
	var still := 0.0
	if vn <= 0.0 and speed <= stop and before[2].length() < 1e-6:
		b.l = before[0]
		b.n = before[1]
		b.U = Vector4.ZERO
		still = before[3] + DT
		contact = space.floor_contact(b.l, b.n)
	else:
		if vn < 0.0:
			vn = -RESTITUTION_FLOOR * vn if vn <= -0.6 else 0.0
		b.U = vn * N + (tangent * (1.0 - stop / speed) if speed > stop else Vector4.ZERO)

	# The chord's gradient g gives the normal displacement for either sign
	# of the gap. A hand can have left the centre less than a radius up.
	var g: Vector4 = contact[1]
	var scale := g.length()
	if scale >= 1e-6:
		var shift: float = (b.radius - contact[0]) / scale
		_move(b, signf(shift) * g, absf(shift))
	b.still = still


func _statics(b: Ball) -> void:
	var l: float = b.l
	if absf(l) < space.L:
		return                               # static objects live in the flat universes only
	var side := signf(l)
	var x := space.chart_position(l, b.n)
	var rad: float = b.radius
	var normal := Vector3.ZERO
	var depth := 0.0
	var spheres: Array = scene["spheres_A"] if side > 0.0 else scene["spheres_B"]
	for s in spheres:
		var d := x - Vector3(s[0], s[1], s[2])
		var pen: float = s[3] + rad - d.length()
		if pen > depth:
			depth = pen
			normal = d.normalized()
	if side > 0.0:
		for p in scene["pillars_A"]:
			# closest point of a solid vertical cylinder (radius p[2], height p[3])
			var cxy := Vector2(x.x - p[0], x.y - p[1]).limit_length(p[2]) + Vector2(p[0], p[1])
			var q := Vector3(cxy.x, cxy.y, clampf(x.z, 0.0, p[3]))
			var d := x - q
			var pen: float = rad - d.length()
			if pen > depth and d.length() > 1e-6:
				depth = pen
				normal = d.normalized()
	else:
		for bx in scene["boxes_B"]:
			var c := Vector3(bx[0], bx[1], bx[2])
			var hs := Vector3(bx[3], bx[3], bx[3])
			var q := x.clamp(c - hs, c + hs)
			var d := x - q
			var pen: float = rad - d.length()
			if pen > depth and d.length() > 1e-6:
				depth = pen
				normal = d.normalized()
	var cx := space.wall_offset(x)
	var cr := cx.length()
	if cr > WORLD_RADIUS - rad:
		var pen := cr - (WORLD_RADIUS - rad)
		if pen > depth:
			depth = pen
			normal = -cx / cr
	if depth <= 0.0:
		return
	var N := WormholeSpace.vector_from_chart(side, b.n, normal)
	var U: Vector4 = b.U
	var vn := U.dot(N)
	if vn < 0.0:
		U -= (1.0 + RESTITUTION_BALL) * vn * N
	b.U = U
	_move(b, N, depth)


func _pair(a: Ball, b: Ball, e: float) -> void:
	var Ea := space.embed(a.l, a.n)
	var Eb := space.embed(b.l, b.n)
	var D := Eb - Ea
	var dist := D.length()
	var pen: float = a.radius + b.radius - dist
	if pen <= 0.0 or dist < 1e-6 or (a.held != &"" and b.held != &""):
		return                               # two held balls: the hands place both
	var Na := space.project(a.l, a.n, D).normalized()      # at a, toward b
	var Nb := space.project(b.l, b.n, -D).normalized()     # at b, toward a
	var ma: float = pow(a.radius, 3.0) if a.held == &"" else KINEMATIC
	var mb: float = pow(b.radius, 3.0) if b.held == &"" else KINEMATIC
	if a.held != &"" or b.held != &"":
		e = RESTITUTION_KINEMATIC
	var Ua: Vector4 = a.U
	var Ub: Vector4 = b.U
	var approach := Ua.dot(Na) + Ub.dot(Nb)
	if approach > 0.0:
		var j := (1.0 + e) * approach / (1.0 / ma + 1.0 / mb)
		a.U = Ua - (j / ma) * Na
		b.U = Ub - (j / mb) * Nb
	var wa := mb / (ma + mb)
	if a.held == &"":
		_move(a, -Na, pen * wa)
	if b.held == &"":
		_move(b, -Nb, pen * (1.0 - wa))


## A hand (kinematic sphere) pushing a free ball.
func _push(b: Ball, hand: Ball) -> void:
	if b.ghost != &"" and b.ghost == hand.held:
		return
	var Eb := space.embed(b.l, b.n)
	var Eh := space.embed(hand.l, hand.n)
	var D := Eb - Eh
	var dist := D.length()
	var pen: float = b.radius + hand.radius - dist
	if pen <= 0.0 or dist < 1e-6:
		return
	var Nb := space.project(b.l, b.n, D).normalized()      # at the ball, away from the hand
	var Nh := space.project(hand.l, hand.n, D).normalized()
	var Ub: Vector4 = b.U
	var rel: float = hand.U.dot(Nh) - Ub.dot(Nb)
	if rel > 0.0:
		b.U = Ub + (1.0 + RESTITUTION_KINEMATIC) * rel * Nb
	_move(b, Nb, pen)


## A toy just let go is not pushed by the hand that let it go while they touch: the hand held it
## touching or inside, and set down gently it would be pushed away at once. Nor for PARTED after that: the hand
## that opens is still on its way, and would brush the toy that slips from it. From then on they
## meet as any other hand and toy.
func _part(hands: Array[Ball]) -> void:
	for list: Array in [balls, cubes]:
		for b: Body in list:
			if b.ghost == &"":
				continue
			b.apart += DT
			for hand in hands:
				if hand.held == b.ghost and distance_to(b, space.embed(hand.l, hand.n)) < hand.radius + 0.01:
					b.apart = 0.0
			if b.apart > PARTED:
				b.ghost = &""


## How far toy b is above what it would land on straight below, the floor, another toy or a static object,
## for the log: a cube and what it meets as balls. In the curved zone only the floor counts.
func above(b: Body) -> float:
	var size := _size(b)
	var out := space.height(b.l, b.n) - size
	if absf(b.l) < space.L:
		return out
	var side := signf(b.l)
	var x := space.chart_position(b.l, b.n)
	var round_things := []                     # [centre, radius]
	for d: Body in balls + cubes:
		if d != b and d.l * side > space.L:
			round_things.append([space.chart_position(d.l, d.n), _size(d)])
	for s in scene["spheres_A"] if side > 0.0 else scene["spheres_B"]:
		round_things.append([Vector3(s[0], s[1], s[2]), s[3]])
	for s in round_things:
		var d: Vector3 = x - s[0]
		var reach: float = s[1] + size
		var off := Vector2(d.x, d.y).length()
		if off < reach and d.z > 0.0:
			out = minf(out, d.z - sqrt(reach * reach - off * off))
	for p in scene["pillars_A"] if side > 0.0 else []:
		if Vector2(x.x - p[0], x.y - p[1]).length() < p[2]:
			out = minf(out, x.z - size - p[3])
	for q in scene["boxes_B"] if side < 0.0 else []:
		if maxf(absf(x.x - q[0]), absf(x.y - q[1])) < q[3]:
			out = minf(out, x.z - size - q[2] - q[3])
	return out


static func _size(b: Body) -> float:
	return (b as Ball).radius if b is Ball else (b as Cube).half


## A push of b along dir by dist; a ball pushed wakes (a cube's sleep is the contacts' solver's).
func _move(b: Body, dir: Vector4, dist: float) -> void:
	if dist <= 0.0 or dir.length() < 1e-9:
		return
	if b is Ball:
		b.still = 0.0
	var carried := _carried(b)
	var res: Array
	if dist < 0.005:
		res = space.nudge(b.l, b.n, dir.normalized() * dist, carried)
	else:
		res = space.geodesic(b.l, b.n, dir.normalized(), dist, carried)
	_place(b, res)


static func _carried(b: Body) -> Array:
	return [b.U] + b.F if b is Cube else [b.U]


func _place(b: Body, res: Array) -> void:
	b.l = res[0]
	b.n = res[1]
	b.U = res[2][0]
	if b is Cube:
		b.F = WormholeSpace.orthonormalize(res[2].slice(1))


# ---------------------------------------------------------------- cubes

const SLOP := 0.0005                 # overlap left after the position correction (m)
# below this speed (m/s) and spin (rad/s) for SLEEP_TIME (s) a cube falls asleep. At three times as
# much one that starts to tip over an edge may stop halfway.
const SLEEP_SPEED := 0.01
const SLEEP_SPIN := 0.02
const SLEEP_TIME := 0.4
const EDGE := 0.1                    # rad: a cube's centre this near the edge of its supports may tip (_stands)
const CORNERS := [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1),
		Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(-1, 1, 1), Vector3(1, 1, 1)]
# corners and edge midpoints of the unit cube: the points tested against other boxes
const SAMPLES := [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1),
		Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(-1, 1, 1), Vector3(1, 1, 1),
		Vector3(0, -1, -1), Vector3(0, 1, -1), Vector3(0, -1, 1), Vector3(0, 1, 1),
		Vector3(-1, 0, -1), Vector3(1, 0, -1), Vector3(-1, 0, 1), Vector3(1, 0, 1),
		Vector3(-1, -1, 0), Vector3(1, -1, 0), Vector3(-1, 1, 0), Vector3(1, 1, 0)]


## Same density as the balls (whose mass is radius^3).
static func cube_mass(c: Cube) -> float:
	return 6.0 / PI * pow(c.half, 3.0)


static func cube_inertia(c: Cube) -> float:
	return 2.0 / 3.0 * cube_mass(c) * c.half * c.half


## Body coordinates of a tangent vector at the cube's centre, and back.
static func to_body(F: Array, V: Vector4) -> Vector3:
	return Vector3(V.dot(F[0]), V.dot(F[1]), V.dot(F[2]))


static func from_body(F: Array, v: Vector3) -> Vector4:
	return v.x * F[0] + v.y * F[1] + v.z * F[2]


## The cube's box in R^4: [centre, E1, E2, E3, E4].
func box4(c: Cube) -> Array:
	return _box_at(c.l, c.n, c.F)


func _box_at(l: float, n: Vector3, F: Array) -> Array:
	return [space.embed(l, n), space.embed_vector(l, n, F[0]), space.embed_vector(l, n, F[1]),
			space.embed_vector(l, n, F[2]), space.normal4(l, n)]


## Free motion: the centre moves as a ball does, the axes are transported along and turn by w.
func _integrate_cube(c: Cube) -> void:
	var k := drag(c)
	var s := space.dynamics_step(c.l, c.n, _air(c.U, k, 0.5 * DT), DT, GRAVITY, c.F)
	c.l = s[0]
	c.n = s[1]
	c.U = _air(s[2], k, 0.5 * DT)
	var F: Array = s[3]
	var w: Vector3 = c.w
	var rate := w.length()
	if rate > 1e-9:
		var R := Basis(w / rate, rate * DT)
		F = [from_body(F, R.x), from_body(F, R.y), from_body(F, R.z)]
	c.F = WormholeSpace.orthonormalize(F)


## A contact pushes cube a along na at its point ra, and b (a ball, cube or hand; null for the
## floor and static objects) along nb at rb. Three directions: the normal, then two tangents
## for friction, carried over from a to b through R^4. Per direction the arms r x d in body
## coordinates and the effective inverse mass are kept, so the solver only takes dot products.
class Contact:
	var a: Cube
	var b: Body                          # null: the floor or a static object
	var bc: Cube                         # b if it is a cube, else null
	var da: Array[Vector4] = []
	var db: Array[Vector4] = []
	var ra := Vector3.ZERO               # the contact in a's and in b's body coordinates
	var rb := Vector3.ZERO
	var arm_a: Array[Vector3] = []
	var arm_b: Array[Vector3] = []
	var k: Array[float] = []
	var ima := 0.0                       # inverse mass and inverse moment of inertia of a and b
	var iia := 0.0
	var imb := 0.0
	var iib := 0.0
	var pen := 0.0
	var mu := 0.0
	var target := 0.0
	var jn := 0.0
	var jt := Vector2.ZERO
	var group := ""

	func speed(i: int) -> float:
		var v := a.U.dot(da[i]) + a.w.dot(arm_a[i])
		if b:
			v += b.U.dot(db[i])
			if bc:
				v += bc.w.dot(arm_b[i])
		return v

	func push(i: int, j: float) -> void:
		if ima > 0.0:
			a.U += (j * ima) * da[i]
			a.w += (j * iia) * arm_a[i]
		if imb > 0.0:
			b.U += (j * imb) * db[i]
			if bc:
				bc.w += (j * iib) * arm_b[i]


## Inverse mass and inverse moment of inertia; 0 for the floor, statics, hands, held things and
## sleeping cubes (a sleeping ball takes an impulse, which wakes it).
func _inverse_mass(b: Body) -> Vector2:
	if b == null or b.held != &"":
		return Vector2.ZERO
	if b is Cube:
		var c := b as Cube
		if asleep(c):
			return Vector2.ZERO
		return Vector2(1.0 / cube_mass(c), 1.0 / cube_inertia(c))
	return Vector2(1.0 / pow((b as Ball).radius, 3.0), 0.0)


## The unit normal na at a's centre and two unit tangents orthogonal to it:
## [as tangent vectors, in a's body coordinates].
static func _directions(a: Cube, na: Vector4) -> Array:
	var F: Array = a.F
	var nbody := to_body(F, na)
	var ax := Vector3.RIGHT if absf(nbody.x) < 0.6 else Vector3.UP
	var t1 := (ax - ax.dot(nbody) * nbody).normalized()
	var t2 := nbody.cross(t1)
	return [[na, from_body(F, t1), from_body(F, t2)], [nbody, t1, t2]]


func _contact(a: Cube, ra: Vector3, na: Vector4, b: Body, rb: Vector3, nb: Vector4,
		pen: float, mu: float, e: float, group: String, dirs: Array = []) -> Contact:
	var ct := Contact.new()
	ct.a = a
	ct.ra = ra
	ct.rb = rb
	ct.pen = pen
	ct.mu = mu
	ct.group = group
	var ma := _inverse_mass(a)
	ct.ima = ma.x
	ct.iia = ma.y
	if dirs.is_empty():
		dirs = _directions(a, na)
	ct.da.assign(dirs[0])
	for d: Vector3 in dirs[1]:
		ct.arm_a.append(ra.cross(d))
	if b != null:
		ct.b = b
		ct.bc = b as Cube
		var mb := _inverse_mass(b)
		ct.imb = mb.x
		ct.iib = mb.y
		ct.db = [nb, Vector4.ZERO, Vector4.ZERO]
		if mu > 0.0:
			for i in [1, 2]:
				var T := space.embed_vector(a.l, a.n, ct.da[i])
				ct.db[i] = -space.project(b.l, b.n, T).normalized()
		for d in ct.db:
			ct.arm_b.append(rb.cross(to_body(ct.bc.F, d)) if ct.bc else Vector3.ZERO)
	for i in 3:
		var kk := ct.ima + ct.iia * ct.arm_a[i].length_squared()
		if b != null:
			kk += ct.imb + ct.iib * ct.arm_b[i].length_squared()
		ct.k.append(kk)
	var vs := ct.speed(0)
	ct.target = -e * vs if vs < -BOUNCE_SPEED else 0.0
	return ct


## One displacement per contact group (the floor under a cube, a pair of bodies).
static func _deepest(contacts: Array[Contact]) -> Array:
	var deepest := {}
	for ct in contacts:
		if not deepest.has(ct.group) or ct.pen > deepest[ct.group].pen:
			deepest[ct.group] = ct
	return deepest.values()


## Contacts of every cube that is awake or touched.
func _find_contacts(hands: Array[Ball]) -> Array[Contact]:
	var contacts: Array[Contact] = []
	var boxes := []
	for c in cubes:
		boxes.append(box4(c))
	for i in cubes.size():
		var c := cubes[i]
		var free: bool = c.held == &""
		if free and not asleep(c):
			_floor_contacts(c, boxes[i], c.id + " floor", contacts)
			_static_contacts(c, c.id + " statics", contacts)
		for j in balls.size():
			if (free or balls[j].held == &"") and not (asleep(c) and asleep(balls[j])):
				_ball_contacts(c, boxes[i], balls[j], RESTITUTION_CUBE, c.id + " " + balls[j].id, contacts)
		if free:
			for j in hands.size():
				if c.ghost == &"" or c.ghost != hands[j].held:
					_ball_contacts(c, boxes[i], hands[j], RESTITUTION_CUBE, c.id + " " + _name(hands[j]), contacts)
		for j in range(i + 1, cubes.size()):
			if asleep(c) and asleep(cubes[j]):
				continue
			if (boxes[i][0] - boxes[j][0]).length() < 2.0 * (c.half + cubes[j].half):
				_cube_contacts(c, boxes[i], cubes[j], boxes[j], c.id + " " + cubes[j].id, contacts)
	return contacts


## A substep of the cubes' contacts.
func _solve_cubes(hands: Array[Ball]) -> void:
	# those that wake on the way stand on the floor and touch each other too: once more with them
	var contacts: Array[Contact]
	_woke = true
	while _woke:
		_woke = false
		contacts = _find_contacts(hands)
	if not contacts.is_empty():
		_solve(contacts)
	else:
		pushes = {}
	_fall_asleep(contacts)


## Sequential impulses on the contacts, then the overlaps are pushed apart.
func _solve(contacts: Array[Contact]) -> void:
	# Go on from the last substep's impulses. The iterations are too few to carry the weight of a
	# stack down to the floor from nothing: three cubes trembled, crept and never slept, six fell.
	for ct in contacts:
		if ct.k[0] <= 0.0:
			continue
		for e: Array in pushes.get(ct.group, []):
			if e[0] == ct.a.id and ct.ra.distance_to(e[1]) < SAME_POINT * ct.a.half:
				ct.jn = e[2]
				ct.jt = e[3]
				ct.push(0, ct.jn)
				if ct.mu > 0.0:
					ct.push(1, ct.jt.x)
					ct.push(2, ct.jt.y)
				break
	for _it in ITERATIONS:
		var change := 0.0
		for ct in contacts:
			if ct.k[0] <= 0.0:
				continue                     # both held (or asleep): nothing to push
			var jn := maxf(ct.jn + (ct.target - ct.speed(0)) / ct.k[0], 0.0)
			change = maxf(change, absf(jn - ct.jn) * ct.k[0])
			ct.push(0, jn - ct.jn)
			ct.jn = jn
			if ct.mu <= 0.0 or (jn <= 0.0 and ct.jt == Vector2.ZERO):
				continue
			var jt := ct.jt - Vector2(ct.speed(1) / ct.k[1], ct.speed(2) / ct.k[2])
			var lim := ct.mu * jn
			if jt.length() > lim:
				jt *= lim / jt.length()
			change = maxf(change, (jt - ct.jt).length() * ct.k[1])
			ct.push(1, jt.x - ct.jt.x)
			ct.push(2, jt.y - ct.jt.y)
			ct.jt = jt
		if change < SOLVED:
			break
	# What carries more than all the toys weigh is a hit. It is over, and going on from it would throw
	# the cubes apart.
	var weight := 0.0
	for c in cubes:
		weight += cube_mass(c) * GRAVITY * DT
	for b in balls:
		weight += pow(b.radius, 3.0) * GRAVITY * DT
	pushes = {}
	for ct in contacts:
		if ct.jn > 0.0 and ct.jn < weight:
			pushes.get_or_add(ct.group, []).append([ct.a.id, ct.ra, ct.jn, ct.jt])
	for ct: Contact in _deepest(contacts):
		var depth: float = ct.pen - SLOP
		var mass_sum := ct.ima + ct.imb
		if depth <= 0.0 or mass_sum <= 0.0:
			continue
		if ct.ima > 0.0:
			_move(ct.a, ct.da[0], depth * ct.ima / mass_sum)
		if ct.imb > 0.0:
			_move(ct.b, ct.db[0], depth * ct.imb / mass_sum)


## Cubes that have hardly moved for SLEEP_TIME stop being simulated, those that touch each other
## together: one still settling would soon wake the rest. One that nothing touches is not at rest,
## however slow it is (nearly weightless in the middle of a long throat).
func _fall_asleep(contacts: Array[Contact]) -> void:
	var touching := {}
	for c in cubes:
		if c.held != &"":
			c.still = 0.0                 # let go, it falls at once
		elif not asleep(c):
			c.still = c.still + DT if c.U.length() < SLEEP_SPEED and c.w.length() < SLEEP_SPIN else 0.0
			if c.still == DT:
				c.up = _up(c)
			if c.still > SLEEP_TIME:
				c.still = SLEEP_TIME       # ready, but awake until the others are too
				touching[c] = {}
	if touching.is_empty():
		return
	for ct in contacts:
		if touching.has(ct.a):
			touching[ct.a][ct.b] = true
		if touching.has(ct.b):
			touching[ct.b][ct.a] = true
	var again := true
	while again:
		again = false
		for c: Cube in touching.keys():
			var settled: bool = not touching[c].is_empty()
			for b: Body in touching[c]:
				settled = settled and (not b is Cube or b.held != &"" or asleep(b) or touching.has(b))
			if not settled:
				touching.erase(c)
				again = true
	for c: Cube in touching:
		c.still += DT
		c.U = Vector4.ZERO
		c.w = Vector3.ZERO
		c.rest = []
		for b: Body in touching[c]:
			if b:                         # the floor and static objects never leave
				c.rest.append(_spot(b))


# A sleeping cube stays asleep while what touched it when it fell asleep is where it was and nothing
# else touches it. Both are read off the world in each substep. A support can be taken or pulled by
# a hand, pushed, removed as the oldest toy or lost with a hand's tracking, and a rule that waits to
# be told of each leaves cubes hanging in the air. The neighbours' speed cannot be the sign: gravity
# gives even a cube at rest 5 cm/s before its contacts take it back.

## What a cube remembers a body by: a toy's id, a hand's tracker.
static func _name(b: Body) -> String:
	return b.id if b.id != "" else String(b.held)


static func _spot(b: Body) -> Array:
	return [_name(b), b.l, b.n, (b as Cube).F if b is Cube else []]


## Wakes the sleeping cubes that lost what held them, before the substep moves anything. Those that
## rest on one that starts to fall lose it too, so a stack falls together and not from below up.
## here: the bodies by name, filled when first needed (they are the same in all of a step).
func _wake_unsupported(hands: Array[Ball], here: Dictionary) -> void:
	var fell := {}
	var again := true
	while again:
		again = false
		for c in cubes:
			if c.rest.is_empty() or not asleep(c):
				continue
			if here.is_empty():
				for list: Array in [balls, cubes, hands]:
					for b: Body in list:
						here[_name(b)] = b
			var kept := []
			for r: Array in c.rest:
				var b: Body = here.get(r[0])
				if b and not fell.has(b) and not _moved(b, r):
					kept.append(r)
			if kept.size() == c.rest.size():
				continue
			if _stands(c, kept, here):
				c.rest = kept
			else:
				c.still = 0.0
				fell[c] = true
				again = true


## Whether b, a cube's corners too, is off the spot r (_spot) by more than resting contacts leave.
func _moved(b: Body, r: Array) -> bool:
	var c := b as Cube
	if b.l == r[1] and b.n == r[2] and (c == null or c.F == r[3]):
		return false
	var far := (space.embed(b.l, b.n) - space.embed(r[1], r[2])).length()
	if c:
		var turn := 0.0
		for i in 3:
			turn = maxf(turn, (c.F[i] - r[3][i]).length())
		far += 1.7321 * c.half * turn
	return far > SLOP


## Against gravity at b, a unit vector.
func _up(b: Body) -> Vector4:
	return space.potential_grad(b.l, b.n).normalized()


## Whether sleeping cube c surely stays as it is on the floor, static objects and only these of the
## bodies that touch it (kept, of its rest): all of them are under it and on every side of its
## centre. So a cube taken off it or from beside it does not wake it. With a load, a lean or a round
## support left, only the solver can tell.
func _stands(c: Cube, kept: Array, here: Dictionary) -> bool:
	var contacts: Array[Contact] = []
	var box := box4(c)
	_floor_contacts(c, box, "", contacts)
	_static_contacts(c, "", contacts)
	for r: Array in kept:
		var b := here.get(r[0]) as Cube
		if b == null:
			return false
		_cube_contacts(c, box, b, box4(b), "", contacts)
	var up := _up(c)
	var level: Array = _directions(c, up)[1]
	var around: Array[float] = []
	for ct in contacts:
		var own := ct.a == c
		if (ct.da[0] if own else ct.db[0]).dot(up) * sqrt(1.0 + FRICTION_CUBE * FRICTION_CUBE) < 1.0:
			return false                         # steeper than friction holds
		var at := ct.ra if own else ct.rb
		around.append(atan2(at.dot(level[2]), at.dot(level[1])))
	if around.is_empty():
		return false
	around.sort()
	var gap := around[0] + TAU - around[-1]
	for i in range(1, around.size()):
		gap = maxf(gap, around[i] - around[i - 1])
	return gap < PI - EDGE


## Wakes sleeping cube c when b touches it that did not when it fell asleep.
func _wake(c: Cube, b: Body) -> void:
	if not asleep(c) or asleep(b):
		return
	var name := _name(b)
	for r: Array in c.rest:
		if r[0] == name:
			return
	_woke = true
	_rouse(c)


## Wakes b, and with a sleeping cube all that touch it: a hit goes on through them, and a load down to
## the floor. Asleep they would be a wall.
func _rouse(b: Body) -> void:
	var up: Array[Body] = [b]
	while not up.is_empty():
		var one: Body = up.pop_back()
		var slept := asleep(one)
		one.still = 0.0
		if slept and one is Cube:
			for r: Array in (one as Cube).rest:
				for d in cubes:
					if d.id == r[0] and asleep(d):
						up.append(d)


## The cut of the box is a graph in body coordinates p. Follow the
## fourth axis N from C + E p to hit the space at X = C + E p + t N.
## If M is the normal at X then M·dX = 0, so the height's derivative
## on the box is Eᵀ (vertical - M N.z/(M·N)).
func _on_box(box: Array, p: Vector3) -> Array:
	var N: Vector4 = box[4]
	var P: Vector4 = box[0] + p.x * box[1] + p.y * box[2] + p.z * box[3]
	var t := 0.0
	var D := Vector4(0.0, 0.0, 1.0, 0.0)
	if N.z != 0.0:
		# Newton along N. The derivative of signed distance is M·N.
		for _it in 4:
			var X := P + t * N
			var q := space.point_of(X)
			var M := space.normal4(q[0], q[1])
			var off := space.off_surface(X)
			var den := N.dot(M)
			t -= off / den
			D = Vector4(0.0, 0.0, 1.0, 0.0) - M * (N.z / den)
			if absf(off) < 1e-6:
				break
	return [p, P.z + space.lift + t * N.z, t, D]


## Minimise the actual height over the box, starting from each corner.
## Its linear part attains its minimum at a corner. The curved part can
## put the support inside an edge or face. Descend on the box, taking
## the reciprocal positive curvature as the first step scale. Halving
## gives descent across a join or when the graph is steep. Coincident
## supports give one impulse, separated supports can resist a torque.
func _floor_support(a: float, box: Array) -> Array:
	var points := []
	var N: Vector4 = box[4]
	var H: float = box[0].z + space.lift
	if H >= 2.0 * a:
		return points
	var curve := absf(N.z) / (space.rho0 if N.z > 0.0 else space.fillet)
	var extent := Vector3.ONE * a
	var z := Vector3(box[1].z, box[2].z, box[3].z)
	# The normal turns by at most asin(|p| / R), R the least
	# curvature radius. Thus if |E.z| exceeds |N.z| tan(turn), the
	# derivative along E cannot change sign. Only the downhill face
	# can minimise height. Keep all penetrating corners for impulses.
	var R := minf(space.rho0, space.fillet)
	var span := R * R - 3.0 * a * a
	var tilt := 3.0 * a * a * N.z * N.z
	for s: Vector3 in CORNERS:
		var p := a * s
		if H + z.dot(p) >= a * absf(N.z):
			var uphill := (s * z).max(Vector3.ZERO)
			var peak := uphill[uphill.max_axis_index()]
			if curve == 0.0 or peak * peak * span > tilt:
				continue
		var at := _on_box(box, p)
		var scale := 1.0 / curve if curve > 0.0 else 0.0
		while scale > 0.0:
			var D: Vector4 = at[3]
			var g := Vector3(D.dot(box[1]), D.dot(box[2]), D.dot(box[3]))
			var q := (p - scale * g).clamp(-extent, extent)
			var gain := g.dot(p - q)
			if gain <= SLOP * 0.01:
				break
			var trial := _on_box(box, q)
			if trial[1] > at[1] - 0.25 * gain:
				scale *= 0.5
				continue
			p = q
			at = trial
		if at[1] < 0.0:
			var unique := true
			for other: Array in points:
				if p.distance_to(other[0]) < SLOP:
					unique = false
					break
			if unique:
				points.append(at)
	return points


## For a displacement d of the centre its parallel-transported arm
## changes only along N. The support moves by d + t*dN plus the multiple
## of N which keeps it tangent at the contact. Thus apply I + t*dN to
## the projected vertical. The principal rates of N are 1/R on the arc
## (zero elsewhere) and -w'/r on the angular sphere.
func _floor_contacts(c: Cube, box: Array, group: String, contacts: Array[Contact]) -> void:
	var k := -space.dw(c.l) / space.r(c.l)
	var kl := 1.0 / space.fillet if space.Lc < absf(c.l) and absf(c.l) < space.L else 0.0
	for pt: Array in _floor_support(c.half, box):
		var g := space.project(c.l, c.n, pt[3])
		var t: float = pt[2]
		var angular := 1.0 + t * k
		g *= Vector4(1.0 + t * kl, angular, angular, angular)
		var gl := g.length()
		if gl > 0.0:
			contacts.append(_contact(c, pt[0], g / gl, null, Vector3.ZERO, Vector4.ZERO, -pt[1] / gl,
					FRICTION_CUBE, RESTITUTION_CUBE, group))


## The static objects of the flat universes and the world's wall, in
## chart coordinates.
func _static_contacts(c: Cube, group: String, contacts: Array[Contact]) -> void:
	var l: float = c.l
	if absf(l) < space.L:
		return
	var side := signf(l)
	var n: Vector3 = c.n
	var x := space.chart_position(l, n)
	var a: float = c.half
	var F: Array = c.F
	var f: Array[Vector3] = [WormholeSpace.vector_to_chart(side, n, F[0]),
			WormholeSpace.vector_to_chart(side, n, F[1]), WormholeSpace.vector_to_chart(side, n, F[2])]
	var reach := 1.7321 * a
	var found := []         # [body point, chart normal pushing the cube out, depth]
	var spheres: Array = scene["spheres_A"] if side > 0.0 else scene["spheres_B"]
	for s in spheres:
		# the point of the cube closest to the sphere's centre
		var S := Vector3(s[0], s[1], s[2])
		var d := S - x
		if d.length() > s[3] + reach:
			continue
		var q := Vector3(clampf(d.dot(f[0]), -a, a), clampf(d.dot(f[1]), -a, a), clampf(d.dot(f[2]), -a, a))
		var D := x + q.x * f[0] + q.y * f[1] + q.z * f[2] - S
		if D.length() < s[3] and D.length() > 1e-6:
			found.append([q, D.normalized(), s[3] - D.length()])
	if side > 0.0:
		for p in scene["pillars_A"]:
			if Vector2(x.x - p[0], x.y - p[1]).length() > p[2] + reach or x.z - reach > p[3]:
				continue
			# closest points of the cube and the pillar's axis, by alternating projections
			var A := Vector3(p[0], p[1], clampf(x.z, 0.0, p[3]))
			var q := Vector3.ZERO
			for _it in 6:
				var d := A - x
				q = Vector3(clampf(d.dot(f[0]), -a, a), clampf(d.dot(f[1]), -a, a), clampf(d.dot(f[2]), -a, a))
				A.z = clampf((x + q.x * f[0] + q.y * f[1] + q.z * f[2]).z, 0.0, p[3])
			var D := x + q.x * f[0] + q.y * f[1] + q.z * f[2] - A
			if D.length() < p[2] and D.length() > 1e-6:
				found.append([q, D.normalized(), p[2] - D.length()])
	else:
		for bx in scene["boxes_B"]:
			var C := Vector3(bx[0], bx[1], bx[2])
			var hs: float = bx[3]
			if (x - C).length() > 1.7321 * hs + reach:
				continue
			for s: Vector3 in SAMPLES:          # the cube's points inside the box
				var d := x + a * (s.x * f[0] + s.y * f[1] + s.z * f[2]) - C
				var o := Vector3(hs - absf(d.x), hs - absf(d.y), hs - absf(d.z))
				if o.x > 0.0 and o.y > 0.0 and o.z > 0.0:
					var k := o.min_axis_index()
					var nrm := Vector3.ZERO
					nrm[k] = signf(d[k])
					found.append([a * s, nrm, o[k]])
			for s: Vector3 in CORNERS:          # the box's corners inside the cube
				var d := C + hs * s - x
				var q := Vector3(d.dot(f[0]), d.dot(f[1]), d.dot(f[2]))
				var o := Vector3(a - absf(q.x), a - absf(q.y), a - absf(q.z))
				if o.x > 0.0 and o.y > 0.0 and o.z > 0.0:
					var k := o.min_axis_index()
					found.append([q, -signf(q[k]) * f[k], o[k]])
	var cx := space.wall_offset(x)
	if cx.length() > WORLD_RADIUS - reach:
		for s: Vector3 in CORNERS:
			var P := space.wall_offset(x + a * (s.x * f[0] + s.y * f[1] + s.z * f[2]))
			if P.length() > WORLD_RADIUS:
				found.append([a * s, -P.normalized(), P.length() - WORLD_RADIUS])
	for h in found:
		contacts.append(_contact(c, h[0], WormholeSpace.vector_from_chart(side, n, h[1]), null,
				Vector3.ZERO, Vector4.ZERO, h[2], FRICTION_CUBE, RESTITUTION_CUBE, group))


## A ball (or a hand) against the cube: the point of the box closest to the ball's centre, in R^4. A free ball
## whose centre is inside goes out by the nearest face: as a floor closes the throat, it takes all the toys that lie there
## to one place. (Not one that a hand places: there the cube alone would have to leave, by as much at a stroke.)
func _ball_contacts(c: Cube, box: Array, b: Ball, e: float, group: String, contacts: Array[Contact]) -> void:
	var B := space.embed(b.l, b.n)
	var C: Vector4 = box[0]
	var d := B - C
	var rad: float = b.radius
	var a: float = c.half
	if d.length() > rad + 2.0 * a:
		return
	var q := Vector4(clampf(d.dot(box[1]), -a, a), clampf(d.dot(box[2]), -a, a),
			clampf(d.dot(box[3]), -a, a), clampf(d.dot(box[4]), -a, a))
	var D: Vector4 = B - (C + q.x * box[1] + q.y * box[2] + q.z * box[3] + q.w * box[4])
	var dist := D.length()
	var at := Vector3(q.x, q.y, q.z)
	if dist < 1e-6:
		if b.held != &"":
			return
		var k := at.abs().max_axis_index()
		var side := -1.0 if at[k] < 0.0 else 1.0
		dist = side * at[k] - a
		at[k] = side * a
		D = side * box[1 + k]
	if dist >= rad:
		return
	_wake(c, b)
	contacts.append(_contact(c, at, space.project(c.l, c.n, -D).normalized(),
			b, Vector3.ZERO, space.project(b.l, b.n, D).normalized(), rad - dist, 0.0, e, group))


## Two cubes part along one direction, the normal of the face that is least deep in the other cube.
## Were it each point's own nearest face, a point resting near an edge would push sideways: a stack
## of equal cubes would tremble, never sleep and shake itself apart.
func _cube_contacts(P: Cube, bp: Array, Q: Cube, bq: Array, group: String, contacts: Array[Contact]) -> void:
	var D: Vector4 = bp[0] - bq[0]
	var way := Vector4.ZERO
	var least := INF
	for box: Array in [bp, bq]:
		for i in [1, 2, 3]:
			var A: Vector4 = box[i]
			var deep := P.half * (absf(A.dot(bp[1])) + absf(A.dot(bp[2])) + absf(A.dot(bp[3]))) \
					+ Q.half * (absf(A.dot(bq[1])) + absf(A.dot(bq[2])) + absf(A.dot(bq[3]))) - absf(A.dot(D))
			if deep < least:
				least = deep
				way = A if A.dot(D) > 0.0 else -A
	_points_in_box(P, bp, Q, bq, way, group, contacts)
	_points_in_box(Q, bq, P, bp, -way, group, contacts)


## Corners and edge midpoints of cube P inside cube Q's box push P out through the face of Q that
## looks most along way.
func _points_in_box(P: Cube, bp: Array, Q: Cube, bq: Array, way: Vector4, group: String, contacts: Array[Contact]) -> void:
	var ap: float = P.half
	var aq: float = Q.half
	var along := Vector3(way.dot(bq[1]), way.dot(bq[2]), way.dot(bq[3]))
	var k := along.abs().max_axis_index()
	var side := signf(along[k])
	var out: Vector4 = side * bq[1 + k]
	for s: Vector3 in SAMPLES:
		var d: Vector4 = bp[0] + ap * (s.x * bp[1] + s.y * bp[2] + s.z * bp[3]) - bq[0]
		if absf(d.dot(bq[4])) >= aq:
			continue
		var q := Vector3(d.dot(bq[1]), d.dot(bq[2]), d.dot(bq[3]))
		if absf(q.x) >= aq or absf(q.y) >= aq or absf(q.z) >= aq:
			continue
		_wake(P, Q)
		_wake(Q, P)
		contacts.append(_contact(P, ap * s, space.project(P.l, P.n, out).normalized(),
				Q, q, -side * Q.F[k], aq - side * q[k], FRICTION_CUBE, RESTITUTION_CUBE, group))
