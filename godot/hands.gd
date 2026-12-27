class_name Hands
extends RefCounted
## Use the grip pose for contact and the aim pose for pointing (README.md, «Управление»).
## Transport the room axes along the geodesic from the head to the grip. Holding a
## toy in these axes preserves the offset and orientation even through the throat.
##
## A pull is a real throw under gravity and drag. Aim along the geodesic, then search
## for a stable launch with BallWorld.flight. Near the rim a small velocity error can
## move the landing point by metres. Even a toy visible straight down the throat
## (Toys.ring_point) may have no stable throw back to the hand. See tests/pull_test.gd
## for aiming, catches and the comparison with full physics. The log records attempts
## and their cost under "pull:".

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
const PULL_RANGE := 30.0         # m along the pointing geodesic: from the start through the throat to Toys.ring_point
const AIM_ANGLE := deg_to_rad(8.0)   # a toy's surface this far off the geodesic at most, seen from the hand
const AIM_STICK := 0.6           # the toy aimed at counts as this much as far off (no flicker between two)
const AIM_EVERY := 4             # frames: how often a hand aims (the hands by turns)
const RAY_KEEP := 0.01           # m and rad: a hand that moved less than this, and turned less
const RAY_KEEP_TURN := 0.01      # than this, since its last pointing geodesic keeps it to aim by
const FLICK_TURN := 6.0          # rad/s: the wrist turning up this fast is a flick,
const FLICK_SPEED := 1.2         # m/s: and the hand moving opposite its aim, or up, this fast
const PULL_TIME := 0.35          # s: the flight's time, and per metre along the pointing geodesic,
const PULL_TIME_PER_M := 0.055   # at most PULL_TIME_MAX;
const PULL_TIME_MAX := 1.2
const LOFTS := [1.0, 1.5, 2.0, 0.6]   # the first tries' times this many times that (higher throws; a flatter
                                 # one in the hand's own universe, under the mouth),
const PULL_TIME_LOFTED := 2.5    # s: at most this
const CHORD_APART := deg_to_rad(5.0)   # first tries along the chord too, if it parts from the geodesic by more
const GUESS_POINTS := 6          # points of the pointing geodesic gravity is taken at for a first try
const PROBE_SPEED := 0.2         # m/s: a first try's changes that probe how steady it is
const GOOD_START := 0.1          # a first try that misses by less of the way is probed before the others
# Sensitivity is a distance error per change in launch speed, in seconds.
# Favour low sensitivity so differences between flight and step still allow a catch.
const STEADY := 10.0             # s: maximum sensitivity for immediate acceptance
const UNSTEADY := 25.0           # s: one that is no good (a probe that shows it ends the probing)
const PULL_STEP := 3.0           # m/s: a try changes the best throw by this much at most
const PULL_MAX_SPEED := 40.0     # m/s: the fastest throw tried (from universe B's floor through the throat
                                 # to the start, 25 m in PULL_TIME_MAX against the air, takes over 30)
const PULL_MISS := 0.03          # m: a throw that misses the hand's centre by less is taken,
const PULL_TRIES := 10           # Newton's tries on a first try at most,
const SETTLE_STEPS := 4          # and after this many its miss must be half what it was
const PULL_FLIGHTS := 48         # flights tried in all at most
const PULL_BUDGET := 1000        # us: a frame tries again while it has spent less on tries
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
	var aim_s := 0.0                   # m along the pointing geodesic to it
	var aim_tan := Vector4.ZERO        # the geodesic's direction there, in R^4
	var aim_chord := false             # it is seen along a chord of R^4 (a straight line)
	var locked := false                # the grip closed on the toy aimed at: a flick pulls it
	var locked_at := 0.0               # s (clock): when
	var pull: Pull                     # the toy it throws to itself, or null
	var beam_pts := PackedVector4Array()   # its beam (_beam): points of R^4, radii, colour
	var beam_r := PackedFloat32Array()
	var beam_col := Color.WHITE
	var ray: Array = []                # its last pointing geodesic (WormholeSpace.ray), from ray_at along ray_dir
	var ray_at := Vector4.ZERO
	var ray_dir := Vector4.ZERO


