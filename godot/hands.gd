class_name Hands
extends RefCounted
## Use the grip pose for contact and the aim pose for pointing (README.md, «Управление»).
## Transport the room axes along the geodesic from the head to the grip. Holding a
## toy in these axes preserves the offset and orientation even through the throat.
##
## A pulled toy flies as if thrown, and is led all the way (_lead): through the throat no single throw
## arrives, the least change of it moves its end by tens of metres. It is pointed at where the hand sees
## it (_aim) and comes along the geodesic it is seen by, so whatever a hand sees and points at comes,
## through a throat of any shape. The log has the pulls under "pull:".

const RADIUS := 0.04             # m: the ball drawn at each hand's grip; it pushes the toys
const REACH := 0.12              # m from the hand's centre to a toy's surface: the grip takes it
const GRIP_ON := 0.7             # the grip's value that grabs, and the one below which it lets
const GRIP_OFF := 0.45           # go: apart, so a half-closed hand does not grab and drop by turns
const COLOR := Color(0.55, 0.62, 0.75)
const COLOR_READY := Color(0.35, 0.95, 0.5)   # a toy within reach, or held
const COLOR_AIM := Color(1.0, 0.6, 0.2)       # a toy aimed at, locked on or pulled
const VELOCITY_WINDOW := 0.06    # s of recent places a velocity is taken from (_velocity)
const STALE := 0.1               # s: with the newest place older than this, no velocity (tracking lost)
const MAX_THROW_SPEED := 25.0    # m/s: a tracking glitch at the release flings nothing farther
const MAX_THROW_SPIN := 40.0     # rad/s
const SET_DOWN_SPEED := 0.15     # m/s and rad/s: a hand slower than this, turning slower than
const SET_DOWN_SPIN := 1.0       # this, sets its toy down at rest
const OPENING := 0.15            # s: how far back at most the opening of a hand is looked for
const JERK := 0.75               # m/s and rad/s: what a still hand may gain while it opens and yet not throw
const JERK_SPIN := 2.5           # (_release)
const LOGGED := 0.3              # s before a hand lets go: the log has its speed then too
const NEW_BALL_RADIUS := 0.2     # m: a new ball in the right hand (its button: README.md)
const NEW_CUBE_HALF := 0.15      # m: a new cube in the left hand
# pulling (this file's top)
const PULL_RANGE := 30.0         # m along the pointing geodesic, the way through the curved zone not counted (_range)
const AIM_ANGLE := deg_to_rad(8.0)   # a toy is seen at most this far off the hand's direction, by its surface
const AIM_STICK := 0.6           # the toy aimed at counts as this much as far off (no flicker between two)
const AIM_TOL := 1e-3            # of a toy's turn round the throat: near enough to tell which one is pointed at
const AIM_EVERY := 4             # frames: how often a hand aims (the hands by turns)
const FLICK_TURN := 6.0          # rad/s: the wrist turning up this fast is a flick,
const FLICK_SPEED := 1.2         # m/s: and the hand moving opposite its aim, or up, this fast
const PULL_TIME := 0.35          # s: the flight's time, and per metre of the way,
const PULL_TIME_PER_M := 0.055   # at most PULL_TIME_MAX,
const PULL_TIME_MAX := 1.2
const PULL_MAX_SPEED := 40.0     # m/s: but no faster than this on the mean
const PULL_RECOVER := 0.2        # s: a toy held up or knocked off its way gets its speed back in this: soon enough
                                 # against the air, and what holds it is pushed, not battered
const PULL_HELD := 1.0           # s: how long one that comes no nearer is pulled on: it may get round what holds it
const PULL_NEARER := 0.99        # of its way: what counts as nearer. One pulled at a throat all under the floor, or at a
                                 # hand behind a box, creeps nearer by ever less, and would hang there for seconds
const PULL_LATE := 0.4           # s past the planned arrival: a toy not caught by then is let be
const CATCH_REACH := 0.3         # m from the hand's centre to its pulled toy's surface: a closed hand catches it
const CATCH_GLIDE := 2.0         # m/s: a caught toy slides in until it touches the hand
const BEAM_STEP := 0.15          # between a beam's points (_beam): share of the way so far
const BEAM_NEAR := 0.3           # (and of this many m more, at the hand),
const BEAM_TURN := 0.08          # and rad of its turn round the throat's centre, at most
const BEAM_RADIUS := 0.003       # m: a beam's radius at the hand
const BEAM_GROW := 0.0015        # m more per metre along it
const BEAM_COLOR := Color(0.85, 0.9, 1.0)   # a beam at no toy

var space: WormholeSpace
var world: BallWorld
var list: Array[Hand] = []      # left, right; none on the desktop
var clock := 0.0                # s: the recent places' times
var frames := 0                 # update's: the hands aim by turns (_pull)
var colors := RandomNumberGenerator.new()  # the next toy's colour belongs to this scene
var beam := false               # the pointing geodesics drawn (_beam; the menu's «луч прицела»)
var seen := Transform3D.IDENTITY  # the head in the room at the last update


