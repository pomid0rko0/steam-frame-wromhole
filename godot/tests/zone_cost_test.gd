extends SceneTree
## How much work the bodies in the curved zone make for the GPU, exit status 1 if it is not what was measured
## (WORK): a change that sends every ray to the exact search draws the same picture and only the headset would
## notice, by frames it misses. Counted by the passes themselves (zone_passes.gdshaderinc: ZoneTodo, ZoneTiles,
## ZoneLeft, ZoneCellCount) through the simulated headset, at the foveation it has by default, at each pose of the speed check
## (bench.gd's PLACES) with a cube before the eyes and a ball and a cube in the throat.
##   godot --path . --resolution 320x180 -s res://tests/zone_cost_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(1000, 1100)      # each eye's pixels
const SETTLE := 4                       # frames after a change before the count
const KINDS := ["spans of angle worked out", "stretches of the ways", "quarters of tiles by the texel", "tiles filled", "texels left to the ways themselves",
		"squares asked about thin images", "squares drawn by the pixel",
		"rays of their pixels", "of these left to the ways themselves"]
# Of each kind [over all the poses, at the dearest one]. The poses, the bench's bodies or the passes changed on
# purpose: check that the new numbers are what the change should cost, then put them here (a failed check prints them).
const WORK := [[14375, 1287], [25014, 3531], [87054, 6802], [27139, 1507], [7031, 1726], [28123, 5366], [56071, 5000], [487439, 41804], [7402, 1498]]
const SPREAD := 0.03                    # another driver's rounding moves a tile's edge. Fewer than measured fails too: nothing drawn costs nothing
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
	var todo := rd.buffer_get_data(f._todo, 0, 32).to_int32_array()
	var tiles := rd.buffer_get_data(f._tiles, Foveation.ZONE_AXES, Foveation.ZONE_HEADS).to_int32_array()
	var left := rd.buffer_get_data(f._left, 0, 32).to_int32_array()
	var cells := rd.buffer_get_data(f._cells_n, 0, 4).to_int32_array()
	emit_signal.call_deferred(&"counted", PackedInt32Array([todo[3], todo[7], tiles[23], tiles[19], left[3], left[7], cells[0], rd.buffer_get_data(f._pixels, 0, 16).to_int32_array()[3], rd.buffer_get_data(f._asks, 32, 16).to_int32_array()[3]]) if main.renderer.zone_count != Vector2i.ZERO
			else PackedInt32Array([0, 0, 0, 0, 0, 0, 0, 0, 0]))