## A toy a hand pulls: the throws being tried while the toy waits (flying false; _solve), then its
## flight.
class Pull:
	var toy: BallWorld.Body
	var target := Vector4.ZERO         # the hand's centre at the flick, in R^4
	var axes: Array = []               # at the toy (_axes): the throw's and miss's coordinates
	var cands: Array = []              # first tries: [throw, time, how] (_launch)
	var firsts: Array = []             # each one's flight: [miss, its vector], null not flown yet
	var len := 0.0                     # m along the pointing geodesic: the way
	var screened: Array = []           # those probed: [index, how much the miss moves per m/s, Jacobian, miss, its length]
	var ci := 0                        # the one being probed or brought to the hand
	var solving := false               # bringing it to the hand (else probing)
	var probe := -1                    # the axis being probed, -1: its first try
	var U := Vector4.ZERO              # the throw tried next, and its flight's time
	var T := 0.0
	var J := Basis()                   # miss per change of throw (probed, then Broyden's)
	var base := Vector4.ZERO           # the throw that missed least so far in this one, its miss and length
	var base_m := Vector3.ZERO
	var base_miss := INF
	var last_s := Vector3.ZERO         # the change from base the last try made
	var reach := 1.0                   # how much of Newton's step from base the next try takes
	var steps := 0                     # Newton's tries on this one, and its miss before them
	var start_miss := 0.0
	var best := Vector4.ZERO           # the throw that missed least of all, its time, miss and how
	var best_T := 0.0
	var miss := INF
	var way := ""
	var sens := 0.0                    # how much its miss moves per m/s (the throw taken: the log)
	var tries := 0                     # flights tried in all
	var slowest := 0                   # us: the slowest (the headset's log)
	var flying := false
	var t := 0.0                       # s since it was let fly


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
## A toy in flight flies on, and is caught if it still comes. One that waits for its throw keeps
## waiting: the flights tried for it were in the space before, so _fly plans it anew.
func space_changed(hp: Array) -> void:
	for h in list:
		if h.input == null:
			continue                       # manually placed for drawing only
		_put(h, hp)
		h.hist = _moved(h.hist, h.ball.l, h.ball.n)
		if h.held:
			var at := _hold_point(h)
			h.thist = _moved(h.thist, at[0], at[1])
		h.ray = []
		if h.pull and not h.pull.flying:
			h.pull.cands.clear()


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

## Hand i's pull this frame: its toy's throw tried or its flight (_fly); else locked on, a flick
## throws it (_launch); else an empty open hand aims (_aim), every AIM_EVERY frames.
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


## What hand h points at: of the toys beyond its reach, the one whose surface the geodesic along
## its aim pose's -z passes nearest seen from the hand, within AIM_ANGLE (the one aimed at already
## counts AIM_STICK as far off; of those it goes through, the nearest along it): h.aimed, how far
## along the geodesic it is and the geodesic's direction there; a tick in the hand at a new one. A toy in the flat universe the hand is in,
## not behind the shell's sphere from it, it sees along the chord of R^4 (a straight line there);
## for the others, if any, the geodesic itself (_path).
func _aim(h: Hand) -> void:
	var way := _pointing(h)
	var d: Vector3 = way[0]
	var P: Vector4 = way[1]
	var Dp: Vector4 = way[2]
	var side := signf(h.ball.l) if absf(h.ball.l) > space.L else 0.0
	var best: BallWorld.Body = null
	var best_k := tan(AIM_ANGLE)
	var best_s := 0.0
	var best_tan := Vector4.ZERO
	var best_chord := false
	var others := []                       # candidates seen along no chord
	for c: Array in _candidates():
		var b: BallWorld.Body = c[0]
		var C: Vector4 = c[1]
		var V := C - P
		var dist := V.length()
		if dist - c[3] < REACH and world.distance_to(b, P) < REACH:
			continue                       # within reach: the grip takes it
		if side == 0.0 or c[4] != side or _behind_shell(P, C):
			others.append(c)
			continue
		var s := V.dot(Dp)
		if s <= 0.0 or dist > PULL_RANGE:
			continue
		var k := (AIM_STICK if b == h.aimed else 1.0) * maxf((V - s * Dp).length() - c[2], 0.0) / maxf(s, 0.1)
		if k < best_k or (k == 0.0 and best_k == 0.0 and dist < best_s):
			best_k = k
			best = b
			best_s = dist
			best_tan = V / dist
			best_chord = true
	if not others.is_empty():
		var path := _path(h, way)
		for c: Array in others:
			var at := _passes(path, c[1])
			var s: float = at[0]
			if s >= PULL_RANGE - 1e-3:
				continue                        # past the range
			var k := (AIM_STICK if c[0] == h.aimed else 1.0) * maxf((at[1] as float) - c[2], 0.0) / maxf(s, 0.1)
			if k < best_k or (k == 0.0 and best_k == 0.0 and s < best_s):
				best_k = k
				best = c[0]
				best_s = s
				best_tan = at[2]
				best_chord = false
	if best and best != h.aimed:
		h.input.pulse(0.1, 0.015)
	h.aimed = best
	h.aim_room = d
	h.aim_s = best_s
	h.aim_tan = best_tan
	h.aim_chord = best_chord