## One hand.
class Hand:
	var input: Controls.Hand          # the grip, aim and buttons sampled for this frame
	# where the hand is in the curved space (l, n) and its velocity U: what it pushes the toys with;
	# held is its own tracker (kinematic)
	var ball := BallWorld.Ball.new()
	var F: Array = []                  # its axes there
	var on := false                    # tracked and active this frame
	var tracked := false
	var closed := false                # the grip, with the gap between GRIP_ON and GRIP_OFF
	var ready := false                 # a toy within reach, or held: drawn in COLOR_READY
	var held: BallWorld.Body           # the toy it holds, or null
	var off := Vector3.ZERO            # the held toy's offset, in the hand's axes
	var rel: Array = []                # a held cube's axes in the hand's axes carried to it
	var hist: Array = []               # the hand's recent places [t, l, n]
	var thist: Array = []              # the held toy's [t, l, n, F]
	var parting: Array = []            # its velocity in the room's axes and its toy's spin when the grip leapt to 0
	var grip := 0.0                    # its grip's last value
	var whole := 0.0                   # s (clock): when it was last not falling
	var motion: Array = []             # the hand's velocity and turning in the room, the last LOGGED s [t, v, w]
	var glide := false                 # a caught toy sliding in: off goes to snug
	var snug := Vector3.ZERO
	# pulling (this file's top)
	var room: Array = []               # the room's axes at the hand: x, y (up), z
	var moves: Array = []              # its recent grip poses in the room [t, origin, basis]: a flick
	var aimed: BallWorld.Body          # the toy it points at, or null
	var aim_room := Vector3.ZERO       # the room's direction it pointed in at it
	var aim_s := 0.0                   # m: the way it is seen by (WormholeSpace.sight),
	var aim_turn := 0.0                # how far that turns round the throat's centre
	var aim_side := Vector3.ZERO       # and to which side from the hand
	var aim_y: Array[float] = []       # where the last search for each toy's first images ended (_seen_from)
	var locked := false                # the grip closed on the toy aimed at: a flick pulls it
	var locked_at := 0.0               # s (clock): when
	var pull: Pull                     # the toy it throws to itself, or null
	var beam_pts := PackedVector4Array()   # its beam (_beam): points of R^4, radii, colour
	var beam_r := PackedFloat32Array()
	var beam_col := Color.WHITE

	## As BallWorld.Ball.values.
	func values() -> Array:
		return [input, ball, F.duplicate(), on, tracked, closed, ready, held, off, rel.duplicate(), hist.duplicate(),
			thist.duplicate(), parting.duplicate(), grip, whole, motion.duplicate(), glide, snug, room.duplicate(),
			moves.duplicate(), aimed, aim_room, aim_s, aim_turn, aim_side, aim_y.duplicate(), locked, locked_at, pull,
			beam_pts, beam_r, beam_col]


## A toy a hand pulls, in flight.
class Pull extends RefCounted:
	var toy: BallWorld.Body
	var T := 0.0                       # s: the flight's time (_lead), and how much of it is over
	var t := 0.0
	var near := INF                    # m: the least way it has had to go yet, and when (t)
	var near_t := 0.0
	var fast := 0.0                    # m/s: the fastest a throw as far in that time can be; it is led no faster
	var turn := 0.0                    # the geodesic it comes by (WormholeSpace.sight, from the toy): how far
	var side := Vector3.ZERO           # that turns round the throat's centre, to which side, and its y
	var y := 0.5

	## As BallWorld.Ball.values.
	func values() -> Array:
		return [toy, T, t, near, near_t, fast, turn, side, y]


func _init(p_space: WormholeSpace, p_world: BallWorld) -> void:
	space = p_space
	world = p_world


## Main adds the left controller's hand first.
func add(tracker: StringName) -> void:
	var h := Hand.new()
	h.input = Controls.Hand.new()
	h.ball.radius = RADIUS
	h.ball.held = tracker
	list.append(h)


## hp gives the head and room axes in curved space, head the tracked pose in the room.
## Inactive hands must stay hidden and leave held toys at rest until tracking resumes.
func update(delta: float, hp: Array, head: Transform3D, controls: Controls, active: bool, new_ball: bool, new_cube: bool) -> void:
	clock += delta
	frames += 1
	seen = head
	for i in list.size():
		var h := list[i]
		if h.input == null:
			continue                       # manually placed for drawing only
		h.input = controls.hands[i]
		var c := h.input
		h.on = false
		if not active:
			_hold_still(h)
			h.tracked = false
			h.aimed = null
			h.locked = false
			h.beam_pts = PackedVector4Array()
			continue
		var tracked := c.tracked
		if tracked and not h.tracked:
			# back from a gap in tracking: the places before it are no motion
			h.hist.clear()
			h.thist.clear()
			h.moves.clear()
		h.tracked = tracked
		if tracked:
			_put(h, hp)
			_remember(h.hist, [clock, h.ball.l, h.ball.n])
			_remember(h.moves, [clock, c.grip.origin, c.grip.basis.orthonormalized()])
			h.ball.U = _velocity(h.hist)[0]
			h.on = true
		if c.squeeze >= h.grip:
			h.whole = clock
		h.grip = c.squeeze
		h.motion.append([clock] + _room_velocity(h))
		while clock - h.motion[0][0] > LOGGED + 1e-6:
			h.motion.pop_front()
		# the held toy where the hand is now, also in the frame it lets go
		if h.on:
			_carry(h, delta)
		else:
			_hold_still(h)
		# a grip that leapt to 0 is believed late: if the hand did open, it threw then
		if h.input.late == 0.0:
			h.parting = []
		elif h.parting.is_empty():
			h.parting = [BallWorld.to_body(h.room, _velocity(h.hist)[0]), _velocity(h.thist)[1]] if h.room else [Vector3.ZERO, Vector3.ZERO]
		# the grip, with a gap between grabbing and letting go
		var g := c.squeeze
		var was := h.closed
		h.closed = g > GRIP_OFF if was else g > GRIP_ON
		if h.closed and not was and h.on:
			var toy := _nearest(h)
			if toy:
				_take(i, toy)
			elif h.aimed and h.pull == null:
				h.locked = true
				h.locked_at = clock
				h.input.pulse(0.35, 0.04)
				Journal.line("pull: %s hand locks on a %s %.2f m away" % [_name(i), _kind(h.aimed), h.aim_s])
		elif was and not h.closed:
			_release(i)
			h.locked = false
		_pull(i, delta)
		_beam(h)
		if h.on and h.pull == null and ((i == 1 and new_ball) or (i == 0 and new_cube)):
			_new_toy(i, i == 0)
		var ready := h.held != null or (h.on and _nearest(h) != null)
		if ready and not h.ready and h.held == null:
			h.input.pulse(0.15, 0.02)    # a tick: within reach
		h.ready = ready


## Hand h where its grip pose is, the head (seen) at hp: its place in the space and the room's axes there.
func _put(h: Hand, hp: Array) -> void:
	var off := h.input.grip.origin - seen.origin
	var at := hp
	if off.length() > 1e-6:
		var dir := WormholeSpace.combine(hp[2], off)
		at = space.geodesic(hp[0], hp[1], dir / dir.length(), dir.length(), hp[2])
	var b := h.input.grip.basis.orthonormalized()
	h.ball.l = at[0]
	h.ball.n = at[1]
	h.room = at[2]
	h.F = [WormholeSpace.combine(at[2], b.x), WormholeSpace.combine(at[2], b.y), WormholeSpace.combine(at[2], b.z)]


