extends SceneTree
## Numbers a GPU gets wrong for a frame in what the compute passes hand to the zone bodies' vertices (issue #77),
## put there on purpose (ZoneSpoil, KINDS) in pictures of the flight at the throat (BenchPixels), each drawn whole first:
## where one changes the picture, VertexWatch says that something is wrong with the bodies. The flight in the headset
## is called clean by it, so a kind of damage that it misses and the eye sees fails here. (That none shows black:
## zone_black_test.gd.)
##   godot --path . --resolution 160x90 -s res://tests/zone_spoiled_test.gd

const U := preload("res://tests/util.gd")
const LIMIT := 600000           # ms
const PICTURES := 24
const STRIDE := 1153            # of the flight's pictures: the whole lap
const SHOWN := 20               # a step of the colour (of 255) that shows, on average over 4 x 4 pixels: a lone pixel here and
								# there, as of an image thinner than one, is no shape
const SETTLES := 6              # frames of a picture before it is taken for the whole one: a round's gravity lines come late
const BORDER := 8               # pixels: a body that only peeks in by its edge is not looked for
const OTHER := "other eye"
# what is spoiled: ZoneSpoil.kinds
const KINDS := {"nodes' places not numbers": [["_tex", 7, "nan", ""]], "nodes' directions not numbers": [["_tex", 7, "", "nan"]],
		"every node not a number": [["_tex", 1, "nan", "nan"]], "nodes infinite": [["_tex", 7, "inf", ""]],
		"nodes absurd": [["_tex", 7, "1e30", ""]], "nodes astray": [["_tex", 7, "0.5", "0.5"]],
		"ways not numbers": [["_path", 11, "nan", "nan"]], "ways infinite": [["_path", 11, "inf", "inf"]],
		"ways absurd": [["_path", 11, "1e25", "1e25"]], "ways astray": [["_path", 11, "0.5", "0.5"]],
		"ways far astray": [["_path", 11, "3.0", "3.0"]], "ways the other way": [["_path", 5, "-1.0", "-1.0"]],
		"ribbons astray": [["_ribbon", 3, "100.0", "100.0"]], "lists astray": [["_list", 5, "", "60.0"]],
		"eyes and images astray": [["_cull", 5, "0.5", ""]], "images left out": [["_cull", 5, "", "0.0", Vector4i(0, Renderer.BODY_SLOTS, 0, 2)]],
		"all bodies gone": [["_cull", 1, "", "0.0", Vector4i(0, Renderer.BODY_SLOTS, 0, 2)]], "the left eye's bodies gone": [["_cull", 1, "", "0.0", Vector4i(0, Renderer.BODY_SLOTS, 0, 1)]],
		"a ball gone from the right eye": [["_cull", 1, "", "0.0", Vector4i(0, 1, 1, 2)]],
		"a few bodies gone from the right eye": [["_cull", 1, "", "0.0", Vector4i(2, 6, 1, 2)]],
		"nodes of other columns": [["_tex", 7, "other column", ""]],
		"the left eye given the right one's": [["_tex", 1, OTHER, ""], ["_path", 1, OTHER, ""], ["_cull", 1, OTHER, ""], ["_ribbon", 1, OTHER, ""]]}
# good nodes joined wrong: within the body's own outline the watch lets them be (VertexWatch.CHECK, LARGE), so a shape is
# to be seen: the same step over 16 x 16 pixels
const SHAPES := ["nodes of other columns"]
var EACH := KINDS.size() + SETTLES + 1  # frames of a picture


class Driver extends Node:
	var each: Callable

	func _process(_delta: float) -> void:
		each.call()             # after main and its bench: what is drawn is the test's


var main: Main
var hmd
var scene := BenchPixels.new()
var frames := 0
var drawn := []                 # [picture, kind (-1: whole, below: SETTLES)] of the frame before
var whole: Array[Image] = []    # that picture's two eyes
var reports := {}               # VertexWatch's, by the frame's number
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
	var n := frames - 8
	if not drawn.is_empty():
		_judge(n - 1)
	drawn = [n / EACH, n % EACH - SETTLES - 1]
	if drawn[0] >= PICTURES:
		drawn = []
		scene.vertices.id = -1
		scene.spoil.kinds = []
		quiet += 1
		if quiet == 8:
			scene.stop()
		elif quiet == 16:           # no report is on its way any more
			_verdict()
		return
	scene.show(drawn[0] * STRIDE)
	scene.vertices.id = n
	scene.spoil.kinds = [] if drawn[1] < 0 else KINDS.values()[drawn[1]]


func _judge(n: int) -> void:
	var rid: RID = main.xr_view.get_texture().get_rid()
	var eyes: Array[Image] = []
	for e in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(rid, e)
		img.convert(Image.FORMAT_RGB8)
		img = img.get_region(Rect2i(Vector2i.ONE * BORDER, img.get_size() - 2 * Vector2i.ONE * BORDER))
		img.shrink_x2()
		img.shrink_x2()
		eyes.append(img)
	if drawn[1] < 0:
		whole = eyes
		return
	of[n] = drawn[1]
	changed[n] = false
	for e in 2:
		var was: Image = whole[e]
		if KINDS.keys()[drawn[1]] in SHAPES:
			was = was.duplicate()
			for img: Image in [was, eyes[e]]:
				img.shrink_x2()
				img.shrink_x2()
		changed[n] = changed[n] or eyes[e].compute_image_metrics(was, false).max >= SHOWN


func _verdict() -> void:
	var clean := 0
	for n in range(SETTLES, PICTURES * EACH, EACH):
		if reports.has(n) and reports[n].judged() and not reports[n].bad():
			clean += 1
	U.check("nothing off in a whole picture", clean == PICTURES, "%d of %d" % [clean, PICTURES])
	for k in KINDS.size():
		var shown := 0
		var missed := []
		for n: int in of:
			if of[n] != k:
				continue
			if not changed[n]:
				continue
			shown += 1
			if not (reports.has(n) and reports[n].bad()):
				missed.append(n / EACH * STRIDE)
		var name: String = KINDS.keys()[k]
		U.check("%s: seen wherever it shows" % name, shown > 0 and missed.is_empty(), "shows in %d of %d pictures; missed: %s" % [shown, PICTURES, missed])
	U.finish(self, hmd)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false
