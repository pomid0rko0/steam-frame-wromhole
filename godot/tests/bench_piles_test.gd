extends SceneTree
## The piles of the speed check's play (BenchPlay._pile) as the headset builds them: at its frame rate, with a head that sways. If the
## hands spoil one, or its toys do not touch, the check measures something cheap and says that the physics is in time (issue #321). At
## the 30 frames a second of tests/bench_play_test.gd a hand leaps over what it would knock down.
##   godot --path . --resolution 64x64 --fixed-fps 144 -s res://tests/bench_piles_test.gd

const U := preload("res://tests/util.gd")
const RATE := 144.0
var main: Main
var hmd
var play: BenchPlay
var rng := RandomNumberGenerator.new()


func _initialize() -> void:
	rng.seed = 321
	hmd = U.headset(0, 0.0, Vector2i(64, 64))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	root.add_child(main)
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	main.xr_view.render_target_update_mode = SubViewport.UPDATE_DISABLED      # nothing here looks at the picture
	play = BenchPlay.new(main)
	play.start()
	for length: float in [Main.LENGTH, Bench.LONG]:
		var lowered := false
		for step in play.steps():
			var input: Callable = step.input
			lowered = lowered or input.get_method() == &"_raise"
			if not lowered or (length != Main.LENGTH and "in the throat" not in step.what):
				continue
			if input.get_method() == &"_raise":
				# where the steps before leave the wearer and the toys
				main.set_length(length)
				main.lift_to(BenchPlay.LOWEST)
				await process_frame
				main.menu.select("bench")         # where it opens in a check (Menu.set_open)
				play.full_set()
				main.place_on_axis(-2.5 if length == Main.LENGTH else 33.0)
				main.set_fall(true)
			elif step.get("from_start", false):
				main.bench.put_scene(length, Main.LIFT)
				main.place(Main.START_POS, Main.START_FORWARD)
			await _step(step, "%.0f m: " % length)
	play.stop()
	U.finish(self, hmd, [])


func _step(step: Dictionary, at: String) -> void:
	play.step = step
	var piled: bool = step.input.get_method() == &"_pile"
	var built := BenchPlay.SET * BallWorld.MAX_CUBES
	var thrown := built + BenchPlay.SET * BenchPlay.BALLS + BenchPlay.THROWN
	var there: Array = []                # the cubes when the ball is thrown
	var off := INF                       # m: how far from the height it was set at the farthest of them is
	var joined := 0                      # how many pairs of cubes, or a cube and the floor, touch then
	var leant := 0                       # the most balls against cubes at once till then
	for i in int(step.secs * RATE):
		play.t = i / RATE
		hmd.head = _head(at)
		await process_frame
		if not piled or not there.is_empty() or play.t < built:
			continue
		if i % 8 == 0:
			leant = maxi(leant, _leant())
		if play.t >= thrown:
			there = main.toys.world.cubes.map(_place_of)
			off = _off(step.input.get_bound_arguments()[0].cubes)
			joined = _joined()
	if not piled:
		return
	# (in the throat the floor is bent, by 2 cm under a block)
	U.check(at + step.what + ": it stands as it was set when the ball is thrown", off < 0.03, "a cube %.1f mm off at most" % (1000.0 * off))
	# Of the seven the tower has 5 at once, before the upper ones roll off it, the block 7, and 2 to 4 in the throat, whose bent floor parts
	# them from it. None if they are set a hand's breadth away
	var balls := 3 if "tower" in step.what else 1 if "in the throat" in step.what else 6
	U.check(at + step.what + ": the balls are against it", leant >= balls, "%d at once at most" % leant)
	if step.input.get_bound_arguments()[0] == BenchPlay.BLOCK and "in the throat" not in step.what:
		# 16, some of them only along an edge; 8 with gaps that the physics does not see (BenchPlay.APART), as those side by side part
		U.check(at + step.what + ": each cube touches the next", joined >= 12, "%d pairs" % joined)
	var moved := 0
	for i in there.size():
		moved += int(_place_of(main.toys.world.cubes[i]).distance_to(there[i]) > BenchPlay.HALF)
	U.check(at + step.what + ": the ball breaks it up", moved >= 1, "%d cubes by more than half their size" % moved)


## The head of a headset at rest: it sways, by its logs, by some tenths of a millimetre and of a milliradian. In the long throat it lies
## nearly face down, where such a tremble turns it by degrees.
func _head(at: String) -> Transform3D:
	var sway := func() -> Vector3: return Vector3(rng.randfn(), rng.randfn(), rng.randfn()) * 2e-4
	var pitch := -0.09 if at.begins_with("8 m") else -1.565
	return Transform3D(Basis.from_euler(sway.call()) * Basis.from_euler(Vector3(pitch, 0.3, 0.02)), Vector3(0.1, 1.18, 0.05) + sway.call())


func _place_of(c: BallWorld.Cube) -> Vector4:
	return main.space.embed(c.l, c.n)


func _off(places: Array) -> float:
	var heights := main.toys.world.cubes.map(func(c: BallWorld.Cube) -> float: return main.space.height(c.l, c.n))
	var should := places.map(func(p: Vector3) -> float: return p.y)
	heights.sort()
	should.sort()
	if heights.size() != should.size():
		return INF
	return range(heights.size()).map(func(i: int) -> float: return absf(heights[i] - should[i])).max()


func _joined() -> int:
	var world := main.toys.world
	var pairs := 0
	for i in world.cubes.size():
		var c := world.cubes[i]
		pairs += int(main.space.height(c.l, c.n) < c.half + 0.01)
		for d in world.cubes.slice(i + 1):
			var contacts: Array[BallWorld.Contact] = []
			world._cube_contacts(c, world.box4(c), d, world.box4(d), "", contacts)
			pairs += int(not contacts.is_empty())
	return pairs


func _leant() -> int:
	var world := main.toys.world
	return world.balls.filter(func(b: BallWorld.Ball) -> bool:
			return world.cubes.any(func(c: BallWorld.Cube) -> bool:
					return world.distance_to(c, main.space.embed(b.l, b.n)) < b.radius + BallWorld.SLOP)).size()