## The hands as kinematic balls for the physics: they push the toys.
func balls() -> Array[BallWorld.Ball]:
	var out: Array[BallWorld.Ball] = []
	for h in list:
		if h.on and h.input:
			out.append(h.ball)
	return out


## The hands to draw: [centre as a point of R^4, colour with the radius] (Toys.draw).
func drawn() -> Array:
	var out := []
	for h in list:
		if h.on:
			var c := COLOR_READY if h.ready else (COLOR_AIM if h.aimed or h.pull else COLOR)
			out.append([space.embed(h.ball.l, h.ball.n), Vector4(c.r, c.g, c.b, RADIUS)])
	return out


## The toys the hands aim at, are locked on or pull, to draw lit: {toy: how much, 0 to 1}
## (Toys.glow); one aimed at only pulses.
func lit() -> Dictionary:
	var out := {}
	for h in list:
		if h.pull:
			out[h.pull.toy] = 0.8
		elif h.aimed:
			out[h.aimed] = 0.8 if h.locked else 0.5 + 0.25 * sin(TAU * 2.0 * clock)
	return out


## Both hands empty (the toys put back).
func empty() -> void:
	for h in list:
		h.held = null
		h.glide = false
		h.aimed = null
		h.locked = false
		h.pull = null


## The space changed (the throat's length or height, main.set_length, main.set_lift): every frame while the menu's stick is held,
## or at once. hp: the head's place now for its pose at the last update (seen). Nothing is let go: a hand
## holds, throws, locks on and flicks on meanwhile. Each goes where the same pose puts it now, and
## its recent places and its toy's go along, so that a still hand gets no velocity from the change.
## A pulled toy is led on by the way there is now.
func space_changed(hp: Array) -> void:
	for h in list:
		if h.input == null:
			continue                       # manually placed for drawing only
		_put(h, hp)
		h.hist = _moved(h.hist, h.ball.l, h.ball.n)
		if h.held:
			var at := _hold_point(h)
			h.thist = _moved(h.thist, at[0], at[1])
		if h.pull:
			h.pull.near = INF


## Recent places (hist or thist) moved together, their newest to (l, n): new samples, as a frame of
## the history (scene/frame.gd) keeps the old ones.
static func _moved(places: Array, l: float, n: Vector3) -> Array:
	if places.is_empty():
		return places
	var newest: Array = places[-1]
	var dl: float = l - newest[1]
	var R := Basis(Quaternion(newest[2], n))
	var turn := func(A: Vector4) -> Vector4:
		var u := R * Vector3(A.y, A.z, A.w)
		return Vector4(A.x, u.x, u.y, u.z)
	return places.map(func(at: Array) -> Array:
		return [at[0], at[1] + dl, R * at[2]] + ([at[3].map(turn)] if at.size() > 3 else []))


## Call whenever a pose jumps (placement, snap turn, landing or recentering). A velocity
## estimate across the jump would turn a stationary release into a throw. The pull gesture
## also needs a continuous history in room coordinates.
func forget_motion() -> void:
	for h in list:
		h.hist.clear()
		h.thist.clear()
		h.moves.clear()


## The toy nearest to hand h's centre within REACH of its surface (not one it holds; the one it
## pulls within CATCH_REACH), or null.
func _nearest(h: Hand) -> BallWorld.Body:
	var P := space.embed(h.ball.l, h.ball.n)
	var best: BallWorld.Body = null
	var best_d := REACH
	for b: BallWorld.Body in world.balls + world.cubes:
		if b.held == h.ball.held:
			continue
		var d := world.distance_to(b, P)
		if h.pull and h.pull.toy == b:
			d -= CATCH_REACH - REACH
		if d < best_d:
			best_d = d
			best = b
	return best


## Hand i takes the toy where it is: from now on it keeps its place and its turn against the
## hand, as an offset in the hand's axes (the geodesic from the hand that reaches it) and, for a
## cube, its axes in the hand's axes carried there. Taken from the other hand, that one lets go;
## pulled, the pull ends, and the hand that pulled it draws it in until it touches.
func _take(i: int, toy: BallWorld.Body) -> void:
	var h := list[i]
	var other := list[1 - i]
	if other.held == toy:
		world.event(toy, "released", "hand_over")
		other.held = null
	var caught := h.pull != null and h.pull.toy == toy
	for hh in list:
		if hh.pull and hh.pull.toy == toy:
			hh.pull = null
		if hh.aimed == toy:
			hh.aimed = null
			hh.locked = false
	_release(i)
	toy.held = h.ball.held
	toy.ghost = &""
	var D := space.toward(h.ball.l, h.ball.n, toy.l, toy.n)
	h.held = toy
	world.event(toy, "held", "catch" if caught else _name(i))
	h.off = BallWorld.to_body(h.F, D)
	h.thist = []
	var size: float = (toy as BallWorld.Cube).half if toy is BallWorld.Cube else (toy as BallWorld.Ball).radius
	h.snug = h.off.normalized() * (size + RADIUS)
	h.glide = caught and h.off.length() > h.snug.length()
	if toy is BallWorld.Cube:
		var at := _hold_point(h)
		h.rel = []
		for A: Vector4 in (toy as BallWorld.Cube).F:
			h.rel.append(BallWorld.to_body(at[2], A))
	h.input.pulse(0.6, 0.06)
	Journal.line("%s: %s hand takes a %s (%.2f m from the hand)" % ["catch" if caught else "grab", _name(i), _kind(toy), D.length()])


## Where hand h holds its toy: the end of the geodesic of its offset, with the hand's axes there.
func _hold_point(h: Hand) -> Array:
	var D := WormholeSpace.combine(h.F, h.off)
	if D.length() < 1e-7:
		return [h.ball.l, h.ball.n, h.F]
	return space.geodesic(h.ball.l, h.ball.n, D / D.length(), D.length(), h.F)


## The held toy follows hand h (a caught one sliding in); its velocity (and a cube's spin) from its
## recent places: what it pushes others with.
func _carry(h: Hand, delta: float) -> void:
	if h.held == null:
		return
	if h.glide:
		h.off = h.off.move_toward(h.snug, CATCH_GLIDE * delta)
		h.glide = not h.off.is_equal_approx(h.snug)
	var toy := h.held
	var cube := toy as BallWorld.Cube
	var at := _hold_point(h)
	toy.l = at[0]
	toy.n = at[1]
	var F := []
	if cube:
		F = WormholeSpace.orthonormalize([WormholeSpace.combine(at[2], h.rel[0]),
				WormholeSpace.combine(at[2], h.rel[1]), WormholeSpace.combine(at[2], h.rel[2])])
		cube.F = F
	_remember(h.thist, [clock, at[0], at[1], F])
	var v := _velocity(h.thist)
	toy.U = v[0]
	if cube:
		cube.w = v[1]


