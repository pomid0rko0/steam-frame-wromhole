extends SceneTree
## What the toys' physics costs in the heaviest frames of the throat's length held, exit status 1 on any failure:
##   godot --path . --headless -s res://tests/physics_cost_test.gd
## tests/length_hold_test.gd counts the lines of script such a frame runs. What a line costs it cannot see: with the
## answers of the hot functions in arrays, as many lines took a third as long again (issue #386). Time by itself says
## nothing on a machine of any speed, busy with other tests. So a frame's is told in yardsticks (yardstick.gd), a fixed piece of script run
## right after it, half as long as it, and of both only the time on the processor counts (_ran): by the clock it is the other
## programs that would be measured. The simulation repeats to the last bit, and of its heaviest frames in PASSES of it the
## median is judged.
## The scene: all the toys the game keeps, on the floor of a lowered throat that is made shorter till nothing is left of it, as
## the menu's row held does. They gather, pile up and stay awake.

const U := preload("res://tests/util.gd")
const Yardstick := preload("res://tests/yardstick.gd")
const RATE := 144.0
const PASSES := 6
const HEAVY := 0.05             # the share of the frames that is judged: the headset is late in the heaviest
# By the height of the throat's centre, m, the most yardsticks such a frame may take: half way from what it does take to what
# it took with arrays. On six of GitHub's machines, alone and twelve at once on four cores, that is 1.75 to 1.92 and 2.29 to 2.46
# for the first, 2.19 to 2.41 and 2.67 to 3.04 for the second. So up to a fifth more may pass, a quarter more does not.
const MOST := {1.0: 2.1, -1.5: 2.54}


func _initialize() -> void:
	for lift: float in MOST:
		var runs := range(PASSES).map(func(_k: int) -> Array: return _pass(lift))
		U.check("the centre at %.1f m: every pass is the same simulation" % lift, runs.all(func(run: Array) -> bool: return run[2] == runs[0][2]))
		# one stale now and then is no harm, a clock that counts in milliseconds would tell nothing
		var stale: int = runs.map(func(run: Array) -> int: return run[1].count(0.0)).max()
		U.check("the centre at %.1f m: the kernel tells the time on the processor" % lift, stale < 0.01 * runs[0][1].size(), "%d of %d times none for the yardstick" % [stale, runs[0][1].size()])
		var least := range(runs[0][0].size()).map(func(i: int) -> Array:
				return [runs.map(func(run: Array) -> float: return run[0][i]).min(), i])
		least.sort()
		var heavy := least.slice(int(least.size() * (1.0 - HEAVY)))
		var costs := []
		for run: Array in runs:
			for frame: Array in heavy:
				costs.append(run[0][frame[1]] / run[1][frame[1]])
		costs.sort()
		var cost: float = costs[costs.size() / 2]
		U.check("the centre at %.1f m: the toys' physics is cheap enough in its heaviest frames" % lift, cost < MOST[lift],
				"%.2f yardsticks in the heaviest %d of %d; the least time of the last %.1f ms; %s" % [cost, heavy.size(), least.size(), least[-1][0], OS.get_processor_name()])
	U.finish(self)


## A run of the scene: [each frame's time, ms, the yardstick's next to it, all the toys' state at the end].
func _pass(lift: float) -> Array:
	var sp := WormholeSpace.new(3.0, 5.0, 1.0, lift)
	var world := BallWorld.new(sp, JSON.parse_string(FileAccess.get_file_as_string("res://scene.json")))
	var no: Array[BallWorld.Ball] = []
	for i in BallWorld.MAX_BALLS:
		var n := _low(sp, 0.3 * i)
		world.settle(world.add((0.7 - 0.2 * i) * sp.Lc, n, Vector4.ZERO, 0.3, Color.RED))
	for i in BallWorld.MAX_CUBES:
		var n := _low(sp, 0.3 * (i + 0.5))
		var e := n.cross(Vector3(0.0, 0.0, 1.0)).normalized()
		var g := n.cross(e)
		world.settle(world.add_cube((-0.7 + 0.28 * i) * sp.Lc, n, Vector4.ZERO,
				[Vector4(0.0, e.x, e.y, e.z), Vector4(0.0, g.x, g.y, g.z), Vector4(1.0, 0.0, 0.0, 0.0)], Vector3.ZERO, 0.25, Color.GREEN))
	for i in int(0.3 * RATE):
		world.step(1.0 / RATE, no)
	var times := PackedFloat64Array()
	var yards := PackedFloat64Array()
	for i in int(3.6 * RATE):
		var a := _ran()
		var Lc := sp.Lc
		sp.set_length((2.0 * Lc + Menu.LENGTH_PAD) * exp(-Menu.LENGTH_RATE / RATE) - Menu.LENGTH_PAD)
		if sp.Lc != Lc:
			world.carry(Lc)
		world.step(1.0 / RATE, no)
		var b := _ran()
		Yardstick.run(8)
		times.append(b - a)
		yards.append(_ran() - b)
	var state := []
	for b: BallWorld.Body in world.balls + world.cubes:
		state.append([b.l, b.n, b.U])
	return [times, yards, var_to_bytes(state)]


## How long this thread has been on a processor, ms. The kernel brings that up to date only as the thread leaves it.
static func _ran() -> float:
	OS.delay_usec(1)
	return U.kernel("schedstat", "").get_slice(" ", 0).to_float() / 1e6


## The place on the throat's floor at that angle round it.
static func _low(sp: WormholeSpace, angle: float) -> Vector3:
	var z := -sp.lift / sp.rho0 - 0.02          # settle brings it up from there
	return Vector3(sqrt(1.0 - z * z) * cos(angle), sqrt(1.0 - z * z) * sin(angle), z)
