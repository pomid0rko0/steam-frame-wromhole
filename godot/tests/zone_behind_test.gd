extends SceneTree
## A body by the eyes hides the background behind it, and the pass that finds where costs more than it saves for one farther off (Foveation.hides_within):
## that is a matter of cost alone. With it and without it both eyes' pictures are the same to the last bit, at every pose of the speed check (bench.gd's PLACES) with a
## cube before the eyes, and with the field lines too, which may go before the cube. Exit status 1 if not:
##   godot --path . --resolution 320x180 -s res://tests/zone_behind_test.gd

const U := preload("res://tests/util.gd")
const SIZE := Vector2i(400, 400)        # each eye's pixels
# and with the field lines, which are on the surface n_x = 0, an eye a hand's breadth off that in the throat, and the cube on its other side: [l, degrees round the throat's axis x]
const ACROSS := [[0.0, 0.0], [3.0, 0.0], [4.5, 0.0], [-4.5, 0.0]]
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
	var hidden := [0, 0, 0]         # by how gravity is shown (Renderer.GRAVITY_VIEWS)
	var shown := 0
	var runs := [[0, 0], [Menu.DEFAULT_FOVEATION, 0], [Menu.DEFAULT_FOVEATION, 1], [Menu.DEFAULT_FOVEATION, 2]]
	for run: Array in runs:
		var level: int = run[0]
		main.foveation.set_level(level)
		main.set_gravity_view(run[1])
		for k in Bench.PLACES.size() + (ACROSS.size() if run[1] == 2 else 0):
			main.bench._put_place(Bench.PLACES[k % Bench.PLACES.size()])
			if k >= Bench.PLACES.size():
				_look_across(ACROSS[k - Bench.PLACES.size()])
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
			hidden[run[1]] += int(squares > 0)
			for e in 2:
				var off: float = eyes[0][e].compute_image_metrics(eyes[1][e], false).max
				shown += int(off == 0.0)
				if off > 0.0:
					U.check("place %d, foveation level %d%s, the %s eye: what a body hides changes no pixel" % [k, level, ", gravity: " + Renderer.GRAVITY_VIEWS[run[1]] if run[1] > 0 else "", ["left", "right"][e]], false, "by up to %d of 255" % off)
	Foveation.hides_within = before
	U.check("what a body by the eyes hides changes no pixel of either eye's picture", shown == 2 * (runs.size() * Bench.PLACES.size() + ACROSS.size()), "%d pictures alike of %d" % [shown, 2 * (runs.size() * Bench.PLACES.size() + ACROSS.size())])
	U.check("and something is hidden in some of them", hidden[0] > 4, "in %d of %d" % [hidden[0], 2 * Bench.PLACES.size()])
	U.check("with gravity on the floor, and with the field lines", mini(hidden[1], hidden[2]) > 2, "in %d of %d and %d of %d" % [hidden[1], Bench.PLACES.size(), hidden[2], Bench.PLACES.size() + ACROSS.size()])
	U.finish(self, hmd)


## The head at that place of ACROSS, looking straight at the surface, the throat's length up.
func _look_across(at: Array) -> void:
	var off := 0.1 / main.space.rho0
	var n := Vector3(off, 0.0, sqrt(1.0 - off * off)).rotated(Vector3.RIGHT, deg_to_rad(at[1]))
	var back := Vector3.RIGHT.slide(n).normalized()
	var right := back.cross(n)
	main.place_head(at[0], n, [Vector4(0.0, right.x, right.y, right.z), Vector4(1.0, 0.0, 0.0, 0.0), Vector4(0.0, back.x, back.y, back.z)])


## How many squares of the lenses' mask are hidden by what the lenses do not hide themselves.
func _count() -> void:
	var f := main.foveation
	var n := 0
	if f._behind_old:
		for word in RenderingServer.get_rendering_device().buffer_get_data(f._behind).to_int32_array():
			for b in 32:
				n += word >> b & 1
	emit_signal.call_deferred(&"counted", n)
