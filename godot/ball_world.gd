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
# s: a substep, about. Each frame has as many equal ones as come nearest to it, so they end with the frame, and every
# frame of a rate has the same number: one at 144 Hz. Of a fixed length each fourth frame there had two, moved the
# toys twice as far and took twice as long. No rate of the headset is near the middle between two numbers.
const DT := 1.0 / 170.0
# Limit catch-up work. Dropping excess time lets a single slow frame delay the
# toys without making the following frame late as well.
const MAX_SUBSTEPS := 6
const LONGEST := 1.5 * DT * MAX_SUBSTEPS    # s: the toys move for no longer than this in a frame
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
# The contacts' solver goes round until no speed changes by more than SOLVED (m/s), but solves no more contacts than
# there is time for: so many in a second of the game, 400 in a frame of 144 Hz (tests/length_hold_test.gd). A pile of all
# the toys has some ten rounds then. A stack of four cubes needs more, for its weight to get down through it, and has twenty.
const SOLVES := 400.0 * 144.0
const SOLVED := 1e-4
# What _make_room leaves to the solver: two that the change has brought no deeper into each other than PARTS (m). To part them all
# would come to the same and take a thousand lines of script more (tests/length_hold_test.gd).
# And one for whom there is no free place within LEAP times what it was brought in by, nor as near as it was carried. Without a
# limit a toy went right round its neighbour, up to 1.2 m, for a few millimetres. At 3 one of the densest pile the throat lets out
# is left 17 cm in another, at 6 one leaps by 0.37 m out of a pile as the throat opens (tests/floor_closing_test.gd).
const PARTS := 0.005
const LEAP := 4.0
const SAME_POINT := 0.01             # of a cube's half size: a contact this near one of the last substep is the same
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
var dt := DT                         # s: this substep
# Creation order belongs to a simulation branch, unlike Godot instance IDs.
var births := 0
var events := []
# The forces between the cubes and what they touched in the last substep, by contact group:
# [a's id, the contact's ra, the force along its three directions] each. Made anew each time: scene/frame.gd keeps it as it is.
var pushes := {}
var _shoved := {}                    # m: how far others may have pushed each ball into the floor in this substep (_shove)
var _unsure := {}                    # the cubes whose floor has to be looked at once more in this substep (_over_floor)
var _ground := {}                    # the floor's normal at each ball that touches it in this substep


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

	## All its fields in the order of declaration, a subclass's own first, lists as copies: a row of
	## the scene history (scene/codec.gd). Asking an object for its fields by name takes three times as
	## long, in every frame. tests/history_test.gd finds one that is missing or out of place.
	func values() -> Array:
		return [radius, id, l, n, U, color, held, ghost, apart, still]


class Cube extends Body:
	var F: Array = []                # 3 body axes (tangent vectors)
	var w := Vector3.ZERO            # angular velocity, body coordinates (rad/s)
	var half := 0.0                  # half the edge length
	# what touched it when it fell asleep (_fall_asleep), a _spot each: names and values, as
	# scene/codec.gd stores a body's fields as plain data
	var rest: Array = []
	var up := Vector4.ZERO           # which way was up when it came to rest (_up)
	var slack := 0.0                 # and how far that may turn till it could move, rad, < 0 if not known (_holds)

	## As Ball.values.
	func values() -> Array:
		return [F.duplicate(), w, half, rest.duplicate(), up, slack, id, l, n, U, color, held, ghost, apart, still]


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
## throat (WormholeSpace.carried_l), and the floor under it stays the same but over the cylinder's ends.
## So one asleep sleeps on where gravity leaves it in place (_holds). In the cylinder they come nearer to
## each other or part: a place to remember goes with the cube that remembers it, or it would not notice
## (_moved), and those the change put into each other wake here. The menu's row held changes the length
## in every frame: waking all in the throat each time cost the headset half its frames.
func carry(Lc0: float) -> void:
	for b: Body in balls + cubes:
		var l := b.l
		b.l = space.carried_l(l, Lc0)
		var c := b as Cube
		if c:
			c.rest = c.rest.map(func(r: Array) -> Array: return [r[0], r[1] + b.l - l, r[2], r[3]])
			# (the end beside one that lies on a fillet goes along with it)
			var end := space.Lc - absf(c.l) if absf(c.l) < space.Lc else space.Lc + absf(c.l)
			if end <= 1.7321 * c.half:
				c.slack = -1.0           # another floor under it: what held it need not
	_disturb()
	_met()


## Wakes those of the toys asleep that gravity would move now (_holds).
func _disturb() -> void:
	for b: Body in balls + cubes:
		if asleep(b) and not _holds(b):
			_rouse(b)


## Whether b, asleep, stays where it is in the gravity of a new length. Friction holds a ball as in
## _floor. A cube does until up has turned by its slack. Then it has to stand on the floor by itself (_stands),
## which gives the next slack. If each of those that touch does, they need nothing of each other. A stack does
## not: only the solver can tell.
func _holds(b: Body) -> bool:
	var c := b as Cube
	if not c:
		var g := space.potential_grad(b.l, b.n)
		var N := space.height_grad(b.l, b.n).normalized()
		var weight := g.dot(N)
		return (g - weight * N).length() <= ROLLING_RESISTANCE * weight
	var up := _up(c)
	if (up - c.up).length() <= c.slack:
		return true
	var turn := _stands(c, [], {})
	if turn <= 0.0:
		return false
	c.up = up
	c.slack = turn
	return true


## Wakes the toys asleep that a new throat has put into each other: a shorter cylinder those at its two ends, a floor that moves
## those it takes along by different ways. One that touches another it did not touch before wakes too (_wake). The substeps
## do not look at two asleep.
func _met() -> void:
	var there: Array[Body] = []
	var centres := PackedVector4Array()
	var sizes := PackedFloat64Array()
	for b: Body in balls + cubes:
		if asleep(b):
			there.append(b)
			centres.append(space.embed(b.l, b.n))
			sizes.append(_size(b))
	for i in there.size():
		for j in range(i + 1, there.size()):
			var apart := centres[i].distance_to(centres[j])
			if apart > 1.7321 * (sizes[i] + sizes[j]):
				continue
			var a := there[i]
			var b := there[j]
			var contacts: Array[Contact] = []
			var deep := -INF
			if a is Cube:
				deep = _cube_contacts(a, box4(a), b, box4(b), "", contacts)
			elif b is Cube:
				_ball_contacts(b, box4(b), a, centres[i], "", contacts)
				deep = contacts[0].pen if not contacts.is_empty() else -INF
			else:
				deep = sizes[i] + sizes[j] - apart
			if deep > DEEP:
				_rouse(a)
				_rouse(b)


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
	if delta <= 0.0:
		return
	var count := clampi(roundi(delta / DT), 1, MAX_SUBSTEPS)
	dt = minf(delta, LONGEST) / count
	var here := {}
	for _sub in count:
		_shoved.clear()
		_unsure.clear()
		_ground.clear()
		_part(hands)
		_wake_unsupported(hands, here)
		for b in balls:
			if b.held != &"":
				b.still = 0.0                 # let go, it falls at once
			elif not asleep(b):
				_integrate_ball(b)
		for c in cubes:
			if c.held == &"" and not asleep(c):
				_integrate_cube(c)
		var at := _centres()
		var radii := PackedFloat64Array()
		for b in balls:
			radii.append(b.radius)
		for i in balls.size():
			for j in range(i + 1, balls.size()):
				if at[i].distance_to(at[j]) < radii[i] + radii[j] and not (asleep(balls[i]) and asleep(balls[j])):
					_pair(balls[i], balls[j], RESTITUTION_BALL, at[i], at[j])
					at[i] = space.embed(balls[i].l, balls[i].n)
					at[j] = space.embed(balls[j].l, balls[j].n)
		for hand in hands:
			var center := space.embed(hand.l, hand.n)
			var reach := hand.radius
			for i in balls.size():
				if at[i].distance_to(center) < radii[i] + reach and balls[i].held == &"":
					_push(balls[i], hand)
					at[i] = space.embed(balls[i].l, balls[i].n)
		if not cubes.is_empty():
			_solve_cubes(hands, at)
		# The floor does not give way to the push of a toy or a hand, so it has the last word (a cube's: _over_floor).
		for b: Ball in _shoved:
			if _shoved[b] > SLOP:
				_lift_out(b)
		for c: Cube in _unsure.keys():
			_lift_cube_out(c)


## Asleep: not held and at rest past SLEEP_TIME, so step does not move it. A ball's count is kept
## by its floor contact (_floor) and ended by a push (_move) or by a velocity it is given (another
## body's impulse, a hand's throw; a held toy's count is 0). A cube's is kept by the contacts'
## solver, which gives a sleeping cube no impulse, and ended when what holds it goes
## (_wake_unsupported) or something else comes to touch it (_wake).
static func asleep(b: Body) -> bool:
	return b.still > SLEEP_TIME and b.held == &"" and b.U == Vector4.ZERO


## A step of air drag, -k |U| U (k: drag / mass per metre, drag), integrated implicitly: stable at
## any speed (and exact for drag alone along a line). step takes it in half steps on either side of the
## motion's (second order).
static func _air(U: Vector4, k: float, seconds: float) -> Vector4:
	return U / (1.0 + k * U.length() * seconds)


