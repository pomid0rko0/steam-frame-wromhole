extends SceneTree
## What the watch of the flight's pictures (PixelWatch) takes of the GPU, in the pictures with the most to ask and with the dearest rays, as wide as the
## headset's: no more rays than it allows itself, those along a colour's edge before all others, and no pass of it with more work than the headset does before its driver may take it for
## hung (PixelWatch.CLOCKS). All in one pass it was over that: on a headset the better part of a second, and the PC's card hung under it.
## The work is counted, by the questions and the steps of its rays. The time is only told: on a busy machine a pass took five times as long as on another.
##   godot --path . --resolution 160x90 -s res://tests/watch_cost_test.gd

const U := preload("res://tests/util.gd")
const Judge := preload("res://tests/ray_judge_test.gd")     # holds each ray to STEPS and STEP_ASKS
const SIZE := 2160
# the flight's pictures: one with more pixels along edges than are asked, one where the bodies' images close into rings by the ray that winds for ever, one like most
const PICTURES := [6998, 20244, 23463]
const LIMIT := 300000           # ms

var main: Main
var hmd
var scene: BenchPixels
var frames := 0
var said := {}                  # picture -> its counts (PixelWatch)
var over := 0                   # the frame they were judged in


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 8:
		main.hold = true
		scene = BenchPixels.new()
		main.bench.pixels = scene
		scene.begin(main.bench)
		scene._begin(PixelWatch.SPLIT)
		scene._proof = BenchPixels.PROOF.size()
		scene.watch.report = _report
	if frames < 16:
		return false
	# by turns till the counts of each are there: they come some frames late
	if said.size() < PICTURES.size() and Time.get_ticks_msec() < LIMIT:
		scene.show(PICTURES[frames % PICTURES.size()])
		return false
	if over == 0:
		over = frames
		_judge()
		scene.stop()
	# (the last counts are still on their way)
	if frames < over + 6:
		return false
	U.finish(self, hmd)
	return true


func _report(n: PackedInt32Array) -> void:
	if n[PixelWatch.ID] > 0 and n[PixelWatch.FOLLOWED] > 0:
		said[n[PixelWatch.ID]] = n


func _judge() -> void:
	var asked := {}
	var work := {}
	for k: int in said:
		asked[k] = [said[k][PixelWatch.PICKED], said[k][PixelWatch.FOLLOWED]]
		work[k] = PixelWatch.clocks(said[k])
	U.check("every picture is asked about", said.size() == PICTURES.size(), str(asked))
	U.check("one has more to ask than is asked", asked.values().any(func(n: Array) -> bool: return n[0] > n[1]), str(asked))
	U.check("none is asked about by more rays than are allowed, and all are where there are fewer",
			asked.values().all(func(n: Array) -> bool: return n[1] == mini(n[0], PixelWatch.RAYS) and n[1] > 1000), "%s, of %d" % [asked, PixelWatch.RAYS])
	U.check("the rays go in passes of so many, and the work of each is counted", not work.is_empty() and work.keys().all(func(k: int) -> bool:
			var full := ceili(asked[k][1] / float(PixelWatch.PASS))
			return range(PixelWatch.PASSES).all(func(i: int) -> bool: return (work[k][i] > 0.0) == (i < full))), "%d passes of %d" % [PixelWatch.PASSES, PixelWatch.PASS])
	var told := "; ".join(work.keys().map(func(k: int) -> String:
			return "picture %d: %.1f million clocks at most, %.0f in all" % [k, work[k].max() / 1e6, work[k].reduce(func(a: float, b: float) -> float: return a + b) / 1e6]))
	U.check("no pass of the watch is long", not work.is_empty() and work.values().all(func(w: Array) -> bool: return w.max() <= PixelWatch.CLOCKS),
			"%s; of %.0f. Here the longest took %.0f ms" % [told, PixelWatch.CLOCKS / 1e6, scene.watch.longest])
	# the flight has pictures enough for any of them: 64 of a pass go side by side, and each such lot may have one of the dearest
	var cap := int((load("res://shaders/ray_judge.gdshaderinc") as ShaderInclude).code.get_slice("RJ_WORK = ", 1).get_slice(";", 0))
	var dearest := PixelWatch.PASS / 64 * (PixelWatch.ASK * (cap + Judge.STEP_ASKS) + PixelWatch.STEP * Judge.STEPS)
	U.check("nor would one be with the dearest rays there may be", cap > 1000 and dearest <= PixelWatch.CLOCKS, "%.0f million clocks, of %.0f" % [dearest / 1e6, PixelWatch.CLOCKS / 1e6])
