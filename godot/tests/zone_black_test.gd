extends SceneTree
## Numbers a GPU gets wrong for a frame in what the compute passes hand to the vertices of the zone's bodies (issue
## #77), put there on purpose: a triangle they spoil may be missing, with what is behind it in its place, but
## no pixel of either eye's picture comes out black (a colour not a number, or below nought) or undrawn.
##   godot --path . --resolution 160x90 -s res://tests/zone_black_test.gd

const U := preload("res://tests/util.gd")
const Ways := preload("res://tests/zone_ways_test.gd")
const LIMIT := 240000           # ms
const TIMES := 6                # pictures of each kind from each head, other texels spoiled in each
const BLACK := 10               # of 255: the scene's darkest colours, a cube's edge in the shade, are far over it
const NOTHING := Color(1.0, 0.0, 1.0)
# what is spoiled: ZoneSpoil.kinds. A colour below nought comes by itself on a pixel or two of a triangle with an
# absurd vertex, one in hundreds of pictures; the bodies' own put so (_list's last row) show it whole
const KINDS := {"nodes' places not numbers": ["_tex", 7, "nan", ""], "nodes' directions not numbers": ["_tex", 7, "", "nan"],
		"nodes absurd": ["_tex", 7, "1e30", ""], "ways not numbers": ["_path", 11, "nan", "nan"], "ways absurd": ["_path", 11, "1e25", "1e25"],
		"colours not numbers": ["_list", 5, "", "nan", 1], "colours below nought": ["_list", 5, "", "-1.0", 1]}


var main: Main
var hmd
var spoil := ZoneSpoil.new()
var frames := 0
var step := -1                  # of heads x (whole, KINDS) x TIMES
var whole: Array[Image] = []
var found := {}                 # kind -> [pictures it shows in, black pixels, undrawn]


func _initialize() -> void:
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	main.show_check = false
	main.toys.enabled = false
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	if frames == 8:
		RenderingServer.set_default_clear_color(NOTHING)
		main.menu.visible = false
		Ways.put_bodies(main)
		spoil.watch(main.camera, main.renderer.zone_sections)
		Ways.put_head(main, 0)
	if frames < 12:
		return false
	# a head's first pictures are not judged: main settles at the new place
	var each := 4 + KINDS.size() * TIMES
	if step >= 0 and step % each >= 3:
		_judge(step % each - 4)
	step += 1
	if step % each == 0:
		if step / each == Ways.HEADS.size():
			_verdict()
			return true
		Ways.put_head(main, step / each)
	var k := step % each - 4
	spoil.kinds = [] if k < 0 else [KINDS.values()[k / TIMES]]
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false


## The picture just drawn: k below 0 the whole one, else of KINDS, TIMES each.
func _judge(k: int) -> void:
	var rid: RID = main.xr_view.get_texture().get_rid()
	var eyes: Array[Image] = []
	for e in 2:
		var img: Image = RenderingServer.texture_2d_layer_get(rid, e)
		img.convert(Image.FORMAT_RGB8)
		eyes.append(img)
	if k < 0:
		whole = eyes
	var name: String = "nothing" if k < 0 else KINDS.keys()[k / TIMES]
	var n: Array = found.get_or_add(name, [0, 0, 0])
	var shows := false
	for e in 2:
		shows = shows or eyes[e].compute_image_metrics(whole[e], false).max > 40
		var px := eyes[e].get_data()
		for i in range(0, px.size(), 3):
			if px[i + 1] < BLACK:
				if px[i] < BLACK and px[i + 2] < BLACK:
					n[1] += 1
				elif px[i] > 250 and px[i + 2] > 250:
					n[2] += 1
	n[0] += int(shows)


func _verdict() -> void:
	for name: String in found:
		var n: Array = found[name]
		U.check("%s spoiled: no black pixel, none undrawn" % name, n[1] + n[2] == 0 and (n[0] > 0) == (name != "nothing"),
				"%d black, %d undrawn; shows in %d pictures" % [n[1], n[2], n[0]])
	U.check("every kind", found.size() == KINDS.size() + 1)
	spoil.stop()
	U.finish(self, hmd)