## The air's k for b (_air): its drag over its mass, per metre; 0 without air.
func drag(b: Body) -> float:
	if not air:
		return 0.0
	if b is Cube:
		return AIR_DENSITY * DRAG_CUBE / (4.0 * TOY_DENSITY * (b as Cube).half)
	return 3.0 * AIR_DENSITY * DRAG_BALL / (8.0 * TOY_DENSITY * (b as Ball).radius)


## The throat's centre moved vertically, it was old_lift over the floor (main.set_lift). Away from the curved zone no toy moves in the
## room at all. In it a toy goes with the floor: it keeps its height over the floor, and over the floor its place in the room, as near as
## the space allows. So one that lies stays on it but for what the floor bends between the two places, some tenths of a
## millimetre a step of the menu's row as a rule, and a pile goes as one. It sleeps on if gravity lets it (_holds), as in carry. Kept at
## its place in the room it would be centimetres in the floor or over it.
## That takes a floor. As the centre gets higher than the throat's radius, the floor goes out of the whole cylinder at once and on
## down the fillet, and what it leaves there falls. Kept at its height, it would have to go where the space is still so low over the
## floor: to the mouth, up to 40 m at a stroke. As the centre comes down that far under the floor, there is no other way: the cylinder's
## top gets lower over the floor than what lies there, and the mouth is the nearest place as high.
## Nor does what is in the air in the cylinder go with the floor, but keeps its place in the room, like who flies (Viewer.shifted). The
## way to its height is round the throat there, by its top 0.3 m at each step, and in the middle of a long one, where they
## weigh next to nothing, toys float for long.
## The floor under a toy is looked for once: here at one asleep, at an awake one by the physics' next step, which has to come
## before the toys are drawn (Main._drawn). One step takes it out of the floor from any depth. A look here as well would be
## more than there is time for with all the toys in the throat.
## What the floor bends under one asleep is made good to the first order, as the gap grows over a flat floor. On a slope that
## may leave it a millimetre or two in it, and the next step of the row looks again. One farther off than 10 SLOP did not go
## with the floor but was thrown somewhere by it, and wakes.
## Where the floor closes the throat it takes all that lay there to one place, and _make_room gets them out of each other.
func shifted(old_lift: float) -> void:
	var from := space.l_of_r(space.lift) if space.lift > space.rho0 else 0.0      # the floor is there from this |l| on
	var toys := balls + cubes
	var was := toys.map(func(b: Body) -> Array: return [b.l, space.embed(b.l, b.n)])
	for b: Body in toys:
		# (which way was up goes along: by the radius and across it, which turn, it is not the same numbers)
		var vecs := _carried(b) + ([(b as Cube).up] if b is Cube else [])
		var over := space.r(b.l) * b.n.z + old_lift
		var size := _reach(b)
		# with the floor, where there is one. In the cylinder only one low enough to lie on it
		var goes := absf(b.l) + size >= from and (absf(b.l) > space.Lc or over <= size)
		var at := space.with_floor(b.l, b.n, vecs, old_lift, over) if goes else space.shifted(b.l, b.n, vecs, old_lift)
		if b is Cube:
			(b as Cube).up = at[2].pop_back()
		var least := minf(absf(b.l), absf(at[0]))
		_place(b, at)
		if not asleep(b):
			continue
		if b is Cube:
			(b as Cube).rest = (b as Cube).rest.map(func(r: Array) -> Array:
				return [r[0]] + space.with_floor(r[1], r[2], r[3], old_lift, space.r(r[1]) * r[2].z + old_lift))
		if least >= space.L + 2.0 * _size(b):
			continue
		if not goes:
			_rouse(b)
			continue
		var gap := _gap([b.l, b.n, _carried(b)], b)
		if gap > SLOP and b is Cube and not (b as Cube).rest.is_empty():
			continue                         # it may lie on another
		if absf(gap) > 10.0 * SLOP:
			_rouse(b)
		elif absf(gap) > SLOP:
			_place(b, space.to_floor(b.l, b.n, _carried(b), space.height(b.l, b.n) - gap))
	_disturb()
	_met()
	_make_room(toys, was)


## Gets the toys out of each other: the change of height may have taken many to one place. As the floor closes the throat, all that
## lay in it come to its mouth, and that is one point (docs/geometry.md, «Пол»). Left there, the physics of the next frames
## would throw them out of each other, up to 0.8 m in a frame. After that each step of the height moves the lower ones in the
## pit at the mouth farther than those over them.
## They take their places in turn, outwards from the throat's middle, and each goes on outwards along the level it is on, where
## the floor opens, to the first place free of those before it. What a hand holds stays where the hand has it. So the first
## in turn stand, and only who is in one of them goes, on past it.
## One that the change has carried far comes by as much later: those whom the throat lets out come to its mouth from inside, and
## put first, for they are the nearest to the middle there, they would make all who lie by the mouth jump by their size, up to
## 1.3 m. Carried so far, they may as well go on past those.
## If the first free place is farther than LEAP times what the change has brought a toy in by, and farther than it was carried
## anyhow, it stays where it was and the solver parts them. (Without going back it would stop halfway, deep in another.) What it
## was brought in by is counted over all those before it: where many are put to one point, they need a row as long as all of
## them, and one that has come a little into a neighbour does not go round the row behind that.
## The floor itself this only looks at by its slope: the physics of this same frame finds it. was: [l, its centre in R^4] of
## each before the change. The answer is how many others one has had to pass, the most: none may run out of tries (2 for each).
func _make_room(toys: Array, was: Array) -> int:
	var here := Spread.new(self, toys, was)
	var turn := PackedFloat32Array()
	for i in toys.size():
		turn.append(-1.0 if toys[i].held != &"" else absf(toys[i].l) + here.carried(i))
	var order := range(toys.size())
	order.sort_custom(func(i: int, j: int) -> bool: return turn[i] < turn[j])
	var placed: Array[int] = []
	var brought := PackedFloat32Array()         # how deep the change has brought each into those before it, all together
	brought.resize(toys.size())
	for i: int in order:
		for j in placed:
			if here.at[i].distance_to(here.at[j]) < here.reach[i] + here.reach[j] - PARTS and here.deeper(i, j, PARTS):
				brought[i] += minf(here.deep, here.brought(i, j))
		placed.append(i)
	placed.clear()
	var most_past := 0
	for i: int in order:
		var from := here.place(i)
		var carried := here.carried(i)
		# (it passes each of them once, and seldom comes back into one by a little)
		for past in 2 * placed.size() if toys[i].held == &"" else 0:
			var most := PARTS            # how deep the change has brought it into that one
			var left := 0.0              # and how deep it was there before
			var other := -1
			for j in placed:
				if here.at[i].distance_to(here.at[j]) < here.reach[i] + here.reach[j] - most and here.deeper(i, j, most):
					var deep := minf(here.deep, here.brought(i, j))
					if deep > most:
						most = deep
						left = here.deep - deep
						other = j
			if other < 0:
				break
			if past == 0:
				# (One before it may have come to its place meanwhile. If that did not count, such two would stay in each
				# other: as a throat closes on a pile, twice as many frames with two of them over 10 cm deep.)
				brought[i] = maxf(brought[i], most)
			here.pass_by(i, other, left)
			most_past = maxi(most_past, past + 1)
			if here.at[i].distance_to(from[2]) > maxf(LEAP * brought[i], carried):
				here.back(i, from)
				break
		placed.append(i)
	for i: int in here.speed:
		_rouse(toys[i])
		_place(toys[i], here.pose(i))
	return most_past


## The radius of the ball about b's centre that holds it.
static func _reach(b: Body) -> float:
	return (b as Ball).radius if b is Ball else 1.7321 * (b as Cube).half


