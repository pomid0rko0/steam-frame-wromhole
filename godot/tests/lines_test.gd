extends SceneTree
## The gravity view's field lines while the throat's height and length change, in both eyes' pictures (tests/fake_hmd.gd). Exit
## status 1 on any failure:
##   godot --path . --resolution 320x180 --fixed-fps 60 -s res://tests/lines_test.gd
## Where the lines of one throat are, ref/test_field_lines.py checks by the field and tools/compare/view.py by rays. Here:
## 1. a throat that the menu came to from another shows the lines the app shows started with it: nothing is left of the other's;
## 2. they are there in either eye, however high or low the centre is, from 15 m over the floor to 15 m under it, and however long the throat;
## 3. from one height or length to the next nothing comes or goes at once, also where the floor meets the zone, the throat and its centre.

const U := preload("res://tests/util.gd")
const SIZE := 480                       # an eye's pixels across
const OWNERS := 2.5227                  # m: the length and the height that issue #401 was seen at
const LOWERED := -5.64
const THROATS: Array[Vector2] = [Vector2(15.0, 8.0), Vector2(5.0, 0.0), Vector2(5.0, 80.0), Vector2(1.6, 8.0), Vector2(0.0, OWNERS), Vector2(-1.5, 80.0),
		Vector2(LOWERED, OWNERS), Vector2(LOWERED, 80.0), Vector2(-15.0, 0.0), Vector2(-15.0, 8.0)]      # the centre's height, the length, m
const EDGES: Array[float] = [4.0, 3.0, 0.0, -3.0, -4.0]        # the centre's height as the floor meets the zone, the throat, its centre and so on
const STEP := 0.01                      # m either side of those
const PLAIN := 0.1                      # of a channel: a line changes a pixel by more
const FEW := 2000                       # px of lines at least in each picture: there are from 3800
const LEAP := 0.05                      # of them, that many more or fewer after a step: one line of the 15 has more. Right ones have up to 0.03, as the throat dips under the floor

var main: Main
var hmd


func _initialize() -> void:
	hmd = U.headset(0, 0.0, Vector2i(SIZE, SIZE))
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	main.toys.enabled = false
	root.add_child(main)
	_run()


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _eyes() -> Array:
	return range(2).map(func(v: int) -> Image:
		var img := RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), v)
		img.convert(Image.FORMAT_RGB8)
		return img)


func _to(throat: Vector2) -> void:
	main.set_lift(throat.x)
	main.set_length(throat.y)


## How many pixels of either eye the lines change.
func _lines() -> Array:
	main.set_gravity_view(1)
	await _frames(3)
	var without := _eyes()
	main.set_gravity_view(2)
	await _frames(3)
	var with := _eyes()
	return range(2).map(func(v: int) -> int: return _differ(without[v], with[v]))


func _differ(a: Image, b: Image) -> int:
	var p := a.get_data()
	var q := b.get_data()
	var n := 0
	for i in range(0, p.size(), 3):
		n += int(maxi(maxi(absi(p[i] - q[i]), absi(p[i + 1] - q[i + 1])), absi(p[i + 2] - q[i + 2])) > 255.0 * PLAIN)
	return n


func _run() -> void:
	await _frames(8)
	main.menu.set_open(false)
	main.foveation.set_level(0)
	main.set_gravity_view(2)
	await _frames(4)
	var stale := 0
	var left := 0
	var fewest := INF
	for throat in THROATS:
		_to(throat)
		await _frames(3)
		var came := _eyes()
		# as the app starts: all is worked out for this throat
		main.renderer.field_lines.set_space()
		await _frames(3)
		var anew := _eyes()
		stale += _differ(came[0], anew[0]) + _differ(came[1], anew[1])
		var n: Array = await _lines()
		fewest = minf(fewest, minf(n[0], n[1]))
		print("the centre at %.2f m, %.1f m long: %s px of lines" % [throat.x, throat.y, n])
	U.check("nothing is left of the throat before", stale == 0, "%d px differ" % stale)
	U.check("the lines are there at every height and length", fewest >= FEW, "%d px in an eye at least" % fewest)
	# (and that would be seen: the ways along the lines of the last throat, by which their arrows stand)
	_to(Vector2(5.0, 8.0))
	main.renderer.field_lines._stale = false
	await _frames(3)
	var old := _eyes()
	main.renderer.field_lines.set_space()
	await _frames(3)
	left = _differ(old[0], _eyes()[0])
	U.check("what is left of the throat before is noticed", left > 0, "%d px differ" % left)
	var worst := 0.0
	var where := ""
	for edge in EDGES:
		var had := []
		for lift: float in [edge + STEP, edge - STEP]:
			_to(Vector2(lift, 8.0))
			await _frames(1)
			var n: Array = await _lines()
			for v in had.size():
				var leap := absf(n[v] - had[v]) / maxf(maxf(n[v], had[v]), 1.0)
				if leap > worst:
					worst = leap
					where = ", the most at %.1f m: %d and %d px" % [edge, had[v], n[v]]
			had = n
	U.check("nothing comes or goes at once", worst < LEAP, "%.4f of the lines' pixels%s" % [worst, where])
	U.finish(self, hmd)
