extends SceneTree
## How many texels look for the tail of the images of the bodies in the zone (Foveation.render_tail), through the simulated headset at each
## pose of the speed check (bench.gd's PLACES) with its ball and cube in the throat (Bench.throat), a texel a pixel. Each runs its
## search once for every kind of body whose strip or band it lies in (foveation.gdshaderinc's TAIL_QUADS lists them, four texels
## at a time). Exit status 1 if a pose's are not the measured ones (TEXELS). Last, with the strips off (one band
## instead, Renderer.tail_strips), the same comparison has to fail: it would notice a real loss of
## the tail's savings. With "time" after "--", also the GPU's time in the zone's passes (FrameRate's PARTS) with the tail and without
## it, by turns ROUND frames each (a drift of the machine falls on both), the median of FRAMES
## frames each: a software GPU's times are no headset's, their ratio is the measure (the speed
## check's variant without the tail times it in the headset).
##   godot --path . --resolution 640x360 -s res://tests/tail_cost_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(1000, 1100)      # each eye's pixels (fake_hmd.gd's)
const SETTLE := 3                       # frames after a change before a count or a timing
const FRAMES := 40                      # frames timed each way ("time")
const ROUND := 5                        # frames timed one way before the other's
# Per pose of Bench.PLACES, each eye's texels, of the four lists (balls and cubes along the cylinder, then those that reach a
# fillet). Lavapipe gives the same numbers run after run. A pose, the throat,
# the scene's ball and cube or the tail itself changed on purpose: check that the new number is what
# the change should cost, then put it here (a failed check prints it).
const TEXELS := [[264, 264], [612, 612], [0, 0], [1024, 1040], [336, 296], [0, 0], [560, 600], [0, 0], [572, 572], [0, 0], [2168, 2168], [0, 0], [1064, 1024], [584, 584], [15920, 15760], [22648, 22592], [0, 0], [1196, 1196], [0, 0], [280, 280], [796, 796], [572, 572], [764, 764], [6776, 6716], [372, 372], [0, 0]]
# Another driver's rounding may move a sector's edge over a few texels' centres. Fewer than measured fails too: a tail that is
# not drawn costs nothing.
const SPREAD := 0.02
const SPREAD_TEXELS := 16
const NO_STRIPS := 15                   # the pose of PLACES to repeat with the strips off: the most texels

var main: Main
var hmd
var bench: Bench
var frames := 0
var place := -1
var stage := ""
var wait := 0
var texels := []                        # this place's, an eye each, empty: not read back yet
var times := {}                         # true / false: the zone's passes' ms with / without the tail
var switched := 0
var lines: Array = []
var timing := false                     # "time" asked
var in_round := 0                       # frames timed in this round


func _initialize() -> void:
	timing = OS.get_cmdline_user_args().has("time")
	hmd = U.headset(0, 0.0, SIZE)
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames < 4:
		return false
	if frames == 4:
		U.check("every pose has its texels", TEXELS.size() == Bench.PLACES.size(), "%d of %d" % [TEXELS.size(), Bench.PLACES.size()])
		main.menu.visible = false
		main.foveation.set_level(0)
		bench = main.bench
		bench.saved_length = 2.0 * main.space.Lc
		main.hold = true
		_next_place()
		return false
	if wait > 0:
		wait -= 1
		return false
	match stage:
		"time":
			var rate: FrameRate = main.rate
			var on := main.renderer.tail_shown
			if rate.measured and rate.measured.sim > switched:
				times[on].append(rate.measured.parts[3])
				in_round += 1
			if times[true].size() >= FRAMES and times[false].size() >= FRAMES:
				main.renderer.tail_shown = true
				stage = "count"
				wait = SETTLE
			elif in_round >= ROUND:
				# the other way: frames drawn before the switch are not its
				main.renderer.tail_shown = not on
				in_round = 0
				switched = Engine.get_process_frames()
				wait = SETTLE
		"count":
			texels = []
			stage = "read"
			RenderingServer.call_on_render_thread(_read)
		"read":
			if not texels.is_empty():
				_judge()
	return stage == "done" and _finish()


func _next_place() -> void:
	place += 1
	if not main.renderer.tail_strips:
		stage = "done"
		return
	if place >= Bench.PLACES.size():
		main.renderer.tail_strips = false
		place = NO_STRIPS
	bench._put_place(Bench.PLACES[place])
	bench.throat = true
	times = {true: [], false: []}
	switched = Engine.get_process_frames()
	in_round = 0
	wait = SETTLE
	stage = "time" if timing and main.renderer.tail_strips else "count"


## The quads each of the tail's four passes had listed (foveation.gdshaderinc's TailArgs and, by the eye in bit 24, TailData), where there was a tail at all
func _read() -> void:
	var fov := main.foveation
	var n := [0, 0]
	if main.renderer.zone_sections.tail_on and fov._tail_args.is_valid():
		var rd := RenderingServer.get_rendering_device()
		var args := rd.buffer_get_data(fov._tail_args, 0, 4 * Foveation.TAIL_ARGS).to_int32_array()
		var tiles := 2 * fov._tail_tiles.x * fov._tail_tiles.y
		var lists := 8 * 2 * Renderer.BODY_SLOTS * (2 * 3 + Foveation.TAIL_RANGES) + 4 * (3 * Renderer.BODY_SLOTS + 2)
		for k in 4:
			# (a list of a kind of body there is none of is not run)
			var quads: int = args[7 + 4 * k] if main.renderer.zone_count[k % 2] > 0 else 0
			if quads > 0:
				for quad in rd.buffer_get_data(fov._tail_data, lists + 4 * tiles * (1 + Foveation.TILE_INLINE + 16 * k), 4 * quads).to_int32_array():
					n[quad >> 24] += 4
	set_deferred("texels", n)


func _judge() -> void:
	var p: Array = Bench.PLACES[place]
	var line := "%s, %.0f deg right, %.0f deg up, cylinder %.0f m, %d balls %d cubes in the zone: %s texels look for the tail (%.1f%% of the pixels)" % [
			bench._name(bench.pose[0]), p[1], p[2], 2.0 * main.space.Lc, main.renderer.zone_count.x, main.renderer.zone_count.y,
			texels, 100.0 * (texels[0] + texels[1]) / (2.0 * SIZE.x * SIZE.y)]
	if not main.renderer.tail_strips:
		U.check("with the strips off the same comparison fails", not _as_measured(), line)
		_next_place()
		return
	U.check("the tail's texels are the measured ones: " + bench._name(bench.pose[0]), _as_measured(),
			"%s, measured %s" % [texels, TEXELS[place] if place < TEXELS.size() else "never"])
	if timing:
		var on := _median(times[true])
		var off := _median(times[false])
		line += "; the zone's passes %.2f ms with the tail, %.2f without (%+.1f%%)" % [on, off, 100.0 * (on / off - 1.0) if off > 0.0 else 0.0]
	print(line)
	lines.append(line)
	_next_place()


func _as_measured() -> bool:
	return place < TEXELS.size() and [0, 1].all(func(v: int) -> bool:
		return absi(texels[v] - TEXELS[place][v]) <= maxf(SPREAD * TEXELS[place][v], SPREAD_TEXELS))


static func _median(xs: Array) -> float:
	if xs.is_empty():
		return 0.0
	var s := xs.duplicate()
	s.sort()
	return s[s.size() / 2]


func _finish() -> bool:
	bench._restore()
	U.finish(self, hmd)
	return true