## All the toys as shapes in R^4, to see which are in each other and to move them there (_make_room): centres, and a cube's three
## sides as the columns of one matrix, whose product with a vector is its three parts along them. A ball's matrix is 0.
class Spread:
	const ALL := Vector4.ONE
	const UP := Vector4(0.0, 0.0, 1.0, 0.0)
	var space: WormholeSpace
	var toys: Array
	var was: Array                       # [l, its centre] of each before the change
	var at := PackedVector4Array()
	var sides: Array[Projection] = []
	var speed := {}                      # of those that have gone
	var normal := PackedVector4Array()   # the space's there
	var no_side: Array[Vector4] = []     # INF along each column of the matrix that is no side
	var half := PackedFloat32Array()     # half a cube's edge, a ball's 0
	var round := PackedFloat32Array()    # a ball's radius, a cube's 0
	var reach := PackedFloat32Array()    # of the ball about the centre that holds it
	var deep := 0.0                      # deeper's answer

	func _init(world: BallWorld, p_toys: Array, p_was: Array) -> void:
		space = world.space
		toys = p_toys
		was = p_was
		for b: Body in toys:
			half.append((b as Cube).half if b is Cube else 0.0)
			round.append((b as Ball).radius if b is Ball else 0.0)
			reach.append(BallWorld._reach(b))
			if b is Cube:
				var box := space.embed_frame(b.l, b.n, (b as Cube).F)
				at.append(box[0])
				sides.append(Projection(box[1], box[2], box[3], Vector4.ZERO))
				normal.append(box[4])
				no_side.append(Vector4(0.0, 0.0, 0.0, INF))
			else:
				no_side.append(Vector4(INF, INF, INF, INF))
				at.append(space.embed(b.l, b.n))
				sides.append(Projection(Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO))
				var N := -space._dw * b.n
				normal.append(Vector4(N.x, N.y, N.z, space._dr))

	## Whether i is more than least deep in j, and then how deep. They are apart if they are so along the line of their centres or
	## along a cube's side.
	func deeper(i: int, j: int, least: float) -> bool:
		var F := sides[i]
		var G := sides[j]
		var D := at[i] - at[j]
		var far := D.length()
		var own := round[i] + round[j]
		var way := D / far if far > 0.0 else UP
		deep = own + half[i] * (way * F).abs().dot(ALL) + half[j] * (way * G).abs().dot(ALL) - far
		if deep <= least or half[i] + half[j] == 0.0:
			return deep > least
		# how far both reach together along each side of i, and of j, less how far apart the centres are along it
		var x := D * F
		var y := D * G
		var p := (G.x * F).abs()
		var q := (G.y * F).abs()
		var r := (G.z * F).abs()
		var by_i := (own + half[i]) * ALL + half[j] * (p + q + r) - x.abs() + no_side[i]
		var by_j := (own + half[j]) * ALL + half[i] * Vector4(p.dot(ALL), q.dot(ALL), r.dot(ALL), 0.0) - y.abs() + no_side[j]
		deep = minf(deep, minf(by_i[by_i.min_axis_index()], by_j[by_j.min_axis_index()]))
		return deep > least

	## How far cube one and a cube other reach from their centres, both together, along each side of one.
	func _width(one: int, other: int) -> Vector4:
		var F := sides[one]
		var G := sides[other]
		return half[one] * ALL + half[other] * ((G.x * F).abs() + (G.y * F).abs() + (G.z * F).abs())

	## No more of what i is deep in j has come since the change than the two have moved against each other. The rest is
	## not its doing: a hand presses one on the other, or the solver is still at them.
	func brought(i: int, j: int) -> float:
		return (at[i] - at[j]).distance_to(was[i][1] - was[j][1])

	## How far the change has carried i, before it goes anywhere from there.
	func carried(i: int) -> float:
		return at[i].distance_to(was[i][1])

	## How far i has to go along the unit vector T to be no more than left deep in j.
	func apart(i: int, j: int, T: Vector4, left: float) -> float:
		var D := at[i] - at[j]
		var x := D.dot(T)
		var need := reach[i] + reach[j] - left
		var out := sqrt(maxf(x * x + need * need - D.length_squared(), 0.0)) - x
		for one: int in [i, j]:
			if half[one] > 0.0:
				var s := T * sides[one]
				var ways := ((round[i] + round[j] - left) * ALL + _width(one, i + j - one) - s.sign() * (D * sides[one])) / s.abs()
				ways.w = INF                 # (no side, and INF along one it does not move by)
				out = minf(out, ways[ways.min_axis_index()])
		return out

	## Along the throat, away from its middle.
	func _outward(i: int) -> Vector4:
		var N := normal[i]
		var n: Vector3 = toys[i].n
		var p := N.w * n
		return Vector4(p.x, p.y, p.z, -N.x * n.x - N.y * n.y - N.z * n.z) * (-1.0 if toys[i].l < 0.0 else 1.0)

	## Outwards on the level i is on, a unit vector: along the throat where that is level, and from the mouth down its floor on
	## i's own side. Straight away from the throat's middle would be straight up there, to fall from.
	func aside(i: int) -> Vector4:
		var out := _outward(i)
		var up := UP - normal[i].z * normal[i]
		var round_ := up - up.dot(out) * out         # what is left goes round the throat
		var size := round_.length()
		return (size * out - up.dot(out) / size * round_).normalized() if size > 1e-6 else out

	## Takes i outwards along its level till it is no more than left deep in j: straight in R^4, then back to the space and to the
	## level. What it has turns as the space does between the two places.
	func pass_by(i: int, j: int, left: float) -> void:
		var b: Body = toys[i]
		var go := aside(i)
		var P := at[i] + apart(i, j, go, left) * go
		var z := at[i].z
		var rho := Vector3(P.x, P.y, P.z).length()
		var side := -1.0 if b.l < 0.0 else 1.0
		var U: Vector4 = speed[i] if speed.has(i) else space.embed_vector(b.l, b.n, b.U)
		b.l = side * space._profile_l(rho, absf(P.w))
		space._profile(b.l)
		if space._r < absf(z):           # the throat is too narrow there for that level
			b.l = side * space.l_of_r(absf(z))
			space._profile(b.l)
		b.n.z = clampf(z / space._r, -1.0, 1.0)
		var flat := (Vector2(P.x, P.y).normalized() if P.x != 0.0 or P.y != 0.0 else Vector2.RIGHT) * sqrt(1.0 - b.n.z * b.n.z)
		b.n.x = flat.x
		b.n.y = flat.y
		var p := space._r * b.n
		var q := -space._dw * b.n
		var N := Vector4(q.x, q.y, q.z, space._dr)
		var M := (normal[i] + N) / (1.0 + normal[i].dot(N))
		var S := sides[i]
		var k := N * S
		at[i] = Vector4(p.x, p.y, p.z, space._w)
		sides[i] = Projection(S.x - k.x * M, S.y - k.y * M, S.z - k.z * M, Vector4.ZERO)
		speed[i] = U - N.dot(U) * M
		normal[i] = N

	## i's place, and i put back to it.
	func place(i: int) -> Array:
		return [toys[i].l, toys[i].n, at[i], sides[i], normal[i]]

	func back(i: int, from: Array) -> void:
		toys[i].l = from[0]
		toys[i].n = from[1]
		at[i] = from[2]
		sides[i] = from[3]
		normal[i] = from[4]
		speed.erase(i)

	## Where i is now, for _place.
	func pose(i: int) -> Array:
		var b: Body = toys[i]
		space._profile(b.l)
		var S := sides[i]
		var vecs := [space._project(b.n, speed[i])]
		if b is Cube:
			vecs.append_array([space._project(b.n, S.x), space._project(b.n, S.y), space._project(b.n, S.z)])
		return [b.l, b.n, vecs]


## How far over the floor b's lowest place would be at the pose at = [l, n, _carried], m; negative: how deep in it.
func _gap(at: Array, b: Body) -> float:
	if b is Ball:
		return space.floor_distance(at[0], at[1]) - (b as Ball).radius
	var half := (b as Cube).half
	var box := _box_at(at[0], at[1], at[2].slice(1))
	var places := _floor_support(half, box, half)       # the corners under it, as a rule: half of them
	if places.is_empty():
		places = _floor_support(half, box, INF)
	return places.reduce(func(least: float, pt: Array) -> float: return minf(least, pt[1]), INF)


## Bring the entire toy up to leave deep in the floor, carrying its velocity and axes, no higher than it has to be by more
## than tol. One no deeper stays as it is.
func settle(b: Body, tol := 1e-7, leave := 0.0) -> void:
	var bound := (b as Ball).radius if b is Ball else 2.0 * (b as Cube).half
	_place(b, space.above_floor(b.l, b.n, _carried(b), bound, _gap.bind(b), tol, leave, b is Ball))


## Free motion, then what it meets that never moves.
func _integrate_ball(b: Ball) -> void:
	var l := b.l
	var n := b.n
	var U := b.U
	var k := drag(b)
	var s := space.dynamics_step(l, n, _air(U, k, 0.5 * dt), dt, GRAVITY)
	b.l = s[0]
	b.n = s[1]
	b.U = _air(s[2], k, 0.5 * dt)
	_floor(b, l, n, U)
	_statics(b)


## Contact after a free step from (l, n) with velocity U. Friction
## holds a resting ball along the floor. In that case project the start
## of the step onto the contact surface, otherwise project the end.
func _floor(b: Ball, l: float, n: Vector3, U: Vector4) -> void:
	var stood := b.still
	b.still = 0.0
	var radius := b.radius
	if space.height(b.l, b.n) >= radius:
		return
	var contact := space.floor_contact(b.l, b.n)
	if contact[0] >= radius:
		return
	var N: Vector4 = contact[1].normalized()
	_ground[b] = N
	var V := b.U
	var vn := V.dot(N)
	var tangent := V - vn * N
	var speed := tangent.length()
	var weight := GRAVITY * maxf(space.potential_grad(b.l, b.n).dot(N), 0.0)
	var stop := (ROLLING_RESISTANCE * weight + ROLLING_DRAG * speed) * dt
	var still := 0.0
	if vn <= 0.0 and speed <= stop and U.length() < 1e-6:
		b.l = l
		b.n = n
		b.U = Vector4.ZERO
		still = stood + dt
		contact = space.floor_contact(l, n)
	else:
		if vn < 0.0:
			vn = -RESTITUTION_FLOOR * vn if vn <= -0.6 else 0.0
		b.U = vn * N + (tangent * (1.0 - stop / speed) if speed > stop else Vector4.ZERO)

	_onto(b, contact)
	b.still = still


