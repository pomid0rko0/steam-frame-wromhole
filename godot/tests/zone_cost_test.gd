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
# Of each kind [over all the poses, at the dearest one]. The poses, the bench's bodies or the passes changed on
# purpose: check that the new numbers are what the change should cost, then put them here (a failed check prints them).
const WORK := [[13637, 2586], [37721, 4968], [29816, 2502]]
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
	for kind in KINDS.size():
		var all := 0
		var most := 0
		for w in work:
			all += w[kind]
			most = maxi(most, w[kind])
		var ok := true
		for i in 2:
			ok = ok and absi([all, most][i] - WORK[kind][i]) <= maxi(LEAST, ceili(SPREAD * WORK[kind][i]))
		U.check(KINDS[kind], ok, "[%d, %d] of %d poses, measured %s" % [all, most, work.size(), WORK[kind]])
	U.finish(self, hmd)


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
		# (its fourth and fifth texels: the span's middle and half its width, .., how many cells round; between which places of it, how far round)
		var at := 4 * (int(Foveation.LAYOUT.ZONE_WAY) * stretch + 3)
		var from := ways[at] + ways[at + 1] * ways[at + 4]
		var to := ways[at] + ways[at + 1] * ways[at + 5]
		covered += absf(cos(from) - cos(to)) * 2.0 * ways[at + 6] / ways[at + 3]
	emit_signal.call_deferred(&"counted", PackedInt32Array([stretches, n, roundi(1e3 * covered)]))
