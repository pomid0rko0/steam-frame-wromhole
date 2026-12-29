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
	U.check("body tables", ZoneSections.PATH_N == Vector2i(layout.ZONE_PL, layout.ZONE_PQ))
	U.check("cube sections", ZoneSections.CUBE_SPANS == layout.ZC_SPANS and 2 * ZoneSections.COL_W == layout.ZC_ITEMS
			and ZoneSections.PLAN_W == (1 + layout.ZC_ITEMS / 4) * layout.ZC_SPANS)
	U.check("images and tail", Renderer.ZONE_IMAGES == layout.ZONE_IMAGES and ZoneSections.TAIL_STRIPS == layout.TAIL_STRIPS
			and Renderer.TAIL_SEGMENTS == layout.TAIL_SEGMENTS)
	U.check("slots and lens", Renderer.BODY_SLOTS == layout.BODY_SLOTS and Renderer.LENS_MAX == layout.LENS_MAX)
	main.free()
	U.finish(self)