## Ball b brought to where it just touches the floor, contact what it touches (WormholeSpace.floor_contact). The chord's
## gradient gives the way for either sign of the gap. A hand can have left the centre less than a radius up. A way up to 5 cm
## ends there to 0.1 mm, in the pit at the mouth of a throat that closes too. After a longer one, of a toy that the throat has
## just let out there, the floor may stand at another side of it, and so it does on the pit's axis, where all its sides are as
## near: then it is looked at again.
func _onto(b: Ball, contact: Array) -> void:
	for _it in 6:
		var g: Vector4 = contact[1]
		var scale := g.length()
		if scale < 1e-6:
			return
		var shift: float = (b.radius - contact[0]) / scale
		_move(b, signf(shift) * g, absf(shift))
		if shift < 0.05 and shift < space._r * Vector2(b.n.x, b.n.y).length():
			return
		contact = space.floor_contact(b.l, b.n)
		if contact[0] >= b.radius - SLOP:
			return


## Out of the floor, for a ball the others have pushed there.
func _lift_out(b: Ball) -> void:
	if space.height(b.l, b.n) >= b.radius:
		return
	var contact := space.floor_contact(b.l, b.n)
	if contact[0] < b.radius - SLOP:
		_onto(b, contact)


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
	_shove(b, N, depth)


func _pair(a: Ball, b: Ball, e: float, Ea: Vector4, Eb: Vector4) -> void:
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
		_shove(a, -Na, pen * wa)
	if b.held == &"":
		_shove(b, -Nb, pen * (1.0 - wa))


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
	_shove(b, Nb, pen)


## A toy just let go is not pushed by the hand that let it go while they touch: the hand held it
## touching or inside, and set down gently it would be pushed away at once. Nor for PARTED after that: the hand
## that opens is still on its way, and would brush the toy that slips from it. From then on they
## meet as any other hand and toy.
func _part(hands: Array[Ball]) -> void:
	for list: Array in [balls, cubes]:
		for b: Body in list:
			if b.ghost == &"":
				continue
			b.apart += dt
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
	if dist < 0.05:
		res = space.nudge(b.l, b.n, dir.normalized() * dist, carried)
	else:
		res = space.geodesic(b.l, b.n, dir.normalized(), dist, carried)
	_place(b, res)


## A push of ball b out of what it has got into. If it lies on the floor it goes along that and not into it. How far it may
## have got in all the same is told to the end of the substep.
func _shove(b: Ball, dir: Vector4, dist: float) -> void:
	if dist <= 0.0:
		return
	var way := dist * dir.normalized()
	var up: Vector4 = _ground.get(b, Vector4.ZERO)
	way -= minf(way.dot(up), 0.0) * up
	dist = way.length()
	_move(b, way, dist)
	_shoved[b] = _shoved.get(b, 0.0) + (dist if up == Vector4.ZERO else _bend(b, dist))


## How far the floor may come to meet ball b on a way along it so long. In a pit it stands at b's sides as well, and all of
## the way may lead into it. How high the centre is does not tell its distance from the floor there, to the first order.
## Elsewhere the floor bends round no less than b's size.
func _bend(b: Ball, way: float) -> float:
	if absf(b.l) < space.L and absf(space.height(b.l, b.n) / (b.radius * space.height_grad(b.l, b.n).length()) - 1.0) > 0.1:
		return way
	return way * way / (2.0 * b.radius)


static func _carried(b: Body) -> Array:
	return [b.U] + b.F if b is Cube else [b.U]


func _place(b: Body, res: Array) -> void:
	b.l = res[0]
	b.n = res[1]
	b.U = res[2][0]
	if b is Cube:
		b.F = WormholeSpace.orthonormalize(res[2].slice(1))


# ---------------------------------------------------------------- cubes

const SLOP := 0.0005                 # overlap left after the position correction (m), and what no sleeping cube notices (_moved)
const DEEP := 2.0 * SLOP             # m: how deep a support at rest may be, one that rests as it was within SLOP of that (_moved)
const NEAR := 0.02                   # m: a cube's places so near over the floor are known, and foretold for a way so long (_over_floor)
const TURNED := 0.8 * SLOP           # m: a cube's edge that turned by no more has no place between its ends lower by half of it
# below this speed (m/s) and spin (rad/s) for SLEEP_TIME (s) a cube falls asleep. At three times as
# much one that starts to tip over an edge may stop halfway.
const SLEEP_SPEED := 0.01
const SLEEP_SPIN := 0.02
const SLEEP_TIME := 0.4
const CORNERS := [Vector3(-1, -1, -1), Vector3(1, -1, -1), Vector3(-1, 1, -1), Vector3(1, 1, -1),
		Vector3(-1, -1, 1), Vector3(1, -1, 1), Vector3(-1, 1, 1), Vector3(1, 1, 1)]
# corners and edge midpoints of the unit cube: the points tested against other boxes
const TINY := Vector3(1e-12, 1e-12, 1e-12)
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
func box4(c: Cube) -> Array[Vector4]:
	return _box_at(c.l, c.n, c.F)


func _box_at(l: float, n: Vector3, F: Array) -> Array[Vector4]:
	return space.embed_frame(l, n, F)


## Free motion: the centre moves as a ball does, the axes are transported along and turn by w.
func _integrate_cube(c: Cube) -> void:
	var k := drag(c)
	var s := space.dynamics_step(c.l, c.n, _air(c.U, k, 0.5 * dt), dt, GRAVITY, c.F)
	c.l = s[0]
	c.n = s[1]
	c.U = _air(s[2], k, 0.5 * dt)
	c.F = WormholeSpace.orthonormalize(_turned(s[3], c.w * dt))


## Axes F turned by the angle and about the axis of turn, in their own coordinates.
static func _turned(F: Array, turn: Vector3) -> Array:
	var angle := turn.length()
	if angle < 1e-12:
		return F
	var R := Basis(turn / angle, angle)
	return [from_body(F, R.x), from_body(F, R.y), from_body(F, R.z)]


## A contact pushes cube a along na at its point ra, and b (a ball, cube or hand; null for the
## floor and static objects) along nb at rb, each in that body's own axes (_axes). For the solver (ready)
## it has three directions, the normal and two tangents for friction, carried over from a to b
## through R^4. They and their arms r x d are the columns of a Basis, so that a row of dot products,
## or the push along all three, is one operation: a pile of cubes takes it hundreds of times in a substep.
## So all that solve reads is a field of its own: one of another object costs six times as much. The speeds
## it shares with the other contacts are in two arrays (_solve), which are passed by reference.
class Contact:
	var a: Cube
	var b: Body
	var ra: Vector3
	var na: Vector3
	var rb: Vector3
	var nb: Vector3
	var pen: float
	var mu: float
	var group: String
	var to_b: Basis              # from a's axes to b's, if both are cubes
	var given: Vector3           # the push along the three directions so far
	var v: PackedVector3Array    # the velocities of all that touch, each in its own axes
	var w: PackedVector3Array    # and their spins
	var i: int                   # a's place in them
	var j: int                   # b's, -1 for what never moves: there is nothing to work out at that end
	var im_a: float              # the inverse masses and inverse moments of inertia, 0 for what a push does not move
	var ii_a: float
	var im_b: float
	var ii_b: float
	var da: Basis                # the directions at a and at b, and their arms
	var db: Basis
	var arm_a: Basis
	var arm_b: Basis
	var k: Vector3               # effective inverse mass along each
	var whole: Basis             # the push along all three that stops the point, from its speeds
	var slips: Vector2           # the tangents' speeds from a unit push along the normal
	var hit: float               # the speed along the normal before the contacts
	var aim: Vector3             # the speeds to come to: none, or the bounce, or what closes the gap within the substep

	func _init(p_a: Cube, p_ra: Vector3, p_na: Vector3, p_pen: float, p_mu: float, p_group: String) -> void:
		a = p_a
		ra = p_ra
		na = p_na
		pen = p_pen
		mu = p_mu
		group = p_group

	## The bodies' speeds, inverse masses and moments, and a's and b's places in these.
	func ready(p_v: PackedVector3Array, p_w: PackedVector3Array, im: PackedFloat64Array, ii: PackedFloat64Array,
			p_i: int, p_j: int, seconds: float) -> void:
		v = p_v
		w = p_w
		i = p_i
		j = p_j
		im_a = im[i]
		ii_a = ii[i]
		da = across(na)
		arm_a = Basis(ra.cross(da.x), ra.cross(da.y), ra.cross(da.z))
		# M^T M: the products of its columns
		var K := arm_a.transposed() * arm_a
		var x := ii_a * K.x + im_a * Vector3.RIGHT
		var y := ii_a * K.y + im_a * Vector3.UP
		var z := ii_a * K.z + im_a * Vector3.BACK
		if j >= 0:
			im_b = im[j]
			ii_b = ii[j]
			db = Basis(nb, -(to_b * da.y).normalized(), -(to_b * da.z).normalized()) if mu > 0.0 else Basis(nb, Vector3.ZERO, Vector3.ZERO)
			arm_b = Basis(rb.cross(db.x), rb.cross(db.y), rb.cross(db.z))
			K = arm_b.transposed() * arm_b
			var D := db.transposed() * db if mu > 0.0 else Basis.IDENTITY      # (the whole ball, or its row would be 0)
			x += ii_b * K.x + im_b * D.x
			y += ii_b * K.y + im_b * D.y
			z += ii_b * K.z + im_b * D.z
		k = Vector3(x.x, y.y, z.z)
		slips = Vector2(x.y, x.z)
		whole = Basis(x, y, z).inverse()
		hit = parting()
		aim = Vector3(-RESTITUTION_CUBE * hit if hit < -BOUNCE_SPEED else minf(pen, 0.0) / seconds, 0.0, 0.0)

	## The speed along the normal, > 0 apart.
	func parting() -> float:
		var out := v[i].dot(da.x) + w[i].dot(arm_a.x)
		return out + v[j].dot(db.x) + w[j].dot(arm_b.x) if j >= 0 else out

	## The last substep's push, to go on from.
	func resume(push: Vector3) -> void:
		given = push
		v[i] += im_a * (da * push)
		w[i] += ii_a * (arm_a * push)
		if j >= 0:
			v[j] += im_b * (db * push)
			w[j] += ii_b * (arm_b * push)

	## Once in the solver's rounds. Returns whether it changed a speed by as much as SOLVED. The point is stopped as
	## a whole. If that takes more friction than the push allows, or a pull, first the push is found and then the
	## friction it allows.
	func solve() -> bool:
		# (v * B is B's transpose times v: the speeds along the three)
		var miss := aim - (v[i] * da + w[i] * arm_a if j < 0 else v[i] * da + w[i] * arm_a + v[j] * db + w[j] * arm_b)
		var all := given + whole * miss
		if all.x < 0.0 or Vector2(all.y, all.z).length() > mu * all.x:
			var n := maxf(given.x + miss.x / k.x, 0.0)
			var t := (Vector2(given.y, given.z) + (Vector2(miss.y, miss.z) - (n - given.x) * slips) / Vector2(k.y, k.z)).limit_length(mu * n)
			all = Vector3(n, t.x, t.y)
		var push := all - given
		given = all
		v[i] += im_a * (da * push)
		w[i] += ii_a * (arm_a * push)
		if j >= 0:
			v[j] += im_b * (db * push)
			w[j] += ii_b * (arm_b * push)
		return absf(push.x) * k.x >= SOLVED or Vector2(push.y, push.z).length() * k.y >= SOLVED

	## A unit normal and two unit tangents orthogonal to it.
	static func across(n: Vector3) -> Basis:
		var t := (Vector3.RIGHT if absf(n.x) < 0.6 else Vector3.UP).slide(n).normalized()
		return Basis(n, t, n.cross(t))


