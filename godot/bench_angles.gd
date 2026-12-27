class_name BenchAngles
extends RefCounted
## tools/frame.sh run --bench --angles. A separate comparison at the tour's rate in the long
## cylinder, with no one wearing the headset. Which part depends on looking across the cylinder,
## on the gaze, on a cube near the head, or on a distant body's angle from the eye's axis?
## The headset log has only the nearest body. These are controlled synthetic poses, not a replay.
##
## The viewer's head is at (l, +x). In the tangent frame (right, up, back) = (+y, +z, +l)
## yaw turns right from -l, pitch up. The bodies stay put when the view turns. The synthetic
## gaze is in head space. A body's polar angle around the throat (polar) is measured on its
## sphere from +x towards +y, independent of l. At 0 and 180 degrees the head and the distant
## body are on an axis, so its repeated images can form rings around the view.
## In the hand sweep, bearing is the direction from the head to the cube off -l, towards a
## point 15 degrees below +y. Its face or a corner points back at the head. In the axial sweep
## along is the separation from the cube in metres of l. In the aligned sweep all three balls
## besides the hands are at the same polar angle, each at a different l.
##
## The crowd is every body the game can have at once (BallWorld's limits and both hands) in the
## curved zone, in random places and views at several lengths of the throat: spread evenly along it,
## round the eye's axis, where their images are rings one behind another, or close round the head.
## The other groups have six bodies at most and miss what grows with their number.
##
## --angles=3,0 repeats just the given steps of the forward pass, --angles=crowd a whole group. Each
## keeps its original id.
## Each case runs twice in opposite orders. Skip warm-up in the results but keep it
## in the log to see a switch to half rate. Wait out any half rate on an
## inexpensive view between cases. The counter comes from Bench.meter (predicted display times).
## "af": step, timed (0 during warm-up), refreshes to next prediction (0 unknown), viewport
## GPU ms, the zone's tail ms, cube mesh ms (four passes), total zone ms (includes both), the
## remaining 3D pass ms, then the simulation, draw and query IDs. Missing GPU timestamps have -1,
## a pass not dispatched has 0. The crowd's lines end with each of the zone's passes.
##
## --copies visits the same steps without timing. For each step with a tail, read one frame
## after the view has settled. The log gives TailArgs' dispatches, then foveation.gdshaderinc's
## count_texel rows (balls, cubes). Bodies in a texel's way, copies tried, texels won, most copies on
## one texel, distinct (slot, image) winners for eye 0 and eye 1, wins past the order bitset, active
## texels. Next, calls by turn n (count_copy), then texels by number of calls (last bin and up).

const YAW := [0, 45, 60, 68, 72, 76, 78, 80, 84, 86, 88, 90, 92, 96, 102, 108, 116, 135, 180]
const POLAR := [0.0, 1.5, 3.0, 4.5, 6.0, 7.5, 9.0, 10.5, 12.0, 15.0, 20.0, 30.0, 60.0, 90.0, 150.0, 175.0, 180.0]
const CUBE_PASSES := ["cube_edges", "cube_spans", "cube_columns", "cube"]
const HELD := 0.75       # metres along a geodesic from the head
const FAR := -1.0        # cube in the other half of the cylinder, no cube at 0
const POINT := 27.4      # head l, m
const CROWD := 12        # random scenes a length and arrangement
const CROWD_LENGTHS := [0.0, 8.0, 30.3, 79.37]   # m of cylinder. Round ones hide float32's rounding
const CROWD_SPREADS := ["even", "axis", "near"]
# the toys' sizes (Toys): radii, half sizes. With the hands' two balls they fill the pool.
const CROWD_BALLS := [0.25, 0.25, 0.35, 0.4, 0.35, 0.25, 0.2, 0.2]
const CROWD_CUBES := [0.3, 0.3, 0.25, 0.3, 0.25, 0.15]
const HANDS := [Vector3(-0.35, -0.25, -0.47), Vector3(0.58, -0.1, 0.22)]   # m from the head
const RECOVER := 0.35    # s at the full rate before resuming after misses
const GIVE_UP := 15.0    # s before logging an unsuccessful recovery and carrying on

var plan: Array[Dictionary] = []
var bodies := {}
var step := -1
var elapsed := 0.0
var clear_time := 0.0
var recovering := false
var sampling := false
var warm_missed := 0
var clock := 0
var pipelines := 0
var direction := Vector3.FORWARD
var show_tail := true
var flat := [[], []]     # the toys on the flat floors (begin), away in the crowd's scenes
var copy_frame := 0
var copies := PackedInt32Array()


