extends SceneTree
## How much work the bodies in the curved zone make for the GPU, exit status 1 if it is not what was measured
## (WORK): looser cells draw the same picture and only the headset would
## notice, by frames it misses. Counted by what the passes hand on (zone_passes.gdshaderinc: ZoneNears, ZoneCount and the cells and
## stretches zone_bodies.gdshaderinc reads) through the simulated headset, at each pose of the speed check
## (bench.gd's PLACES) with a cube before the eyes and a ball and a cube in the throat, and with all the bodies the game
## can have at once in it (CROWD). Each eye by itself: one that grows dearer is not hidden by the other that grows cheaper.
##   godot --path . --resolution 320x180 -s res://tests/zone_cost_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(1000, 1100)      # each eye's pixels
const SETTLE := 4                       # frames after a change before the count
const KINDS := ["stretches of the ways", "cells", "thousandths of a steradian that the cells cover", "flat places of the bodies by the eyes", "places of those with an edge"]
# BenchAngles' crowds (length of the cylinder, how the toys are spread, which of its scenes), after the poses
const CROWD := [[8.0, "even", 0], [8.0, "near", 1], [30.3, "axis", 0], [79.37, "even", 1], [79.37, "axis", 2], [79.37, "near", 0]]
# Of each kind at each of the poses in turn, the left eye's row and the right one's. The poses, the bench's bodies or the passes changed on
# purpose: check that the new numbers are what the change should cost, then put them here (a failed check prints them).
const WORK := [
		[71, 347, 132, 89, 50, 205, 186, 144, 157, 133, 381, 202, 86, 346, 376, 376, 140, 147, 244, 224, 439, 198, 414, 1286, 621, 153, 638, 1056, 1721, 1241, 350, 1138, 873],
		[71, 347, 130, 89, 52, 204, 185, 144, 158, 133, 381, 202, 84, 346, 375, 377, 140, 147, 244, 224, 439, 199, 411, 1268, 621, 153, 638, 1043, 1719, 1277, 366, 1135, 870],
		[110, 753, 436, 206, 108, 452, 266, 376, 409, 8, 321, 431, 214, 731, 310, 296, 24, 195, 452, 163, 439, 443, 477, 443, 927, 19, 555, 473, 1841, 955, 60, 2962, 659],
		[109, 751, 437, 197, 99, 457, 295, 376, 417, 8, 326, 428, 214, 741, 304, 328, 24, 195, 452, 164, 440, 454, 485, 454, 927, 19, 551, 475, 1939, 912, 69, 3116, 628],
		[4, 497, 495, 20, 14, 494, 489, 472, 507, 0, 67, 476, 20, 501, 37, 24, 5, 6, 486, 14, 48, 527, 669, 118, 758, 6, 144, 181, 1695, 487, 8, 1233, 277],
		[4, 507, 495, 21, 13, 496, 476, 472, 507, 0, 72, 473, 19, 502, 38, 37, 5, 6, 487, 14, 48, 527, 669, 121, 759, 6, 148, 173, 1902, 470, 14, 1283, 257],
		[0, 0, 0, 0, 0, 0, 0, 0, 0, 2332, 904, 0, 0, 0, 904, 904, 2332, 0, 0, 0, 0, 0, 0, 791, 0, 730, 791, 0, 0, 0, 0, 0, 1292],
		[0, 0, 0, 0, 0, 0, 0, 0, 0, 2332, 904, 0, 0, 0, 904, 904, 2332, 0, 0, 0, 0, 0, 0, 791, 0, 730, 791, 0, 0, 0, 0, 0, 1312],
		[0, 0, 0, 0, 0, 0, 0, 0, 0, 349, 300, 0, 0, 0, 300, 300, 349, 0, 0, 0, 0, 0, 0, 411, 0, 430, 415, 0, 0, 0, 0, 0, 1540],
		[0, 0, 0, 0, 0, 0, 0, 0, 0, 349, 300, 0, 0, 0, 300, 300, 349, 0, 0, 0, 0, 0, 0, 411, 0, 430, 415, 0, 0, 0, 0, 0, 1412]]
const SPREAD := 0.03                    # another driver's rounding moves a cell's edge. Fewer than measured fails too: nothing drawn costs nothing
const LEAST := 16

signal counted(numbers: PackedInt32Array)

var main: Main
var hmd


func _initialize() -> void:
	hmd = U.headset(0, 0.0, SIZE)
	main = load("res://main.tscn").instantiate() as Main
	main.xr_name = "FakeHMD"
	root.add_child(main)
	_run()