## Three orthonormal tangent vectors at b: a cube's own axes, for a ball any.
static func _axes(b: Body) -> Array:
	if b is Cube:
		return (b as Cube).F
	var x := b.n.cross(Vector3.RIGHT if absf(b.n.x) < 0.6 else Vector3.UP).normalized()
	var y := b.n.cross(x)
	return [Vector4(1.0, 0.0, 0.0, 0.0), Vector4(0.0, x.x, x.y, x.z), Vector4(0.0, y.x, y.y, y.z)]


## The balls' centres in R^4.
func _centres() -> PackedVector4Array:
	var at := PackedVector4Array()
	for b in balls:
		at.append(space.embed(b.l, b.n))
	return at


## Contacts of every cube that is awake or touched. Two that sleep do not look at each other, nor one at the floor,
## until something that touches one of them wakes it (_wake).
func _find_contacts(hands: Array[Ball], centres: PackedVector4Array) -> Array[Contact]:
	var contacts: Array[Contact] = []
	var spheres: Array[Ball] = []
	spheres.append_array(balls)
	spheres.append_array(hands)
	var first := spheres.size()
	# by body, the spheres and then the cubes. A cube may touch what is no farther from it than both their reaches
	var reaches := PackedFloat64Array()
	var where := {}                      # a sphere's centre, a cube's box (_look)
	for hand in hands:
		centres.append(space.embed(hand.l, hand.n))
	for i in first:
		reaches.append(spheres[i].radius)
		where[spheres[i]] = centres[i]
	for c in cubes:
		if asleep(c):
			centres.append(space.embed(c.l, c.n))
		else:
			where[c] = box4(c)
			centres.append(where[c][0])
		reaches.append(2.0 * c.half)
	var looks := []                      # of two asleep: [cube, what it may touch (null: what never moves)] each
	for i in cubes.size():
		var c := cubes[i]
		var C := centres[first + i]
		var reach := reaches[first + i]
		var free := c.held == &""
		var near: Array[Body] = []
		if free:
			near.append(null)
		for j in first:
			if C.distance_to(centres[j]) < reaches[j] + reach:
				var b := spheres[j]
				if (free or b.held == &"") if j < balls.size() else (free and (c.ghost == &"" or c.ghost != b.held)):
					near.append(b)
		for j in range(first + i + 1, centres.size()):
			if C.distance_to(centres[j]) < reaches[j] + reach:
				near.append(cubes[j - first])
		var slept := asleep(c)
		for b in near:
			if slept and asleep(c) and (b == null or asleep(b)):
				looks.append([c, b])
			else:
				_look(c, b, where, contacts)
	var seen := true
	while seen:
		seen = false
		var left := []
		for look: Array in looks:
			if asleep(look[0]) and (look[1] == null or asleep(look[1])):
				left.append(look)
			else:
				_look(look[0], look[1], where, contacts)
				seen = true
		looks = left
	return contacts


## A substep of the cubes' contacts.
func _solve_cubes(hands: Array[Ball], centres: PackedVector4Array) -> void:
	_low.clear()
	var contacts := _find_contacts(hands, centres)
	if not contacts.is_empty():
		_solve(contacts)
	else:
		pushes = {}
	_fall_asleep(contacts)


# The bodies that touch, for the contacts' solver: the row of each in the arrays that follow, its axes (_axes), its
# velocity and spin in these, the velocity before the contacts, its inverse mass and inverse moment of inertia.
var _low := {}                       # by contact group: where a cube is in the floor or near over it (_floor_places)
var _rows := {}
var _axes_of: Array[Array] = []
var _v := PackedVector3Array()
var _w := PackedVector3Array()
var _was := PackedVector3Array()
var _im := PackedFloat64Array()
var _ii := PackedFloat64Array()


## Sequential impulses on the contacts, then the overlaps are pushed apart.
func _solve(contacts: Array[Contact]) -> void:
	var live: Array[Contact] = []
	for ct in contacts:
		var i := _enter(ct.a)
		var j := _enter(ct.b) if ct.b else -1
		if _im[i] > 0.0 or j >= 0 and _im[j] > 0.0:      # else both are held (or asleep): nothing to push
			ct.ready(_v, _w, _im, _ii, i, j, dt)
			live.append(ct)
	var islands := _islands(live)
	# Go on from the last substep's impulses. The iterations are too few to carry the weight of a
	# stack down to the floor from nothing: three cubes trembled, crept and never slept, six fell.
	for ct in live:
		var ra := ct.ra
		for e: Array in pushes.get(ct.group, []):
			if ra.distance_to(e[1]) < SAME_POINT * ct.a.half and e[0] == ct.a.id:
				ct.resume(e[2] * dt)
				break
	for island: Array[Contact] in islands:
		for _round in floori(SOLVES * dt / live.size()):
			var changed := false
			for ct in island:
				changed = ct.solve() or changed
			if not changed:
				break
			# There and back: one way a stack's support goes up through it in a round, the other way its weight goes
			# down. Always the same way the weight went down by a cube a round, and a stack of five rocked itself.
			island.reverse()
	_keep_pushes(live)
	_push_apart(live)
	for a: Variant in [_rows, _axes_of, _v, _w, _was, _im, _ii]:
		a.clear()                            # now, or a toy removed would be kept


## b's row there, made at the first call. Hands, held things and sleeping cubes are not moved, so theirs are 0 (a sleeping ball
## is, which wakes it).
func _enter(b: Body) -> int:
	if _rows.has(b):
		return _rows[b]
	var c := b as Cube
	var F := _axes(b)
	var U := to_body(F, b.U)
	var fixed := b.held != &"" or (c and asleep(c))
	_rows[b] = _rows.size()
	_axes_of.append(F)
	_v.append(U)
	_was.append(U)
	_w.append(c.w if c else Vector3.ZERO)
	_im.append(0.0 if fixed else 1.0 / (cube_mass(c) if c else pow((b as Ball).radius, 3.0)))
	_ii.append(1.0 / cube_inertia(c) if c and not fixed else 0.0)
	return _rows.size() - 1


## The contacts in groups that share no body the solver moves. One that has come to rest is not gone over
## again for another that has not.
func _islands(contacts: Array[Contact]) -> Array:
	var island := PackedInt32Array(range(_rows.size()))     # of each body, a number
	for ct in contacts:
		if ct.im_b > 0.0 and ct.im_a > 0.0 and island[ct.i] != island[ct.j]:
			var gone := island[ct.j]
			for m in island.size():
				if island[m] == gone:
					island[m] = island[ct.i]
	var out := {}
	for ct in contacts:
		out.get_or_add(island[ct.i if ct.im_a > 0.0 else ct.j], [] as Array[Contact]).append(ct)
	return out.values()


## The forces to go on from in the next substep.
func _keep_pushes(contacts: Array[Contact]) -> void:
	# What carries more than all the toys weigh is a hit. It is over, and going on from it would throw
	# the cubes apart.
	var weight := 0.0
	for c in cubes:
		weight += cube_mass(c) * GRAVITY * dt
	for b in balls:
		weight += pow(b.radius, 3.0) * GRAVITY * dt
	pushes = {}
	for ct in contacts:
		var given := ct.given
		if given.x > 0.0 and given.x < weight:
			pushes.get_or_add(ct.group, []).append([ct.a.id, ct.ra, given / dt])