## Where a path (_path) passes nearest the point C of R^4 seen from its start, the least distance to C
## for the way there: [the way, the distance, the path's direction there]. Not where it passes nearest
## in R^4: a hand is often nearer a toy across the throat than its path ever comes.
static func _passes(path: Array, C: Vector4) -> Array:
	var pts: Array = path[0]
	var lens: Array = path[1]
	var out := [0.0, INF, Vector4.ZERO]
	var least := INF
	for j in pts.size() - 1:
		var V: Vector4 = C - pts[j]
		var T: Vector4 = pts[j + 1] - pts[j]
		var length := T.length()
		if length < 1e-6:
			continue
		T /= length
		# x along this piece the distance is sqrt(h2 + (x - at)^2), the way from + x: their ratio has
		# one minimum, or falls all along
		var from: float = lens[j]
		var at := V.dot(T)
		var h2 := maxf(V.length_squared() - at * at, 0.0)
		var x := clampf(at + h2 / (from + at), 0.0, length) if from + at > 0.0 else length
		var gap2 := h2 + (x - at) * (x - at)
		var way := from + x
		if gap2 < least * way * way:
			least = gap2 / (way * way)
			out = [way, sqrt(gap2), T]
	return out


## Where hand h points: [the room's direction, the hand as a point of R^4, the direction there as a
## vector of R^4, and as a tangent vector]: its aim pose's -z (else its grip pose's).
func _pointing(h: Hand) -> Array:
	var a := h.input.aim if h.input.pointed else h.input.grip
	var d := -a.basis.z.normalized()
	var D := WormholeSpace.combine(h.room, d)
	return [d, space.embed(h.ball.l, h.ball.n), space.embed_vector(h.ball.l, h.ball.n, D), D]


## Hand h's pointing geodesic (way: _pointing's) up to PULL_RANGE, the floor in the way, as points
## of R^4 and their lengths along it: a straight line where it keeps out of the shell in the flat
## universe the hand is in (_straight), else WormholeSpace.ray, kept while the hand moves and turns
## less than RAY_KEEP and RAY_KEEP_TURN. Its beam (exact) needs it for the very direction: the throat
## magnifies those 0.6 degrees to metres in the other universe, and a hand that turns slowly would
## move its beam by jumps.
func _path(h: Hand, way: Array, exact := false) -> Array:
	var P: Vector4 = way[1]
	var Dp: Vector4 = way[2]
	var end := _straight(P, Dp) if absf(h.ball.l) > space.L else -1.0
	if end >= 0.0:
		return [[P, P + end * Dp], [0.0, end]]
	if h.ray.is_empty() or (exact and (P != h.ray_at or Dp != h.ray_dir)) or (P - h.ray_at).length() > RAY_KEEP \
			or Dp.dot(h.ray_dir) < cos(RAY_KEEP_TURN):
		h.ray = space.ray(h.ball.l, h.ball.n, way[3], PULL_RANGE)
		h.ray_at = P
		h.ray_dir = Dp
	return h.ray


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
	var path := _path(h, way, true)
	var total: float = path[1][-1]
	if h.aimed:
		var C := space.embed(h.aimed.l, h.aimed.n)
		total = _passes(path, C)[0]
		if total >= PULL_RANGE - 1e-3:             # the throat has grown since, and the toy is past the range
			path = space.ray(h.ball.l, h.ball.n, way[3], PULL_RANGE + 2.0 * space.Lc)
			total = _passes(path, C)[0]
	var pts: Array = path[0]
	var lens: Array = path[1]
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