func _run() -> void:
	for i in 8:
		await process_frame
	main.menu.visible = false
	main.hold = true
	main.foveation.set_level(Menu.DEFAULT_FOVEATION)
	var bench := main.bench
	bench.throat_fixed = true
	bench.throat = true
	bench.near = true
	var work: Array[PackedInt32Array] = []
	for place: Array in Bench.PLACES:
		bench._put_place(place)
		main.draw_toys()
		for i in SETTLE:
			await process_frame
		RenderingServer.call_on_render_thread(_count)
		work.append(await counted)
	bench.throat = false
	bench.near = false
	var angles := BenchAngles.new()
	bench.angles = angles
	for of: Array in CROWD:
		angles._place(main, angles.plan.filter(func(p: Dictionary) -> bool: return p.get("length", 0.0) == of[0] and p.get("spread", "") == of[1])[of[2]])
		main.draw_toys()
		U.check("all of a crowd is in the zone", main.renderer.zone_count.x + main.renderer.zone_count.y >= 14, str(main.renderer.zone_count))
		for i in SETTLE:
			await process_frame
		RenderingServer.call_on_render_thread(_count)
		work.append(await counted)
	# (and with no cell left out, which only the headset would notice in the game, the numbers do not pass)
	main.foveation.shows = Foveation.Shows.CELLS
	for i in SETTLE:
		await process_frame
	RenderingServer.call_on_render_thread(_count)
	var loose: PackedInt32Array = await counted
	main.foveation.shows = Foveation.Shows.PICTURE
	for kind in 2 * KINDS.size():
		var now := work.map(func(w: PackedInt32Array) -> int: return w[kind])
		var off := range(now.size()).filter(func(i: int) -> bool: return WORK[kind].size() != now.size() or not _near(now[i], WORK[kind][i]))
		U.check("%s of the %s eye at %d poses" % [KINDS[kind >> 1], ["left", "right"][kind & 1], now.size()], off.is_empty(), "" if off.is_empty() else "off at %s: %s" % [off, now])
	# What has no room is not drawn, and the log says that, but not of any of these
	for i in 2 * Foveation.ROOM_ASKED:
		await process_frame
	U.check("all had room, by the game's own count", not main.foveation._room_said)
	main.foveation.way_room = work[-1][0] / 2
	for i in 2 * Foveation.ROOM_ASKED:
		await process_frame
	U.check("with room for a quarter of the stretches the game's log says that parts are not drawn", main.foveation._room_said)
	U.check("a dearer picture is found out", not _near(loose[4], work[-1][4]) and not _near(loose[2], work[-1][2]), "%s, else %s" % [loose, work[-1]])
	U.finish(self, hmd)


static func _near(now: int, before: int) -> bool:
	return absi(now - before) <= maxi(LEAST, ceili(SPREAD * before))


func _count() -> void:
	var f := main.foveation
	var rd := RenderingServer.get_rendering_device()
	var stretches := rd.buffer_get_data(f._nears, 0, 16).to_int32_array()[3]
	var nears := rd.buffer_get_data(f._nears, 16, 32 * mini(stretches, int(Foveation.LAYOUT.WAY_ROOM))).to_int32_array()
	var n := rd.buffer_get_data(f._cells_n, 8, 16).to_int32_array()
	var faces := rd.buffer_get_data(f._cells_n, 32, 16).to_int32_array()
	var out := PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
	if main.renderer.zone_count == Vector2i.ZERO:
		emit_signal.call_deferred(&"counted", out)
		return
	var cells := rd.texture_get_data(f._cells, 0).to_float32_array()
	var ways := rd.texture_get_data(f._ways, 0).to_float32_array()
	# (a stretch's fourth and fifth texels: the span's middle and half its width, which it is; how far round its body may be. Between which rays of the span and from where to where round a cell is: zone_cell_ends)
	var fourth := func(stretch: int) -> int: return 4 * (int(Foveation.LAYOUT.ZONE_WAY) * stretch + 3)
	var eye := func(at: int) -> int: return int(ways[at + 2]) >> 4 & 1
	for at in range(0, nears.size(), 8):        # (zone_stretch_code. One without a cell leaves its texels as they were)
		out[nears[at] >> 7 & 1] += 1
	var covered := [0.0, 0.0]
	# (zone_cell_at: in each half of them the balls' from the start, the cubes' from the end back)
	var room := int(Foveation.LAYOUT.CELL_ROOM) / 2
	for k: int in range(n[0]) + range(room - n[1], room) + range(room, room + n[2]) + range(2 * room - n[3], 2 * room):
		var at: int = fourth.call(int(cells[4 * k]) % int(Foveation.LAYOUT.WAY_ROOM))
		var rays := int(cells[4 * k + 3])
		var places := int(cells[4 * k + 1])
		var from := ways[at] + ways[at + 1] * (2.0 * (rays % 4096) / 4095.0 - 1.0)
		var to := ways[at] + ways[at + 1] * (2.0 * (rays / 4096) / 4095.0 - 1.0)
		out[2 + eye.call(at)] += 1
		covered[eye.call(at)] += absf(cos(from) - cos(to)) * 2.0 * ways[at + 6] * (places / 4096 + 1 - places % 4096) / 4096.0
	# (and the places without cells, in four lists: the balls' flat ones, the cubes', the cubes' with an edge, the balls')
	var middles := rd.texture_get_data(f._middles, 0).to_float32_array()
	for list in 4:
		for k in faces[list]:
			var at: int = fourth.call(int(middles[4 * (list * int(Foveation.LAYOUT.MIDDLE_ROOM) + k)]) % int(Foveation.LAYOUT.WAY_ROOM))
			out[(6 if list < 2 else 8) + eye.call(at)] += 1
	out[4] = roundi(1e3 * covered[0])
	out[5] = roundi(1e3 * covered[1])
	emit_signal.call_deferred(&"counted", out)
