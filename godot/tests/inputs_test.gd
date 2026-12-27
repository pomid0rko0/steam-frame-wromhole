extends SceneTree
## The initial space and the table sizes that reach the renderer, before saved settings.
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
	var layout: Dictionary = data.layout
	U.check("exit table", Foveation.XT_N == layout.GEO_XN)
	U.check("slots and lens", Renderer.BODY_SLOTS == layout.BODY_SLOTS and Renderer.LENS_MAX == layout.LENS_MAX)
	main.free()
	U.finish(self)