## The toys a hand may aim at: [toy, centre in R^4, radius or half size, the radius of a ball round
## it, the flat universe it is in (the sign of l, 0 in the curved zone)].
func _candidates() -> Array:
	var out := []
	for b: BallWorld.Body in world.balls + world.cubes:
		if b.held != &"" or _pulled(b):
			continue
		var cube := b is BallWorld.Cube
		var size: float = (b as BallWorld.Cube).half if cube else (b as BallWorld.Ball).radius
		out.append([b, space.embed(b.l, b.n), size, 1.7321 * size if cube else size,
				signf(b.l) if absf(b.l) > space.L else 0.0])
	return out


## The length of the straight line from P along Dp (points and vectors of R^4 in one flat universe)
## to the floor (R^4's z = -lift) or PULL_RANGE, if it keeps out of the shell's sphere that far; else -1.
func _straight(P: Vector4, Dp: Vector4) -> float:
	var end := PULL_RANGE
	if Dp.z < 0.0:
		end = minf(end, -(P.z + space.lift) / Dp.z)
	var p := Vector3(P.x, P.y, P.z)
	var v := Vector3(Dp.x, Dp.y, Dp.z)
	var t := clampf(-p.dot(v) / maxf(v.length_squared(), 1e-12), 0.0, end)
	return end if (p + t * v).length() >= space.Rout else -1.0


## The chord between points P and C of one flat universe passes the shell's sphere (chart radius
## Rout): what is at C is seen from P along no straight line.
func _behind_shell(P: Vector4, C: Vector4) -> bool:
	var p := Vector3(P.x, P.y, P.z)
	var v := Vector3(C.x, C.y, C.z) - p
	var t := clampf(-p.dot(v) / maxf(v.length_squared(), 1e-12), 0.0, 1.0)
	return (p + t * v).length() < space.Rout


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


## Hand i flicks: the toy it is locked on is to come to it. Hold the toy still during the search.
func _launch(i: int) -> void:
	var h := list[i]
	var toy := h.aimed
	h.locked = false
	h.aimed = null
	h.pull = _plan(h, toy)
	toy.held = h.ball.held            # kinematic: it waits where it is
	toy.ghost = &""
	toy.U = Vector4.ZERO
	if toy is BallWorld.Cube:
		(toy as BallWorld.Cube).w = Vector3.ZERO
	h.input.pulse(0.8, 0.05)
	Journal.line("pull: %s hand flicks: a %s %.2f m away at %s, %d first tries" % [_name(i), _kind(toy), h.aim_s,
			_where(toy.l, toy.n), h.pull.cands.size()])


