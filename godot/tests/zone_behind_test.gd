extends SceneTree
## A body by the eyes hides the background behind it, and the pass that finds where costs more than it saves for one farther off (Foveation.hides_within):
## that is a matter of cost alone. With it and without it both eyes' pictures are the same to the last bit, at every pose of the speed check (bench.gd's PLACES) with a
## cube before the eyes. Exit status 1 if not:
##   godot --path . --resolution 320x180 -s res://tests/zone_behind_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(400, 400)        # each eye's pixels
const SETTLE := 4                       # frames after a change before the picture

signal counted(squares: int)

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
	main.bench.throat_fixed = true
	main.bench.near = true
	var before := Foveation.hides_within
	var hidden := 0
	var shown := 0
	for level in [0, Menu.DEFAULT_FOVEATION]:
		main.foveation.set_level(level)
		for k in Bench.PLACES.size():
			main.bench._put_place(Bench.PLACES[k])
			main.draw_toys()
			var eyes := [[], []]
			for on in 2:
				Foveation.hides_within = before if on == 1 else 0.0
				for i in SETTLE:
					await process_frame
				for e in 2:
					eyes[on].append(RenderingServer.texture_2d_layer_get(main.xr_view.get_texture().get_rid(), e))
			RenderingServer.call_on_render_thread(_count)
			var squares: int = await counted
			hidden += int(squares > 0)
			for e in 2:
				var off: float = eyes[0][e].compute_image_metrics(eyes[1][e], false).max
				shown += int(off == 0.0)
				if off > 0.0:
					U.check("place %d, foveation level %d, the %s eye: what a body hides changes no pixel" % [k, level, ["left", "right"][e]], false, "by up to %d of 255" % off)
	Foveation.hides_within = before
	U.check("what a body by the eyes hides changes no pixel of either eye's picture", shown == 4 * Bench.PLACES.size(), "%d pictures alike of %d" % [shown, 4 * Bench.PLACES.size()])
	U.check("and something is hidden in some of them", hidden > 4, "in %d of %d" % [hidden, 2 * Bench.PLACES.size()])
	U.finish(self, hmd)


## How many squares of the lenses' mask are hidden by what the lenses do not hide themselves.
func _count() -> void:
	var f := main.foveation
	var n := 0
	if f._behind_old:
		for word in RenderingServer.get_rendering_device().buffer_get_data(f._behind).to_int32_array():
			for b in 32:
				n += word >> b & 1
	emit_signal.call_deferred(&"counted", n)
