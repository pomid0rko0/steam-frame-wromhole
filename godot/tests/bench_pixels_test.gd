extends SceneTree
## tools/frame.sh run --bench --pixels, on a simulated headset: the watch proves itself, the flight goes
## through the throat with bodies coming into the curved zone and leaving it, every picture of both eyes is
## watched, and no pixel of them is one the scene can't have. Every vertex of the zone's bodies is drawn where
## its body is seen, also where an eye's line to the throat's centre passes by a cube's corner or edge (issue #77:
## such a vertex threw a sharp shape across the view).
##   godot --path . --resolution 160x90 -s res://tests/bench_pixels_test.gd

const U := preload("res://tests/util.gd")
const PICTURES := 200      # each way
const LIMIT := 300000      # ms
# Of the flight's: two rounds, also the pictures by the axis, and into the third with its longer throat. The vertices are
# judged alike both ways, so each way draws pictures of its own
const STRIDES := [35, 37]
var main: Main
var hmd
var frames := 0
var flight: BenchPixels
var zone := {}
var least := INF
var most := -INF


func _initialize() -> void:
	var request := FileAccess.open(Bench.ASKED, FileAccess.WRITE)
	request.store_string("--pixels=60")
	request.close()
	hmd = U.headset(1, -12.0, Vector2i(256, 256))
	main = load("res://main.tscn").instantiate()
	main.xr_name = "FakeHMD"
	root.add_child(main)


func _process(_delta: float) -> bool:
	frames += 1
	var b := main.bench
	if frames == 4:
		b.start_if_asked()
		b.quit_after = false
		flight = b.pixels
		flight.settle = 6
		flight.proof_frames = 6
		U.check("asked for", flight != null and flight.minutes == 60.0)
	elif frames > 4 and b.running:
		var f: BenchPixels.Flight = flight.flights.back()
		flight.stride = STRIDES[f.way]
		if f.drawn > 0:
			zone[main.renderer.zone_count] = true
			least = minf(least, main._head_pose[0])
			most = maxf(most, main._head_pose[0])
		flight.minutes = 0.0 if f.drawn >= PICTURES else 60.0
	elif frames > 4:
		U.check("the watch is to be trusted", flight.failed == "", flight.failed)
		U.check("both ways", flight.flights.size() == 2)
		_little()
		for f in flight.flights:
			var way: String = BenchPixels.WAYS[f.way]
			for part in [BenchPixels.NAN_PATCH, BenchPixels.UNDRAWN]:
				var pair: Array = f.proof_pictures.get(part, [])
				var there := pair.size() == 2
				for img: Image in pair:
					there = there and _has(img, Color.BLACK if part == BenchPixels.NAN_PATCH else PixelWatch.NOTHING)
				U.check(way + ": the bad picture is kept: " + BenchPixels.PROOF[part], there, str(pair))
			U.check(way + ": every picture watched", f.drawn >= PICTURES and f.watched >= f.drawn - 2, "%d of %d" % [f.watched, f.drawn])
			U.check(way + ": every picture's vertices checked", f.checked >= f.drawn - 2 and f.bodies > 10 * f.drawn, "%d of %d, %d bodies by eye, %d vertices" % [f.checked, f.drawn, f.bodies, f.vertices])
			U.check(way + ": every vertex where its body is seen", f.off_frames == 0 and f.farthest < 0.005, "off in %d pictures, the farthest node %.4f of the size off the surface" % [f.off_frames, f.farthest])
			U.check(way + ": every vertex judged", f.doubts == 0, str(f.doubts))
			U.check(way + ": no black pixel", f.black_px == 0, str(f.black_px))
			U.check(way + ": no undrawn pixel", f.undrawn_px == 0, str(f.undrawn_px))
			U.check(way + ": no hole in a body", f.hole_frames == 0, "%d pixels dropped, %d in a picture at most" % [f.dropped_px, f.dropped_most])
		U.check("through the throat", least < -main.space.L and most > main.space.L, "l %.2f to %.2f" % [least, most])
		U.check("bodies come and go", zone.size() > 8, str(zone.size()))
		U.check("the headset gets its pictures back", XRServer.primary_interface == hmd)
		U.finish(self, hmd)
		return true
	if Time.get_ticks_msec() > LIMIT:
		U.check("finished", false)
		U.finish(self, hmd)
		return true
	return false


## A flight that drew nothing, or no bodies, is not clean, nor one whose pictures were not judged.
func _little() -> void:
	var said := []
	for missing in ["", "drawn", "watched", "checked", "bodies", "doubts"]:
		var f := BenchPixels.Flight.new()
		f.drawn = PICTURES
		f.watched = PICTURES
		f.checked = PICTURES
		f.bodies = 10 * PICTURES
		f.vertices = 1000 * PICTURES
		if missing != "":
			f.set(missing, f.vertices if missing == "doubts" else 0)
		said.append(flight.lacks(f))
	U.check("a flight of nothing is no clean one", said[0] == "" and said.slice(1).all(func(why: String) -> bool: return why != ""), str(said))


static func _has(img: Image, c: Color) -> bool:
	for y in img.get_height():
		for x in img.get_width():
			if img.get_pixel(x, y).is_equal_approx(c):
				return true
	return false