## The first tries of toy's throw to where hand h is now. Gravity and drag can bend the return
## path far from the pointing ray, so try both the reverse tangent and the chord
## in R^4 when they differ. A flatter throw in the same world can stay under the
## mouth without entering the curved zone.
func _plan(h: Hand, toy: BallWorld.Body) -> Pull:
	var p := Pull.new()
	p.toy = toy
	p.target = space.embed(h.ball.l, h.ball.n)
	p.axes = _axes(toy.n)
	var C := space.embed(toy.l, toy.n)
	var back := -space.project(toy.l, toy.n, h.aim_tan)
	var chord := space.project(toy.l, toy.n, p.target - C)
	if back.length() < 1e-6:
		back = chord
	back = back.normalized()
	var k := world.drag(toy)
	# gravity along the geodesic back to the hand, carried back to the toy: [metres along, gravity]
	var along := []
	var at := [toy.l, toy.n, p.axes + [back]]
	for j in GUESS_POINTS:
		var x := (j + 0.5) / GUESS_POINTS * h.aim_s
		var step := x - (j - 0.5) / GUESS_POINTS * h.aim_s if j > 0 else x
		at = space.geodesic(at[0], at[1], at[2][3], step, at[2], null, WormholeSpace.RAY_STEP)
		along.append([x, BallWorld.to_body(at[2], -BallWorld.GRAVITY * space.potential_grad(at[0], at[1]))])
	var here := [[0.0, BallWorld.to_body(p.axes, -BallWorld.GRAVITY * space.potential_grad(toy.l, toy.n))]]
	var apart: bool = chord.length() > 1e-6 and back.dot(chord.normalized()) < cos(CHORD_APART)
	var T0 := minf(PULL_TIME + PULL_TIME_PER_M * h.aim_s, PULL_TIME_MAX)
	# flatter only in the hand's own universe: through the throat a throw is not shorter than T0
	var own := absf(toy.l) > space.L and absf(h.ball.l) > space.L and signf(toy.l) == signf(h.ball.l)
	var times := []
	for f: float in LOFTS:
		var T := minf(T0 * f, maxf(PULL_TIME_LOFTED, T0))
		if (f >= 1.0 or own) and not times.any(func(u: float) -> bool: return absf(u - T) < 1e-3):
			times.append(T)
	for T: float in times:
		var lofted := " lofted" if T > T0 + 1e-3 else (" flat" if T < T0 - 1e-3 else "")
		p.cands.append([_guess(p, back, h.aim_s, along, T, k), T, "along the geodesic" + lofted])
		if apart:
			p.cands.append([_guess(p, chord.normalized(), (p.target - C).length(), here, T, k), T, "along the chord" + lofted])
	p.firsts.resize(p.cands.size())
	p.len = h.aim_s
	p.U = p.cands[0][0]
	p.T = p.cands[0][1]
	return p


## A first try of pull p's throw: along dir (a unit tangent vector at the toy) at the speed that
## covers len in time T against the air's drag k (on a line: v' = -k v^2), and up against gravity as
## on a parabola, the gravity the mean of g's ([metres along, gravity in the toy's axes]) weighed by
## the time left after each. Exact where gravity is uniform and the space flat, without the air.
func _guess(p: Pull, dir: Vector4, len: float, g: Array, T: float, k: float) -> Vector4:
	var v0 := (exp(k * len) - 1.0) / (k * T) if k * len > 1e-6 else len / T
	var mean := Vector3.ZERO
	var weights := 0.0
	for e: Array in g:
		var x: float = e[0]
		var t := (exp(k * x) - 1.0) / (k * v0) if k * len > 1e-6 else x / v0
		var w := maxf(T - t, 0.0)
		mean += w * (e[1] as Vector3)
		weights += w
	if weights > 0.0:
		mean /= weights
	return v0 * dir - 0.5 * T * BallWorld.from_body(p.axes, mean)


## Keep the toy still until _solve picks a launch. Try at least one flight per
## step for progress even on a slow frame. The step when the toy leaves affects
## the catch, so retain the number of trials for replay (Controls.Hand.flights).
func _fly(i: int, delta: float) -> void:
	var h := list[i]
	var p := h.pull
	var toy := p.toy
	var gone := not (world.cubes.has(toy) if toy is BallWorld.Cube else world.balls.has(toy))
	if gone or toy.held != (&"" if p.flying else h.ball.held):
		h.pull = null
		return
	if not p.flying:
		var t0 := Time.get_ticks_usec()
		if p.cands.is_empty():
			# The space changed (space_changed). The flights before count on: while it changes every
			# frame no search may come to its end, and PULL_FLIGHTS is what lets the toy fly at all.
			h.pull = _plan(h, toy)
			h.pull.tries = p.tries
			p = h.pull
		var limit := h.input.flights
		var start := p.tries
		var done := _solve(p)
		while not done and (p.tries - start < limit if limit >= 0 else Time.get_ticks_usec() - t0 < PULL_BUDGET):
			done = _solve(p)
		h.input.flights = p.tries - start
		if done:
			world.event(toy, "released", "pull")
			toy.held = &""
			toy.U = p.best
			toy.still = 0.0
			p.T = p.best_T
			p.flying = true
			Journal.line("pull: the %s flies %s at %.2f m/s for %.2f s after %d flights tried (the slowest %.2f ms), its miss moving %.2f m per m/s, to miss the hand (at %s) by %.3f m"
					% [_kind(toy), p.way, p.best.length(), p.T, p.tries, p.slowest / 1000.0, p.sens,
					_where_at(p.target), p.miss])
		return
	p.t += delta
	# A hand that meanwhile took another toy keeps it: this one bounces off what it holds, as
	# anything thrown at a full hand does. Emptied and closed again in time, the hand still catches it.
	if h.on and h.closed and h.held == null and _nearest(h) == toy:
		_take(i, toy)
	elif p.t > p.T + PULL_LATE:
		h.pull = null
		Journal.line("pull: the %s missed the %s hand: now at %s, the hand at %s" % [_kind(toy), _name(i),
				_where(toy.l, toy.n), _where(h.ball.l, h.ball.n)])