## Stop the held body's contact velocity so it cannot push another toy with an
## old sample. A release during a brief tracking gap can still use the last hand
## motion until STALE. On reacquisition update clears the histories before sampling.
func _hold_still(h: Hand) -> void:
	if h.held == null:
		return
	h.held.U = Vector4.ZERO
	if h.held is BallWorld.Cube:
		(h.held as BallWorld.Cube).w = Vector3.ZERO


## Hand i lets its toy go: it flies off with the hand's velocity and turns as the hand turned. Not
## with its own velocity in the hand: held off the hand (up to REACH plus its size from the hand to
## its centre), it also moves with the turn of the wrist times that lever, and a flick of the wrist
## would throw it far too fast.
## The fingers that open jerk the hand, and a ball it sets down would roll away. So of what the hand
## gained since its grip began to fall the toy does not get the first JERK, less the speed the hand had by
## then (_unjerked): a moving hand rolls or tosses its toy as it moves. JERK is the fastest of the slow releases in
## two sessions on the Frame, whose balls rolled (2026-12-27, up to 0.73 m/s; cubes turned at up to 2.2 rad/s). How
## fast those hands were before is not known: the log's line has it since.
func _release(i: int) -> void:
	var h := list[i]
	if h.held == null:
		return
	var toy := h.held
	var cube := toy as BallWorld.Cube
	h.held = null
	h.glide = false
	toy.held = &""
	var U: Vector4 = WormholeSpace.combine(h.room, h.parting[0]) if h.parting else _velocity(h.hist)[0]
	var spin: Vector3 = h.parting[1] if h.parting else _velocity(h.thist)[1]
	var now: Array = h.motion[-1]
	var early: Array = h.motion[0]
	var began: Array = now
	for at: Array in h.motion:
		if at[0] >= maxf(h.whole, clock - OPENING) - 1e-6:
			began = at
			break
	if not h.parting and _weights(h.hist):       # not if the hand was just moved, not by the wearer (forget_motion)
		U -= WormholeSpace.combine(h.room, now[1] - _unjerked(now[1], began[1], JERK))
		if cube:
			var lost: Vector3 = h.input.grip.basis.orthonormalized().transposed() * (now[2] - _unjerked(now[2], began[2], JERK_SPIN))
			spin -= Vector3(lost.dot(h.rel[0]), lost.dot(h.rel[1]), lost.dot(h.rel[2]))
	var D := WormholeSpace.combine(h.F, h.off)
	if D.length() > 1e-7 and U != Vector4.ZERO:
		U = space.geodesic(h.ball.l, h.ball.n, D / D.length(), D.length(), [U])[2][0]    # carried to the toy
	if U.length() > MAX_THROW_SPEED:
		U *= MAX_THROW_SPEED / U.length()
	# a hand held still sets its toy down at rest: the tracking's tremble would push it
	var gentle := U.length() < SET_DOWN_SPEED and spin.length() < SET_DOWN_SPIN
	world.event(toy, "released", "set_down" if gentle else "throw")
	var height := world.above(toy)
	toy.U = Vector4.ZERO if gentle else U
	toy.still = 0.0
	if cube:
		cube.w = Vector3.ZERO if gentle else spin.limit_length(MAX_THROW_SPIN)
	toy.ghost = h.ball.held      # this hand does not push it until they are apart
	toy.apart = 0.0
	Journal.line("%s: %s hand lets a %s go at %.2f m/s%s; the hand at %.2f (%.2f level), at %.2f (%.2f level) %.0f ms before, when its grip began to fall, at %.2f (%.2f level) %.0f ms before; %.2f m above what is under it" % [
			"set down" if gentle else "throw", _name(i), _kind(toy), toy.U.length(), (", spin %.1f rad/s" % spin.length()) if cube else "",
			now[1].length(), _level(now[1]), began[1].length(), _level(began[1]), 1000.0 * (clock - began[0]),
			early[1].length(), _level(early[1]), 1000.0 * (clock - early[0]), height])


## The hand's velocity now without the jerk it got since it began to open, at began: never more than now, or a hand
## that brought its toy and stopped would send it on.
static func _unjerked(now: Vector3, began: Vector3, jerk: float) -> Vector3:
	return (now - (now - began).limit_length(maxf(jerk - began.length(), 0.0))).limit_length(now.length())


static func _level(v: Vector3) -> float:
	return Vector2(v.x, v.z).length()


## A new ball (right) or cube (left) just in front of hand i, moving with it: none while the hand
## holds a toy; held if the grip is closed. The oldest toy goes if there are too many
## (BallWorld.MAX_BALLS, MAX_CUBES), never a held one.
func _new_toy(i: int, cube: bool) -> void:
	var h := list[i]
	if h.held:
		return
	var size := NEW_CUBE_HALF if cube else NEW_BALL_RADIUS
	# 1 cm from the hand's ball: not touching it
	var at := space.geodesic(h.ball.l, h.ball.n, -h.F[2], size + RADIUS + 0.01, h.F + [h.ball.U])
	var toy: BallWorld.Body
	if cube:
		toy = world.add_cube(at[0], at[1], at[2][3], at[2].slice(0, 3), Vector3.ZERO, size,
				Toys.CUBE_COLORS[colors.randi() % Toys.CUBE_COLORS.size()], "left_hand")
	else:
		toy = world.add(at[0], at[1], at[2][3], size, Toys.BALL_COLORS[colors.randi() % Toys.BALL_COLORS.size()], "right_hand")
	if toy == null:
		return
	Journal.line("new %s in the %s hand" % [_kind(toy), _name(i)])
	if h.closed:
		_take(i, toy)


# ---------------------------------------------------------------- pulling (this file's top)

