extends SceneTree
## What the tail (zone_tail.gdshader) costs, through the simulated headset at each pose of the speed
## check (bench.gd's PLACES) with its ball and cube in the throat (Bench.throat), without foveation as
## its variant has it. Per pose and eye: the pixels the tail's instances cover, each a fragment that
## runs its search (a body's side at a time, its strips and band, which never overlap: the shader's
## probe, tail_probe, tail_only), and of them
## those whose ray meets the body, against the eye's pixels. Exit status 1 if an eye's tail
## fragments at a pose are not the measured ones (FRAGMENTS). Last, with the strips off (one band
## instead, Renderer.tail_strips), the same comparison has to fail: it would notice a real loss of
## the tail's savings. With "time" after "--", also the GPU's 3D
## pass (FrameRate's last part: the bodies, the tail and the floor's quad) with the tail and without
## it, by turns ROUND frames each (a drift of the machine falls on both), the median of FRAMES
## frames each: a software GPU's times are no headset's, their ratio is the measure (the speed
## check's variant without the tail times it in the headset).
##   godot --path . --resolution 640x360 -s res://tests/tail_cost_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(1000, 1100)      # each eye's pixels (fake_hmd.gd's)
const SETTLE := 3                       # frames after a change before a picture or a timing
const FRAMES := 40                      # frames timed each way ("time")
const ROUND := 5                        # frames timed one way before the other's
# Per pose of Bench.PLACES, each eye's tail fragments. RADV (RX 9070 XT) and lavapipe gave the same
# numbers to a fragment, run after run (the poses of Bench.LONG and [549, 550]: lavapipe only). A pose, the throat,
# the scene's ball and cube or the tail itself changed on purpose: check that the new number is what
# the change should cost, then put it here (a failed check prints it).
const FRAGMENTS := [[154, 154], [398, 398], [0, 0], [746, 752], [206, 178], [0, 0], [426, 434], [0, 0],
		[392, 392], [0, 0], [2682, 2682], [0, 0], [686, 672], [356, 356], [19482, 19346], [22424, 22308],
		[0, 0], [1439, 1439], [0, 0], [152, 152], [549, 550], [392, 392], [603, 603], [7345, 7298], [226, 226], [0, 0]]
# Another driver's rounding may move a sector's edge over a few pixels' centres. Two percent of the
# largest is 450 fragments of the eye's 1.1 million. Fewer than measured fails too: a tail that is
# not drawn costs nothing.
const SPREAD := 0.02
const SPREAD_PIXELS := 8
const NO_STRIPS := 15                   # the pose of PLACES to repeat with the strips off: the most fragments

var main: Main
var hmd
var bench: Bench
var frames := 0
var place := -1
var stage := ""
var wait := 0
var shots: Array[int] = []              # the instances to probe at this place
var shot := -1
var counts := []                        # per eye: [fragments, meeting the body]
var times := {}                         # true / false: the 3D pass's ms with / without the tail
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
		if FRAGMENTS.size() != Bench.PLACES.size():
			U.check("every pose has its fragments", false, "%d of %d" % [FRAGMENTS.size(), Bench.PLACES.size()])
			U.finish(self, hmd)
			return true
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
				times[on].append(rate.measured.parts[-1])
				in_round += 1
			if times[true].size() >= FRAMES and times[false].size() >= FRAMES:
				main.renderer.tail_shown = true
				_probe()
			elif in_round >= ROUND:
				# the other way: frames drawn before the switch are not its
				main.renderer.tail_shown = not on
				in_round = 0
				switched = Engine.get_process_frames()
				wait = SETTLE
		"probe":
			var rid: RID = main.xr_view.get_texture().get_rid()
			for eye in 2:
				var img: Image = RenderingServer.texture_2d_layer_get(rid, eye)
				img.convert(Image.FORMAT_RGB8)
				var c := _count(img)
				counts[eye][0] += c.x + c.y
				counts[eye][1] += c.y
			_next_shot()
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
	counts = [[0, 0], [0, 0]]
	times = {true: [], false: []}
	switched = Engine.get_process_frames()
	in_round = 0
	wait = SETTLE
	if timing and main.renderer.tail_strips:
		stage = "time"
	else:
		stage = "probe"
		wait = 0
		_probe()


func _probe() -> void:
	main.renderer.tail_mat.set_shader_parameter("tail_probe", 1)
	stage = "probe"
	shot = -1
	_next_shot()


## Probe both sides of each occupied zone slot, in draw order.
func _next_shot() -> void:
	if shot < 0:
		shots.clear()
		var zc: Vector2i = main.renderer.zone_count
		shots.assign(range(2 * (zc.x + zc.y)))
	shot += 1
	if shot < shots.size():
		main.renderer.tail_mat.set_shader_parameter("tail_only", shots[shot])
		wait = SETTLE
		return
	main.renderer.tail_mat.set_shader_parameter("tail_probe", 0)
	main.renderer.tail_mat.set_shader_parameter("tail_only", -1)
	var px := float(SIZE.x * SIZE.y)
	var eyes := []
	for eye in 2:
		var share: float = counts[eye][0] / px
		eyes.append("%s %d fragments (%.1f%% of its pixels), %d meet the body" % [["left", "right"][eye], counts[eye][0], 100.0 * share, counts[eye][1]])
	var p: Array = Bench.PLACES[place]
	var line := "%s, %.0f deg right, %.0f deg up, cylinder %.0f m, %d balls %d cubes in the zone: %s" % [
			bench._name(bench.pose[0]), p[1], p[2], 2.0 * main.space.Lc, main.renderer.zone_count.x, main.renderer.zone_count.y,
			", ".join(eyes)]
	if not main.renderer.tail_strips:
		U.check("with the strips off the same comparison fails", not _as_measured(), "%s, " % [_fragments()] + line)
		_next_place()
		return
	U.check("the tail's fragments are the measured ones: " + bench._name(bench.pose[0]), _as_measured(),
			"%s, measured %s" % [_fragments(), FRAGMENTS[place]])
	if timing:
		var on := _median(times[true])
		var off := _median(times[false])
		line += "; the 3D pass %.2f ms with the tail, %.2f without (%+.1f%%)" % [on, off, 100.0 * (on / off - 1.0) if off > 0.0 else 0.0]
	print(line)
	lines.append(line)
	_next_place()


func _fragments() -> Array:
	return [counts[0][0], counts[1][0]]


func _as_measured() -> bool:
	for eye in 2:
		var want: int = FRAGMENTS[place][eye]
		if absi(counts[eye][0] - want) > maxf(SPREAD * want, SPREAD_PIXELS):
			return false
	return true


## Probe pixels: (red: its ray meets no body, green: it does).
static func _count(img: Image) -> Vector2i:
	var red := 0
	var green := 0
	var data := img.get_data()
	for i in range(0, data.size(), 3):
		if data[i] == 255 and data[i + 1] == 0 and data[i + 2] == 0:
			red += 1
		elif data[i] == 0 and data[i + 1] == 255 and data[i + 2] == 0:
			green += 1
	return Vector2i(red, green)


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
