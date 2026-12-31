extends SceneTree
## The separate angle comparison. Check fixed bodies and head poses with a tilted headset,
## exercise both kinds of cube in the renderer and give back the original scene.
##   godot --path . --xr-mode off --resolution 160x90 -s res://tests/bench_angles_test.gd

const U := preload("res://tests/util.gd")

var main: Main
var frames := 0
var old_pose: Array
var old_balls: Array
var seen := 0


func _initialize() -> void:
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "none"
	U.store(ProjectSettings.globalize_path(Bench.ASKED), "--angles")
	root.add_child(main)


func _cases(a: BenchAngles) -> void:
	var plan := a.plan
	var backwards := plan.duplicate()
	backwards.reverse()
	U.check("both orders", not plan.is_empty() and plan == backwards)
	var subset := BenchAngles.new()
	for invalid: String in ["", "x", "3,", "2,,3", "-1", str(plan.size() >> 1)]:
		U.check("invalid selection keeps the plan", not subset.select_cases(invalid) and subset.plan == plan)
	U.check("selected steps in both orders", subset.select_cases("3,0") and subset.plan.size() == 4)
	for j in range(subset.plan.size()):
		var pose := subset.plan[j].duplicate()
		var id := 3 if j == 0 or j == 3 else 0
		U.check("original step number", pose.get("id") == id)
		pose.erase("id")
		U.check("original pose", pose == plan[id])
	var first := {}
	var same := true
	var poses := true
	var valid := true
	var switches := true
	var positions := true
	var placed := {"axial": 0, "hand": 0}    # the cubes whose place was checked
	var examples: Array[Dictionary] = []
	var crowded := 0
	var clear := true
	for p: Dictionary in plan:
		var was := main.renderer.tail_shown
		a._place(main, p)
		switches = switches and a.show_tail == p.tail and main.renderer.tail_shown == was
		var hp := main.viewer.head(main.camera.transform.origin.y)
		var v := WormholeSpace.combine(hp[2], -main.camera.transform.basis.z)
		var yaw := deg_to_rad(p.yaw)
		var pitch := deg_to_rad(p.pitch)
		var forward := Vector4(-cos(yaw) * cos(pitch), 0.0, sin(yaw) * cos(pitch), sin(pitch))
		poses = poses and absf(hp[0] - p.l) < 1e-4 and v.distance_to(forward) < 1e-4
		var b := a.bodies
		valid = valid and Vector2i(b.balls.size(), b.cubes.size()) == BenchAngles.counts(p)
		for cube: Array in b.cubes:
			var c := main.space.point_of(cube[0])
			if placed.has(p.group):
				placed[p.group] += 1
			if p.group == "axial":
				positions = positions and absf(p.l - c[0] - p.along) < 1e-4 and c[1].distance_to(Vector3.RIGHT) < 1e-5
			if p.group == "hand":
				var bearing := deg_to_rad(p.bearing)
				var arc: float = sin(bearing) * p.cube / Main.THROAT_RADIUS
				var down := deg_to_rad(15.0)
				var u := Vector3(0, cos(down), -sin(down))
				var n := cos(arc) * Vector3.RIGHT + sin(arc) * u
				positions = positions and c[1].distance_to(n) < 1e-5 and absf(p.l - c[0] - cos(bearing) * p.cube) < 1e-4
				var t := sin(bearing) * (cos(arc) * u - sin(arc) * Vector3.RIGHT)
				var ray := Vector4(t.x, t.y, t.z, -cos(bearing))
				var dot := 1.0 / sqrt(3.0) if p.corner else 0.0
				for e: Vector4 in [cube[1], cube[2]]:
					positions = positions and absf(absf(e.dot(ray)) - dot) < 1e-5
			var normal := main.space.normal4(c[0], c[1])
			valid = valid and cube[1].is_normalized() and cube[2].is_normalized()
			valid = valid and absf(cube[1].dot(cube[2])) < 1e-5 and absf(cube[1].dot(normal)) < 1e-5 and absf(cube[2].dot(normal)) < 1e-5
		if p.group == "crowd":
			crowded += 1
			U.check("the crowd fills the pool", BenchAngles.counts(p) == Vector2i(BallWorld.MAX_BALLS + 2, BallWorld.MAX_CUBES)
					and main.renderer.capacity_error(b.balls.size() + b.cubes.size()) == "")
			clear = clear and _clear(b, main.space.embed(hp[0], hp[1]))
			if crowded == 1:
				examples.append(p)
		if p.group in ["yaw", "gaze"]:
			var key := Vector2(p.balls, p.cube)
			if not first.has(key):
				first[key] = b
				examples.append(p)
			same = same and first[key] == b
			if not p.tail and examples.all(func(q: Dictionary) -> bool: return q.tail):
				examples.append(p)
	U.check("fixed bodies when turning or moving the gaze", same)
	var drawn := FrameTrace.Sample.new()
	drawn.rd = 3
	drawn.gpu_ms = 2.1
	drawn.parts = PackedFloat32Array(range(FrameRate.PARTS.size()).map(func(k: int) -> float: return 0.1 * (k + 1)))
	drawn.zone = {"tail": 0.03, "lists": 0.01}
	var said := BenchAngles.draw_line(drawn, 7, true, false).split(" ")
	U.check("a frame's line has the zone's time and the 3D pass's", said[5] == "0.030" and said[7] == "%.3f" % drawn.parts[FrameRate.PARTS.find("the zone's bodies' nodes, paths and tail")]
			and said[8] == "%.3f" % drawn.parts[FrameRate.PARTS.find("the rest (the 3D pass)")], " ".join(said))
	U.check("view angles independent of resting pose", poses)
	U.check("counts and orthonormal cube axes", valid)
	U.check("cube placement along the axis and around the head", positions and placed.axial > 0 and placed.hand > 0, str(placed))
	U.check("crowd scenes in both orders", crowded == 2 * BenchAngles.CROWD * BenchAngles.CROWD_LENGTHS.size() * BenchAngles.CROWD_SPREADS.size())
	U.check("the crowd's toys clear of each other and of the head", clear)
	var group := BenchAngles.new()
	U.check("a group by its name", group.select_cases("crowd") and 2 * group.plan.size() == 2 * crowded
			and group.plan.all(func(q: Dictionary) -> bool: return plan[q.id].seed == q.seed))
	U.check("preparing new bodies leaves the current frame's tail alone", switches)
	# Exercise the state changes through real frames, with short segments.
	a.plan = examples