## Hand i's pull this frame: its toy's flight (_fly); else locked on, a flick throws it (_launch); else
## an empty open hand aims (_aim), every AIM_EVERY frames.
func _pull(i: int, delta: float) -> void:
	var h := list[i]
	if h.pull:
		_fly(i, delta)
	elif not h.on or h.held:
		h.aimed = null
		h.locked = false
	elif h.locked:
		if not _pullable(h.aimed):
			h.aimed = null
			h.locked = false
		elif _flicked(h):
			_launch(i)
	elif not h.closed:
		if (frames + 2 * i) % AIM_EVERY == 0:
			_aim(h)                         # by turns: one hand a frame at most
	else:
		h.aimed = null


## A toy a hand may aim at: in the world, held by none and pulled by none.
func _pullable(b: BallWorld.Body) -> bool:
	if b == null or not (world.cubes.has(b) if b is BallWorld.Cube else world.balls.has(b)):
		return false
	return b.held == &"" and not _pulled(b)


func _pulled(b: BallWorld.Body) -> bool:
	for h in list:
		if h.pull and h.pull.toy == b:
			return true
	return false


## What hand h points at: of the toys beyond its reach, the one it sees nearest to the direction of its aim
## pose's -z, by its surface, within AIM_ANGLE (the one aimed at already counts AIM_STICK as far off; of
## those it points right at, the nearest): h.aimed, how far it is, how far the way to it turns round the
## throat's centre and to which side; a tick in the hand at a new one.
## It is the angle to the toy's image (_seen_from), through the throat too. How many metres from the toy the
## geodesic along the hand's direction passes would not do: rays part in the throat, and a degree there is
## metres in the other universe.
func _aim(h: Hand) -> void:
	var way := _pointing(h)
	var P: Vector4 = way[1]
	h.aim_y.resize(2 * (world.balls.size() + world.cubes.size()))
	var found := []                        # [how far off it is seen, how far it is, toy, size, sight's]
	for c: Array in _candidates():
		var b: BallWorld.Body = c[0]
		if (c[1] - P).length() - c[3] < REACH and world.distance_to(b, P) < REACH:
			continue                       # within reach: the grip takes it
		for im: Array in _seen_from(h, way, c):
			var k: float = im[0] * (AIM_STICK if b == h.aimed else 1.0)
			if k < tan(AIM_ANGLE):
				found.append([k, im[1], b, c[2], im[2]])
	found.sort_custom(func(x: Array, z: Array) -> bool: return x[0] < z[0] or (x[0] == z[0] and x[1] < z[1]))
	while found and _hidden(h, found[0][4], found[0][3]):
		found.pop_front()
	var toy: BallWorld.Body = found[0][2] if found else null
	if toy and toy != h.aimed:
		h.input.pulse(0.1, 0.015)
	h.aimed = toy
	h.aim_room = way[0]
	if toy:
		var seen: Array = found[0][4] if found[0][4] else space.sight(h.ball.l, h.ball.n, toy.l, toy.n, 0.0)
		h.aim_s = seen[1]
		h.aim_turn = seen[2]
		h.aim_side = seen[3]


## The images hand h may point at toy c by (_candidates), pointing as way says (_pointing): [the tangent of
## the angle between its direction and the toy's surface, how far the toy is, WormholeSpace.sight's; empty if
## it is seen straight]: the first one, seen straight or by the shortest way, unless it is out of range or
## too far off to look for; and of the farther ones, that turn round the centre by more than PI, the one the
## geodesic along the hand's direction leads to. Those are by the throat's rim, thin as a hair, and a hand
## that points near the rim means what it sees beside it. So the geodesic must pass the toy as near as a
## hand may miss it by, and hit one that is seen straight too.
func _seen_from(h: Hand, way: Array, c: Array) -> Array:
	var b: BallWorld.Body = c[0]
	var V: Vector4 = c[1] - way[1]
	var D: Vector4 = way[3]
	var size: float = c[2]
	var l := h.ball.l
	var n := h.ball.n
	var u := Vector3(D.y, D.z, D.w)
	var far := V.length()
	var straight := _straight(way[1], c[1])
	var out := []
	var tangent := func(direction: float, dist: float, radius: float) -> float:
		return tan(clampf(acos(clampf(direction, -1.0, 1.0)) - atan(radius / maxf(dist, 0.1)), 0.0, 1.5))
	var most := AIM_ANGLE / AIM_STICK + atan(size / far)
	if straight:
		if far > PULL_RANGE:
			return out                     # the others are farther still
		out.append([tangent.call(V.dot(way[2]) / far, far, size), far, []])
	elif absf(l) > space.L and acos(clampf(-signf(l) * D.x, -1.0, 1.0)) - asin(space.Rout / space.r(l)) > most:
		return out                         # not seen inside the shell

	# The light goes round the throat on every side. So the image of a toy opposite the hand is an arc, a ring if
	# the line through the centre meets the toy. to: the side, of those the arc spans, nearest to the hand's
	# (e); cut: how much of the toy lies along it; turn: how far a path to that side turns to its middle there.
	var first := n.angle_to(b.n)
	var rb := space.r(b.l)
	var e := u.normalized()
	var other := u.dot(b.n) < 0.0              # the shortest way goes to the other side
	var across := b.n - b.n.dot(n) * n
	var to := (-across if other else across).normalized()
	var spans := size / maxf(rb * across.length(), 1e-9)        # the sine of half the arc
	var aside := e - e.dot(to) * to
	var cut := 0.0
	if spans > aside.length():
		to = e
		cut = sqrt(maxf(size * size - pow(rb * aside.length() * across.length(), 2.0), 0.0))
	else:
		to = sqrt(1.0 - spans * spans) * to + spans * aside.normalized()
	if not straight and u.length() * e.distance_to(to) > most:
		return out
	var turn := fposmod(atan2(b.n.dot(to), b.n.dot(n)), TAU)
	if not straight:
		if absf(u.dot(n.cross(b.n))) <= sin(minf(most, 0.5 * PI)) * across.length():
			var seen := space.sight(l, n, b.l, b.n, 0.0, Vector3.ZERO, h.aim_y[2 * c[4]], AIM_TOL)
			h.aim_y[2 * c[4]] = seen[4]
			if seen[1] > _range():
				return out
			out.append([tangent.call(D.dot(seen[0]), seen[1], size), seen[1], seen])
		if first > 0.5 * PI and (not other or spans >= 1.0):
			var half := minf(turn, PI)
			var seen := space.sight(l, n, b.l, cos(half) * n + sin(half) * to, half, to, h.aim_y[2 * c[4] + 1], AIM_TOL)
			h.aim_y[2 * c[4] + 1] = seen[4]
			if seen[1] > _range():
				return out
			out.append([tangent.call(D.dot(seen[0]), seen[1], cut), seen[1], seen])
	# through the throat what is nearer the centre than the first one turns less than any other
	if not other and l * b.l < 0.0 and out and D.x * D.x > out[0][2][0].x * out[0][2][0].x:
		return out
	var least := turn if other else turn + TAU               # what a farther one turns by
	var at := space.turn_at(l, D.x, space.r(l) * u.length(), b.l)
	var miss := 0.0 if straight else tan(AIM_ANGLE) * at[1]
	var meets := at[0] > (0.5 * least if other else 0.5 * (turn + least)) and at[0] < INF \
			and rb * b.n.distance_to(cos(at[0]) * n + sin(at[0]) * e) < size + miss
	if not meets:
		return out
	var seen := space.sight(l, n, b.l, cos(least) * n + sin(least) * to, maxf(at[0], least), to,
			space.way_y(l, b.l, space.r(l) * u.length()), AIM_TOL)
	if seen[1] <= _range():
		out.append([tangent.call(D.dot(seen[0]), seen[1], cut), seen[1], seen])
	return out