## Evaluate one trial flight. The base flight and a change of PROBE_SPEED along each
## axis give the Jacobian of the miss in the toy's transported axes. Its largest
## stretch measures sensitivity. A column longer than UNSTEADY can rule out a try early.
##
## Refine the first sufficiently stable candidate, or the least sensitive one left.
## Use Broyden updates to avoid three new probes per Newton step. Shrink the step
## after a worse miss and switch candidates when progress stalls. Penalize paths
## below the floor because flight ignores contacts. Return true when the search ends.
func _solve(p: Pull) -> bool:
	var toy := p.toy
	var t0 := Time.get_ticks_usec()
	var res := world.flight(toy, toy.l, toy.n, p.U, p.T, p.axes)
	p.slowest = maxi(p.slowest, Time.get_ticks_usec() - t0)
	# the miss: its way there as the space at the end sees it, as long as the chord of R^4 to the
	# hand (the projection alone would not tell universe A from B over the same chart point)
	var E := space.embed(res[0], res[1])
	var M := space.project(res[0], res[1], p.target - E)
	var chord := (p.target - E).length()
	var m := BallWorld.to_body(res[3], M)
	if m.length() > 1e-9:
		m *= chord / m.length()
	var miss: float = chord + res[4]
	p.tries += 1
	if miss < p.miss:
		p.best = p.U
		p.best_T = p.T
		p.miss = miss
		p.way = p.cands[p.ci][2]
	if p.tries >= PULL_FLIGHTS:
		return true
	if not p.solving:
		if p.probe < 0:
			p.firsts[p.ci] = [miss, m]
			return _onward(p)
		p.J[p.probe] = (p.base_m - m) / PROBE_SPEED
		p.probe += 1
		# a column longer than UNSTEADY is enough to know it is no good: no more probes
		var unsteady := p.probe > 1 and p.J[p.probe - 1].length() > UNSTEADY
		if p.probe < 3 and not unsteady:
			p.U = p.base + PROBE_SPEED * p.axes[p.probe]
			return false
		var sens := p.J[p.probe - 1].length() if unsteady else _stretch(p.J)
		p.probe = -1
		p.screened.append([p.ci, INF if unsteady else sens, p.J, p.base, p.base_m, p.base_miss])
		if sens <= STEADY:
			return _bring(p, p.screened.size() - 1)
		return _onward(p)
	# Newton's steps on the one being brought to the hand
	p.steps += 1
	var s := p.last_s
	var y := (p.base_m - m - p.J * s) / s.length_squared()
	p.J = Basis(p.J.x + y * s.x, p.J.y + y * s.y, p.J.z + y * s.z)
	if miss < p.base_miss:
		p.base = p.U
		p.base_m = m
		p.base_miss = miss
		p.reach = 1.0
	else:
		p.reach *= 0.5
	if p.base_miss < PULL_MISS:
		return _taken(p)
	if p.steps < PULL_TRIES and (p.steps < SETTLE_STEPS or p.base_miss < 0.5 * p.start_miss):
		_step(p)
		return false
	# it does not settle: on to the others
	p.screened[p.screened.find_custom(func(e: Array) -> bool: return e[0] == p.ci)][1] = INF
	return _onward(p)


