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
const KINDS := ["stretches of the ways", "cells", "thousandths of a steradian that the cells cover"]
# BenchAngles' crowds (length of the cylinder, how the toys are spread, which of its scenes), after the poses
const CROWD := [[8.0, "even", 0], [8.0, "near", 1], [30.3, "axis", 0], [79.37, "even", 1], [79.37, "axis", 2], [79.37, "near", 0]]
# Of each kind at each of the poses in turn, the left eye's row and the right one's. The poses, the bench's bodies or the passes changed on
# purpose: check that the new numbers are what the change should cost, then put them here (a failed check prints them).
const WORK := [
		[71, 347, 132, 89, 50, 205, 186, 144, 157, 133, 301, 202, 86, 346, 296, 296, 140, 147, 244, 224, 441, 198, 419, 1206, 630, 153, 558, 1023, 1793, 1223, 350, 1138, 683],
		[71, 347, 130, 89, 52, 204, 185, 144, 158, 133, 301, 202, 84, 346, 295, 297, 140, 147, 244, 224, 441, 199, 416, 1188, 628, 153, 558, 1009, 1808, 1260, 366, 1116, 684],
		[112, 657, 381, 147, 94, 411, 169, 321, 260, 623, 448, 411, 176, 645, 455, 460, 632, 195, 449, 171, 404, 293, 453, 828, 676, 383, 615, 373, 2706, 2596, 150, 2813, 1109],
		[111, 656, 381, 173, 92, 411, 180, 321, 264, 625, 448, 410, 141, 646, 456, 458, 632, 195, 455, 172, 402, 297, 459, 820, 678, 383, 613, 376, 2843, 2447, 138, 2720, 1060],
		[4, 503, 512, 25, 19, 511, 577, 473, 504, 492, 686, 506, 22, 499, 686, 697, 490, 10, 529, 15, 43, 523, 681, 811, 706, 490, 846, 206, 2850, 3629, 218, 5787, 1792],
		[4, 503, 511, 25, 18, 512, 559, 473, 508, 496, 693, 505, 22, 498, 685, 697, 490, 10, 529, 15, 43, 527, 680, 814, 706, 490, 840, 202, 3204, 3245, 200, 5663, 1643]]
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
	main.foveation.shows = Foveation.Shows.ALONE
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
	var n := rd.buffer_get_data(f._cells_n, 0, 12).to_int32_array()
	var out := PackedInt32Array([0, 0, 0, 0, 0, 0])
	if main.renderer.zone_count == Vector2i.ZERO:
		emit_signal.call_deferred(&"counted", out)
		return
	var cells := rd.texture_get_data(f._cells, 0).to_float32_array()
	var ways := rd.texture_get_data(f._ways, 0).to_float32_array()
	# (a stretch's fourth and fifth texels: the span's middle and half its width, which it is, how many places round, of which a cell has some; between which places of the
	# span, how far round)
	var fourth := func(stretch: int) -> int: return 4 * (int(Foveation.LAYOUT.ZONE_WAY) * stretch + 3)
	var eye := func(at: int) -> int: return int(ways[at + 2]) >> 4 & 1
	for at in range(0, nears.size(), 8):        # (zone_stretch_code. One without a cell leaves its texels as they were)
		out[nears[at] >> 7 & 1] += 1
	var covered := [0.0, 0.0]
	# (the balls' from the start, the cubes' from the end back)
	var room := int(Foveation.LAYOUT.CELL_ROOM)
	for k: int in range(n[1]) + range(room - n[2], room):
		var at: int = fourth.call(int(cells[4 * k]))
		var from := ways[at] + ways[at + 1] * ways[at + 4]
		var to := ways[at] + ways[at + 1] * ways[at + 5]
		out[2 + eye.call(at)] += 1
		covered[eye.call(at)] += absf(cos(from) - cos(to)) * 2.0 * ways[at + 6] * cells[4 * k + 3] / ways[at + 3]
	out[4] = roundi(1e3 * covered[0])
	out[5] = roundi(1e3 * covered[1])
	emit_signal.call_deferred(&"counted", out)
