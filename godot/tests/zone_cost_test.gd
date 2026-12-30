extends SceneTree
## How much work the bodies in the curved zone make for the GPU, exit status 1 if it is not what was measured
## (WORK): looser cells draw the same picture and only the headset would
## notice, by frames it misses. Counted by what the passes hand on (zone_passes.gdshaderinc: ZoneNears, ZoneCount and the cells and
## stretches zone_bodies.gdshader reads) through the simulated headset, at each pose of the speed check
## (bench.gd's PLACES) with a cube before the eyes and a ball and a cube in the throat.
##   godot --path . --resolution 320x180 -s res://tests/zone_cost_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(1000, 1100)      # each eye's pixels
const SETTLE := 4                       # frames after a change before the count
const KINDS := ["stretches of the ways", "cells", "thousandths of a steradian that the cells cover"]
# Of each kind at each of the poses in turn. The poses, the bench's bodies or the passes changed on
# purpose: check that the new numbers are what the change should cost, then put them here (a failed check prints them).
const WORK := [
		[180, 783, 281, 214, 126, 415, 494, 284, 389, 270, 650, 394, 196, 770, 636, 632, 302, 378, 520, 602, 1646, 501, 1439, 2754, 1726, 326],
		[417, 1994, 1086, 583, 311, 1286, 811, 914, 797, 1980, 1415, 1267, 569, 1958, 1447, 1479, 2038, 710, 1540, 698, 1712, 951, 1393, 2480, 1925, 1024],
		[9, 992, 1011, 54, 41, 1106, 1065, 973, 996, 971, 1263, 1081, 40, 972, 1256, 1281, 982, 20, 1134, 26, 77, 1033, 1326, 1419, 1164, 959]]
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
	# (and with no cell left out, which only the headset would notice in the game, the numbers do not pass)
	main.foveation.alone = true
	for i in SETTLE:
		await process_frame
	RenderingServer.call_on_render_thread(_count)
	var loose: PackedInt32Array = await counted
	main.foveation.alone = false
	for kind in KINDS.size():
		var now := work.map(func(w: PackedInt32Array) -> int: return w[kind])
		var off := range(now.size()).filter(func(i: int) -> bool: return WORK[kind].size() != now.size() or not _near(now[i], WORK[kind][i]))
		U.check("%s at %d poses" % [KINDS[kind], now.size()], off.is_empty(), "" if off.is_empty() else "off at %s: %s" % [off, now])
	U.check("a dearer picture is found out", not _near(loose[2], work[-1][2]) and not _near(loose[1], work[-1][1]), "%s, else %s" % [loose, work[-1]])
	U.finish(self, hmd)


static func _near(now: int, before: int) -> bool:
	return absi(now - before) <= maxi(LEAST, ceili(SPREAD * before))


func _count() -> void:
	var f := main.foveation
	var rd := RenderingServer.get_rendering_device()
	var stretches := rd.buffer_get_data(f._nears, 0, 16).to_int32_array()[3]
	var n := rd.buffer_get_data(f._cells_n, 0, 4).to_int32_array()[0]
	if main.renderer.zone_count == Vector2i.ZERO:
		emit_signal.call_deferred(&"counted", PackedInt32Array([0, 0, 0]))
		return
	var cells := rd.texture_get_data(f._cells, 0).to_float32_array()
	var ways := rd.texture_get_data(f._ways, 0).to_float32_array()
	var covered := 0.0
	for k in mini(n, int(Foveation.LAYOUT.CELL_ROOM)):
		var stretch := int(cells[4 * k])
		# (its fourth and fifth texels: the span's middle and half its width, .., how many places round, of which a cell has some; between which places of the span, how far round)
		var at := 4 * (int(Foveation.LAYOUT.ZONE_WAY) * stretch + 3)
		var from := ways[at] + ways[at + 1] * ways[at + 4]
		var to := ways[at] + ways[at + 1] * ways[at + 5]
		covered += absf(cos(from) - cos(to)) * 2.0 * ways[at + 6] * cells[4 * k + 3] / ways[at + 3]
	emit_signal.call_deferred(&"counted", PackedInt32Array([stretches, n, roundi(1e3 * covered)]))
