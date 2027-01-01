extends SceneTree
## What the watch of the flight's pictures (PixelWatch) takes of the GPU, in the pictures with the most to ask and with the dearest rays, as wide as the
## headset's: no more rays than it allows itself, those along a colour's edge before all others, and no pass of it longer than drawing the picture takes.
## All in one pass it was up to a hundred and eighty times that: on a headset the better part of a second, which a driver may take for a hang (the PC's card hung under it).
##   godot --path . --resolution 160x90 -s res://tests/watch_cost_test.gd

const U := preload("res://tests/util.gd")
const SIZE := 2160
# the flight's pictures: one with more pixels along edges than are asked, one where the bodies' images close into rings by the ray that winds for ever, one like most
const PICTURES := [6998, 20244, 23463]
const EACH := 3                 # times each: the GPU's times come a picture or two late
const LONGEST := 2.0            # by the picture's own time. There is some 0.8: a slow moment of the machine's may fall on either
const LIMIT := 300000           # ms

var main: Main
var hmd
var scene: BenchPixels
var frames := 0
var at := -1
var said := {}                  # picture -> [pixels to ask, asked]
var drawing := 0.0              # ms, the shortest time from the view's beginning to the watch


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
	if at >= EACH and at < EACH * PICTURES.size() + 4:
		_time()
	at += 1
	if at < EACH * PICTURES.size():
		scene.show(PICTURES[at / EACH])
		return false
	scene.watch.id = -1000
	if at < EACH * PICTURES.size() + 4 and Time.get_ticks_msec() < LIMIT:
		return false
	if at > EACH * PICTURES.size() + 4:
		# (the last counts are on their way for some frames more)
		if at == EACH * PICTURES.size() + 10:
			U.finish(self, hmd)
			return true
		return false
	at = EACH * PICTURES.size() + 4
	var longest := scene.watch.longest
	U.check("every picture is asked about", said.size() == PICTURES.size(), str(said))
	U.check("one has more to ask than is asked", said.values().any(func(n: Array) -> bool: return n[0] > n[1]), str(said))
	U.check("none is asked about by more rays than are allowed, and all are where there are fewer",
			said.values().all(func(n: Array) -> bool: return n[1] == mini(n[0], PixelWatch.RAYS) and n[1] > 1000), "%s, of %d" % [said, PixelWatch.RAYS])
	U.check("no pass of the watch is long", longest > 0.0 and drawing > 0.0 and longest <= LONGEST * drawing, "%.0f ms at most, the picture takes %.0f" % [longest, drawing])
	scene.stop()
	return false


func _report(n: PackedInt32Array) -> void:
	if n[PixelWatch.ID] > 0:
		said[n[PixelWatch.ID]] = [n[PixelWatch.PICKED], n[PixelWatch.FOLLOWED]]


## The last finished picture's time up to the watch's first pass.
func _time() -> void:
	var rd := RenderingServer.get_rendering_device()
	var begun := 0
	for i in rd.get_captured_timestamps_count():
		var of := rd.get_captured_timestamp_name(i)
		if of == "vp_begin_%d" % main.xr_view.get_viewport_rid().get_id():
			begun = rd.get_captured_timestamp_gpu_time(i)
		elif of == PixelWatch.STAMP + "COUNT" and begun > 0:
			var took := (rd.get_captured_timestamp_gpu_time(i) - begun) / 1e6
			drawing = took if drawing == 0.0 else minf(drawing, took)