func _add(group: String, yaw: float, balls: int, cube: float, tail := true, gaze := 0.0,
		polar := 30.0, l := POINT, pitch := -15.0) -> void:
	plan.append({"group": group, "l": l, "yaw": yaw, "pitch": pitch, "gaze": gaze,
			"balls": balls, "cube": cube, "polar": polar, "tail": tail})


func _init() -> void:
	for yaw: int in YAW:
		_add("yaw", yaw, 0, 0)
		_add("yaw", yaw, 0, HELD)
		_add("yaw", yaw, 5, 0)
		_add("yaw", yaw, 5, HELD)
		_add("yaw", yaw, 5, HELD, false)
		_add("yaw", yaw, 3, FAR)
		# Same sweep with the distant ball on the head's axis, with and without a cube.
		_add("rings", yaw, 3, 0, true, 0, 0)
		_add("rings", yaw, 3, FAR, true, 0, 0)
	for gaze: int in [-24, -12, 0, 6, 12, 18, 24]:
		_add("gaze", 78, 5, 0, true, gaze)
		_add("gaze", 78, 5, HELD, true, gaze)
	for d: float in [0.0, 0.55, 0.65, HELD, 0.9, 1.2, 2.0]:
		_add("distance", 78, 5, d, true, 12)
	for polar: float in POLAR:
		_add("polar", 90, 3, 0, true, 0, polar)
		_add("polar", 90, 0, FAR, true, 0, polar)
		_add("polar", 90, 0, FAR, false, 0, polar)
		_add("polar", 90, 3, FAR, true, 0, polar)
		_add("polar", 90, 3, FAR, false, 0, polar)
		_add("polar", 78, 5, 0, true, 12, polar)
		_add("polar", 78, 5, HELD, true, 12, polar)
	for polar: float in [0.0, 4.5, 7.5, 12.0, 30.0, 150.0, 175.0, 180.0]:
		_add("aligned", 78, 5, 0, true, 12, polar)
		_add("aligned", 78, 5, 0, false, 12, polar)
		_add("aligned", 78, 5, HELD, true, 12, polar)
	for bearing: int in [0, 15, 30, 45, 60, 75, 90, 105, 120, 135, 150, 165, 180]:
		for d: float in [0.6, HELD]:
			for corner in [false, true]:
				_add("hand", 78, 5, d, true, 12)
				plan[-1].bearing = bearing
				plan[-1].corner = corner
	for along: float in [1.5, 4.0, 8.0, 12.0, 16.0, 24.0, 32.0, 40.0, 48.0, 56.0]:
		_add("axial", 90, 0, FAR, true, 0, 0)
		plan[-1].along = along
	# Looking toward the other mouth on B's side, the angle in Main.look_angles is 180 - yaw.
	for view: Array in [[8.0, 87, -21], [1.9, 90, -56], [-23.5, 133, -20], [-9.1, 65, -10]]:
		for polar: float in [0.0, 10.0, 30.0]:
			for cube: float in [0.0, FAR]:
				_add("flight", view[1], 3, cube, true, 0, polar, view[0], view[2])
	for length: float in CROWD_LENGTHS:
		for spread: String in CROWD_SPREADS:
			for i in CROWD:
				_add_crowd(length, spread, i)
	_both_orders()


