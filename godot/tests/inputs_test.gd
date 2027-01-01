extends SceneTree
## The initial space and the table sizes that reach the renderer, with no throat kept in the settings (tools/test.sh
## gives each test settings of its own, none at first).
##   godot --path . --headless -s res://tests/inputs_test.gd

const U := preload("res://tests/util.gd")


func _initialize() -> void:
	var data: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://inputs.json"))
	var main := Main.new()
	var sp := main.space
	var profile := [sp.rho0, sp.h, sp.fillet, sp.lift]
	U.check("initial throat and height (m)",
			profile == [data.throat_radius_m, data.half_length_m, data.fillet_radius_m, data.lift_m], str(profile))
	U.check("rolling resistance", BallWorld.ROLLING_RESISTANCE == data.rolling_resistance)
	var table := sp.sweep_table()
	var n := int(table.axes.w)
	var size := Vector2i(2 * n + 1, n + 1)
	U.check("sweep texture and shader axes",
			n == ceili(data.sweep_steps * sqrt(sp.Rout / sp.r(0.0))) and table.axes.z == n and table.image.get_size() == size, str(size))
	var layout: Dictionary = data.layout
	U.check("exit table", Foveation.XT_N == layout.GEO_XN)
	U.check("slots and lens", Renderer.BODY_SLOTS == layout.BODY_SLOTS and Renderer.LENS_MAX == layout.LENS_MAX)
	main.free()
	U.finish(self)