## The floor hides from hand h what it would see by a way (WormholeSpace.sight): that dips under it by
## more than the thing's size. Where the whole throat is over the floor, and along a straight line, a way
## between two places above it never dips. Into a throat that is all under it every way does.
func _hidden(h: Hand, seen: Array, size: float) -> bool:
	if seen.is_empty() or space.lift >= space.Rout:
		return false
	var low := INF
	for Q: Vector4 in space.ray(h.ball.l, h.ball.n, seen[0], seen[1], false, 0.25 * size)[0]:
		low = minf(low, Q.z)
	return low + space.lift < -size


## Where a path (_path) passes nearest the point C of R^4 seen from its start, the least distance to C
## for the way there: the way. Not where it passes nearest in R^4: a hand is often nearer a toy across the
## throat than its path ever comes.
static func _passes(path: Array, C: Vector4) -> float:
	var pts: Array = path[0]
	var lens: Array = path[1]
	var out := 0.0
	var least := INF
	for j in pts.size() - 1:
		var V: Vector4 = C - pts[j]
		var from: float = lens[j]
		var T: Vector4 = pts[j + 1] - pts[j]
		var length := T.length()
		# the two flat universes are 2 h apart in R^4, however long the way between them: only on the
		# toy's side of the throat's middle is a path near it
		if length < 1e-6 or (pts[j].w * C.w < 0.0 and pts[j + 1].w * C.w < 0.0):
			continue
		T /= length
		# x along this piece the distance is sqrt(h2 + (x - at)^2), the way from + x: their ratio has one
		# minimum, or falls all along
		var at := V.dot(T)
		var h2 := maxf(V.length_squared() - at * at, 0.0)
		var x := clampf(at + h2 / (from + at), 0.0, length) if from + at > 0.0 else length
		var ratio := sqrt(h2 + (x - at) * (x - at)) / maxf(from + x, 1e-9)
		if ratio < least:
			least = ratio
			out = from + x
	return out


## m along a pointing geodesic that a hand aims: a longer throat does not put what is seen through it
## out of reach.
func _range() -> float:
	return PULL_RANGE + 2.0 * space.L


## Where hand h points: [the room's direction, the hand as a point of R^4, the direction there as a
## vector of R^4, and as a tangent vector]: its aim pose's -z (else its grip pose's).
func _pointing(h: Hand) -> Array:
	var a := h.input.aim if h.input.pointed else h.input.grip
	var d := -a.basis.z.normalized()
	var D := WormholeSpace.combine(h.room, d)
	return [d, space.embed(h.ball.l, h.ball.n), space.embed_vector(h.ball.l, h.ball.n, D), D]


## Hand h's pointing geodesic (way: _pointing's) up to the floor or as far as a hand aims, as points of R^4
## and their lengths along it (WormholeSpace.ray). Flying low, a hand may be under the floor: that does not
## stop its beam then, which is seen from where it comes out (beam.gdshaderinc).
func _path(h: Hand, way: Array) -> Array:
	var P: Vector4 = way[1]
	return space.ray(h.ball.l, h.ball.n, way[3], PULL_RANGE if _straight(P, P + PULL_RANGE * way[2]) else _range(),
			space.height(h.ball.l, h.ball.n) > 0.0)


## Hand h's beam this frame (beam on, the hand empty and pulling nothing): its pointing geodesic up
## to where it passes nearest the toy it aims at (_passes; as it is now: a hand locked on a toy aims
## no more, but it turns, and the toy may roll), else to its end, BEAM_RADIUS to either side at the
## hand and BEAM_GROW more per metre (it stays as thick in the view); in COLOR_AIM at a toy.
##
## Not past the throat's focus: rays that leave the hand side by side meet again there, as behind a
## lens, where the path has turned round the centre by atan2(|u|, r' U_l) (docs/geometry.md,
## «Силовые линии и луч прицела»). Up to it the beam is seen running straight to its vanishing
## point; past it the picture leaves that point sideways, and the two eyes would have to turn apart
## to follow. In a flat universe no path turns so far. The beam at a toy goes on to it, unless the
## toy is half a turn away, where its own picture is a ring.
func _beam(h: Hand) -> void:
	h.beam_pts = PackedVector4Array()
	h.beam_r = PackedFloat32Array()
	if not beam or not h.on or h.held or h.pull:
		return
	var way := _pointing(h)
	var path := _path(h, way)
	var pts: Array = path[0]
	var lens: Array = path[1]
	var total: float = lens[-1]
	if h.aimed:
		total = minf(total, _passes(path, space.embed(h.aimed.l, h.aimed.n)))
	if total <= 0.0:
		return
	var D: Vector4 = way[3]
	var across := Vector3(D.y, D.z, D.w).length()
	var focus := atan2(across, space.dr(h.ball.l) * D.x) if across > 1e-6 else INF    # straight at the centre: no turn
	# the path turns by b / r^2 a metre, b its impact
	var slow := BEAM_TURN / maxf(space.r(h.ball.l) * across, 1e-6)
	var out := PackedVector4Array([pts[0]])
	var radii := PackedFloat32Array([BEAM_RADIUS])
	var cut := 0                                  # the points up to the focus, if the path gets there
	var turn := 0.0                               # round the centre, from the hand
	var P: Vector4 = pts[0]
	var x := Vector3(P.x, P.y, P.z)
	var s := 0.0
	var j := 0
	var from := 0.0                               # the way at the path's point j, and to the next
	var to: float = lens[1]
	while s < total and out.size() < Renderer.BEAM_POINTS:
		s = minf(total, s + minf(BEAM_STEP * (s + BEAM_NEAR), slow * x.length_squared()))
		while to < s and j < lens.size() - 2:
			j += 1
			from = to
			to = lens[j + 1]
		var Q: Vector4 = pts[j].lerp(pts[j + 1], minf((s - from) / (to - from), 1.0))
		var y := Vector3(Q.x, Q.y, Q.z)
		var more := x.angle_to(y)
		if cut == 0 and turn + more > focus:
			if h.aimed == null:
				out.append(P.lerp(Q, (focus - turn) / more))
				radii.append(BEAM_RADIUS + BEAM_GROW * s)
				break
			cut = out.size()
		turn += more
		out.append(Q)
		radii.append(BEAM_RADIUS + BEAM_GROW * s)
		P = Q
		x = y
	if cut > 0 and turn >= PI:
		out.resize(cut)
		radii.resize(cut)
	h.beam_pts = out
	h.beam_r = radii
	h.beam_col = COLOR_AIM if h.aimed else BEAM_COLOR