## Gives the bodies their new speeds, and moves them on by what these give and out of what they are in: one displacement
## per contact group (the floor under a cube, a pair of bodies).
func _push_apart(contacts: Array[Contact]) -> void:
	var deepest := {}
	for ct in contacts:
		# The contacts have pushed all through the step, not at its end: along with a speed each body has got half of it
		# times dt of way, and of turn. What a cube at rest has fallen in the step it gets back so, on a slope and
		# under a stack too, and sinks into nothing.
		ct.pen -= 0.5 * dt * (ct.parting() - ct.hit)
		var group := ct.group
		if not deepest.has(group) or ct.pen > deepest[group].pen:
			deepest[group] = ct
	var ways := PackedVector3Array()
	ways.resize(_rows.size())
	for ct: Contact in deepest.values():
		var share := maxf(ct.pen - SLOP, 0.0) / (ct.im_a + ct.im_b)
		ways[ct.i] += share * ct.im_a * ct.na
		if ct.j >= 0:
			ways[ct.j] += share * ct.im_b * ct.nb
	var firm: Array[Contact] = contacts.filter(func(ct: Contact) -> bool: return ct.j < 0 and not _low.has(ct.group))
	for b: Body in _rows:
		var i: int = _rows[b]
		if _im[i] == 0.0:
			continue
		var F := _axes_of[i]
		var gain := _v[i] - _was[i]
		b.U += from_body(F, gain)
		var way := ways[i]
		var more := 0.5 * dt * gain
		if b is Cube:
			var c := b as Cube
			var turn := 0.5 * dt * (_w[i] - c.w)
			way = _over_floor(c, way, more, turn, firm.filter(func(ct: Contact) -> bool: return ct.i == i))
			if _low.get(c.id + " floor", []).is_empty():
				# all of it is higher than NEAR
				if way.length() + more.length() + turn.length() * _reach(c) > NEAR:
					_unsure[c] = true
			elif turn.length() * c.half > TURNED:
				_unsure[c] = true
			c.F = _turned(F, turn)
			c.w = _w[i] - turn.cross(_w[i])      # the same turning, in the axes turned
		if way.length() > SLEEP_SPEED * dt:
			b.still = 0.0                    # moving, though it has no speed
		way += more
		if b is Cube:
			_move(b, from_body(F, way), way.length())
		else:
			_shove(b, from_body(F, way), way.length())


## The way of cube c out of what it is in, in its own axes. The floor and static objects do not give way: whatever has pushed
## the cube, it is no deeper in them than DEEP. Within that they push as the others do, or a stack that settles is tossed. The
## floor has the last word, under an overhang too. more and turn: what its speeds move and turn it by besides.
## Over each of its places near the floor (_low) the height is known with its derivatives, and on a way no longer than NEAR they
## tell it to 0.1 mm, in the pit at the mouth of a throat that closes too: sharp there is the distance from the floor, not the
## height. On a longer way, and as the cube turns by more than TURNED, others of its places may come to be the lowest: a corner that was higher up, the
## middle of a face laid on a bulge. That is not to be told from here. Such a cube is looked at again where it has come to
## (_lift_cube_out), and so is one that this does not bring out.
func _over_floor(c: Cube, way: Vector3, more: Vector3, turn: Vector3, firm: Array[Contact]) -> Vector3:
	var pushed := way
	for _round in 6:
		var most := 0.0
		for ct in firm:
			var left := ct.pen - DEEP - way.dot(ct.na)
			if left > 0.0:
				way += left * ct.na
				most = maxf(most, left)
		for at: Array in _low.get(c.id + " floor", []):
			var slope: Vector3 = at[1]
			var bulge: Vector3 = at[2]
			var went := way + more + turn.cross(at[0])
			var left: float = -DEEP - at[3] - slope.dot(went) - 0.5 * (bulge * went).dot(went)
			if left > 0.0:
				var g := slope + bulge * went
				var size := maxf(g.length(), 1e-9)
				g /= size
				# along g to where the height is enough, or to its top there
				var curve := (bulge * g).dot(g)
				var root := size * size + 2.0 * left * curve
				way += (2.0 * left / (size + sqrt(root)) if root > 0.0 else -size / curve) * g
				most = maxf(most, left)
		var far := (way + more).length()
		if far > c.half:                 # nothing known here holds there
			way = pushed
			break
		if most < 0.1 * SLOP:
			if far > NEAR:
				_unsure[c] = true
			return way
	_unsure[c] = true
	return way


## Out of the floor, for a cube that _over_floor could not answer for: by its places where it is now, and looked at again after
## a long way. Two looks do, as a rule. The search by levels (settle) takes as many as five.
func _lift_cube_out(c: Cube) -> void:
	for _it in 4:
		var box := box4(c)
		var support := _floor_support(c.half, box, NEAR)
		if support.all(func(pt: Array) -> bool: return pt[1] >= -DEEP):
			return
		_low[c.id + " floor"] = _lows(c, box, support)
		_unsure.erase(c)
		var way := _over_floor(c, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, [] as Array[Contact])
		if way == Vector3.ZERO:
			break
		_move(c, from_body(c.F, way), way.length())
		if not _unsure.has(c):
			return
	settle(c, 0.1 * SLOP, DEEP)


## Cubes that have hardly moved for SLEEP_TIME stop being simulated, those that touch each other
## together: one still settling would soon wake the rest. One that nothing touches is not at rest,
## however slow it is (nearly weightless in the middle of a long throat).
func _fall_asleep(contacts: Array[Contact]) -> void:
	var touching := {}
	for c in cubes:
		if c.held != &"":
			c.still = 0.0                 # let go, it falls at once
		elif not asleep(c):
			var fresh := c.still == 0.0
			c.still = c.still + dt if c.U.length() < SLEEP_SPEED and c.w.length() < SLEEP_SPIN else 0.0
			if fresh and c.still > 0.0:
				# till its weight presses SLOP beside where it did
				c.up = _up(c)
				c.slack = SLOP / c.half
			if c.still > SLEEP_TIME:
				# gravity may have turned meanwhile (carry), and what it only starts to move is slow
				if _holds(c):
					c.still = SLEEP_TIME   # ready, but awake until the others are too
					touching[c] = {}
				else:
					c.still = 0.0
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
		c.still += dt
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
			if _stands(c, kept, here) > 0.0:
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


## How far up may turn, rad, with cube c surely staying as it is on the floor, static objects and only
## these of the bodies that touch it (kept, of its rest): all of them are under it and on every side of
## its centre. So a cube taken off it or from beside it does not wake it. 0: with a load, a lean or a
## round support left, only the solver can tell. At rest a support is up to SLOP deep in the cube. One within
## SLOP of that still is a support (_moved).
func _stands(c: Cube, kept: Array, here: Dictionary) -> float:
	var box := box4(c)
	var support := _floor_support(c.half, box, SLOP)
	var places := _floor_places(c, support, _lows(c, box, support))
	var contacts: Array[Contact] = []
	_static_contacts(c, "", contacts)
	for r: Array in kept:
		var b := here.get(r[0]) as Cube
		if b == null:
			return 0.0
		_cube_contacts(c, box, b, box4(b), "", contacts)
	for ct in contacts:
		places.append([ct.ra, ct.na, ct.pen] if ct.a == c else [ct.rb, ct.nb, ct.pen])
	if places.size() < 3:
		return 0.0
	var up := to_body(c.F, _up(c))
	var level := Contact.across(up)
	var turn := PI
	var around := []                     # [angle, place] of each round the centre
	for at: Array in places:
		if at[2] > DEEP:
			return 0.0
		turn = minf(turn, atan(FRICTION_CUBE) - acos(clampf(at[1].dot(up), -1.0, 1.0)))     # as steep as friction holds
		var place := Vector2(at[0].dot(level.y), at[0].dot(level.z))
		around.append([place.angle(), place])
	around.sort_custom(func(p: Array, q: Array) -> bool: return p[0] < q[0])
	for i in around.size():
		var p: Vector2 = around[i - 1][1]
		var q: Vector2 = around[i][1]
		if p.distance_to(q) < SAME_POINT * c.half:
			continue
		# from the centre to the edge between two, over which it tips, its height over them at most 1.7321 half
		turn = minf(turn, p.cross(q) / p.distance_to(q) / (1.7321 * c.half))
	return maxf(turn, 0.0)


## Wakes sleeping cube c when b touches it that did not when it fell asleep.
func _wake(c: Cube, b: Body) -> void:
	if not asleep(c):
		return
	var name := _name(b)
	for r: Array in c.rest:
		if r[0] == name:
			return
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


# What _on_box has found, in fields: a frame asks for it some forty times, and an Array made and read for each took half of
# its own time.
var _on_p: Vector3                   # a place on the box, in its own coordinates
var _on_h: float                     # its height over the floor
var _on_t: float                     # how far the space is from it along the box's fourth axis
var _on_slope: Vector4               # the height's derivative
var _on_bulge: Vector3               # and how it curves up along the box's axes, 1/m