## The head anywhere in the zone, every fourth time at a mouth, looking anywhere.
func _add_crowd(length: float, spread: String, i: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([length, spread, i])
	var fillet := Main.FILLET * PI / 2.0
	var half := 0.5 * length
	var l := rng.randf_range(-half, half)
	if i % 4 == 3 or half == 0.0:
		l = signf(rng.randf() - 0.5) * (half + rng.randf_range(-0.3, fillet + 0.3))
	_add("crowd", rng.randf_range(0.0, 360.0), 2 + CROWD_BALLS.size(), 0.0, true,
			rng.randf_range(-20.0, 20.0), 0.0, l, rng.randf_range(-50.0, 50.0))
	plan[-1].merge({"length": length, "spread": spread, "seed": rng.randi(), "cubes": CROWD_CUBES.size()})


## The balls and cubes a pose has.
static func counts(p: Dictionary) -> Vector2i:
	return Vector2i(p.balls, p.get("cubes", int(p.cube != 0.0)))


## The renderer has them, all in the zone. At a mouth a hand can reach out of it.
static func drawn(main: Main, p: Dictionary) -> bool:
	var n := counts(p)
	if p.group == "crowd":
		return main.renderer.toy_count == n.x + n.y
	return main.renderer.zone_count == n


func select_cases(ids: String) -> bool:
	var selected: Array[Dictionary] = []
	for token in ids.split(","):
		var group: Array[Dictionary] = []
		for k in plan.size() >> 1:
			if plan[k].group == token:
				group.append(plan[k].duplicate())
				group[-1].id = k
		if not group.is_empty():
			selected.append_array(group)
			continue
		var i := token.to_int()
		if token != str(i) or i < 0 or i >= (plan.size() >> 1):
			return false
		var pose := plan[i].duplicate()
		pose.id = i
		selected.append(pose)
	plan = selected
	_both_orders()
	return true


func _both_orders() -> void:
	var back := plan.duplicate()
	back.reverse()
	plan.append_array(back)


func begin(b: Bench) -> void:
	var main := b.main
	main.set_length(Bench.LONG)
	main.set_gravity_view(0)
	main.foveation.set_level(5)
	# Three balls and four cubes stay on the flat floors in every case.
	main.toys.world.balls.remove_at(2)
	flat = [main.toys.world.balls.duplicate(), main.toys.world.cubes.duplicate()]
	Journal.line("angles: start %d steps, %.1f Hz, %s" % [plan.size(), main.rate.rate, main.length_text()])
	# Exercise both kinds of mesh and tail before the first sample.
	for p: Dictionary in plan:
		if p.balls and p.cube == HELD and p.tail:
			_place(main, p)
			break


static func _view(yaw: float, pitch: float) -> Basis:
	return Basis(Vector3.UP, -deg_to_rad(yaw)) * Basis(Vector3.RIGHT, deg_to_rad(pitch))


static func _axis(v: Vector3) -> Vector4:
	return Vector4(v.z, 0.0, v.x, v.y)


func _place(main: Main, p: Dictionary) -> void:
	var sp := main.space
	var head := main.camera.transform
	bodies = {"balls": [], "cubes": []}
	# The flat toys are away while the length changes, which would move them. The crowd fills the pool.
	var world := main.toys.world
	world.balls.clear()
	world.cubes.clear()
	var length: float = p.get("length", Bench.LONG)
	if not is_equal_approx(2.0 * sp.Lc, length):
		main.set_length(length)
	var crowd: bool = p.group == "crowd"
	if not crowd:
		world.balls.assign(flat[0])
		world.cubes.assign(flat[1])
	# Cancel the resting headset's orientation, including its pitch and roll.
	var room := _view(p.yaw, p.pitch) * head.basis.inverse()
	main.viewer.fly_at(p.l, Vector3.RIGHT, [_axis(room.x), _axis(room.y), _axis(room.z)], head.origin.y)
	main.hands.forget_motion()
	direction = -_view(p.gaze, -10.0).z
	show_tail = p.tail
	var held := _view(p.yaw, 0.0) if crowd else _view(78, -15)
	if p.balls >= 2:
		# Two hand-sized balls, always in the same places even when the head turns.
		for offset: Vector3 in HANDS:
			var hand := sp.geodesic(p.l, Vector3.RIGHT, _axis(held * offset.normalized()), offset.length(), [])
			bodies.balls.append([sp.embed(hand[0], hand[1]), Vector4(0.8, 0.5, 0.3, Hands.RADIUS)])
	if crowd:
		_crowd(sp, p)
		return
	var a := deg_to_rad(p.polar)
	var n := Vector3(cos(a), sin(a), 0.0)
	var other := -signf(p.l)
	if p.balls >= 3:
		bodies.balls.append([sp.embed(other * 32.0, n), Vector4(0.9, 0.4, 0.3, 0.35)])
	if p.balls == 5:
		var aligned: bool = p.group == "aligned"
		bodies.balls.append([sp.embed(-12.0, n if aligned else Vector3.UP), Vector4(0.6, 0.2, 0.7, 0.25)])
		bodies.balls.append([sp.embed(12.0, n if aligned else Vector3.FORWARD), Vector4(0.2, 0.4, 0.9, 0.35)])
	var color := Vector4(0.93, 0.93, 0.88, 0.3)
	if p.cube == FAR:
		var l: float = p.l - p.along if p.has("along") else other * 36.0
		var e := sp.embed_vector(l, n, Vector4(0.6, -0.8 * n.y, 0.8 * n.x, 0.0))
		bodies.cubes.append([sp.embed(l, n), Vector4(0, 0, 1, 0), e, color])
	elif p.cube > 0.0:
		var frame := held
		if p.has("bearing"):
			held = Basis(Vector3.BACK, deg_to_rad(-15.0)) * _view(p.bearing, 0)
			frame = held
			if p.corner:
				frame *= Basis(Quaternion(Vector3.ONE.normalized(), Vector3.BACK))
		var g := sp.geodesic(p.l, Vector3.RIGHT, _axis(-held.z), p.cube, [_axis(frame.x), _axis(frame.y)])
		var e1 := sp.embed_vector(g[0], g[1], g[2][0]).normalized()
		var e2 := sp.embed_vector(g[0], g[1], g[2][1])
		bodies.cubes.append([sp.embed(g[0], g[1]), e1, (e2 - e2.dot(e1) * e1).normalized(), color])


## The toys of a crowd scene, clear of the head and of each other as the physics keeps them.
func _crowd(sp: WormholeSpace, p: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = p.seed
	var eye := sp.embed(p.l, Vector3.RIGHT)
	var taken := []          # [centre, reach]
	for h: Array in bodies.balls:
		taken.append([h[0], Hands.RADIUS])
	var sizes := CROWD_BALLS + CROWD_CUBES
	for k in sizes.size():
		var cube := k >= CROWD_BALLS.size()
		var size: float = sizes[k]
		var reach := size * (sqrt(3.0) if cube else 1.0)
		var at := []
		var C := Vector4.ZERO
		for attempt in 1000:
			at = _crowd_place(sp, p, rng, 1.0 + 0.01 * attempt)
			C = sp.embed(at[0], at[1])
			if C.distance_to(eye) > reach + 0.15 and absf(at[0]) < sp.L \
					and taken.all(func(o: Array) -> bool: return C.distance_to(o[0]) > reach + o[1]):
				break
		taken.append([C, reach])
		var color := Color.from_hsv(rng.randf(), 0.7, 0.9)
		var row := Vector4(color.r, color.g, color.b, size)
		if not cube:
			bodies.balls.append([C, row])
			continue
		# any two orthonormal directions of the space there, as (along l, across)
		var n: Vector3 = at[1]
		var axes: Array[Vector4] = []
		while axes.size() < 2:
			var v := Vector3(rng.randfn(), rng.randfn(), rng.randfn())
			v -= v.dot(n) * n
			var e := Vector4(rng.randfn(), v.x, v.y, v.z)
			for a in axes:
				e -= e.dot(a) * a
			if e.length() > 0.1:
				axes.append(e.normalized())
		var e1 := sp.embed_vector(at[0], n, axes[0]).normalized()
		var e2 := sp.embed_vector(at[0], n, axes[1])
		bodies.cubes.append([C, e1, (e2 - e2.dot(e1) * e1).normalized(), row])


## wide grows while no place is free
static func _crowd_place(sp: WormholeSpace, p: Dictionary, rng: RandomNumberGenerator, wide: float) -> Array:
	var v := Vector3(rng.randfn(), rng.randfn(), rng.randfn()).normalized()
	if p.spread == "near":
		var g := sp.geodesic(p.l, Vector3.RIGHT, _axis(v), rng.randf_range(0.45, 2.5 * wide), [])
		return [g[0], g[1]]
	if p.spread == "axis":
		var a := deg_to_rad(rng.randf_range(0.0, 8.0 * wide) + (180.0 if rng.randf() < 0.5 else 0.0))
		var turn := rng.randf_range(-PI, PI)
		v = Vector3(cos(a), sin(a) * cos(turn), sin(a) * sin(turn))
	# all along the cylinder and onto the fillets, their centres in the zone
	return [rng.randf_range(-sp.L, sp.L), v]


func _next(b: Bench) -> bool:
	step += 1
	copy_frame = 0
	copies.clear()
	elapsed = 0.0
	recovering = false
	sampling = false
	b.meter.reset_window()
	if step == plan.size():
		b.main.foveation.set_gaze(b.main.gaze_dir, b.main.gaze_lost <= Main.GAZE_HOLD)
		return true
	_place(b.main, plan[step])
	Journal.line("angles: step %d %s" % [step, JSON.stringify(plan[step])])
	return false


func advance(b: Bench, delta: float) -> bool:
	var main := b.main
	# Main has already submitted the head and bodies for this frame. Switch the tail here
	# with the gaze, never in _place: that would change the previous view's last frame.
	if main.renderer.tail_shown != show_tail:
		main.renderer.tail_shown = show_tail
	main.foveation.set_gaze(direction, true)
	elapsed += delta
	if step < 0:
		if main.foveation.level != 5:
			main.foveation.set_level(5)
		return _next(b) if elapsed >= Bench.PREPARE else false
	if main.foveation.count_copies:
		return _count(b)
	if recovering:
		clear_time = 0.0 if b.meter.missed() > 0 else clear_time + delta
		b.meter.reset_window()
		if clear_time >= RECOVER or elapsed >= GIVE_UP:
			Journal.line("angles: recovery %.3f s, clear %.3f s" % [elapsed, clear_time])
			return _next(b)
		return false

	var rate := main.rate
	var submitted := rate.trace.previous()
	if submitted:
		submitted.report = _log_draw.bind(step, sampling, plan[step].group == "crowd")
	if not sampling:
		if elapsed >= b.warm:
			sampling = true
			elapsed = 0.0
			warm_missed = b.meter.missed()
			b.meter.reset_window()
			clock = rate.gpu_mhz()
			pipelines = FrameRate.compilations()
		return false
	if elapsed < b.time:
		return false
	var zone := main.renderer.zone_count
	var p := plan[step]
	Journal.line("angles: result %d frames %d refreshes %d warm_missed %d MHz %d %d bodies %d %d Hz %.2f compiled %d off_deg %.3f" % [
			step, b.meter.frames, b.meter.refreshes, warm_missed, clock, rate.gpu_mhz(), zone.x, zone.y, rate.rate,
			FrameRate.compilations() - pipelines, _error(main, p)])
	if b.meter.missed() > 0 or warm_missed > 0:
		recovering = true
		elapsed = 0.0
		clear_time = 0.0
		bodies = {}
		main.place_on_axis(0.0)
		b.meter.reset_window()
		return false
	return _next(b)


static func _log_draw(s: FrameTrace.Sample, angle: int, timed: bool, passes: bool) -> void:
	var tail := -1.0
	var mesh := -1.0
	var zone := -1.0
	var rest := -1.0
	if s.rd >= 0:
		tail = 0.0
		for k: String in s.zone:
			if k.begins_with("tail"):
				tail += s.zone[k]
		mesh = 0.0
		for k: String in CUBE_PASSES:
			mesh += s.zone.get(k, 0.0)
		zone = s.parts[3]
		rest = s.parts[4]
	var each := ""
	if passes:
		for k: String in s.zone:
			each += " %s:%.3f" % [k, s.zone[k]]
	Journal.frame("af %d %d %d %.3f %.3f %.3f %.3f %.3f sim=%d draw=%d rd=%d%s" % [angle, int(timed),
			s.span, s.gpu_ms if s.rd >= 0 else -1.0, tail, mesh, zone, rest, s.sim, s.draw, s.rd, each])


func _error(main: Main, p: Dictionary) -> float:
	var wanted := _axis(-_view(p.yaw, p.pitch).z)
	var actual := WormholeSpace.combine(main._head_pose[2], -main.camera.transform.basis.z)
	return rad_to_deg(2.0 * asin(minf(1.0, 0.5 * (wanted - actual).length())))


func _count(b: Bench) -> bool:
	var p := plan[step]
	# Without a dispatch its buffer still belongs to the previous view.
	if not p.tail or counts(p) == Vector2i.ZERO or b.main.space.Lc <= 0.0:
		return _next(b)
	copy_frame += 1
	if copy_frame == 4:
		RenderingServer.call_on_render_thread(_read.bind(b.main.foveation))
	if copies.is_empty() and elapsed < GIVE_UP:
		return false
	if copies.size() != Foveation.COPY_HEADER or not drawn(b.main, p):
		push_error("No valid tail counters for step %d" % step)
		return true
	Journal.line("copies: %d off_deg %.3f %s" % [step, _error(b.main, p), JSON.stringify(Array(copies))])
	return _next(b)


func _read(fov: Foveation) -> void:
	_received.call_deferred(fov.copy_counts())


func _received(data: PackedInt32Array) -> void:
	copies = data
