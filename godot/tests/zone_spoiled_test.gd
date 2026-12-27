extends SceneTree
## Numbers a GPU gets wrong for a frame in what the compute passes hand to the zone bodies' vertices (issue #77),
## put there on purpose (ZoneSpoil, KINDS) in pictures of the flight at the throat (BenchPixels), each drawn whole first:
##   no such damage shows black or as a hole: a spoiled triangle may be missing, and what is behind it shows;
##   where it changes the picture, VertexWatch says that vertices are off: the flight in the headset is
##   called clean by it, so a kind of damage that it misses and the eye sees fails here.
##   godot --path . --resolution 160x90 -s res://tests/zone_spoiled_test.gd

const U := preload("res://tests/util.gd")
const LIMIT := 600000           # ms
const PICTURES := 24
const STRIDE := 149             # of the flight's pictures: a whole round and more
const SHOWN := 40               # a colour's step (of 255) that shows
# what is spoiled: ZoneSpoil.kind
const KINDS := {"nodes' places not numbers": ["_tex", 7, "nan", ""], "nodes' directions not numbers": ["_tex", 7, "", "nan"],
		"every node not a number": ["_tex", 1, "nan", "nan"], "nodes infinite": ["_tex", 7, "inf", ""],
		"nodes absurd": ["_tex", 7, "1e30", ""], "nodes astray": ["_tex", 7, "0.5", "0.5"],
		"ways not numbers": ["_path", 11, "nan", "nan"], "ways infinite": ["_path", 11, "inf", "inf"],
		"ways absurd": ["_path", 11, "1e25", "1e25"], "ways astray": ["_path", 11, "0.5", "0.5"],
		"ways far astray": ["_path", 11, "3.0", "3.0"], "ways the other way": ["_path", 5, "-1.0", "-1.0"],
		"ribbons astray": ["_ribbon", 3, "100.0", "100.0"], "lists astray": ["_list", 5, "", "60.0"],
		"eyes and images astray": ["_cull", 5, "0.5", ""]}


class Driver extends Node:
	var each: Callable

	func _process(_delta: float) -> void:
		each.call()             # after main and its bench: what is drawn is the test's


var main: Main
var hmd
var scene := BenchPixels.new()
var frames := 0
var drawn := []                 # [picture, kind (-1: whole)] of the frame before
var whole: Array[Image] = []    # that picture's two eyes
var reports := {}               # VertexWatch's, by the frame's number
var pixels := {}                # PixelWatch's counts, likewise
var changed := {}               # frame -> the picture isn't the whole one
var of := {}                    # frame -> kind
var quiet := 0


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)
	var d := Driver.new()
	d.each = _each
	main.add_child(d)


func _each() -> void:
	frames += 1
	if frames < 8:
		return
	if frames == 8:
		main.hold = true
		main.bench.pixels = scene
		scene.begin(main.bench)
		scene.vertices.report = func(seen: VertexWatch.Seen) -> void: reports[seen.id] = seen
		scene.watch.report = func(n: PackedInt32Array) -> void: pixels[n[PixelWatch.ID]] = n
		scene.watch.picture = func(_n: int, _pair: Array[Image]) -> void: pass
		scene.watch.watch(PixelWatch.SPLIT, main.xr_view, main.camera, main)
	var n := frames - 8
	if not drawn.is_empty():
		_judge(n - 1)
	drawn = [n / (KINDS.size() + 1), n % (KINDS.size() + 1) - 1]
	if drawn[0] >= PICTURES:
		drawn = []
		scene.vertices.id = -1
		scene.watch.id = -1
		scene.spoil.kind = []
		quiet += 1
		if quiet == 8:
			scene.stop()
		elif quiet == 16:           # no report is on its way any more
			_verdict()
		return
	scene.show(drawn[0] * STRIDE)
	scene.vertices.id = n
	scene.watch.id = n
	scene.spoil.kind = [] if drawn[1] < 0 else KINDS.values()[drawn[1]]


func _judge(n: int) -> void:
	var rid: RID = main.xr_view.get_texture().get_rid()
	var eyes: Array[Image] = []
	for e in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(rid, e)
		img.convert(Image.FORMAT_RGB8)
		eyes.append(img)
	if drawn[1] < 0:
		whole = eyes
		return
	of[n] = drawn[1]
	changed[n] = false
	for e in 2:
		changed[n] = changed[n] or eyes[e].compute_image_metrics(whole[e], false).max >= SHOWN


func _verdict() -> void:
	var clean := 0
	for n in PICTURES * (KINDS.size() + 1):
		if not of.has(n) and reports.has(n) and reports[n].whole and not reports[n].bad():
			clean += 1
	U.check("nothing off in a whole picture", clean == PICTURES, "%d of %d" % [clean, PICTURES])
	for k in KINDS.size():
		var shown := 0
		var missed := []
		var black := 0
		var holes := 0
		var counted := 0
		for n: int in of:
			if of[n] != k:
				continue
			var p: PackedInt32Array = pixels.get(n, PackedInt32Array())
			if not p.is_empty() and p[PixelWatch.SEEN] > 0:
				counted += 1
				black += p[PixelWatch.BLACK_L] + p[PixelWatch.BLACK_R]
				holes += p[PixelWatch.UNDRAWN_L] + p[PixelWatch.UNDRAWN_R]
			if not changed[n]:
				continue
			shown += 1
			if not (reports.has(n) and reports[n].bad()):
				missed.append(n / (KINDS.size() + 1) * STRIDE)
		var name: String = KINDS.keys()[k]
		U.check("%s: no black shape, no hole" % name, counted == PICTURES and black + holes == 0, "%d black, %d undrawn pixels in %d pictures" % [black, holes, counted])
		U.check("%s: seen wherever it shows" % name, shown > 0 and missed.is_empty(), "shows in %d of %d pictures; missed: %s" % [shown, PICTURES, missed])
	U.finish(self, hmd)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false