## The beams to draw, a hand each: [points of R^4, radii, colour] (Renderer.set_beam); no points
## when not drawn.
func beams() -> Array:
	var out := []
	for h in list:
		out.append([h.beam_pts, h.beam_r, h.beam_col])
	return out


## The toys a hand may aim at: [toy, centre in R^4, radius or half size, the radius of a ball round it, its
## place among all].
func _candidates() -> Array:
	var out := []
	var i := -1
	for b: BallWorld.Body in world.balls + world.cubes:
		i += 1
		if b.held != &"" or _pulled(b):
			continue
		var cube := b is BallWorld.Cube
		var size: float = (b as BallWorld.Cube).half if cube else (b as BallWorld.Ball).radius
		out.append([b, space.embed(b.l, b.n), size, 1.7321 * size if cube else size, i])
	return out


## The points P and C of R^4 are in one flat universe, and the straight line between them keeps out of the
## shell's sphere: what is at C is seen from P along that line.
func _straight(P: Vector4, C: Vector4) -> bool:
	var p := Vector3(P.x, P.y, P.z)
	var v := Vector3(C.x, C.y, C.z) - p
	var t := clampf(-p.dot(v) / maxf(v.length_squared(), 1e-12), 0.0, 1.0)
	return P.w == C.w and (p + t * v).length() >= space.Rout


## A flick of hand h in the room over its last VELOCITY_WINDOW since it locked on: the grip pose
## turning up (about its own x) faster than FLICK_TURN, or moving back along where it pointed at its
## toy, or up, faster than FLICK_SPEED.
func _flicked(h: Hand) -> bool:
	var m := h.moves.size()
	if m < 2 or clock - h.moves[m - 1][0] > STALE:
		return false
	var i0 := 0
	while i0 < m - 1 and h.moves[i0][0] < h.locked_at - 1e-9:
		i0 += 1
	if i0 >= m - 1:
		return false
	var a: Array = h.moves[i0]
	var z: Array = h.moves[m - 1]
	var dt: float = z[0] - a[0]
	if dt < 1e-3:
		return false
	var v: Vector3 = (z[1] - a[1]) / dt
	var B: Basis = z[2]
	var B0: Basis = a[2]
	var turn := _rotation_vector((B * B0.transposed()).get_rotation_quaternion()).dot(B.x) / dt
	return turn > FLICK_TURN or maxf(-v.dot(h.aim_room), v.y) > FLICK_SPEED


## Hand i flicks: the toy it is locked on flies to it.
func _launch(i: int) -> void:
	var h := list[i]
	var toy := h.aimed
	var p := Pull.new()
	p.toy = toy
	p.turn = h.aim_turn
	p.side = sin(p.turn) * h.ball.n - cos(p.turn) * h.aim_side     # the same way, looked at from the toy
	h.pull = p
	h.locked = false
	h.aimed = null
	var way := _way(h)
	var far: float = way[1]
	p.T = maxf(minf(PULL_TIME + PULL_TIME_PER_M * far, PULL_TIME_MAX), far / PULL_MAX_SPEED)
	world.event(toy, "released", "pull")
	toy.ghost = &""
	toy.still = 0.0
	if toy is BallWorld.Cube:
		(toy as BallWorld.Cube).w = Vector3.ZERO
	toy.U = _lead(h, way)
	p.fast = far / p.T + 0.5 * BallWorld.GRAVITY * p.T
	h.input.pulse(0.8, 0.05)
	Journal.line("pull: %s hand flicks: a %s at %s flies %.2f m to it at %.2f m/s, %.2f s" % [_name(i), _kind(toy),
			_where(toy.l, toy.n), far, toy.U.length(), p.T])


## The way hand h's pulled toy has to go: [its direction at the toy, m].
func _way(h: Hand) -> Array:
	var p := h.pull
	var way := space.sight(p.toy.l, p.toy.n, h.ball.l, h.ball.n, p.turn, p.side, p.y)
	p.turn = way[2]
	p.side = way[3]
	p.y = way[4]
	return way


## The velocity that brings hand h's pulled toy to it in the time left, T, way (_way) being D long:
## D / T - g T / 2 (docs/geometry.md, «Притягивание предмета»): in a flat universe one throw's, elsewhere
## taken anew each frame it still brings the toy. g no larger than on the floor far off: at a narrow
## throat's end it is many times that, and the arc would be as much higher.
func _lead(h: Hand, way: Array) -> Vector4:
	var p := h.pull
	var left := p.T - p.t
	var up := _at_most(BallWorld.GRAVITY * space.potential_grad(p.toy.l, p.toy.n), BallWorld.GRAVITY)
	return way[0] * (way[1] / left) + 0.5 * left * up


## U, or as long as most if it is longer.
static func _at_most(U: Vector4, most: float) -> Vector4:
	return U * minf(1.0, most / maxf(U.length(), 1e-12))