## The cut of the box (its centre and axes the columns) is a graph in body coordinates p. Follow the
## fourth axis N from C + E p to hit the space at X = C + E p + t N.
## If M is the normal at X then M·dX = 0, so the height's derivative
## on the box is Eᵀ (vertical - M N.z/(M·N)). What it finds is in the fields above.
## t: what it is about, if a place near p has been looked at.
func _on_box(box: Projection, N: Vector4, p: Vector3, t := 0.0) -> void:
	_on_p = p
	var P := box * Vector4(1.0, p.x, p.y, p.z)
	if N.z == 0.0:
		_on_h = P.z + space.lift
		_on_t = 0.0
		_on_slope = Vector4(0.0, 0.0, 1.0, 0.0)
		_on_bulge = Vector3.ZERO
		return
	var hit := space.along(P, N, t)
	_on_t = space.reach
	var part := N.z / N.dot(hit.x)
	# a unit vector leans by e along the profile, and by the rest across it
	var L := hit.y * box
	var e := Vector3(L.y, L.z, L.w)
	var bend := hit.z
	_on_h = P.z + space.lift + _on_t * N.z
	_on_slope = Vector4(0.0, 0.0, 1.0, 0.0) - part * hit.x
	_on_bulge = part * (bend.x * Vector3.ONE + bend.y * e * e)


## Where the cube's cut is in the floor, or less than near over it: its corners there, as on a flat
## floor, and where the floor bulges between them, the top of the bulge instead. There is one only along
## an axis on which the height curves up. On the others the lowest place is a corner, and one that went
## down the slope to a lower corner would leave its end of the cube without support, after hundreds of
## looks at the floor. Coincident supports give one impulse, separated supports can resist a torque.
## Each is [place, height, t, derivative, curves up] as _on_box has them, and the axis it has come along to the top
## of a bulge or -1 (_top).
func _floor_support(a: float, box: Array[Vector4], near := 0.0) -> Array:
	var points := []
	var N := box[4]
	var H := box[0].z + space.lift
	if H >= 2.0 * a + near:
		return points
	a = (a * Vector3.ONE).x              # as the corners have it, or none would be at the box's end
	var B := Projection(box[0], box[1], box[2], box[3])
	if N.z == 0.0:                       # a flat floor: the corners, their heights as they are in R^4
		var z := Vector3(box[1].z, box[2].z, box[3].z)
		for s: Vector3 in CORNERS:
			if H + z.dot(a * s) < near:
				points.append([a * s, H + z.dot(a * s), 0.0, Vector4(0.0, 0.0, 1.0, 0.0), Vector3.ZERO, -1])
		return points
	# On the box the space is no farther from the box's own plane than a ball of the least radius it bends with, R, that touches this
	# at the centre. So the floor is no higher over a place than that, and where it bulges beside a corner, the lowest corner
	# of that edge or face is no higher itself.
	var R := minf(space.rho0, space.fillet)
	var high := near - space.lift + absf(N.z) * (R - sqrt(maxf(R * R - 3.0 * a * a, 0.0)))
	var moved := false                   # one left its corner: only then can two come to one place
	for side in 2:
		if not _four_corners(a, box, side, high):
			continue
		for m in 4:
			if _four_z[m] >= high or not is_finite(_four_h[m]):
				continue
			_on_p = a * CORNERS[4 * side + m]
			_on_h = _four_h[m]
			_on_t = _four_t[m]
			_on_slope = Vector4(-_four_x[m], -_four_y[m], 1.0 - _four_up[m], -_four_w[m])
			_on_bulge = Vector3(_four_1[m], _four_2[m], _four_3[m])
			var on := -1
			var way := _lowest_way(a, B, 0.01 * SLOP)
			if way >= 0 and points.any(func(other: Array) -> bool:
					# the top it would come to is there already, from the edge's other end
					var d: Vector3 = _on_p - other[0]
					d[way] = 0.0
					return other[5] == way and d == Vector3.ZERO):
				continue
			# one bulge along an edge, one across the face, and the first again
			for _it in 3:
				if way < 0:
					break
				on = _top(a, B, N, way)
				moved = true
				way = _lowest_way(a, B, 0.01 * SLOP)
			if _on_h < near and not (moved and points.any(func(other: Array) -> bool:
					return _on_p.distance_to(other[0]) < 2.0 * SAME_POINT * a)):
				points.append([_on_p, _on_h, _on_t, _on_slope, _on_bulge, on])
	return points


## The axis along which the place _on_box has found can get the lowest, -1 if along none by more than least: one on which the floor bulges, down
## to the bulge's top or to the box's end. (Where an edge crosses the cylinder's end the floor bulges at one end of it alone, so what
## it would gain past the box's end must not count.)
func _lowest_way(a: float, box: Projection, least: float) -> int:
	var G := _on_slope * box
	var g := Vector3(G.y, G.z, G.w)
	var to := (-g / _on_bulge.max(TINY)).clamp(-a * Vector3.ONE - _on_p, a * Vector3.ONE - _on_p)
	var gains := -(g + 0.5 * _on_bulge * to) * to * _on_bulge.sign().max(Vector3.ZERO)
	var way := gains.max_axis_index()
	return way if gains[way] > least else -1


# What _four_corners has found, of its four each: how high they are in R^4, the floor from there, t, the slope but for the
# vertical, how it bulges along the box's axes.
var _four_z: Vector4
var _four_h: Vector4
var _four_t: Vector4
var _four_x: Vector4
var _four_y: Vector4
var _four_up: Vector4
var _four_w: Vector4
var _four_1: Vector4
var _four_2: Vector4
var _four_3: Vector4


## _on_box at the four corners of one side of the box (CORNERS) at once, each step for all four in one operation: a cube on a bent
## floor asks for them twice a substep. False if all are higher than high.
## The profile's three pieces are one here: off the arc's end its centre is as far as the arc, along one of the two directions alone.
func _four_corners(a: float, box: Array[Vector4], side: int, high: float) -> bool:
	const ALL := Vector4.ONE
	const FIRST := Vector4(-1.0, 1.0, -1.0, 1.0)
	const SECOND := Vector4(-1.0, -1.0, 1.0, 1.0)
	var A := box[1]
	var B := box[2]
	var D := box[3]
	var C := box[0] + (2.0 * side - 1.0) * a * D
	_four_z = C.z * ALL + a * A.z * FIRST + a * B.z * SECOND
	if _four_z[_four_z.min_axis_index()] >= high:
		return false
	var X := C.x * ALL + a * A.x * FIRST + a * B.x * SECOND
	var Y := C.y * ALL + a * A.y * FIRST + a * B.y * SECOND
	var W := C.w * ALL + a * A.w * FIRST + a * B.w * SECOND
	var N := box[4]
	var Rout := space.Rout
	var fillet := space.fillet
	var ka := space.ka
	var t := Vector4.ZERO
	var x: Vector4
	var y: Vector4
	var z: Vector4
	var rho: Vector4
	var c: Vector4
	var s: Vector4
	var leans: Vector4                   # N.M
	var v: Vector4
	for _it in 6:
		x = X + N.x * t
		y = Y + N.y * t
		z = _four_z + N.z * t
		var w := W + N.w * t
		var q := x * x + y * y + z * z
		rho = Vector4(sqrt(q.x), sqrt(q.y), sqrt(q.z), sqrt(q.w))
		var u := (Rout * ALL - rho).max(Vector4.ZERO)
		v = (w.abs() - ka * ALL).max(1e-6 * ALL)      # (not 0, or a corner under the sheet's edge would be in no piece)
		q = u * u + v * v
		var far := Vector4(sqrt(q.x), sqrt(q.y), sqrt(q.z), sqrt(q.w))
		c = u / far
		s = v / far * w.sign()
		leans = N.w * s - c / rho * (N.x * x + N.y * y + N.z * z)
		var off := far - fillet * ALL
		t -= off / leans
		off = off.abs()
		if off[off.max_axis_index()] < 1e-3:         # (along)
			break
	var part := N.z * ALL / leans
	var across := c / rho
	_four_h = _four_z + space.lift * ALL + N.z * t
	_four_t = t
	_four_x = -part * across * x
	_four_y = -part * across * y
	_four_up = -part * across * z
	_four_w = part * s
	# a unit vector along the box leans by e along the profile, and there the arc bends it back
	var arc := c.sign() * (v - 1e-6 * ALL).sign() / fillet + across
	var o := s / rho
	var e := o * (A.x * x + A.y * y + A.z * z) + A.w * c
	_four_1 = part * (across - arc * e * e)
	e = o * (B.x * x + B.y * y + B.z * z) + B.w * c
	_four_2 = part * (across - arc * e * e)
	e = o * (D.x * x + D.y * y + D.z * z) + D.w * c
	_four_3 = part * (across - arc * e * e)
	return true