## Pull p's next flight: a first try flown that missed by less than GOOD_START of the way, not
## probed yet, in their order, to probe; else one not flown yet, to fly; else the one flown and not
## probed that missed least, to probe; all probed: the steadiest not tried yet, to bring to the
## hand; none left: done (with the best so far).
func _onward(p: Pull) -> bool:
	var probed := {}
	for e: Array in p.screened:
		probed[e[0]] = true
	for c in p.cands.size():
		if p.firsts[c] != null and not probed.has(c) and p.firsts[c][0] < GOOD_START * p.len:
			return _probe(p, c)
	for c in p.cands.size():
		if p.firsts[c] == null:
			p.ci = c
			p.probe = -1
			p.U = p.cands[c][0]
			p.T = p.cands[c][1]
			return false
	var least := -1
	for c in p.cands.size():
		if not probed.has(c) and (least < 0 or p.firsts[c][0] < p.firsts[least][0]):
			least = c
	if least >= 0:
		return _probe(p, least)
	var k := _steadiest(p)
	if p.screened[k][1] == INF:
		return true
	return _bring(p, k)


## First try c of pull p, flown, to be probed.
func _probe(p: Pull, c: int) -> bool:
	p.ci = c
	p.solving = false
	p.T = p.cands[c][1]
	p.base = p.cands[c][0]
	p.base_miss = p.firsts[c][0]
	p.base_m = p.firsts[c][1]
	p.probe = 0
	p.U = p.base + PROBE_SPEED * p.axes[0]
	return false


## The probed first try screened[k] of pull p, to be brought to the hand.
func _bring(p: Pull, k: int) -> bool:
	var e: Array = p.screened[k]
	p.ci = e[0]
	p.T = p.cands[p.ci][1]
	p.sens = e[1]
	p.J = e[2]
	p.base = e[3]
	p.base_m = e[4]
	p.base_miss = e[5]
	p.solving = true
	p.steps = 0
	p.reach = 1.0
	p.start_miss = p.base_miss
	if p.base_miss < PULL_MISS:
		return _taken(p)
	_step(p)
	return false


## Pull p's throw: the base of the one brought to the hand. True.
static func _taken(p: Pull) -> bool:
	p.best = p.base
	p.best_T = p.T
	p.miss = p.base_miss
	p.way = p.cands[p.ci][2]
	return true


## Newton's step from pull p's base.
func _step(p: Pull) -> void:
	var J := p.J
	if absf(J.determinant()) < 1e-6 * pow(p.T, 3.0):
		J = Basis.from_scale(Vector3(p.T, p.T, p.T))
	var ds := (p.reach * (J.inverse() * p.base_m)).limit_length(PULL_STEP)
	p.U = p.base + BallWorld.from_body(p.axes, ds)
	if p.U.length() > PULL_MAX_SPEED:
		p.U *= PULL_MAX_SPEED / p.U.length()
	p.last_s = BallWorld.to_body(p.axes, p.U - p.base)


## The probed first try whose miss moves least per change of throw: its index in screened.
static func _steadiest(p: Pull) -> int:
	var k := 0
	for j in p.screened.size():
		if p.screened[j][1] < p.screened[k][1]:
			k = j
	return k


## How far J stretches a vector at most (its largest singular value), by power iteration on J^T J.
static func _stretch(J: Basis) -> float:
	var A := J.transposed() * J
	var v := Vector3(1.0, 0.7, 0.4).normalized()
	for _it in 16:
		var w := A * v
		if w.length() < 1e-12:
			return 0.0
		v = w.normalized()
	return sqrt(maxf(v.dot(A * v), 0.0))


## Where (l, n) is, for the log: universe A's or B's chart position, else l and n.
func _where(l: float, n: Vector3) -> String:
	if absf(l) > space.L:
		var x := space.chart_position(l, n)
		return "%s (%.1f, %.1f, %.1f)" % ["A" if l > 0.0 else "B", x.x, x.y, x.z]
	return "l %.2f, n (%.2f, %.2f, %.2f)" % [l, n.x, n.y, n.z]


func _where_at(P: Vector4) -> String:
	var q: Array = space.point_of(P)
	return _where(q[0], q[1])


## Three orthonormal tangent vectors at the point of direction n: along l, up the sphere of
## directions and across.
static func _axes(n: Vector3) -> Array:
	var u := Vector3(0.0, 0.0, 1.0) - n.z * n
	if u.length() < 0.1:
		u = Vector3(1.0, 0.0, 0.0) - n.x * n
	u = u.normalized()
	var w := n.cross(u)
	return [Vector4(1.0, 0.0, 0.0, 0.0), Vector4(0.0, u.x, u.y, u.z), Vector4(0.0, w.x, w.y, w.z)]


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