## Hand i's pulled toy on its way: led until it is due, then let be, for the hand to catch it. One held
## up on the way, or whose way has grown (space_changed), is given time as long as it comes nearer, and
## PULL_HELD more; not one that has been at the hand (within 1 m). If it was to go more than half round
## the throat, it takes the shortest way from there on: the floor may leave it no room to go round.
func _fly(i: int, delta: float) -> void:
	var h := list[i]
	var p := h.pull
	var toy := p.toy
	var gone := not (world.cubes.has(toy) if toy is BallWorld.Cube else world.balls.has(toy))
	if gone or toy.held != &"":
		h.pull = null
		return
	p.t += delta
	# A hand that meanwhile took another toy keeps it: this one bounces off what it holds, as
	# anything thrown at a full hand does. Emptied and closed again in time, the hand still catches it.
	if h.on and h.closed and h.held == null and _nearest(h) == toy:
		_take(i, toy)
	elif p.t < p.T:
		var way := _way(h)
		if p.turn > PI and p.t + way[1] / p.fast > p.T:
			p.turn = 0.0
			p.side = Vector3.ZERO
			p.near = INF
			way = _way(h)
		if way[1] < PULL_NEARER * p.near:
			p.near = way[1]
			p.near_t = p.t
		if p.t - p.near_t < (PULL_HELD if p.near > 1.0 else 1e-6):
			p.T = maxf(p.T, p.t + way[1] / p.fast)
		toy.U += _at_most(_at_most(_lead(h, way), p.fast) - toy.U, p.fast * delta / PULL_RECOVER)
		toy.still = 0.0
	elif p.t > p.T + PULL_LATE:
		h.pull = null
		Journal.line("pull: the %s missed the %s hand: now at %s, the hand at %s" % [_kind(toy), _name(i),
				_where(toy.l, toy.n), _where(h.ball.l, h.ball.n)])


## Where (l, n) is, for the log: universe A's or B's chart position, else l and n.
func _where(l: float, n: Vector3) -> String:
	if absf(l) > space.L:
		var x := space.chart_position(l, n)
		return "%s (%.1f, %.1f, %.1f)" % ["A" if l > 0.0 else "B", x.x, x.y, x.z]
	return "l %.2f, n (%.2f, %.2f, %.2f)" % [l, n.x, n.y, n.z]


static func _name(i: int) -> String:
	return "left" if i == 0 else "right"


static func _kind(toy: BallWorld.Body) -> String:
	return "cube" if toy is BallWorld.Cube else "ball"


## Adds a sample [t, ...] to hist, keeping the newest one at least VELOCITY_WINDOW old and the ones
## after it.
func _remember(hist: Array, sample: Array) -> void:
	hist.append(sample)
	while hist.size() > 2 and sample[0] - hist[1][0] >= VELOCITY_WINDOW:
		hist.pop_front()


## A body's velocity from its recent places (hist: [t, l, n] or [t, l, n, F], the newest last):
## [the tangent velocity at the newest place, and with axes F the angular velocity in the newest
## body coordinates]. The derivative at the newest of the parabola through it, the oldest kept
## (about VELOCITY_WINDOW back) and the one half way: an average over the window would lag the
## hand by half of it, and a throw, which is an arc, would leave in the wrong direction. Each
## place is seen from the newest one (the chord of R^4 there), each turn as the axes carried
## there along the chord.
func _velocity(hist: Array) -> Array:
	var U := Vector4.ZERO
	var w := Vector3.ZERO
	var weights := _weights(hist)
	if weights.is_empty():
		return [U, w]
	var s0: Array = hist[-1]
	var E0 := space.embed(s0[1], s0[2])
	var spin: bool = s0.size() > 3 and not s0[3].is_empty()
	for k: int in weights:
		var s: Array = hist[k]
		var Ek := space.embed(s[1], s[2])
		U += weights[k] * space.project(s0[1], s0[2], Ek - E0)
		if spin:
			# the axes then, carried here: their turn to the axes now, as a rotation vector
			var Fk: Array = s[3]
			var D := space.project(s[1], s[2], E0 - Ek)
			if D.length() > 1e-7:
				Fk = space.geodesic(s[1], s[2], D / D.length(), (E0 - Ek).length(), Fk)[2]
			var F0: Array = s0[3]
			var G := Basis(BallWorld.to_body(F0, Fk[0]), BallWorld.to_body(F0, Fk[1]), BallWorld.to_body(F0, Fk[2]))
			w += weights[k] * _rotation_vector(G.orthonormalized().get_rotation_quaternion())
	return [U, w]


## The same of hand h's own motion, in the room and its axes.
func _room_velocity(h: Hand) -> Array:
	var v := Vector3.ZERO
	var w := Vector3.ZERO
	var weights := _weights(h.moves)
	for k: int in weights:
		v += weights[k] * (h.moves[k][1] - h.moves[-1][1])
		w += weights[k] * _rotation_vector((h.moves[k][2] * h.moves[-1][2].transposed()).get_rotation_quaternion())
	return [v, w]


## How fast hand i moved in the room, m/s, at the last update.
func speed(i: int) -> float:
	return _room_velocity(list[i])[0].length()


## The parabola's derivative as a sum over samples ([t, ...], the newest last): {index: weight of what it is
## off the newest}; empty without motion to speak of.
func _weights(hist: Array) -> Dictionary:
	var m := hist.size()
	if m < 2 or clock - hist[m - 1][0] > STALE:
		return {}
	var t0: float = hist[m - 1][0]
	if t0 - hist[0][0] < 1e-3:
		return {}
	if m == 2:
		return {0: 1.0 / (hist[0][0] - t0)}
	# the one nearest half way
	var k1 := 1
	var mid: float = 0.5 * (t0 + hist[0][0])
	for k in range(1, m - 1):
		if absf(hist[k][0] - mid) < absf(hist[k1][0] - mid):
			k1 = k
	var t1: float = hist[k1][0]
	var t2: float = hist[0][0]
	return {k1: (t0 - t2) / ((t1 - t0) * (t1 - t2)), 0: (t0 - t1) / ((t2 - t0) * (t2 - t1))}


static func _rotation_vector(q: Quaternion) -> Vector3:
	if q.w < 0.0:
		q = -q
	var v := Vector3(q.x, q.y, q.z)
	var s := v.length()
	if s < 1e-9:
		return 2.0 * v
	return v * (2.0 * atan2(s, q.w) / s)