## No toy in another or round the head, all of them centred in the zone.
func _clear(b: Dictionary, eye: Vector4) -> bool:
	var seen_at := []
	for k: String in ["balls", "cubes"]:
		for r: Array in b[k]:
			var size: float = r[-1].w
			seen_at.append([r[0], size * (sqrt(3.0) if k == "cubes" else 1.0), is_equal_approx(size, Hands.RADIUS)])
	for i in seen_at.size():
		var o: Array = seen_at[i]
		if o[2]:
			continue
		if o[0].distance_to(eye) <= o[1] or absf(main.space.point_of(o[0])[0]) >= main.space.L:
			return false
		for j in i:
			if o[0].distance_to(seen_at[j][0]) <= o[1] + seen_at[j][1]:
				return false
	return true


func _process(_delta: float) -> bool:
	frames += 1
	var b := main.bench
	if frames == 3:
		main.camera.transform.basis = Basis.from_euler(Vector3(-0.2, 0.3, 0.1))
		old_pose = main.get_pose()
		old_balls = main.toys.world.balls.duplicate()
		b.warm = 0.0
		b.time = 0.0
		b.start_if_asked()
		U.check("angle mode from the file", b.running and b.quit_after and b.angles != null and not FileAccess.file_exists(Bench.ASKED))
		U.check("timing without copy counters", not main.foveation.count_copies)
		b.quit_after = false
		_cases(b.angles)
	elif frames > 3 and b.running and b.angles.sampling:
		var p := b.angles.plan[b.angles.step]
		seen += 1
		U.check("bodies in the zone", BenchAngles.drawn(main, p))
		U.check("tail selected", main.renderer.tail_shown == p.tail)
		U.check("synthetic gaze", main.foveation._gaze.is_equal_approx(b.angles.direction))
	elif frames > 3 and not b.running:
		U.check("measured empty, near, distant and no tail", seen >= 6)
		U.check("the run stopped", b.angles == null and not main.hold and main.renderer.tail_shown)
		U.check("toys and pose restored", old_balls == main.toys.world.balls and main.get_pose() == old_pose)
		U.check("length and level restored", is_equal_approx(2.0 * main.space.Lc, Main.LENGTH) and main.foveation.level == main.menu.foveation)
		U.finish(self)
		return true
	if Time.get_ticks_msec() > 90000:
		U.check("finished", false)
		U.finish(self)
		return true
	return false