## From the point of the cut _on_box has found along the box's axis i, on which the floor bulges toward it, to the top
## of the bulge or the box's end: where the height's derivative is 0. On the way that only grows, by the
## bulge, so the steps are Newton's. One that leaves the stretch the top is known to be on, or starts
## where the space does not bend along the axis (the cylinder's length), is the chord's instead.
## Returns i, or -1 at the box's end. The point is where _on_box leaves its own.
func _top(a: float, box: Projection, N: Vector4, i: int) -> int:
	var E: Vector4 = box[i + 1]
	var g := _on_slope.dot(E)
	var here := _on_p[i]
	var down := signf(g)
	# the top is between these, and the slopes there, 0: not known
	var from := here
	var end := -a * down
	var falls := g
	var rises := 0.0
	for _it in 12:
		var bulge := _on_bulge[i]
		var to := here - g / bulge if bulge > 0.0 else INF
		if (to - from) * (to - end) >= 0.0:
			to = end
			if rises != 0.0:
				to = from - falls * (end - from) / (rises - falls)
		var p := _on_p
		p[i] = to
		var way := to - here
		if absf(g * way) <= 0.05 * SLOP:
			# (it bends as here on so short a way, or the floor is all but level: to a fiftieth of SLOP)
			_on_p = p
			_on_h += (g + 0.5 * _on_bulge[i] * way) * way
			_on_slope -= g * E
			break
		_on_box(box, N, p, _on_t)
		g = _on_slope.dot(E)
		here = to
		if g * down >= 0.0 and to == -a * down:
			return -1
		if g * down > 0.0:
			from = here
			falls = g
		else:
			end = here
			rises = g
	return i


## For a displacement d of the centre its parallel-transported arm
## changes only along N. The support moves by d + t*dN plus the multiple
## of N which keeps it tangent at the contact. Thus apply I + t*dN to
## the projected vertical. The principal rates of N are 1/R on the arc
## (zero elsewhere) and -w'/r on the angular sphere.
## A face on a bulge of the floor rolls as a ball of the bulge's radius would, and is held back like one:
## the load may be ROLLING_RESISTANCE of that radius to either side of the top. On the top alone it
## rocked for ever.
func _floor_contacts(c: Cube, box: Array[Vector4], group: String, contacts: Array[Contact]) -> void:
	var support := _floor_support(c.half, box, NEAR)
	var low := _lows(c, box, support)
	for at: Array in _floor_places(c, support, low):
		contacts.append(Contact.new(c, at[0], at[1], at[2], FRICTION_CUBE, group))
	_low[group] = low


## The places of support (_floor_support) as cube c moves: [place, the height's derivative by its way, the second one along
## each axis, the height], in body coordinates.
func _lows(c: Cube, box: Array[Vector4], support: Array) -> Array:
	var out := []
	if support.is_empty():
		return out
	var l := c.l
	space._profile(l)                    # for all of them
	var k := -space._dw / space._r
	var kl := 1.0 / space.fillet if space.Lc < absf(l) and absf(l) < space.L else 0.0
	for pt: Array in support:
		var t: float = pt[2]
		var angular := 1.0 + t * k
		var g := space._project(c.n, pt[3]) * Vector4(1.0 + t * kl, angular, angular, angular)
		out.append([pt[0], to_body(c.F, g), pt[4], pt[1]])
	return out


## Where the floor holds cube c, less than SLOP under it: [place and unit normal in body coordinates, how deep in the floor]
## each. support and low: its places, as _floor_support and _lows have them.
func _floor_places(c: Cube, support: Array, low: Array) -> Array:
	var out := []
	var half := c.half
	for m in low.size():
		var p: Vector3 = low[m][0]
		var slope: Vector3 = low[m][1]
		var bulge: Vector3 = low[m][2]
		var size := slope.length()
		if low[m][3] >= SLOP or size == 0.0:
			continue
		var up := slope / size
		var deep: float = -low[m][3] / size
		var i: int = support[m][5]
		if i < 0 or bulge[i] <= 0.0:
			out.append([p, up, deep])
			continue
		for way: float in [-1.0, 1.0]:
			var to := p
			to[i] = clampf(p[i] + way * ROLLING_RESISTANCE / bulge[i], -half, half)
			out.append([to, up, deep])
	return out


## What cube c touches of b, or of what never moves: the floor and the static objects (null). where: a ball's centre,
## a cube's box (box4), made when first asked for.
func _look(c: Cube, b: Body, where: Dictionary, contacts: Array[Contact]) -> void:
	if not where.has(c):
		where[c] = box4(c)
	var box: Array[Vector4] = where[c]
	if b == null:
		_floor_contacts(c, box, c.id + " floor", contacts)
		_static_contacts(c, c.id + " statics", contacts)
	elif b is Cube:
		if not where.has(b):
			where[b] = box4(b)
		_cube_contacts(c, box, b, where[b], c.id + " " + b.id, contacts)
	else:
		_ball_contacts(c, box, b, where[b], c.id + " " + _name(b), contacts)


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
		contacts.append(Contact.new(c, h[0], Vector3(f[0].dot(h[1]), f[1].dot(h[1]), f[2].dot(h[1])), h[2],
				FRICTION_CUBE, group))


## A ball (or a hand) against the cube: the point of the box closest to the ball's centre, in R^4. A free ball
## whose centre is inside goes out by the nearest face: as a floor closes the throat, it takes all the toys that lie there
## to one place. (Not one that a hand places: there the cube alone would have to leave, by as much at a stroke.)
## B: that centre.
func _ball_contacts(c: Cube, box: Array[Vector4], b: Ball, B: Vector4, group: String, contacts: Array[Contact]) -> void:
	var C := box[0]
	var d := B - C
	var rad := b.radius
	var a := c.half
	if d.length() > rad + 2.0 * a:
		return
	var X := box[1]
	var Y := box[2]
	var Z := box[3]
	var N := box[4]
	var q := Vector4(clampf(d.dot(X), -a, a), clampf(d.dot(Y), -a, a), clampf(d.dot(Z), -a, a), clampf(d.dot(N), -a, a))
	var D := B - (C + q.x * X + q.y * Y + q.z * Z + q.w * N)
	var dist := D.length()
	if dist >= rad + SLOP:
		return
	var at := Vector3(q.x, q.y, q.z)
	if dist < 1e-6:
		if b.held != &"":
			return
		var k := at.abs().max_axis_index()
		var side := -1.0 if at[k] < 0.0 else 1.0
		dist = side * at[k] - a
		at[k] = side * a
		D = side * box[1 + k]
	_wake(c, b)
	var ct := Contact.new(c, at, -_in_box(box, D).normalized(), rad - dist, 0.0, group)
	ct.b = b
	ct.nb = to_body(_axes(b), space.project(b.l, b.n, D)).normalized()
	contacts.append(ct)


## A vector of R^4 along a box's three axes in the space: its projection onto the space there, in body coordinates.
static func _in_box(box: Array[Vector4], D: Vector4) -> Vector3:
	return Vector3(D.dot(box[1]), D.dot(box[2]), D.dot(box[3]))


## Two cubes part along one direction, the normal of the face that is least deep in the other cube.
## Were it each point's own nearest face, a point resting near an edge would push sideways: a stack
## of equal cubes would tremble, never sleep and shake itself apart.
func _cube_contacts(P: Cube, bp: Array[Vector4], Q: Cube, bq: Array[Vector4], group: String, contacts: Array[Contact]) -> float:
	var D := bp[0] - bq[0]
	var Bp := Projection(bp[0], bp[1], bp[2], bp[3])
	var Bq := Projection(bq[0], bq[1], bq[2], bq[3])
	var hp := P.half
	var hq := Q.half
	var way := Vector4.ZERO
	var least := INF
	var gaps := []                       # none of the other's points is in a cube that has a gap to it along an axis of its own
	for box: Array[Vector4] in [bp, bq]:
		var own := INF
		for i in [1, 2, 3]:
			var A := box[i]
			var p := (A * Bp).abs()          # its parts along their axes: y, z and w (x: along the centre)
			var q := (A * Bq).abs()
			var off := A.dot(D)
			var deep := hp * (p.y + p.z + p.w) + hq * (q.y + q.z + q.w) - absf(off)
			own = minf(own, deep)
			if deep < least:
				least = deep
				way = A if off > 0.0 else -A
		gaps.append(own < -SLOP)
	if not gaps[1]:
		_points_in_box(P, bp, Q, bq, way, group, contacts)
	if not gaps[0]:
		_points_in_box(Q, bq, P, bp, -way, group, contacts)
	return least


## Corners and edge midpoints of cube P inside cube Q's box push P out through the face of Q that
## looks most along way.
func _points_in_box(P: Cube, bp: Array[Vector4], Q: Cube, bq: Array[Vector4], way: Vector4, group: String, contacts: Array[Contact]) -> void:
	var half := P.half
	var aq := Q.half
	var along := _in_box(bq, way)
	var k := along.abs().max_axis_index()
	var side := signf(along[k])
	var out := Vector3.ZERO              # through that face, along Q's axes
	out[k] = side
	var to_q := Basis(_in_box(bq, bp[1]), _in_box(bq, bp[2]), _in_box(bq, bp[3]))
	var D := bp[0] - bq[0]
	var from := _in_box(bq, D)
	# and how far a point of P is from Q along Q's fourth axis
	var N := bq[4]
	var off := Vector3(N.dot(bp[1]), N.dot(bp[2]), N.dot(bp[3]))
	var apart := N.dot(D)
	var reach := aq + SLOP
	var before := contacts.size()
	for s: Vector3 in SAMPLES:
		var p := half * s
		var q := from + to_q * p
		if absf(q.x) < reach and absf(q.y) < reach and absf(q.z) < reach and absf(apart + off.dot(p)) < reach:
			var ct := Contact.new(P, p, (out * to_q).normalized(), aq - side * q[k], FRICTION_CUBE, group)
			ct.b = Q
			ct.rb = q
			ct.nb = -out
			ct.to_b = to_q
			contacts.append(ct)
	if contacts.size() > before:
		_wake(P, Q)
		_wake(Q, P)
